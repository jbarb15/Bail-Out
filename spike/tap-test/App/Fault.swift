import Foundation

/// Every way the test can stop, in plain words.
enum FlightFault: Error, Equatable {
    case pairSetup, pairLocked, pairTimeout, pairWiFi, pairDeclined, pairSaved, localNetwork
    case portTaken, vpnOff, developerMode, notFullScreen
    case connect(FlightAttempt)
    case support(String)
    case touch(String), noLanding, missed, launch(String), wrongApp, microphone, parts

    var message: String {
        switch self {
        case .pairSetup: return "Pairing couldn’t start. Close Bail-Out, open it and try again."
        case .pairLocked: return "The iPad was locked while pairing. Keep it unlocked and try again."
        case .pairTimeout: return "Nobody chose Bail-Out in Settings in time. Try again. If it keeps running out of time, put Settings next to Bail-Out on the screen so both stay open."
        case .pairWiFi: return "Join a Wi-Fi network first, then try again."
        case .pairDeclined: return "iPadOS didn’t finish the pairing. Try again."
        case .pairSaved: return "The pairing isn’t saved on this iPad. Pair again."
        case .localNetwork: return "Turn on Settings › Apps › Bail-Out › Local Network, then try again."
        case .portTaken: return "Another app is answering WireGuard. Swipe away the app that installed Bail-Out (and SideStore, if you have it), then try again."
        case .vpnOff: return "The iPad can’t reach itself. Turn on the SideStore tunnel in WireGuard, then try again."
        case .developerMode: return "Developer Mode is off. Turn it on in Settings › Privacy & Security › Developer Mode. The iPad will restart."
        case .notFullScreen: return "Make Bail-Out fill the whole screen, then try again."
        case .connect(let a) where a.opening == .pairing || a.opening == .identity:
            return "iPadOS no longer accepts this pairing. Pair again."
        case .connect: return "Bail-Out couldn’t connect to the iPad’s controls. Send Claude the report below."
        case .support: return "Apple’s developer tools couldn’t be set up on this iPad. Send Claude the report below."
        case .touch: return "iPadOS refused the tap. Send Claude the report below."
        case .noLanding: return "iPadOS accepted the tap, but it never reached the screen. Send Claude the report below."
        case .missed: return "The test tap landed in the wrong place. Send Claude the report below."
        case .microphone: return "Bail-Out can’t hear you. Turn on Microphone in Settings › Apps › Bail-Out, then try again."
        case .parts: return "Some parts worked and some didn’t. Send Claude the report below."
        case .launch: return "Calculator didn’t open. Is it installed?"
        case .wrongApp: return "Something else was in front, so Bail-Out didn’t type into it."
        }
    }
}
