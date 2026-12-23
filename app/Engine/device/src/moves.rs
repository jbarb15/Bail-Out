//! Bail-Out's own additions to the inputs: keys held together, and a scroll
//! that ends where the finger does.
use super::*;

const COMMAND: u64 = 0xE3;
const CONTROL: u64 = 0xE0;
const OPTION: u64 = 0xE2;
const SHIFT: u64 = 0xE1;

/// "cmd+shift+t" as the keys held and the key pressed.
fn chord(name: &str) -> Option<(Vec<u64>, u64)> {
    let mut parts: Vec<&str> = name.split('+').collect();
    let last = parts.pop()?;
    let mut held = Vec::new();
    for part in parts {
        let usage = match part { "cmd" => COMMAND, "ctrl" => CONTROL, "alt" => OPTION, "shift" => SHIFT, _ => return None };
        if held.contains(&usage) { return None }
        held.push(usage);
    }
    let usage = match last {
        "enter" => 0x28, "escape" => 0x29, "backspace" => 0x2A, "tab" => 0x2B, "space" => 0x2C,
        "right" => 0x4F, "left" => 0x50, "down" => 0x51, "up" => 0x52,
        _ => {
            let mut one = last.chars();
            let (c, None) = (one.next()?, one.next()) else { return None };
            match key(c)? { (usage, false) if c.is_ascii_graphic() => usage, _ => return None }
        }
    };
    Some((held, usage))
}

fn chord_steps(held: &[u64], usage: u64, times: u32) -> Vec<Step> {
    let mut steps: Vec<Step> = held.iter().map(|k| Step::Key(*k, ButtonState::Down)).collect();
    for i in 0..times {
        if i > 0 { steps.push(Step::Wait(12)); }
        steps.push(Step::Key(usage, ButtonState::Down));
        steps.push(Step::Wait(20));
        steps.push(Step::Key(usage, ButtonState::Up));
    }
    steps.extend(held.iter().rev().map(|k| Step::Key(*k, ButtonState::Up)));
    steps
}

/// The finger slows to nothing and rests before it lifts, whichever way it
/// goes. One that lifts while moving flings the page on.
fn glide(from: (u16, u16), to: (u16, u16), ms: u32) -> Vec<Touch> {
    let samples = (ms / 16).max(4);
    let at = |i: u32| {
        let left = 1.0 - f64::from(i) / f64::from(samples);
        let done = 1.0 - left * left * left;
        let along = |a: u16, b: u16| (f64::from(a) + (f64::from(b) - f64::from(a)) * done).round() as u16;
        (along(from.0, to.0), along(from.1, to.1))
    };
    let mut steps = Vec::new();
    for i in 0..=samples {
        let (x, y) = at(i);
        steps.push(Touch::At(finger(true, x, y)));
        steps.push(Touch::Wait(16));
    }
    for _ in 0..4 {
        steps.push(Touch::At(finger(true, to.0, to.1)));
        steps.push(Touch::Wait(20));
    }
    steps.push(Touch::At(finger(false, to.0, to.1)));
    steps
}

/// Presses keys held together, the last of them `times` times.
/// # Safety
/// `device` came from rr_device_open and wasn't closed; `name` is null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn bail_chord(device: *mut RRDevice, name: *const c_char, times: u32) -> *mut c_char {
    let name = (!name.is_null()).then(|| unsafe { CStr::from_ptr(name) }.to_str().ok()).flatten();
    let input = name.and_then(chord).ok_or_else(|| "no such key".to_string()).and_then(|(held, usage)| {
        if (1..=60).contains(&times) { Ok(Input::Keys(chord_steps(&held, usage, times))) } else { Err("1 to 60 times".into()) }
    });
    unsafe { run(device, input) }
}

/// # Safety
/// `device` came from rr_device_open and wasn't closed.
#[no_mangle]
pub unsafe extern "C" fn bail_glide(device: *mut RRDevice, x1: f64, y1: f64, x2: f64, y2: f64, duration_ms: u32) -> *mut c_char {
    let input = on_screen(&[x1, y1, x2, y2]).and_then(|()| {
        if (100..=3000).contains(&duration_ms) { Ok(Input::Touch(glide((unit(x1), unit(y1)), (unit(x2), unit(y2)), duration_ms))) }
        else { Err("duration must be 100...3000 ms".into()) }
    });
    unsafe { run(device, input) }
}

/// The keys that copy: everything first, if `all`. Afterwards the selection is
/// left, so that the next typing doesn't replace what was selected.
fn copy_steps(all: bool) -> (Vec<Step>, Vec<Step>) {
    let mut steps = Vec::new();
    if all {
        steps.extend(chord_steps(&[COMMAND], 0x04, 1));
        steps.push(Step::Wait(180));
    }
    steps.extend(chord_steps(&[COMMAND], 0x06, 1));
    (steps, if all { chord_steps(&[], 0x4F, 1) } else { Vec::new() })
}

/// Text cut at a whole character, and whether anything was cut.
fn shortened(text: &str, most: usize) -> (&str, bool) {
    match text.char_indices().nth(most) { Some((at, _)) => (&text[..at], true), None => (text, false) }
}

/// What the app in front copies. What the owner had copied goes back afterwards.
async fn copied(link: &mut Link, all: bool) -> Result<Option<String>, String> {
    let mut pasteboard = PasteboardServiceClient::connect_rsd(&mut link.handle, &mut link.handshake)
        .await.map_err(|e| format!("pasteboard service: {e:?}"))?;
    let before = pasteboard.get(GENERAL_PASTEBOARD).await.map_err(|e| format!("pasteboard: {e:?}"))?;
    let (steps, leave) = copy_steps(all);
    let pressed = perform(link, Input::Keys(steps)).await;
    let mut found = None;
    for _ in 0..8 {
        if pressed.is_err() { break; }
        tokio::time::sleep(Duration::from_millis(120)).await;
        if link.stop.raised() { break; }
        // One that doesn't answer isn't waited for.
        let Ok(Ok(now)) = tokio::time::timeout(Duration::from_millis(1500), pasteboard.get(GENERAL_PASTEBOARD)).await else { break };
        // Copying the same words again is a change too.
        if now.change_count != before.change_count { found = now.text(); break; }
    }
    // Whatever happened, also after a stop: with everything still selected, the next key would replace it all.
    if let Some(keys) = link.keys.as_mut() {
        for step in &leave {
            if let Step::Key(usage, state) = *step { let _ = tokio::time::timeout(Duration::from_millis(500), keys.send_keyboard(usage, state)).await; }
        }
    }
    if found.is_some() {
        if let Some(old) = before.text().filter(|old| !old.is_empty()) { let _ = pasteboard.set_text(&old, GENERAL_PASTEBOARD).await; }
    }
    if link.stop.raised() { return Err(STOPPED.into()); }
    pressed.map(|()| found)
}

/// The selected text of the app in front, or all of it, as {"ok":true,"text":…,"cut":…}. No "text" when nothing was copied.
/// # Safety
/// `device` came from rr_device_open and wasn't closed.
#[no_mangle]
pub unsafe extern "C" fn bail_copied(device: *mut RRDevice, all: bool, most: u32) -> *mut c_char {
    let Some(device) = (unsafe { device.as_ref() }) else { return std::ptr::null_mut() };
    let result = with_room(|| {
        let mut link = device.link.lock().unwrap_or_else(|e| e.into_inner());
        if link.stop.raised() { return Err(STOPPED.to_string()); }
        device.runtime.block_on(async {
            tokio::time::timeout(Duration::from_secs(20), copied(&mut link, all)).await.unwrap_or_else(|_| Err("copying timed out".into()))
        })
    });
    c_string(match result {
        Ok(Some(text)) => { let (text, cut) = shortened(&text, most as usize); format!("{{\"ok\":true,\"text\":{},\"cut\":{cut}}}", quoted(text)) }
        Ok(None) => "{\"ok\":true}".to_string(),
        Err(why) => failure(&why),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_chord_is_read_whole_or_not_at_all() {
        assert_eq!(chord("cmd+shift+t"), Some((vec![COMMAND, SHIFT], 0x17)));
        assert_eq!(chord("backspace"), Some((vec![], 0x2A)));
        assert_eq!(chord("cmd+="), Some((vec![COMMAND], 0x2E)));
        for bad in ["", "cmd+", "cmd", "hyper+a", "cmd+cmd+a", "T", "ab", "?"] { assert_eq!(chord(bad), None, "{bad}"); }
    }

    #[test]
    fn every_key_of_a_chord_is_let_go_of() {
        let steps = chord_steps(&[COMMAND, SHIFT], 0x17, 3);
        let mut down = Vec::new();
        let mut pressed = 0;
        for step in &steps {
            match step {
                Step::Key(k, ButtonState::Down) => { if *k == 0x17 { assert_eq!(down, [COMMAND, SHIFT]); pressed += 1; } down.push(*k); }
                Step::Key(k, ButtonState::Up) => down.retain(|d| d != k),
                _ => {}
            }
        }
        assert!(down.is_empty() && pressed == 3);
        assert!(matches!(steps.last(), Some(Step::Key(COMMAND, ButtonState::Up))));
    }

    #[test]
    fn copying_everything_leaves_the_selection() {
        let keys = |steps: &[Step]| steps.iter().filter_map(|s| if let Step::Key(k, ButtonState::Down) = s { Some(*k) } else { None }).collect::<Vec<_>>();
        let (steps, leave) = copy_steps(true);
        assert_eq!((keys(&steps), keys(&leave)), (vec![COMMAND, 0x04, COMMAND, 0x06], vec![0x4F]));
        let (steps, leave) = copy_steps(false);
        assert_eq!((keys(&steps), keys(&leave)), (vec![COMMAND, 0x06], vec![]));
    }

    #[test]
    fn long_text_is_cut_between_characters() {
        assert_eq!(shortened("héé", 2), ("hé", true));
        assert_eq!(shortened("héé", 3), ("héé", false));
        assert_eq!(shortened("", 0), ("", false));
    }

    #[test]
    fn a_glide_rests_at_its_end_whichever_way_it_goes() {
        for (from, to) in [((100, 30000), (50000, 30000)), ((30000, 50000), (30000, 100))] {
            let steps = glide(from, to, 480);
            let places: Vec<(u16, u16, bool)> = steps.iter().filter_map(|s| if let Touch::At(f) = s { Some((f[0].x, f[0].y, f[0].touching)) } else { None }).collect();
            assert_eq!((places[0].0, places[0].1), from);
            assert!(places[places.len() - 5..].iter().all(|p| (p.0, p.1) == to));
            assert_eq!(places.iter().filter(|p| !p.2).count(), 1);
            assert!(!places.last().unwrap().2);
            // Each step is no longer than the one before.
            let far: Vec<i32> = places.windows(2).map(|w| (i32::from(w[1].0) - i32::from(w[0].0)).abs() + (i32::from(w[1].1) - i32::from(w[0].1)).abs()).collect();
            assert!(far.windows(2).all(|w| w[1] <= w[0] + 1));
        }
    }
}
