import CoreGraphics
import Foundation
import Domain

/// Looks at how long the Mac has been left alone. A protocol so tests decide.
public protocol ActivityReading: Sendable {
    func read(at now: Date) -> IdleReading
}

/// Asks macOS for the time since the last input. This needs no permission and
/// says nothing about which key or button it was.
public final class SystemActivityReader: ActivityReading, @unchecked Sendable {
    private let lock = NSLock()
    private var isScreenSaverOn = false
    private var observers: [any NSObjectProtocol] = []

    public init() {
        let center = DistributedNotificationCenter.default()
        for (name, isOn) in [("com.apple.screensaver.didstart", true), ("com.apple.screensaver.didstop", false)] {
            observers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: nil) { [weak self] _ in
                guard let self else { return }
                lock.withLock { self.isScreenSaverOn = isOn }
            })
        }
    }

    deinit { observers.forEach(DistributedNotificationCenter.default().removeObserver) }

    public func read(at now: Date) -> IdleReading {
        // Any event type: `kCGAnyInputEventType`, which Swift does not name.
        let anyInput = CGEventType(rawValue: ~0)
        let seconds = anyInput.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0
        return IdleReading(
            at: now, uptime: ProcessInfo.processInfo.systemUptime, secondsSinceInput: seconds,
            isAway: lock.withLock { isScreenSaverOn } || SystemScreenGrabber().isScreenHidden()
        )
    }
}

/// Always someone there; for tests and snapshots.
public struct ActiveReader: ActivityReading {
    public init() {}
    public func read(at now: Date) -> IdleReading {
        IdleReading(at: now, uptime: now.timeIntervalSince1970, secondsSinceInput: 0, isAway: false)
    }
}
