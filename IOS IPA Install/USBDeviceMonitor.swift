import Foundation
import IOKit
import IOKit.usb
import OSLog

private let logger = Logger(subsystem: "IOS IPA Installer", category: "USB")

/// Reports when an Apple USB device is plugged in or unplugged.
enum USBDeviceMonitor {
    static let appleVendorID = 0x05AC

    /// Yields once per change until the consuming task ends. Devices that are
    /// already connected when monitoring starts are not reported.
    static func changes() -> AsyncStream<Void> {
        // One pending change is enough: consumers rescan everything
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            guard let observer = Observer(onChange: { continuation.yield() }) else {
                logger.error("Could not register for USB notifications")
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in observer.stop() }
        }
    }

    static func matchingDictionary(vendorID: Int) -> CFDictionary {
        let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        // A top-level idVendor on its own matches nothing; USB matching also wants a product
        matching[kIOPropertyMatchKey] = [kUSBVendorID: vendorID]
        return matching
    }
}

/// Owns the IOKit registrations. All IOKit callbacks and teardown run on `queue`.
private final class Observer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "USBDeviceMonitor")
    private let port: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private let onChange: @Sendable () -> Void

    init?(onChange: @escaping @Sendable () -> Void) {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return nil }
        self.port = port
        self.onChange = onChange
        IONotificationPortSetDispatchQueue(port, queue)

        let registered = queue.sync {
            register(kIOFirstMatchNotification) && register(kIOTerminatedNotification)
        }
        if !registered {
            stop()
            return nil
        }
    }

    /// The unretained pointer given to IOKit stays valid because this block keeps
    /// the observer alive until the port, and with it every callback, is gone.
    func stop() {
        queue.async { [self] in
            iterators.forEach { IOObjectRelease($0) }
            iterators = []
            IONotificationPortDestroy(port)
        }
    }

    private func register(_ notification: String) -> Bool {
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port, notification,
            USBDeviceMonitor.matchingDictionary(vendorID: USBDeviceMonitor.appleVendorID),
            { context, iterator in
                guard let context else { return }
                Observer.drain(iterator)
                Unmanaged<Observer>.fromOpaque(context).takeUnretainedValue().onChange()
            },
            Unmanaged.passUnretained(self).toOpaque(),
            &iterator
        )
        guard result == KERN_SUCCESS else { return false }
        iterators.append(iterator)
        // Emptying the iterator skips devices already present and arms the notification
        Observer.drain(iterator)
        return true
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }
}
