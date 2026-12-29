# User Guide

## Set up

1. Install [Apple Configurator](https://apps.apple.com/app/apple-configurator/id1037126344) from the Mac App Store. The app uses its `cfgutil` tool to talk to your devices. You don't need to run "Install Automation Tools".
2. Download IOS IPA Install from the [releases page](https://github.com/jjnicolas/IOS-IPA-Install-releases/releases/latest), unzip it and move it to your Applications folder.

You need macOS 15 or later.

## Install an app

1. In Finder, right-click an `.ipa` file and choose **Open With > IOS IPA Install**. You can also open the app and choose a file with ⌘O.
2. Check the app's name, version and icon at the top of the window.
3. Connect your iPhone or iPad with a USB cable, unlock it and tap **Trust** if asked. It appears in the list automatically.
4. Click **Install** next to the device, or **Install on All** if several are connected.

Each device shows its own result:

- **Installing…**: click ✕ to cancel.
- **Installed**: click **Reinstall** to install again.
- **Failed**: the log opens to show what `cfgutil` reported. Click **Retry** to try again.

Closing the window doesn't stop an install that is already running.

## Name your devices

Devices are saved the first time they're detected. In **Settings** (⌘,) you can give a device a custom name or delete it. A deleted device is added again the next time it's detected.

You can also add a device by hand before connecting it. This needs its ECID, a number such as `0x1234567890ABCD`. To find it, connect the device to any Mac with Apple Configurator and run `cfgutil list`. For a device that's already in the list, hover over it to see its ECID.

## Troubleshooting

**No devices found**
- Unlock the device and tap **Trust**. If it still doesn't appear after a few seconds, click **Rescan**.
- Try another cable or USB port. Some cables only charge.
- Check that the device shows up in Finder or Apple Configurator.

**"Apple Configurator Needed"**
- Click **Get Apple Configurator** to open it in the App Store. Install it in your Applications folder, then click **Rescan**.

**"cfgutil tool stopped responding"**
- A scan stops after 30 seconds without an answer. Unplug your devices, plug them back in, then click **Rescan**.

**An install fails**

Open the log and look at the message from `cfgutil`. Common causes:
- The IPA isn't signed for this device. For development and ad hoc builds, the device must be included in the provisioning profile.
- The certificate or provisioning profile has expired.
- The device is running an older iOS version than the app needs.
- The device is out of storage.
- A copy of the app signed by a different team is already installed. Delete it from the device first.

Development builds also need **Developer Mode** to open: on the device, go to Settings > Privacy & Security > Developer Mode.

To see whether the problem is in the app or in `cfgutil`, run the same install in Terminal:

```bash
"/Applications/Apple Configurator.app/Contents/MacOS/cfgutil" --ecid <ecid> install-app /path/to/App.ipa
```

**The app's name or icon is missing**

The icon is only shown if the IPA contains it as a separate file. The app's details can't be read from IPAs over 4 GB. You can still install in both cases.

## Reset the app

This removes your saved devices and settings. Quit the app, then run:

```bash
defaults delete com.jn.IOS-IPA-Install
```
