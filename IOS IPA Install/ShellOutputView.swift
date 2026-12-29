import SwiftUI

/// The IPA window: lists connected devices and installs on them.
struct ShellOutputView: View {
    @Environment(DeviceStorageManager.self) private var deviceManager
    @State private var session: InstallSession
    @State private var hasScanned = false

    let url: URL?

    /// Opens Apple Configurator's page in the App Store app
    private static let configuratorURL = URL(string: "macappstore://apps.apple.com/app/apple-configurator/id1037126344")!

    init(url: URL?, session: InstallSession? = nil) {
        self.url = url
        _session = State(initialValue: session ?? InstallSession())
    }

    private var detection: DeviceDetectionModel { session.detection }

    var body: some View {
        VStack(spacing: 0) {
            IPAHeaderView(url: url)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 440, minHeight: 360)
        .navigationTitle(url?.lastPathComponent ?? "IPA Installer")
        .task {
            guard url != nil, !hasScanned else { return }
            hasScanned = true
            await detection.scanForDevices(deviceManager: deviceManager)
        }
        .task {
            guard url != nil else { return }
            await session.watchDevices(changes: USBDeviceMonitor.changes(), deviceManager: deviceManager)
        }
    }

    @ViewBuilder
    private var content: some View {
        if case ProcessError.cfgutilNotFound? = detection.scanError {
            ContentUnavailableView {
                Label("Apple Configurator Needed", systemImage: "arrow.down.app")
            } description: {
                Text(ProcessError.cfgutilNotFound.localizedDescription)
            } actions: {
                Link("Get Apple Configurator", destination: Self.configuratorURL)
                    .buttonStyle(.borderedProminent)
            }
        } else if let error = detection.scanError {
            ContentUnavailableView(
                "Couldn't Look for Devices",
                systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        } else if !detection.connectedDevices.isEmpty {
            deviceList
        } else if !detection.hasScanned {
            ProgressView("Looking for devices…")
        } else {
            ContentUnavailableView(
                "No Devices Found",
                systemImage: "cable.connector.slash",
                description: Text("Connect an iPhone or iPad with a USB cable, then unlock it and tap Trust. It appears here automatically.")
            )
        }
    }

    private var deviceList: some View {
        List {
            ForEach(detection.connectedDevices, id: \.deviceInfo.ecid) { connected in
                // Prefer the stored record so renames in Settings show up immediately
                let device = deviceManager.findDevice(byECID: connected.deviceInfo.ecid) ?? connected.deviceInfo
                DeviceInstallRow(
                    device: device,
                    installation: session.installation(for: device),
                    canInstall: !detection.isScanning,
                    onInstall: { install(on: device) }
                )
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Rescan", systemImage: "arrow.clockwise", action: rescan)
                .disabled(detection.isScanning || session.isInstalling)
            if detection.isScanning {
                ProgressView()
                    .controlSize(.small)
            }
            Spacer()
            if detection.connectedDevices.count > 1 {
                Button("Install on All (\(detection.connectedDevices.count))", action: installOnAll)
                    .buttonStyle(.borderedProminent)
                    .disabled(detection.isScanning || session.isInstalling)
            }
        }
        .padding()
    }

    private func rescan() {
        Task { await detection.scanForDevices(deviceManager: deviceManager) }
    }

    private func install(on device: DeviceInfo) {
        guard let url else { return }
        Task { await session.install(url, on: device) }
    }

    private func installOnAll() {
        guard let url else { return }
        Task { await session.installOnAll(url) }
    }
}

#Preview {
    ShellOutputView(url: URL(fileURLWithPath: "/Users/test/Downloads/TestApp.ipa"))
        .environment(DeviceStorageManager())
}
