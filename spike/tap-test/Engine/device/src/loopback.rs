//! Lets the iPad reach itself at 10.7.0.1 without a paid VPN entitlement.
//!
//! The free WireGuard app holds the VPN. Its only peer is 127.0.0.1:51820,
//! which is this responder. Every packet for 10.7.0.1 is sent straight back
//! with its two addresses swapped, so iPadOS sees a connection from another
//! host. Nothing leaves the device.
use base64::{engine::general_purpose::STANDARD, Engine as _};
use boringtun::{
    noise::{Tunn, TunnResult},
    x25519::{PublicKey, StaticSecret},
};
use std::{
    io::ErrorKind,
    net::{Ipv4Addr, SocketAddr, UdpSocket},
    sync::{
        atomic::{AtomicBool, AtomicU64, Ordering},
        Arc, Mutex,
    },
    thread::JoinHandle,
    time::{Duration, Instant},
};

// The published key pair of SideStore's tunnel (SideStore.conf), which the
// owner already imported to install this app. Public on purpose: the tunnel
// starts and ends on this iPad, and its peer is only ever 127.0.0.1.
const SERVER_KEY: &str = include_str!("loopback-server.key");
const CLIENT_KEY: &str = include_str!("loopback-client.pub");
const PEER: Ipv4Addr = Ipv4Addr::new(10, 7, 0, 1);
const PORT: u16 = 51820;

struct Running {
    stop: Arc<AtomicBool>,
    thread: JoinHandle<()>,
}
static RUNNING: Mutex<Option<Running>> = Mutex::new(None);
static RETURNED: AtomicU64 = AtomicU64::new(0);

fn key(text: &str) -> Option<[u8; 32]> {
    STANDARD.decode(text.trim()).ok()?.try_into().ok()
}

fn tunnel() -> Option<Tunn> {
    let (server, client) = (StaticSecret::from(key(SERVER_KEY)?), PublicKey::from(key(CLIENT_KEY)?));
    Some(Tunn::new(server, client, None, None, 0, None))
}

/// Turns a packet for 10.7.0.1 around. The checksums stay right: they sum both
/// addresses, in either order.
fn turned(packet: &mut [u8]) -> bool {
    if packet.len() < 20 || packet[0] >> 4 != 4 || packet[16..20] != PEER.octets() {
        return false;
    }
    let (from, to) = packet[12..20].split_at_mut(4);
    from.swap_with_slice(to);
    true
}

fn bind(port: u16) -> std::io::Result<UdpSocket> {
    let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, port))?;
    socket.set_read_timeout(Some(Duration::from_millis(100)))?;
    Ok(socket)
}

fn serve(socket: UdpSocket, mut tunnel: Tunn, stop: &AtomicBool) {
    let (mut incoming, mut plain, mut out) = ([0u8; 4096], [0u8; 4096], [0u8; 4096]);
    let mut from: Option<SocketAddr> = None;
    let (mut ticked, mut greeted) = (Instant::now(), None::<Instant>);
    while !stop.load(Ordering::Relaxed) {
        if ticked.elapsed() >= Duration::from_millis(250) {
            ticked = Instant::now();
            if let (Some(to), TunnResult::WriteToNetwork(p)) = (from, tunnel.update_timers(&mut out)) {
                let _ = socket.send_to(p, to);
            }
        }
        let (count, sender) = match socket.recv_from(&mut incoming) {
            Ok(got) => got,
            Err(e) if matches!(e.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut | ErrorKind::Interrupted) => continue,
            // Answers to a client that just closed its socket.
            Err(e) if matches!(e.kind(), ErrorKind::ConnectionRefused | ErrorKind::ConnectionReset) => continue,
            // iPadOS takes sockets away from an app it paused. The next
            // bail_loopback_start opens a new one.
            Err(_) => return,
        };
        if !sender.ip().is_loopback() { continue }
        from = Some(sender);
        let mut data = &incoming[..count];
        // After a handshake packet, boringtun wants to be asked again until it
        // has nothing left to send.
        loop {
            match tunnel.decapsulate(Some(sender.ip()), data, &mut plain) {
                TunnResult::WriteToNetwork(p) => {
                    let _ = socket.send_to(p, sender);
                    data = &[];
                    continue;
                }
                TunnResult::WriteToTunnelV4(p, _) => {
                    if turned(p) {
                        if let TunnResult::WriteToNetwork(p) = tunnel.encapsulate(p, &mut out) {
                            if socket.send_to(p, sender).is_ok() { RETURNED.fetch_add(1, Ordering::Relaxed); }
                        }
                    }
                }
                // WireGuard still holds a session with whoever answered before
                // this app opened. Greet it now rather than wait 15 seconds
                // for it to notice.
                TunnResult::Err(_) if greeted.is_none_or(|at| at.elapsed() > Duration::from_secs(2)) => {
                    greeted = Some(Instant::now());
                    if let TunnResult::WriteToNetwork(p) = tunnel.format_handshake_initiation(&mut out, true) {
                        let _ = socket.send_to(p, sender);
                    }
                }
                _ => {}
            }
            break;
        }
    }
}

/// 0 running, 1 the port is taken (another app may be answering), 2 internal.
#[no_mangle]
pub extern "C" fn bail_loopback_start() -> i32 {
    let mut running = RUNNING.lock().unwrap_or_else(|e| e.into_inner());
    if running.as_ref().is_some_and(|r| !r.thread.is_finished()) { return 0 }
    let Some(tunnel) = tunnel() else { return 2 };
    let Ok(socket) = bind(PORT) else { return 1 };
    let stop = Arc::new(AtomicBool::new(false));
    let seen = stop.clone();
    match std::thread::Builder::new().name("Bail-Out loopback".into()).spawn(move || serve(socket, tunnel, &seen)) {
        Ok(thread) => { *running = Some(Running { stop, thread }); 0 }
        Err(_) => 2,
    }
}

#[no_mangle]
pub extern "C" fn bail_loopback_stop() {
    if let Some(r) = RUNNING.lock().unwrap_or_else(|e| e.into_inner()).take() {
        r.stop.store(true, Ordering::Relaxed);
        let _ = r.thread.join();
    }
}

/// Packets sent back so far. Zero while the VPN is off.
#[no_mangle]
pub extern "C" fn bail_loopback_returned() -> u64 { RETURNED.load(Ordering::Relaxed) }

#[cfg(test)]
mod tests {
    use super::*;

    /// A packet with the header fields the responder reads.
    fn packet(to: [u8; 4]) -> Vec<u8> {
        let mut p = vec![0u8; 28];
        p[0] = 0x45;
        p[3] = 28;
        p[12..16].copy_from_slice(&[10, 7, 0, 10]);
        p[16..20].copy_from_slice(&to);
        p[20..].copy_from_slice(b"bail-out");
        p
    }

    struct Client { tunnel: Tunn, socket: UdpSocket, to: SocketAddr }
    impl Client {
        fn new(server: StaticSecret, client: StaticSecret, to: SocketAddr) -> Self {
            let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
            socket.set_read_timeout(Some(Duration::from_millis(100))).unwrap();
            Self { tunnel: Tunn::new(client, PublicKey::from(&server), None, None, 1, None), socket, to }
        }
        fn send(&mut self, p: &[u8]) {
            let mut out = [0u8; 4096];
            if let TunnResult::WriteToNetwork(p) = self.tunnel.encapsulate(p, &mut out) { self.socket.send_to(p, self.to).unwrap(); }
        }
        /// What comes back within the limit.
        fn receive(&mut self, limit: Duration) -> Option<Vec<u8>> {
            let (mut raw, mut out) = ([0u8; 4096], [0u8; 4096]);
            let began = Instant::now();
            while began.elapsed() < limit {
                let Ok((n, _)) = self.socket.recv_from(&mut raw) else { continue };
                let mut data = &raw[..n];
                loop {
                    match self.tunnel.decapsulate(None, data, &mut out) {
                        TunnResult::WriteToNetwork(p) => { self.socket.send_to(p, self.to).unwrap(); data = &[]; }
                        TunnResult::WriteToTunnelV4(p, _) => return Some(p.to_vec()),
                        _ => break,
                    }
                }
            }
            None
        }
    }

    fn keys() -> (StaticSecret, StaticSecret) { (StaticSecret::from([7u8; 32]), StaticSecret::from([9u8; 32])) }
    fn responder(socket: UdpSocket) -> (Arc<AtomicBool>, JoinHandle<()>) {
        let (server, client) = keys();
        let tunnel = Tunn::new(server, PublicKey::from(&client), None, None, 0, None);
        let stop = Arc::new(AtomicBool::new(false));
        let seen = stop.clone();
        (stop, std::thread::spawn(move || serve(socket, tunnel, &seen)))
    }

    #[test]
    fn the_published_keys_are_the_ones_in_sidestores_file() {
        // Peer PublicKey, and the PrivateKey's public half, from SideStore.conf.
        let server = PublicKey::from(&StaticSecret::from(key(SERVER_KEY).unwrap()));
        assert_eq!(STANDARD.encode(server.as_bytes()), "kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=");
        let client = PublicKey::from(&StaticSecret::from(key("AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=").unwrap()));
        assert_eq!(STANDARD.encode(client.as_bytes()), CLIENT_KEY.trim());
        assert!(tunnel().is_some());
    }

    #[test]
    fn a_packet_for_the_peer_comes_back_with_its_addresses_swapped() {
        let socket = bind(0).unwrap();
        let to = socket.local_addr().unwrap();
        let (stop, thread) = responder(socket);
        let (server, client) = keys();
        let mut c = Client::new(server, client, to);
        c.send(&packet([10, 7, 0, 1]));
        let back = c.receive(Duration::from_secs(5)).expect("an answer");
        assert_eq!((&back[12..16], &back[16..20], &back[20..28]), (&[10, 7, 0, 1][..], &[10, 7, 0, 10][..], &b"bail-out"[..]));
        // Anything meant for another address goes nowhere.
        c.send(&packet([10, 7, 0, 99]));
        assert!(c.receive(Duration::from_millis(600)).is_none());
        stop.store(true, Ordering::Relaxed);
        thread.join().unwrap();
    }

    #[test]
    fn a_session_left_by_another_responder_is_replaced_quickly() {
        let socket = bind(0).unwrap();
        let to = socket.local_addr().unwrap();
        let (stop, thread) = responder(socket);
        let (server, client) = keys();
        let mut c = Client::new(server, client, to);
        c.send(&packet([10, 7, 0, 1]));
        assert!(c.receive(Duration::from_secs(5)).is_some());
        stop.store(true, Ordering::Relaxed);
        thread.join().unwrap();
        // The installer closes and Bail-Out opens on the same port.
        std::thread::sleep(Duration::from_millis(1100));
        let (stop, thread) = responder(bind(to.port()).unwrap());
        let began = Instant::now();
        let mut answered = false;
        while !answered && began.elapsed() < Duration::from_secs(8) {
            c.send(&packet([10, 7, 0, 1]));
            answered = c.receive(Duration::from_millis(500)).is_some();
        }
        assert!(answered && began.elapsed() < Duration::from_secs(5), "took {:?}", began.elapsed());
        stop.store(true, Ordering::Relaxed);
        thread.join().unwrap();
    }
}
