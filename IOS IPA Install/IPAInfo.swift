import Foundation

/// What an .ipa says about the app inside it.
struct IPAInfo: Equatable, Sendable {
    let name: String
    let version: String?
    let build: String?
    let bundleIdentifier: String?
    /// PNG data of the largest icon file, or nil if the icon only exists in the asset catalog.
    let iconData: Data?

    /// For example "2.3.1 (45) · com.example.app"
    var summary: String {
        var versionText = version
        if let build, build != version {
            versionText = version.map { "\($0) (\(build))" } ?? "(\(build))"
        }
        return [versionText, bundleIdentifier].compactMap { $0 }.joined(separator: " · ")
    }

    /// Reads the app's Info.plist and icon. Returns nil if this isn't a readable .ipa.
    static func load(from url: URL) async -> IPAInfo? {
        await Task.detached(priority: .userInitiated) { read(url) }.value
    }

    private static func read(_ url: URL) -> IPAInfo? {
        guard let zip = ZipReader(url: url) else { return nil }

        // Only the main app, not nested ones such as Payload/X.app/Watch/Y.app
        guard let plistEntry = zip.entries.first(where: {
                  $0.name.wholeMatch(of: /Payload\/[^\/]+\.app\/Info\.plist/) != nil
              }),
              let plistData = zip.contents(of: plistEntry),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        else { return nil }

        func string(_ key: String) -> String? {
            (plist[key] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }

        let appPath = String(plistEntry.name.dropLast("Info.plist".count))
        let icon = largestIcon(in: zip.entries, appPath: appPath, names: iconNames(in: plist))

        return IPAInfo(
            name: string("CFBundleDisplayName") ?? string("CFBundleName") ?? url.lastPathComponent,
            version: string("CFBundleShortVersionString"),
            build: string("CFBundleVersion"),
            bundleIdentifier: string("CFBundleIdentifier"),
            iconData: icon.flatMap { zip.contents(of: $0) }
        )
    }

    private static func iconNames(in plist: [String: Any]) -> [String] {
        let modern = ["CFBundleIcons", "CFBundleIcons~ipad"].flatMap { key -> [String] in
            let primary = (plist[key] as? [String: Any])?["CFBundlePrimaryIcon"] as? [String: Any]
            return primary?["CFBundleIconFiles"] as? [String] ?? []
        }
        let legacy = plist["CFBundleIconFiles"] as? [String] ?? []
        return (modern + legacy)
            .map { $0.hasSuffix(".png") ? String($0.dropLast(4)) : $0 }
            .filter { !$0.isEmpty }
    }

    private static func largestIcon(in entries: [ZipReader.Entry], appPath: String, names: [String]) -> ZipReader.Entry? {
        entries
            .filter { entry in
                entry.name.hasSuffix(".png") && names.contains { entry.name.hasPrefix(appPath + $0) }
            }
            .max { pixelSize(ofIconNamed: $0.name) < pixelSize(ofIconNamed: $1.name) }
    }

    /// "AppIcon60x60@3x.png" is 180 pixels wide.
    private static func pixelSize(ofIconNamed name: String) -> Double {
        let points = name.firstMatch(of: /(\d+(?:\.\d+)?)x\d/).flatMap { Double($0.1) } ?? 1
        let scale = name.firstMatch(of: /@(\d)x/).flatMap { Double($0.1) } ?? 1
        return points * scale
    }
}
