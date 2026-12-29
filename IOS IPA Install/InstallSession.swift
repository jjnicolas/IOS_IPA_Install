import Foundation
import Observation

/// State of one IPA window: the connected devices and one installation per device.
@MainActor
@Observable
final class InstallSession {
    let detection: DeviceDetectionModel
    private(set) var installs: [String: ProcessModel] = [:]
    @ObservationIgnored private let cfgutilPaths: [String]
    @ObservationIgnored private var rescanTask: Task<Void, Never>?

    init(cfgutilPaths: [String] = ProcessModel.defaultCfgutilPaths) {
        self.cfgutilPaths = cfgutilPaths
        detection = DeviceDetectionModel(cfgutilPaths: cfgutilPaths)
    }

    var isInstalling: Bool {
        installs.values.contains { $0.isProcessing }
    }

    /// The latest installation on a device, if any was started from this window.
    func installation(for device: DeviceInfo) -> ProcessModel? {
        installs[key(device)]
    }

    /// Installs, or reinstalls, on one device. Does nothing if that device is already busy,
    /// or during a scan: a scan that fails or times out would remove the row, and with it Cancel.
    func install(_ url: URL, on device: DeviceInfo) async {
        guard !detection.isScanning else { return }
        let model = installs[key(device)] ?? ProcessModel(cfgutilPaths: cfgutilPaths)
        guard !model.isProcessing else { return }
        installs[key(device)] = model
        await model.process(url: url, ecid: device.ecid)
    }

    /// Installs on every connected device at the same time.
    func installOnAll(_ url: URL) async {
        await withTaskGroup(of: Void.self) { group in
            for connected in detection.connectedDevices {
                group.addTask { await self.install(url, on: connected.deviceInfo) }
            }
        }
    }

    /// Rescans whenever `changes` reports that a device was plugged in or unplugged.
    /// Returns when the stream ends or the calling task is cancelled.
    ///
    /// Each change triggers several scans, waiting for each delay in turn: a device isn't
    /// ready right away, and unlocking it or tapping Trust doesn't cause another change.
    func watchDevices(
        changes: AsyncStream<Void>,
        deviceManager: DeviceStorageManager,
        rescanDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(8)]
    ) async {
        for await _ in changes {
            rescanTask?.cancel()
            rescanTask = Task {
                do {
                    for delay in rescanDelays {
                        try await Task.sleep(for: delay)
                        // A scan could drop the row of a device that is mid-install
                        while isInstalling {
                            try await Task.sleep(for: .milliseconds(200))
                        }
                        await detection.scanForDevices(deviceManager: deviceManager)
                    }
                } catch {
                    // Cancelled by a newer change, or the window closed
                }
            }
        }
        if Task.isCancelled {
            rescanTask?.cancel()
        }
    }

    private func key(_ device: DeviceInfo) -> String {
        device.ecid.lowercased()
    }
}
