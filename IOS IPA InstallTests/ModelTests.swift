import Foundation
import Testing

private let testECID = "0x1234567890ABCD"

/// A temporary directory holding a fake `cfgutil` shell script and an empty .ipa,
/// plus isolated UserDefaults. Everything is removed on deinit.
private final class Fixture {
    let directory: URL
    let ipa: URL
    let cfgutil: URL
    let defaults: UserDefaults

    init(script: String = "exit 0") throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "IPAInstallTests-\(UUID().uuidString)")
        ipa = directory.appending(path: "Test.ipa")
        cfgutil = directory.appending(path: "cfgutil")
        // A path keeps the preferences file in this directory. A plain suite name would
        // leave an empty file in ~/Library/Preferences after every test.
        defaults = try #require(UserDefaults(suiteName: directory.appending(path: "defaults").path))

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: ipa)
        try "#!/bin/sh\n\(script)\n".write(to: cfgutil, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cfgutil.path)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    static func listing(name: String) throws -> Fixture {
        try Fixture(script: """
        echo '{"Command":"list","Type":"CommandOutput","Devices":["\(testECID)"],"Output":{"\(testECID)":\
        {"ECID":"\(testECID)","UDID":"test-udid","name":"\(name)","deviceType":"iPhone14,2","locationID":1}}}'
        """)
    }
}

@Suite("Installation result")
@MainActor
struct InstallationResultTests {
    @Test("A non-zero exit is a failure, whatever the output says", arguments: [
        "exit 1",
        "echo 'App installed, success'; exit 3"
    ])
    func nonZeroExitFails(script: String) async throws {
        let fixture = try Fixture(script: script)
        let model = ProcessModel(cfgutilPaths: [fixture.cfgutil.path])

        await model.process(url: fixture.ipa, ecid: testECID)

        #expect(!model.installationSucceeded)
        #expect(model.lastError != nil)
        #expect(!model.isProcessing)
    }

    @Test("A zero exit is a success, whatever the output says", arguments: [
        "exit 0",
        "echo 'optional item not found; 0 failed'; exit 0"
    ])
    func zeroExitSucceeds(script: String) async throws {
        let fixture = try Fixture(script: script)
        let model = ProcessModel(cfgutilPaths: [fixture.cfgutil.path])

        await model.process(url: fixture.ipa, ecid: testECID)

        #expect(model.installationSucceeded)
        #expect(model.lastError == nil)
        #expect(!model.isProcessing)
    }
}

@Suite("Device names")
struct DeviceNameTests {
    @Test("Scan results show the saved custom name")
    func scanUsesCustomName() async throws {
        let fixture = try Fixture.listing(name: "System Name")
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        // Lowercase: ECIDs are matched case-insensitively
        manager.addDevice(DeviceInfo(name: "Test Phone", ecid: testECID.lowercased()))
        let model = DeviceDetectionModel(cfgutilPaths: [fixture.cfgutil.path])

        await model.scanForDevices(deviceManager: manager)

        #expect(model.scanError == nil)
        #expect(model.connectedDevices.map(\.deviceInfo.displayName) == ["Test Phone"])
        #expect(manager.devices.count == 1)
        #expect(manager.devices.first?.systemName == "System Name")
    }

    @Test("Scan results are sorted by display name")
    func scanIsSorted() async throws {
        let entries = ["d", "B", "a", "C"].enumerated().map { index, name in
            #""\#(index)":{"ECID":"0x1234567890ABC\#(index)","UDID":"\#(index)","name":"\#(name)"}"#
        }.joined(separator: ",")
        let json = #"{"Command":"list","Type":"CommandOutput","Devices":[],"Output":{\#(entries)}}"#
        let fixture = try Fixture(script: "echo '\(json)'")
        let model = DeviceDetectionModel(cfgutilPaths: [fixture.cfgutil.path])

        await model.scanForDevices(deviceManager: DeviceStorageManager(defaults: fixture.defaults))

        #expect(model.connectedDevices.map(\.deviceInfo.displayName) == ["a", "B", "C", "d"])
    }

    @Test("Without a custom name, the display name follows the device")
    func displayNameFollowsSystemName() throws {
        let fixture = try Fixture()
        let manager = DeviceStorageManager(defaults: fixture.defaults)

        manager.saveOrUpdateDevice(DeviceInfo(name: "", ecid: testECID, systemName: "Old"))
        let updated = manager.saveOrUpdateDevice(DeviceInfo(name: "", ecid: testECID, systemName: "New"))

        #expect(updated.name.isEmpty)
        #expect(updated.displayName == "New")
    }

    @Test("A system name stored as a custom name by v1.1 is cleared")
    func legacyCopiedNameIsCleared() throws {
        let fixture = try Fixture()
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        manager.addDevice(DeviceInfo(name: "Old", ecid: testECID, systemName: "Old"))

        let updated = manager.saveOrUpdateDevice(DeviceInfo(name: "", ecid: testECID, systemName: "New"))

        #expect(updated.displayName == "New")
    }
}

@Suite("ECIDs added by hand")
struct ManualECIDTests {
    @Test("Surrounding spaces are removed when adding and editing")
    func trims() throws {
        let fixture = try Fixture()
        let manager = DeviceStorageManager(defaults: fixture.defaults)

        manager.addDevice(DeviceInfo(name: "Test", ecid: "  \(testECID)\n"))
        #expect(manager.devices.map(\.ecid) == [testECID])

        var edited = try #require(manager.devices.first)
        edited.ecid = " 0xAAAAAAAAAAAAAA "
        manager.updateDevice(edited)
        #expect(manager.devices.map(\.ecid) == ["0xAAAAAAAAAAAAAA"])
    }

    @Test("Spaces saved by earlier versions are removed on load")
    func trimsSaved() throws {
        let fixture = try Fixture()
        let old = [DeviceInfo(name: "Test", ecid: " \(testECID) ")]
        fixture.defaults.set(try JSONEncoder().encode(old), forKey: "SavedDevices")

        #expect(DeviceStorageManager(defaults: fixture.defaults).devices.map(\.ecid) == [testECID])
    }

    @Test("Invalid and duplicate ECIDs are rejected", arguments: [
        "", "1234567890ABCD", "0x123", "0x1234567890ABCG", testECID, " \(testECID.lowercased()) "
    ])
    func rejects(ecid: String) throws {
        let fixture = try Fixture()
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        let other = DeviceInfo(name: "Other", ecid: "0xAAAAAAAAAAAAAA")
        manager.addDevice(DeviceInfo(name: "First", ecid: testECID))
        manager.addDevice(other)

        #expect(manager.ecidProblem(ecid) != nil)
        manager.addDevice(DeviceInfo(name: "New", ecid: ecid))
        var edited = other
        edited.ecid = ecid
        manager.updateDevice(edited)

        #expect(manager.devices.map(\.ecid) == [testECID, other.ecid])
    }

    @Test("A device can be renamed without changing its ECID", arguments: [
        testECID, "0x123" // detected devices are saved whatever their ECID looks like
    ])
    func renames(ecid: String) throws {
        let fixture = try Fixture()
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        var device = manager.saveOrUpdateDevice(DeviceInfo(name: "Old", ecid: ecid))

        #expect(manager.ecidProblem(ecid, editing: device) == nil)
        device.name = "New"
        manager.updateDevice(device)

        #expect(manager.devices.map(\.name) == ["New"])
    }
}

@Suite("Scan errors")
struct ScanErrorTests {
    @Test("A stuck cfgutil is stopped and reported", .timeLimit(.minutes(1)))
    func timeout() async throws {
        // Ignores the polite request to stop, so it has to be killed
        let fixture = try Fixture(script: #"trap '' TERM; echo $$ > "$(dirname "$0")/pid"; while :; do sleep 0.2; done"#)
        let model = DeviceDetectionModel(cfgutilPaths: [fixture.cfgutil.path], scanTimeout: 1)
        let start = ContinuousClock.now

        await model.scanForDevices(deviceManager: DeviceStorageManager(defaults: fixture.defaults))

        #expect(ContinuousClock.now - start < .seconds(20))
        guard case ProcessError.scanTimedOut? = model.scanError else {
            Issue.record("Unexpected result: \(String(describing: model.scanError))")
            return
        }
        #expect(!model.isScanning)
        let text = try String(contentsOf: fixture.directory.appending(path: "pid"), encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        while kill(pid, 0) == 0 {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    @Test("A missing cfgutil is reported as such")
    func missing() async throws {
        let fixture = try Fixture()
        let model = DeviceDetectionModel(cfgutilPaths: ["/nonexistent/cfgutil"])

        await model.scanForDevices(deviceManager: DeviceStorageManager(defaults: fixture.defaults))

        guard case ProcessError.cfgutilNotFound? = model.scanError else {
            Issue.record("Unexpected result: \(String(describing: model.scanError))")
            return
        }
    }
}

@Suite("Shared device store")
struct SharedDeviceStoreTests {
    @Test("A rescan keeps renames and deletions made since the last scan")
    func rescanKeepsEdits() async throws {
        let fixture = try Fixture.listing(name: "System Name")
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        let other = DeviceInfo(name: "Other", ecid: "0xAAAAAAAAAAAAAA")
        manager.addDevice(other)
        let model = DeviceDetectionModel(cfgutilPaths: [fixture.cfgutil.path])
        await model.scanForDevices(deviceManager: manager)

        var renamed = try #require(manager.findDevice(byECID: testECID))
        renamed.name = "Renamed"
        manager.updateDevice(renamed)
        manager.deleteDevice(other)
        await model.scanForDevices(deviceManager: manager)

        let reloaded = DeviceStorageManager(defaults: fixture.defaults)
        #expect(reloaded.devices.map(\.name) == ["Renamed"])
    }
}

@Suite("Install session")
@MainActor
struct InstallSessionTests {
    private let device = DeviceInfo(name: "Test", ecid: testECID)

    @Test("Cancelling stops cfgutil and is not reported as a failure", .timeLimit(.minutes(1)))
    func cancel() async throws {
        let fixture = try Fixture(script: "echo started; exec sleep 30")
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let start = ContinuousClock.now

        async let install: Void = session.install(fixture.ipa, on: device)
        while session.installation(for: device)?.output.contains("started") != true {
            try await Task.sleep(for: .milliseconds(10))
        }
        session.installation(for: device)?.cancel()
        await install

        let model = try #require(session.installation(for: device))
        #expect(ContinuousClock.now - start < .seconds(20))
        #expect(model.lastError == nil)
        #expect(!model.installationSucceeded)
        #expect(!session.isInstalling)
    }

    @Test("Retrying after a failure clears the error")
    func retry() async throws {
        // Fails the first time, succeeds once the marker file exists
        let fixture = try Fixture(script: #"m="$(dirname "$0")/marker"; [ -f "$m" ] || { touch "$m"; exit 1; }"#)
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])

        await session.install(fixture.ipa, on: device)
        #expect(session.installation(for: device)?.lastError != nil)

        await session.install(fixture.ipa, on: device)
        #expect(session.installation(for: device)?.lastError == nil)
        #expect(session.installation(for: device)?.installationSucceeded == true)
    }

    @Test("Install on All tracks each device separately")
    func installOnAll() async throws {
        // $2 is the ECID in: cfgutil --ecid <ecid> install-app <path>
        let fixture = try Fixture(script: #"[ "$2" = 0xAAAAAAAAAAAAAA ]"#)
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let good = DeviceInfo(name: "Good", ecid: "0xAAAAAAAAAAAAAA")
        let bad = DeviceInfo(name: "Bad", ecid: "0xBBBBBBBBBBBBBB")
        session.detection.connectedDevices = [good, bad].map { ConnectedDevice(deviceInfo: $0, isConnected: true) }

        await session.installOnAll(fixture.ipa)

        #expect(session.installation(for: good)?.installationSucceeded == true)
        #expect(session.installation(for: bad)?.lastError != nil)
    }

    @Test("An install can't start during a scan, which could hide it", .timeLimit(.minutes(1)))
    func noInstallDuringScan() async throws {
        // Scans wait for the file "go"; installs finish at once
        let fixture = try Fixture(script: #"case "$*" in *install-app*) exit 0;; esac; while [ ! -f "$(dirname "$0")/go" ]; do sleep 0.05; done"#)
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let manager = DeviceStorageManager(defaults: fixture.defaults)

        async let scan: Void = session.detection.scanForDevices(deviceManager: manager)
        while !session.detection.isScanning {
            try await Task.sleep(for: .milliseconds(10))
        }
        await session.install(fixture.ipa, on: device)
        #expect(session.installation(for: device) == nil)

        try Data().write(to: fixture.directory.appending(path: "go"))
        await scan
        await session.install(fixture.ipa, on: device)
        #expect(session.installation(for: device)?.installationSucceeded == true)
    }
}

@Suite("Automatic detection", .timeLimit(.minutes(1)))
@MainActor
struct AutomaticDetectionTests {
    /// Lists one device only while the file "plugged" exists; installs take a moment.
    private func makeFixture() throws -> Fixture {
        let device = #""a":{"ECID":"\#(testECID)","UDID":"a","name":"Test"}"#
        return try Fixture(script: """
        dir="$(dirname "$0")"
        case "$*" in
        *install-app*) sleep 0.5; exit 0;;
        esac
        [ -f "$dir/plugged" ] && d='\(device)'
        echo "{\\"Command\\":\\"list\\",\\"Type\\":\\"CommandOutput\\",\\"Devices\\":[],\\"Output\\":{$d}}"
        """)
    }

    private func wait(until condition: () -> Bool) async throws {
        while !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("Devices appear and disappear as they are plugged in and unplugged")
    func followsChanges() async throws {
        let fixture = try makeFixture()
        let plugged = fixture.directory.appending(path: "plugged")
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        let (changes, usb) = AsyncStream.makeStream(of: Void.self)
        let watcher = Task {
            await session.watchDevices(changes: changes, deviceManager: manager, rescanDelays: [.zero, .milliseconds(100)])
        }
        defer { watcher.cancel() }

        try Data().write(to: plugged)
        usb.yield()
        try await wait { session.detection.connectedDevices.count == 1 }

        try FileManager.default.removeItem(at: plugged)
        usb.yield()
        try await wait { session.detection.connectedDevices.isEmpty }
    }

    @Test("A device that becomes ready late is found by a follow-up scan")
    func findsLateDevice() async throws {
        let fixture = try makeFixture()
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        let (changes, usb) = AsyncStream.makeStream(of: Void.self)
        let watcher = Task {
            await session.watchDevices(changes: changes, deviceManager: manager, rescanDelays: [.zero, .milliseconds(300)])
        }
        defer { watcher.cancel() }

        usb.yield()
        try await wait { session.detection.hasScanned }
        #expect(session.detection.connectedDevices.isEmpty)

        // No further USB change, as when the user taps Trust
        try Data().write(to: fixture.directory.appending(path: "plugged"))
        try await wait { session.detection.connectedDevices.count == 1 }
    }

    @Test("Scanning waits until a running install has finished")
    func waitsForInstall() async throws {
        let fixture = try makeFixture()
        let session = InstallSession(cfgutilPaths: [fixture.cfgutil.path])
        let manager = DeviceStorageManager(defaults: fixture.defaults)
        let (changes, usb) = AsyncStream.makeStream(of: Void.self)
        let watcher = Task {
            await session.watchDevices(changes: changes, deviceManager: manager, rescanDelays: [.zero])
        }
        defer { watcher.cancel() }

        let install = Task { await session.install(fixture.ipa, on: DeviceInfo(name: "Test", ecid: testECID)) }
        try await wait { session.isInstalling }
        usb.yield()
        while session.isInstalling {
            #expect(!session.detection.isScanning && !session.detection.hasScanned)
            try await Task.sleep(for: .milliseconds(10))
        }
        await install.value
        try await wait { session.detection.hasScanned }
    }
}
