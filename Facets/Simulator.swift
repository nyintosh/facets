import AppKit

/// Xcode's iOS Simulator, for real Mobile Safari: real touch, safe areas and every iOS media query, which a WebKit pane
/// on the Mac can only approximate. A device opened there shows the page the panes show, and follows it.
enum Simulator {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    private static let deviceTypePrefix = "com.apple.CoreSimulator.SimDeviceType."

    /// Boots a simulator of `device` (one already booted first, otherwise the one used last, otherwise a new one named
    /// after the device), shows it in Simulator and opens `url` in it. Returns its UDID.
    static func open(_ device: Device, url: URL?) async throws -> String {
        guard let simulator = device.simulator else { throw Failure(errorDescription: "\(device.name) has no simulator.") }
        let type = deviceTypePrefix + simulator
        let udid: String
        if let existing = try await existing(of: type) {
            udid = existing
        } else {
            udid = String(decoding: try await simctl(["create", device.name, type]), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Boots it if needed and waits until it's ready for a URL.
        _ = try await simctl(["bootstatus", udid, "-b"])
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iphonesimulator") {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = ["-CurrentDeviceUDID", udid]
            _ = try? await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        }
        if let url {
            // Right after a first boot, Safari takes a while longer than the boot to accept a URL.
            for attempt in 1...15 {
                do {
                    _ = try await simctl(["openurl", udid, url.absoluteString])
                    break
                } catch {
                    if attempt == 15 { throw error }
                    try await Task.sleep(for: .seconds(2))
                }
            }
        }
        return udid
    }

    /// Opens `url` in each simulator. One that was shut down since is left alone.
    static func follow(_ url: URL, in simulators: Set<String>) {
        for udid in simulators {
            Task { _ = try? await simctl(["openurl", udid, url.absoluteString]) }
        }
    }

    private struct List: Decodable {
        struct Simulator: Decodable {
            let udid: String
            let state: String
            let deviceTypeIdentifier: String?
            let lastUsedAt: String?
        }

        let devices: [String: [Simulator]]
    }

    private static func existing(of type: String) async throws -> String? {
        let list = try JSONDecoder().decode(List.self, from: try await simctl(["list", "--json", "devices", "available"]))
        let matching = list.devices.values.joined().filter { $0.deviceTypeIdentifier == type }
        // ISO 8601 times in UTC sort as text.
        let booted = matching.first { $0.state == "Booted" }
        return (booted ?? matching.max { ($0.lastUsedAt ?? "") < ($1.lastUsedAt ?? "") })?.udid
    }

    /// Runs `xcrun simctl` off the main thread and returns what it printed.
    private static func simctl(_ arguments: [String]) async throws -> Data {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            process.arguments = ["simctl"] + arguments
            let output = Pipe()
            let errors = Pipe()
            process.standardOutput = output
            process.standardError = errors
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                if message.contains("unable to find utility") {
                    throw Failure(errorDescription: "Install Xcode and its iOS simulator to open devices in Simulator.")
                }
                throw Failure(errorDescription: message.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return data
        }.value
    }
}
