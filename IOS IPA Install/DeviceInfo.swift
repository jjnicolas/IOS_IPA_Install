import Foundation
import SwiftUI

enum ECID {
    /// The ECID without surrounding whitespace, or nil if it isn't valid.
    static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.wholeMatch(of: /0x[0-9A-Fa-f]{13,16}/) == nil ? nil : trimmed
    }
}

struct DeviceInfo: Identifiable, Codable, Equatable {
    let id: UUID
    /// User's custom name; empty when none is set (see `displayName`)
    var name: String
    var ecid: String

    // Auto-populated fields from cfgutil JSON
    var udid: String?
    var deviceType: String?
    var systemName: String?
    var locationID: Int?
    var lastSeen: Date?

    // Computed property for display name with smart priority
    var displayName: String {
        // Priority: custom name > system name > friendly model > "Unknown Device"
        if !name.isEmpty && name != "My iPhone" {
            return name
        }
        if let systemName = systemName, !systemName.isEmpty {
            return systemName
        }
        if let deviceType = deviceType {
            return DeviceTypeMapper.friendlyName(for: deviceType)
        }
        return "Unknown Device"
    }

    // Computed property for friendly model name
    var friendlyModelName: String {
        guard let deviceType = deviceType else { return "Unknown Model" }
        return DeviceTypeMapper.friendlyName(for: deviceType)
    }

    /// SF Symbol matching the device family
    var iconName: String {
        deviceType?.contains("iPad") == true ? "ipad" : "iphone"
    }

    init(id: UUID = UUID(),
         name: String,
         ecid: String,
         udid: String? = nil,
         deviceType: String? = nil,
         systemName: String? = nil,
         locationID: Int? = nil,
         lastSeen: Date? = nil) {
        self.id = id
        self.name = name
        self.ecid = ecid
        self.udid = udid
        self.deviceType = deviceType
        self.systemName = systemName
        self.locationID = locationID
        self.lastSeen = lastSeen
    }
}

@Observable
class DeviceStorageManager {
    private let storageKey = "SavedDevices"
    private let defaults: UserDefaults
    var devices: [DeviceInfo] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadDevices()
    }

    func loadDevices() {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([DeviceInfo].self, from: data) {
            // Earlier versions saved ECIDs exactly as typed, including stray spaces
            devices = decoded.map { device in
                var device = device
                device.ecid = ECID.normalized(device.ecid) ?? device.ecid
                return device
            }
        } else {
            // Migration: Check if old single ECID exists
            if let oldECID = defaults.string(forKey: "Phone_ECID"),
               let ecid = ECID.normalized(oldECID) {
                devices = [DeviceInfo(name: "My iPhone", ecid: ecid)]
                saveDevices()
            }
        }
    }

    func saveDevices() {
        if let encoded = try? JSONEncoder().encode(devices) {
            defaults.set(encoded, forKey: storageKey)
        }
    }

    /// Why `text` can't be used as a device's ECID, or nil if it can.
    /// - Parameter device: the device being edited, which may keep its own ECID
    func ecidProblem(_ text: String, editing device: DeviceInfo? = nil) -> String? {
        if let device, device.ecid.lowercased() == text.lowercased() {
            return nil
        }
        guard let ecid = ECID.normalized(text) else {
            return "Enter 0x followed by 13 to 16 digits or letters A–F."
        }
        if let existing = findDevice(byECID: ecid), existing.id != device?.id {
            return "“\(existing.displayName)” already has this ECID."
        }
        return nil
    }

    /// Does nothing if the ECID is invalid or already in the list (see `ecidProblem`).
    func addDevice(_ device: DeviceInfo) {
        guard ecidProblem(device.ecid) == nil, let ecid = ECID.normalized(device.ecid) else { return }
        var device = device
        device.ecid = ecid
        devices.append(device)
        saveDevices()
    }

    /// Does nothing if the ECID was changed to one that can't be used (see `ecidProblem`).
    func updateDevice(_ device: DeviceInfo) {
        guard let index = devices.firstIndex(where: { $0.id == device.id }),
              ecidProblem(device.ecid, editing: devices[index]) == nil else { return }
        var device = device
        device.ecid = ECID.normalized(device.ecid) ?? device.ecid
        devices[index] = device
        saveDevices()
    }

    func deleteDevice(_ device: DeviceInfo) {
        devices.removeAll { $0.id == device.id }
        saveDevices()
    }

    func deleteDevices(at offsets: IndexSet) {
        devices.remove(atOffsets: offsets)
        saveDevices()
    }

    func findDevice(byECID ecid: String) -> DeviceInfo? {
        devices.first { $0.ecid.lowercased() == ecid.lowercased() }
    }

    /// Auto-save or update a detected device
    /// Preserves user's custom name while updating auto-detected metadata
    /// - Returns: the saved record
    @discardableResult
    func saveOrUpdateDevice(_ detectedDevice: DeviceInfo) -> DeviceInfo {
        let saved: DeviceInfo
        if let existingIndex = devices.firstIndex(where: { $0.ecid.lowercased() == detectedDevice.ecid.lowercased() }) {
            // Device exists - update metadata, preserve user's custom name
            var existing = devices[existingIndex]

            // Earlier versions stored the system name as if it were a custom one.
            // Clear it so the display name follows the device when it is renamed.
            if existing.name == existing.systemName || existing.name == "My iPhone" {
                existing.name = ""
            }

            // Update auto-detected fields
            existing.udid = detectedDevice.udid
            existing.deviceType = detectedDevice.deviceType
            existing.systemName = detectedDevice.systemName
            existing.locationID = detectedDevice.locationID
            existing.lastSeen = detectedDevice.lastSeen

            devices[existingIndex] = existing
            saved = existing
        } else {
            devices.append(detectedDevice)
            saved = detectedDevice
        }

        saveDevices()
        return saved
    }

    /// Batch save or update multiple detected devices
    @discardableResult
    func saveOrUpdateDevices(_ detectedDevices: [DeviceInfo]) -> [DeviceInfo] {
        detectedDevices.map { saveOrUpdateDevice($0) }
    }
}
