import Foundation
import Observation

/// State of one IPA window: the connected devices and one installation per device.
@MainActor
@Observable
final class InstallSession {
    let detection: DeviceDetectionModel
    private(set) var installs: [String: ProcessModel] = [:]
    @ObservationIgnored private let cfgutilPaths: [String]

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

    /// Installs, or reinstalls, on one device. Does nothing if that device is already busy.
    func install(_ url: URL, on device: DeviceInfo) async {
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

    private func key(_ device: DeviceInfo) -> String {
        device.ecid.lowercased()
    }
}
