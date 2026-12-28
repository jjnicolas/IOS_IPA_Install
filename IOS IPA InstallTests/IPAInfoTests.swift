import Foundation
import Testing

@Suite("IPA details")
struct IPAInfoTests {
    /// Zips the given files into an .ipa in a fresh temporary directory.
    private func makeIPA(named name: String = "Test.ipa", files: [String: Data]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "IPAInfoTests-\(UUID().uuidString)")
        let contents = root.appending(path: "contents")
        for (path, data) in files {
            let file = contents.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let ipa = root.appending(path: name)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", contents.path, ipa.path]
        try zip.run()
        zip.waitUntilExit()
        try #require(zip.terminationStatus == 0)
        return ipa
    }

    private func plist(_ values: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
    }

    private func remove(_ ipa: URL) {
        try? FileManager.default.removeItem(at: ipa.deletingLastPathComponent())
    }

    @Test("Reads name, version and the largest icon of the main app", arguments: ["Test", "Café 日本", "My [Beta] App"])
    func readsDetails(appName: String) async throws {
        let app = "Payload/\(appName).app"
        let ipa = try makeIPA(named: "\(appName).ipa", files: [
            "\(app)/Info.plist": plist([
                "CFBundleDisplayName": "Shown Name", "CFBundleName": "Short",
                "CFBundleShortVersionString": "2.3.1", "CFBundleVersion": "45",
                "CFBundleIdentifier": "com.example.test",
                "CFBundleIcons": ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon29x29", "AppIcon60x60"]]]
            ]),
            "\(app)/AppIcon29x29@3x.png": Data("87".utf8),
            "\(app)/AppIcon60x60@2x.png": Data("120".utf8),
            "\(app)/AppIcon60x60@3x.png": Data("180".utf8),
            "\(app)/Unrelated1024x1024.png": Data("no".utf8),
            "\(app)/Watch/Aaa.app/Info.plist": plist(["CFBundleName": "Watch App"])
        ])
        defer { remove(ipa) }

        let info = try #require(await IPAInfo.load(from: ipa))

        #expect(info.name == "Shown Name")
        #expect(info.summary == "2.3.1 (45) · com.example.test")
        #expect(info.iconData == Data("180".utf8))
    }

    @Test("Missing details fall back instead of failing")
    func missingDetails() async throws {
        let ipa = try makeIPA(files: ["Payload/A.app/Info.plist": plist(["CFBundleVersion": "7"])])
        defer { remove(ipa) }

        let info = try #require(await IPAInfo.load(from: ipa))

        #expect(info.name == "Test.ipa")
        #expect(info.summary == "(7)")
        #expect(info.iconData == nil)
    }

    @Test("A zip without an app, or a file that isn't a zip, has no details")
    func unreadable() async throws {
        let ipa = try makeIPA(files: ["readme.txt": Data("hi".utf8)])
        defer { remove(ipa) }
        #expect(await IPAInfo.load(from: ipa) == nil)

        try Data("not a zip".utf8).write(to: ipa)
        #expect(await IPAInfo.load(from: ipa) == nil)
    }

    @Test("Damaged archives never crash the reader")
    func damaged() async throws {
        let ipa = try makeIPA(files: ["Payload/A.app/Info.plist": plist(["CFBundleName": "A"])])
        defer { remove(ipa) }
        let original = try Data(contentsOf: ipa)
        #expect(await IPAInfo.load(from: ipa)?.name == "A")

        for index in original.indices {
            var damaged = original
            damaged[index] = 0xFF
            try damaged.write(to: ipa)
            _ = await IPAInfo.load(from: ipa)

            try original.prefix(index).write(to: ipa)
            #expect(await IPAInfo.load(from: ipa) == nil)
        }
    }
}
