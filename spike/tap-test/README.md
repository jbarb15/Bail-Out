# Tap test (throwaway)

Answers one question before anything else gets built: can an app on an iPad Air,
installed for free and with no Mac, open another app and tap in it?

1. The free WireGuard app, with SideStore's public config, sends 10.7.0.1 to
   this app. `Engine/device/src/loopback.rs` sends each packet back, so the iPad
   can connect to itself.
2. The app pairs with this iPad through Settings › Privacy & Security ›
   Developer Mode.
3. It opens a developer connection to itself, taps its own screen twice to learn
   which way the touch panel faces, opens Calculator, taps one key and returns.

No AI. Nothing leaves the iPad except fetching Apple's developer image when it's
missing: from a public GitHub mirror (checked against fixed digests) and Apple's
signing server.

**Build:** the "Tap test" workflow makes an unsigned `.ipa`. An installer such as
PlayLoader signs it with a free Apple Account. Free signing lasts 7 days.

**Code from others:** `Engine/` and several files in `App/` come from Mobile Dive
(Apache-2.0), RoamRun and iphone-control (MIT). See `LICENSE-MobileDive`,
`NOTICE-MobileDive` and the licenses inside `Engine/`. Changes: iPad support, the
WireGuard responder instead of a VPN extension, and pairing with Settings open
beside the app.
