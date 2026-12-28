//
//  SettingsView.swift
//  IOS IPA Install
//
//  Created by Julien Nicolas on 7/16/24.
//
import SwiftUI

struct SettingsView: View {
    @Environment(DeviceStorageManager.self) private var deviceManager
    @State private var showingAddDevice = false
    @State private var editingDevice: DeviceInfo?
    @State private var showingHelp = false

    var body: some View {
        Form {
            Section {
                if deviceManager.devices.isEmpty {
                    Text("No devices yet")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(deviceManager.devices) { device in
                        DeviceRow(
                            device: device,
                            onEdit: { editingDevice = device },
                            onDelete: { deviceManager.deleteDevice(device) }
                        )
                    }
                }
            } header: {
                Text("Known Devices")
                Text("Devices are added automatically when you connect them.")
            } footer: {
                HStack {
                    Button("Add Device…", systemImage: "plus") { showingAddDevice = true }
                    Spacer()
                    Button("About ECIDs", systemImage: "questionmark.circle") { showingHelp = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("What is an ECID?")
                        .popover(isPresented: $showingHelp) { ECIDHelpView() }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 360)
        .sheet(isPresented: $showingAddDevice) {
            AddDeviceSheet(deviceManager: deviceManager)
        }
        .sheet(item: $editingDevice) { device in
            EditDeviceSheet(device: device, deviceManager: deviceManager)
        }
    }
}

private struct ECIDHelpView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What is an ECID?")
                .font(.headline)
            Text("A unique number identifying an iPhone or iPad. You normally don't need it: connect the device and it's added for you.")
            Text("To add a device by hand, connect it to any Mac with Apple Configurator and run `cfgutil list`. The ECID looks like `0x1234567890ABCD`.")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding()
        .frame(width: 320)
    }
}

struct DeviceRow: View {
    let device: DeviceInfo
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var confirmingDelete = false

    var body: some View {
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
                if let lastSeen = device.lastSeen {
                    Text("Last seen \(lastSeen.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .help("ECID: \(device.ecid)")

            Spacer()

            Button("Edit Device", systemImage: "pencil", action: onEdit)
                .help("Edit device")
            Button("Delete Device", systemImage: "trash") { confirmingDelete = true }
                .help("Delete device")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .confirmationDialog("Delete “\(device.displayName)”?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive, action: onDelete)
        } message: {
            Text("Its custom name will be lost. The device is added again the next time it's detected.")
        }
    }
}

struct AddDeviceSheet: View {
    @Environment(\.dismiss) var dismiss
    let deviceManager: DeviceStorageManager

    @State private var deviceName = ""
    @State private var deviceECID = ""
    @State private var isValidECID = false

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text("Add New Device")
                    .font(.title2)
                    .fontWeight(.semibold)
                Spacer()
            }

            Form {
                TextField("Device Name (e.g., My iPhone)", text: $deviceName)
                    .textFieldStyle(.roundedBorder)

                TextField("ECID (e.g., 0x1234567890ABCDEF)", text: $deviceECID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
                    .onChange(of: deviceECID) { _, newValue in
                        validateECID(newValue)
                    }

                if !deviceECID.isEmpty && !isValidECID {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text("Invalid ECID format")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }
            }
            .padding(.vertical)

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Add Device") {
                    let device = DeviceInfo(name: deviceName, ecid: deviceECID)
                    deviceManager.addDevice(device)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(deviceName.isEmpty || !isValidECID)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 450)
    }

    private func validateECID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^0x[0-9A-Fa-f]{13,16}$"
        isValidECID = trimmed.range(of: pattern, options: .regularExpression) != nil
    }
}

struct EditDeviceSheet: View {
    @Environment(\.dismiss) var dismiss
    let device: DeviceInfo
    let deviceManager: DeviceStorageManager

    @State private var deviceName = ""
    @State private var deviceECID = ""
    @State private var isValidECID = true

    private var isAutoDetected: Bool {
        device.udid != nil
    }

    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Image(systemName: "pencil.circle.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                Text("Edit Device")
                    .font(.title2)
                    .fontWeight(.semibold)
                Spacer()
            }

            Form {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Custom Name (optional)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("Leave empty to use device name", text: $deviceName)
                        .textFieldStyle(.roundedBorder)
                }

                if let deviceType = device.deviceType {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Model:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(DeviceTypeMapper.friendlyName(for: deviceType))
                            .font(.body)
                            .foregroundColor(.primary)
                    }
                }

                if let systemName = device.systemName {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Device Name:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(systemName)
                            .font(.body)
                            .foregroundColor(.primary)
                    }
                }

                if let udid = device.udid {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("UDID:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Text(udid)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("ECID:")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if isAutoDetected {
                        Text(device.ecid)
                            .font(.caption.monospaced())
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    } else {
                        TextField("ECID", text: $deviceECID)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .onChange(of: deviceECID) { _, newValue in
                                validateECID(newValue)
                            }

                        if !deviceECID.isEmpty && !isValidECID {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text("Invalid ECID format")
                                    .font(.caption)
                                    .foregroundColor(.orange)
                            }
                        }
                    }
                }
            }
            .padding(.vertical)

            HStack {
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Save Changes") {
                    var updatedDevice = device
                    updatedDevice.name = deviceName
                    if !isAutoDetected {
                        updatedDevice.ecid = deviceECID
                    }
                    deviceManager.updateDevice(updatedDevice)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isAutoDetected ? false : (!isValidECID || deviceECID.isEmpty))
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 450)
        .onAppear {
            deviceName = device.name
            deviceECID = device.ecid
        }
    }

    private func validateECID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^0x[0-9A-Fa-f]{13,16}$"
        isValidECID = trimmed.range(of: pattern, options: .regularExpression) != nil
    }
}

#Preview("Settings View") {
    SettingsView()
        .environment(DeviceStorageManager())
        .frame(width: 700, height: 600)
}

#Preview("Device Row") {
    DeviceRow(
        device: DeviceInfo(name: "My iPhone", ecid: "0x1234567890ABCD"),
        onEdit: {},
        onDelete: {}
    )
    .padding()
    .frame(width: 500)
}

#Preview("Add Device Sheet") {
    AddDeviceSheet(deviceManager: DeviceStorageManager())
}

#Preview("Edit Device Sheet") {
    EditDeviceSheet(
        device: DeviceInfo(name: "iPhone 15 Pro", ecid: "0x1234567890ABCD"),
        deviceManager: DeviceStorageManager()
    )
}
