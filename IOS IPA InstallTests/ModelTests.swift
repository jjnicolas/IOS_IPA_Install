import Foundation
import Testing

private let testECID = "0x1234567890ABCD"

/// A temporary directory holding a fake `cfgutil` shell script and an empty .ipa,
/// plus an isolated UserDefaults suite. Everything is removed on deinit.
private final class Fixture {
    let directory: URL
    let ipa: URL
    let cfgutil: URL
    let defaults: UserDefaults
    private let suiteName = "IPAInstallTests-\(UUID().uuidString)"

    init(script: String = "exit 0") throws {
        directory = FileManager.default.temporaryDirectory.appending(path: suiteName)
        ipa = directory.appending(path: "Test.ipa")
        cfgutil = directory.appending(path: "cfgutil")
        defaults = try #require(UserDefaults(suiteName: suiteName))

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: ipa)
        try "#!/bin/sh\n\(script)\n".write(to: cfgutil, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cfgutil.path)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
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
}
