import SwiftUI

/// One connected device with its install button, status and log.
struct DeviceInstallRow: View {
    let device: DeviceInfo
    let installation: ProcessModel?
    /// False while a scan is running
    let canInstall: Bool
    let onInstall: () -> Void

    @State private var isLogExpanded = false

    private var hasFailed: Bool { installation?.lastError != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Image(systemName: device.iconName)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName)
                        .font(.headline)
                    if device.deviceType != nil {
                        Text(device.friendlyModelName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .help("ECID: \(device.ecid)")

                Spacer()
                status
            }

            if let installation {
                if let error = installation.lastError {
                    Text(error.localizedDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Not a DisclosureGroup: inside a List it loses its arrow and expanded state
                Button(isLogExpanded ? "Hide Log" : "Show Log",
                       systemImage: isLogExpanded ? "chevron.down" : "chevron.right") {
                    isLogExpanded.toggle()
                }
                .buttonStyle(.borderless)
                .font(.callout)

                if isLogExpanded {
                    InstallLogView(text: installation.output)
                }
            }
        }
        .padding(.vertical, 6)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .contextMenu {
            Button("Copy ECID") { copyToPasteboard(device.ecid) }
        }
        // Open the log on failure, close it again on retry
        .onChange(of: hasFailed, initial: true) { _, failed in
            isLogExpanded = failed
        }
    }

    @ViewBuilder
    private var status: some View {
        if let installation, installation.isProcessing {
            ProgressView()
                .controlSize(.small)
            Text("Installing…")
                .foregroundStyle(.secondary)
            Button("Cancel Installation", systemImage: "xmark.circle.fill", action: installation.cancel)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help("Cancel installation")
        } else if hasFailed {
            Label("Failed", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Button("Retry", action: onInstall)
                .disabled(!canInstall)
        } else if installation?.installationSucceeded == true {
            Label("Installed", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Button("Reinstall", action: onInstall)
                .disabled(!canInstall)
        } else {
            Button("Install", action: onInstall)
                .disabled(!canInstall)
        }
    }
}

private struct InstallLogView: View {
    let text: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ScrollView {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .defaultScrollAnchor(.bottom)
            .frame(height: 130)
            .background(.background.secondary, in: .rect(cornerRadius: 6))

            Button("Copy Log", systemImage: "doc.on.doc") { copyToPasteboard(text) }
                .controlSize(.small)
        }
    }
}

private func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

#Preview {
    DeviceInstallRow(
        device: DeviceInfo(name: "Test iPhone", ecid: "0x1234567890ABCD", deviceType: "iPhone16,1"),
        installation: nil,
        canInstall: true,
        onInstall: {}
    )
    .padding()
    .frame(width: 500)
}
