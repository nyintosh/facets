import CoreGraphics

/// A device's screen and how the page sees it. Screens are in points: Apple devices from Xcode's simulator profiles
/// (iOS 27.2), Android devices from Chrome DevTools' own device list.
struct Device: Identifiable, Hashable {
    enum Platform: String {
        case iOS, iPadOS, android, macOS, windows

        /// The browsers offered on this platform, the default first.
        var browsers: [String] {
            switch self {
            case .iOS: ["Safari", "Chrome", "Firefox", "Edge"]
            // iPadOS browsers ask for desktop sites by default and send the Mac Safari user agent.
            case .iPadOS: ["Safari"]
            case .android: ["Chrome", "Samsung Internet", "Edge", "Brave"]
            case .macOS: ["Safari", "Chrome", "Edge", "Opera", "Brave"]
            case .windows: ["Chrome", "Edge", "Opera", "Brave"]
            }
        }
    }

    let name: String
    let group: String
    let platform: Platform
    let size: CGSize
    /// Screen pixels per point.
    let scale: CGFloat
    let touch: Bool
    /// A foldable's open screen.
    var unfolded: CGSize?
    /// The OS version and model that Chromium browsers send in their client hints.
    var osVersion = ""
    var model = ""
    /// Xcode's simulator device type for an iPhone or iPad, as in `com.apple.CoreSimulator.SimDeviceType.iPhone-Air`.
    var simulator: String?

    var id: String { name }

    /// Phones and tablets get mobile layout: the page's viewport meta tag applies and text isn't scaled up.
    var mobile: Bool { platform == .iOS || platform == .iPadOS || platform == .android }

    static let all: [Device] = [
        iPhone("iPhone 18 Pro", 402, 874, simulator: "iPhone-18-Pro"),
        iPhone("iPhone 18 Pro Max", 440, 956, simulator: "iPhone-18-Pro-Max"),
        iPhone("iPhone Air", 420, 912, simulator: "iPhone-Air"),
        iPhone("iPhone 17e", 390, 844, simulator: "iPhone-17e"),
        iPhone("iPhone Duo", 466, 678, unfolded: CGSize(width: 669, height: 951), simulator: "iPhone-Duo"),
        iPad("iPad mini (A20 Pro)", 756, 1158, simulator: "iPad-mini-A20-Pro"),
        iPad("iPad Air 11\" (M4)", 820, 1180, simulator: "iPad-Air-11-inch-M4"),
        iPad("iPad Air 13\" (M4)", 1024, 1366, simulator: "iPad-Air-13-inch-M4"),
        iPad("iPad Pro 11\" (M5)", 834, 1210, simulator: "iPad-Pro-11-inch-M5-12GB"),
        iPad("iPad Pro 13\" (M5)", 1032, 1376, simulator: "iPad-Pro-13-inch-M5-12GB"),
        android("Pixel 10", 412, 924, osVersion: "16", model: "Pixel 10"),
        android("Pixel 9 Pro Fold", 412, 922, unfolded: CGSize(width: 836, height: 842), osVersion: "14", model: "Pixel 9 Pro Fold"),
        android("Galaxy Z Fold 6", 412, 968, unfolded: CGSize(width: 744, height: 860), osVersion: "14", model: "SM-F956U"),
        android("Galaxy A55", 360, 800, scale: 2.25, osVersion: "14", model: "SM-A556B"),
        Device(name: "MacBook Air 13\"", group: "Mac", platform: .macOS, size: CGSize(width: 1470, height: 956), scale: 2, touch: false, osVersion: "15.0.0"),
        Device(name: "MacBook Pro 14\"", group: "Mac", platform: .macOS, size: CGSize(width: 1512, height: 982), scale: 2, touch: false, osVersion: "15.0.0"),
        Device(name: "Windows Laptop", group: "Windows", platform: .windows, size: CGSize(width: 1366, height: 768), scale: 1, touch: false, osVersion: "15.0.0"),
        Device(name: "Windows Desktop", group: "Windows", platform: .windows, size: CGSize(width: 1920, height: 1080), scale: 1, touch: false, osVersion: "15.0.0"),
    ]

    static let groups: [String] = all.reduce(into: []) { groups, device in
        if !groups.contains(device.group) { groups.append(device.group) }
    }

    static func named(_ name: String) -> Device? {
        all.first { $0.name == name }
    }

    private static func iPhone(_ name: String, _ width: CGFloat, _ height: CGFloat, unfolded: CGSize? = nil, simulator: String) -> Device {
        Device(name: name, group: "iPhone", platform: .iOS, size: CGSize(width: width, height: height), scale: 3, touch: true, unfolded: unfolded, simulator: simulator)
    }

    private static func iPad(_ name: String, _ width: CGFloat, _ height: CGFloat, simulator: String) -> Device {
        Device(name: name, group: "iPad", platform: .iPadOS, size: CGSize(width: width, height: height), scale: 2, touch: true, simulator: simulator)
    }

    private static func android(_ name: String, _ width: CGFloat, _ height: CGFloat, unfolded: CGSize? = nil, scale: CGFloat = 2.625, osVersion: String, model: String) -> Device {
        Device(name: name, group: "Android", platform: .android, size: CGSize(width: width, height: height), scale: scale, touch: true, unfolded: unfolded, osVersion: osVersion, model: model)
    }
}

/// What a browser on a device sends, and the engine that draws it. Every iOS and iPadOS browser is WebKit, like Safari;
/// the others are Chromium.
struct Identity {
    enum Engine {
        case webKit, chromium
    }

    let engine: Engine
    let userAgent: String
    let platform: String
    /// Client hints (`navigator.userAgentData` and the `Sec-CH-UA` headers), in the DevTools protocol's shape. Only
    /// Chromium browsers send them.
    var hints: [String: Any]?

    // Safari 27.2, read from macOS 27.2 and the iOS 27.2 runtime. WebKit keeps the OS in its UA frozen at 18_6 and 10_15_7.
    private static let safari = "27.2"
    // Chromium browsers report the engine that really draws the page, so their user agent and the rendering agree.
    private static let chrome = "\(Chromium.majorVersion)"
    // Opera 141 and Firefox 161 were stable on 27 Nov 2026; Samsung Internet isn't published anywhere to read.
    private static let opera = "141"
    private static let firefox = "161.0"
    private static let samsungInternet = "28.0"

    private static let iPhoneOS = "iPhone; CPU iPhone OS 18_6 like Mac OS X"
    private static let macOS = "Macintosh; Intel Mac OS X 10_15_7"
    // Chrome on Android sends a reduced UA ("Android 10; K"); the real model only goes in client hints.
    private static let androidOS = "Linux; Android 10; K"
    private static let windowsOS = "Windows NT 10.0; Win64; x64"

    private static let brands = [
        "Chrome": "Google Chrome",
        "Edge": "Microsoft Edge",
        "Samsung Internet": "Samsung Internet",
        "Opera": "Opera",
        "Brave": "Brave",
    ]

    static func of(_ device: Device, _ browser: String) -> Identity {
        let chrome = "Chrome/\(chrome).0.0.0"
        let mobileSafari = "Mobile Safari/537.36"
        let userAgent: String
        let platform: String
        switch device.platform {
        case .iOS:
            platform = "iPhone"
            userAgent = switch browser {
            case "Chrome": "Mozilla/5.0 (\(iPhoneOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/\(Self.chrome).0.0.0 Mobile/15E148 Safari/604.1"
            case "Firefox": "Mozilla/5.0 (\(iPhoneOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/\(firefox) Mobile/15E148 Safari/605.1.15"
            case "Edge": "Mozilla/5.0 (\(iPhoneOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) EdgiOS/\(Self.chrome).0.0.0 Mobile/15E148 Safari/605.1.15"
            default: "Mozilla/5.0 (\(iPhoneOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Mobile/15E148 Safari/604.1"
            }
        case .iPadOS:
            platform = "MacIntel"
            userAgent = "Mozilla/5.0 (\(macOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Safari/605.1.15"
        case .android:
            platform = "Linux armv81"
            userAgent = switch browser {
            case "Samsung Internet": "Mozilla/5.0 (\(androidOS)) AppleWebKit/537.36 (KHTML, like Gecko) SamsungBrowser/\(samsungInternet) \(chrome) \(mobileSafari)"
            case "Edge": "Mozilla/5.0 (\(androidOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) \(mobileSafari) EdgA/\(Self.chrome).0.0.0"
            // Brave sends Chrome's user agent; only its client hints name it.
            default: "Mozilla/5.0 (\(androidOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) \(mobileSafari)"
            }
        case .macOS:
            platform = "MacIntel"
            userAgent = switch browser {
            case "Safari": "Mozilla/5.0 (\(macOS)) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(safari) Safari/605.1.15"
            case "Edge": "Mozilla/5.0 (\(macOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36 Edg/\(Self.chrome).0.0.0"
            case "Opera": "Mozilla/5.0 (\(macOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36 OPR/\(opera).0.0.0"
            default: "Mozilla/5.0 (\(macOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36"
            }
        case .windows:
            platform = "Win32"
            userAgent = switch browser {
            case "Edge": "Mozilla/5.0 (\(windowsOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36 Edg/\(Self.chrome).0.0.0"
            case "Opera": "Mozilla/5.0 (\(windowsOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36 OPR/\(opera).0.0.0"
            default: "Mozilla/5.0 (\(windowsOS)) AppleWebKit/537.36 (KHTML, like Gecko) \(chrome) Safari/537.36"
            }
        }

        let webKit = device.platform == .iOS || device.platform == .iPadOS || browser == "Safari"
        guard !webKit, let brand = brands[browser] else {
            return Identity(engine: .webKit, userAgent: userAgent, platform: platform)
        }
        let brandVersion = switch browser {
        case "Opera": opera
        case "Samsung Internet": samsungInternet
        default: Self.chrome
        }
        let versions = [(brand, String(brandVersion.prefix { $0 != "." })), ("Chromium", Self.chrome), ("Not_A Brand", "99")]
        let hintsPlatform = switch device.platform {
        case .android: "Android"
        case .windows: "Windows"
        default: "macOS"
        }
        let hints: [String: Any] = [
            "brands": versions.map { ["brand": $0.0, "version": $0.1] },
            "fullVersionList": versions.map { ["brand": $0.0, "version": "\($0.1).0.0.0"] },
            "platform": hintsPlatform,
            "platformVersion": device.osVersion,
            "architecture": device.platform == .windows ? "x86" : device.platform == .macOS ? "arm" : "",
            "bitness": "64",
            "model": device.model,
            "mobile": device.mobile,
        ]
        return Identity(engine: .chromium, userAgent: userAgent, platform: platform, hints: hints)
    }
}
