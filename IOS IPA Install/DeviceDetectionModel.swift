import Coquille
import Foundation
import Observation
import OSLog

private let logger = Logger(subsystem: "IOS IPA Installer", category: "DeviceDetection")

// cfgutil JSON response structure
struct CfgutilResponse: Decodable {
    let Command: String
    let Output: [String: CfgutilDevice]
    let `Type`: String
    let Devices: [String]
}

struct CfgutilDevice: Decodable {
    let locationID: Int?
    let UDID: String
    let ECID: String
    let name: String?
    let deviceType: String?
}

struct ConnectedDevice: Identifiable {
    let id = UUID()
    let deviceInfo: DeviceInfo
    let isConnected: Bool
}

@Observable
class DeviceDetectionModel {
    var connectedDevices: [ConnectedDevice] = []
    var isScanning: Bool = false
    var scanError: (any Error)?
    /// True once a scan has finished, whether or not it succeeded
    private(set) var hasScanned = false

    static let defaultCfgutilPaths = [
        "/usr/local/bin/cfgutil",
        "/usr/bin/cfgutil",
        "/opt/homebrew/bin/cfgutil",
        // Bundled locations, used when "Install Automation Tools" was never run
        "/Applications/Apple Configurator.app/Contents/MacOS/cfgutil",
        "/Applications/Apple Configurator 2.app/Contents/MacOS/cfgutil"
    ]

    private let cfgutilPaths: [String]
    private let scanTimeout: TimeInterval

    init(cfgutilPaths: [String] = defaultCfgutilPaths, scanTimeout: TimeInterval = 30) {
        self.cfgutilPaths = cfgutilPaths
        self.scanTimeout = scanTimeout
    }

    func scanForDevices(deviceManager: DeviceStorageManager) async {
        // The previous results stay visible while a rescan runs
        let canStart = await MainActor.run {
            guard !isScanning else { return false }
            isScanning = true
            return true
        }
        guard canStart else { return }

        do {
            let cfgutilPath = try findCfgutil()

            let detectedDevices = try await getConnectedDevices(cfgutilPath: cfgutilPath)

            // AUTO-SAVE all detected devices
            // and use the saved records, which carry the user's custom names
            let savedDevices = await MainActor.run {
                deviceManager.saveOrUpdateDevices(detectedDevices)
            }

            // Build connected device list (all detected = all connected).
            // cfgutil's JSON is keyed by device, so sort to keep the order stable between scans.
            let connected = savedDevices
                .sorted { ($0.displayName.lowercased(), $0.ecid) < ($1.displayName.lowercased(), $1.ecid) }
                .map { ConnectedDevice(deviceInfo: $0, isConnected: true) }

            await MainActor.run {
                connectedDevices = connected
                scanError = nil
                hasScanned = true
                isScanning = false
            }

            logger.info("Device scan complete. Found \(connected.count) devices")

        } catch {
            await MainActor.run {
                scanError = error
                connectedDevices = []
                hasScanned = true
                isScanning = false
            }
            logger.error("Device scan failed: \(error.localizedDescription)")
        }
    }

    func checkDeviceConnection(ecid: String) async -> Bool {
        do {
            let cfgutilPath = try findCfgutil()
            return await isDeviceConnected(cfgutilPath: cfgutilPath, ecid: ecid)
        } catch {
            logger.error("Failed to check device connection: \(error.localizedDescription)")
            return false
        }
    }

    private func findCfgutil() throws -> String {
        for path in cfgutilPaths {
            if FileManager.default.fileExists(atPath: path) {
                return path
            }
        }
        throw ProcessError.cfgutilNotFound
    }

    /// Get connected devices with full metadata from cfgutil JSON output
    /// Falls back to legacy text parsing if JSON is not supported
    private func getConnectedDevices(cfgutilPath: String) async throws -> [DeviceInfo] {
        let jsonData = try await runCfgutil(cfgutilPath, arguments: ["--format", "JSON", "list"])

        guard !jsonData.isEmpty else {
            logger.warning("cfgutil JSON output empty, falling back to legacy parsing")
            return try await getConnectedDevicesLegacy(cfgutilPath: cfgutilPath)
        }

        do {
            let response = try JSONDecoder().decode(CfgutilResponse.self, from: jsonData)

            return response.Output.map { (_, device) in
                DeviceInfo(
                    name: "",
                    ecid: device.ECID,
                    udid: device.UDID,
                    deviceType: device.deviceType,
                    systemName: device.name,
                    locationID: device.locationID,
                    lastSeen: Date()
                )
            }
        } catch {
            logger.warning("JSON decoding failed: \(error.localizedDescription), falling back to legacy parsing")
            return try await getConnectedDevicesLegacy(cfgutilPath: cfgutilPath)
        }
    }

    /// Legacy fallback for older cfgutil versions without JSON support
    private func getConnectedDevicesLegacy(cfgutilPath: String) async throws -> [DeviceInfo] {
        let outputData = try await runCfgutil(cfgutilPath, arguments: ["list"])
        let outputString = String(data: outputData, encoding: .utf8) ?? ""
        let outputLines = outputString.split(separator: "\n").map(String.init)
        let ecids = parseECIDsFromOutput(outputLines)

        return ecids.map { ecid in
            DeviceInfo(
                name: "",
                ecid: ecid,
                lastSeen: Date()
            )
        }
    }

    /// Runs cfgutil and returns what it printed.
    /// Throws `ProcessError.scanTimedOut`, and stops cfgutil, if it takes longer than `scanTimeout`.
    private func runCfgutil(_ path: String, arguments: [String]) async throws -> Data {
        // A file rather than a pipe: reading a pipe could block on a stuck process
        let outputURL = FileManager.default.temporaryDirectory.appending(path: "cfgutil-\(UUID().uuidString)")
        try Data().write(to: outputURL)
        defer { try? FileManager.default.removeItem(at: outputURL) }
        let outputHandle = try FileHandle(forWritingTo: outputURL)
        defer { try? outputHandle.close() }

        let task = Foundation.Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        task.standardOutput = outputHandle
        task.standardError = FileHandle.nullDevice

        // Whichever comes first: true when cfgutil exits, false when time is up
        let (results, result) = AsyncStream.makeStream(of: Bool.self)
        task.terminationHandler = { _ in result.yield(true) }
        try task.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + scanTimeout) { result.yield(false) }

        // In its own task, so a scan that has started finishes even if the caller is cancelled
        let exited = await Task { await results.first { _ in true } }.value ?? false
        guard exited else {
            logger.error("cfgutil did not finish within \(self.scanTimeout) seconds")
            task.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                if task.isRunning { kill(task.processIdentifier, SIGKILL) }
            }
            throw ProcessError.scanTimedOut
        }
        return try Data(contentsOf: outputURL)
    }

    private func parseECIDsFromOutput(_ lines: [String]) -> [String] {
        var ecids: [String] = []

        for line in lines {
            // cfgutil list output typically shows ECID in format like:
            // "ECID: 0x1234567890ABCD"
            if let range = line.range(of: "ECID:\\s*(0x[0-9A-Fa-f]+)", options: .regularExpression) {
                let ecidString = String(line[range])
                if let ecidValue = ecidString.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) {
                    ecids.append(ecidValue)
                }
            }
            // Also check for ECID in plain format
            else if let range = line.range(of: "0x[0-9A-Fa-f]{13,16}", options: .regularExpression) {
                let ecid = String(line[range])
                if !ecids.contains(ecid) {
                    ecids.append(ecid)
                }
            }
        }

        return ecids
    }

    private func matchDevices(detected: [String], known: [DeviceInfo]) -> [ConnectedDevice] {
        var matched: [ConnectedDevice] = []

        for detectedECID in detected {
            if let device = known.first(where: { $0.ecid.lowercased() == detectedECID.lowercased() }) {
                matched.append(ConnectedDevice(deviceInfo: device, isConnected: true))
            }
        }

        return matched
    }

    private func isDeviceConnected(cfgutilPath: String, ecid: String) async -> Bool {
        let process = Process(
            command: .init(cfgutilPath, arguments: ["--ecid", ecid, "list"]),
            stdout: { _ in },
            stderr: { _ in }
        )

        do {
            return try await process.run().isSuccess
        } catch {
            return false
        }
    }
}
