import UIKit
import Darwin
import os

/// Page images handed to reader page views and the zoom views showing them, held weakly, so the
/// performance log can count those still alive: images alive but no longer in the cache are held
/// by something other than the cache.
@MainActor
enum ShownPages {
    private final class Entry {
        weak var image: UIImage?
        init(_ image: UIImage) { self.image = image }
    }

    private static var images: [String: Entry] = [:]
    private static let zoomViews = NSHashTable<UIView>.weakObjects()

    static func register(_ image: UIImage, key: String) { images[key] = Entry(image) }

    static func registerZoomView(_ view: UIView) { zoomViews.add(view) }

    /// Images still alive, those of them still in `ImageMemoryCache` under their key, and zoom views alive.
    static func counts() -> (alive: Int, cached: Int, zoomViews: Int) {
        images = images.filter { $0.value.image != nil }
        let cached = images.filter { ImageMemoryCache.shared[$0.key] === $0.value.image }.count
        return (images.count, cached, zoomViews.allObjects.count)
    }

    static func reset() {
        images.removeAll()
        zoomViews.removeAllObjects()
    }
}

/// While the reader is open and logging is on: long frames, hitch ms/s while scrolling, memory
/// every 5 s and on memory warnings, all to PerfLog.
@MainActor
final class ReaderPerfMonitor {
    private final class DisplayLinkProxy: NSObject {
        weak var monitor: ReaderPerfMonitor?
        @objc func tick(_ link: CADisplayLink) {
            // The link runs on the main run loop, so the callback is on the main thread.
            MainActor.assumeIsolated {
                guard let monitor else { return link.invalidate() }
                monitor.frame(link)
            }
        }
    }

    private let log: PerfLog
    private let context: @MainActor () -> String
    private var meter = HitchMeter()
    private var started = false
    private var scrolled = false
    private var link: CADisplayLink?
    private var timer: Timer?
    private var warningToken: NSObjectProtocol?

    /// `context` describes what the reader is doing, e.g. "decodes 2 items 412 chapters 3".
    init(log: PerfLog = .shared, context: @escaping @MainActor () -> String) {
        self.log = log
        self.context = context
    }

    /// Does nothing when `log.isEnabled` is false or already started. Can start again after stop().
    func start() {
        guard log.isEnabled, !started else { return }
        started = true

        let proxy = DisplayLinkProxy()
        proxy.monitor = self
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.logMemory(prefix: "")
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        warningToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.logMemory(prefix: "warning ")
            }
        }

        log.log("reader", "open")
        logMemory(prefix: "")
    }

    /// Does nothing when not started.
    func stop() {
        guard started else { return }
        link?.invalidate()
        link = nil
        timer?.invalidate()
        timer = nil
        if let warningToken { NotificationCenter.default.removeObserver(warningToken) }
        warningToken = nil
        meter.reset()
        scrolled = false
        started = false
        log.log("reader", "close")
    }

    /// The strip moved: the window now in progress will log its per-second figure when it closes.
    func noteScroll() {
        guard started else { return }
        scrolled = true
    }

    /// The app's physical footprint in bytes (`task_info` TASK_VM_INFO `phys_footprint`), nil on failure.
    nonisolated static func memoryFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    private func frame(_ link: CADisplayLink) {
        let out = meter.frame(timestamp: link.timestamp, targetTimestamp: link.targetTimestamp)
        if let long = out.long {
            log.log("hitch", "frame \(PerfLog.ms(.seconds(long.duration))) ms expected \(PerfLog.ms(.seconds(long.expected))) ms \(context())")
        }
        if let second = out.second {
            if scrolled {
                log.log("hitch", "second \(String(format: "%.1f", second.hitchMilliseconds)) ms/s frames \(second.frames) \(context())")
            }
            scrolled = false
        }
    }

    /// `prefix` is "" for the periodic line and "warning " for a memory warning.
    private func logMemory(prefix: String) {
        let footprint = Self.memoryFootprint().map { String(Int((Double($0) / 1_048_576).rounded())) } ?? "?"
        let available = Int((Double(os_proc_available_memory()) / 1_048_576).rounded())
        log.log("memory", "\(prefix)footprint \(footprint) MB available \(available) MB \(context())")
    }
}
