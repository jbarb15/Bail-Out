# Bail-Out, the app

- `App/Logic/`: everything that needs no iPad. `Cutter` finds where a request
  ends, `Instant` carries out plain commands without Claude, `Finder` finds buttons by their words, `Claude` streams its
  steps, `Runner` checks each step and carries it out, `Rules` decides what needs
  a yes and what is never done, `Purse` counts the money.
- `App/`: the iPad side. `Ears` and `Voice`, `Live` (the shared screen), `Hands` (the engine), `IPadBody`
  (steps on this iPad), `Session` (pairing and connection), `Pilot` (Start to
  End) and the screens.
- `Engine/`: the connection to iPadOS in Rust. `loopback.rs` answers WireGuard,
  so that the iPad can reach itself. `moves.rs` has shortcuts and scrolling.
- `Tests/`: `run.sh` tests the logic on a Mac, against a pretend Anthropic
  server. `mutate.py` breaks the code on purpose and expects the tests to notice.
  `looks.sh` takes pictures of the screens in a simulator.

**Build:** every push to `main` runs the tests and makes an unsigned `Bail-Out.ipa`
on the `builds` branch. An installer signs it with a free Apple Account. That
lasts 7 days.

**Leaves the iPad:** the words of a request and pictures of the screen, only to
Anthropic and only while a request is worked on. Anthropic keeps the conversation
ready for some minutes, so that old pictures aren't sent again. Also Apple's developer image,
when it's missing: from a public GitHub mirror, checked against fixed digests,
and Apple's signing server. Sound never leaves it. The key is in the Keychain.

**Code from others:** `Engine/` and several files in `App/` come from Mobile Dive
(Apache-2.0), RoamRun and iphone-control (MIT). See `LICENSE-MobileDive`,
`NOTICE-MobileDive` and the licenses inside `Engine/`. Changes: iPad support, the
WireGuard responder instead of a VPN extension, pairing with Settings open beside
the app, shortcuts, exact scrolling, and a clipboard that is put back. The way it
works is modeled on Skydive and Freefall. None of their code is in here.
