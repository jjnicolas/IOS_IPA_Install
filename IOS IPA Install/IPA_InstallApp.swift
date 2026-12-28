import SwiftUI

@main
struct IPA_InstallApp: App {
    @State private var updater = UpdaterModel()
    // One store for every window, so they can't overwrite each other's changes
    @State private var deviceManager = DeviceStorageManager()

    var body: some Scene {
        DocumentGroup(viewing: IPADocument.self) { fileConfig in
            ShellOutputView(url: fileConfig.fileURL)
                .environment(deviceManager)
        }
        .defaultSize(width: 520, height: 420)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
            }
        }
        Settings {
            SettingsView()
                .environment(deviceManager)
        }
    }
}
