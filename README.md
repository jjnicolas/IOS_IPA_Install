# IOS IPA Install

A macOS app for installing `.ipa` files on iPhones and iPads connected by USB. It's a graphical front end for `cfgutil`, the command-line tool included with Apple Configurator.

- Shows the app's icon, name and version before you install
- Detects devices as you plug them in and unplug them
- Installs on one device or on all of them at once
- Shows progress, the result and the full log for each device, with retry and cancel
- Remembers your devices and lets you give them custom names
- Updates itself with [Sparkle](https://sparkle-project.org)

## Use it

You need macOS 15 or later and [Apple Configurator](https://apps.apple.com/app/apple-configurator/id1037126344) from the Mac App Store.

1. Download the app from the [releases page](https://github.com/jjnicolas/IOS-IPA-Install-releases/releases/latest).
2. Right-click an `.ipa` file and choose **Open With > IOS IPA Install**.
3. Connect your device and click **Install**.

See the [User Guide](docs/USER_GUIDE.md) for more, including troubleshooting.

## Build it

You need Xcode 16 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Debug builds are ad hoc signed, so no Apple developer account is needed.

```bash
brew install xcodegen
make run       # build and launch
make test      # run the unit tests
make project   # only generate the Xcode project
```

The Xcode project is generated from [`project.yml`](project.yml) and isn't committed. Change `project.yml` rather than the project's settings in Xcode, or your changes will be lost.

Package versions are pinned in `Package.resolved`. To move to newer ones, run `make update-packages` and commit the result.

### How it works

Opening an `.ipa` creates a window (`ShellOutputView`) with its own `InstallSession`, which holds the connected devices and one installation per device.

| File | Role |
|---|---|
| `InstallSession` | Devices and installations for one window |
| `DeviceDetectionModel` | Lists connected devices with `cfgutil list` |
| `USBDeviceMonitor` | Triggers a rescan when an Apple USB device is plugged in or unplugged |
| `ProcessModel` | Runs `cfgutil install-app`; the exit code decides success or failure |
| `IPAInfo`, `ZipReader` | Read the app's name, version and icon straight from the IPA |
| `DeviceInfo` | A saved device, and the store shared by all windows |
| `DeviceTypeMapper` | Turns identifiers such as `iPhone16,1` into model names |
| `UpdaterModel` | Sparkle updates |

The app isn't sandboxed, because it has to run `cfgutil`. The tests replace `cfgutil` with a small shell script, so they don't need a device.

### Release

1. Raise `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`.
2. Write the release notes in `ReleaseNotes/<version>.html`, as an HTML fragment without a `DOCTYPE` or `<body>`.
3. Commit, then run this from `main`:

```bash
make release TEAM=<your-team-id> NOTARY_PROFILE=<your-notarytool-keychain-profile>
```

This builds, signs and notarizes the app, publishes it with a signed update feed to the public `IOS-IPA-Install-releases` repo, and tags this one. It needs a Developer ID certificate, a saved `notarytool` profile, the Sparkle signing key and the GitHub CLI. See the [`Makefile`](Makefile) for the separate steps.

## License

MIT © Julien Nicolas. See [LICENSE](LICENSE).
