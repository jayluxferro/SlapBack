import Foundation
import IOKit
import IOKit.usb

@MainActor
final class USBMonitor {
    var enabled: Bool = false
    var onDeviceEvent: ((String) -> Void)?

    private var notifyPort: IONotificationPortRef?
    private var runLoopSource: CFRunLoopSource?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var started = false

    func start() {
        guard !started else { return }

        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        let source = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)

        self.notifyPort = port
        self.runLoopSource = source

        guard let matchingAdd = IOServiceMatching(kIOUSBDeviceClassName) else {
            stop()
            return
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let addStatus = IOServiceAddMatchingNotification(
            port,
            kIOFirstMatchNotification,
            matchingAdd,
            { refcon, iterator in
                guard let refcon else { return }
                let monitor = Unmanaged<USBMonitor>.fromOpaque(refcon).takeUnretainedValue()
                MainActor.assumeIsolated {
                    monitor.handleDevices(iterator: iterator, connected: true)
                }
            },
            selfPtr,
            &addedIterator
        )
        guard addStatus == KERN_SUCCESS else {
            stop()
            return
        }
        drainIterator(addedIterator)

        guard let matchingRemove = IOServiceMatching(kIOUSBDeviceClassName) else {
            stop()
            return
        }

        let removeStatus = IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            matchingRemove,
            { refcon, iterator in
                guard let refcon else { return }
                let monitor = Unmanaged<USBMonitor>.fromOpaque(refcon).takeUnretainedValue()
                MainActor.assumeIsolated {
                    monitor.handleDevices(iterator: iterator, connected: false)
                }
            },
            selfPtr,
            &removedIterator
        )
        guard removeStatus == KERN_SUCCESS else {
            stop()
            return
        }
        drainIterator(removedIterator)

        started = true
    }

    func stop() {
        if addedIterator != 0 {
            IOObjectRelease(addedIterator)
            addedIterator = 0
        }
        if removedIterator != 0 {
            IOObjectRelease(removedIterator)
            removedIterator = 0
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = nil
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
            notifyPort = nil
        }
        started = false
    }

    private func handleDevices(iterator: io_iterator_t, connected: Bool) {
        guard enabled else {
            drainIterator(iterator)
            return
        }
        var notified = false
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if !notified {
                onDeviceEvent?(connected ? "connected" : "disconnected")
                notified = true
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private func drainIterator(_ iterator: io_iterator_t) {
        var service = IOIteratorNext(iterator)
        while service != 0 {
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    deinit {
        if addedIterator != 0 { IOObjectRelease(addedIterator) }
        if removedIterator != 0 { IOObjectRelease(removedIterator) }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
        }
    }
}
