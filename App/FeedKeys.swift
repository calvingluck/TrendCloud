import SwiftUI
import TrendsKit

extension View {
    /// The line below the last row of a post or thread. On the Mac a heavier one: the system's can hardly be
    /// seen in dark mode (user, 2026-12-25).
    @ViewBuilder func postDivider(_ on: Bool = true) -> some View {
        #if os(macOS)
        listRowSeparator(.hidden)
            .listRowBackground(Rectangle().fill(.primary.opacity(on ? 0.35 : 0)).frame(height: 2).frame(maxHeight: .infinity, alignment: .bottom))
        #else
        listRowSeparator(on ? .automatic : .hidden, edges: .bottom)
        #endif
    }
}

#if os(macOS)
/// The keyboard and trackpad in a feed on the Mac (user, 2026-12-25): ↑ and ↓ go one post at a time, Page Up and
/// Page Down one window, and all of them, or pulling the list with two fingers, ask for more at the top and the end.
/// Placed behind the list; it finds the list's scroll view, as SwiftUI doesn't report pulls on the Mac.
struct FeedKeys: NSViewRepresentable {
    /// Off while another page covers the feed.
    var active: Bool
    /// The list was moved by its reader.
    var moved: () -> Void
    /// Already at the top (or the end) and asked to go further; `pulled`: with the trackpad.
    var beyond: (_ top: Bool, _ pulled: Bool) -> Void

    static let pullDistance: CGFloat = 60
    /// The list gives way less the further it's pulled.
    static let stretchDistance: CGFloat = 25

    func makeCoordinator() -> Watcher { Watcher() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(), watcher = context.coordinator
        watcher.view = view
        watcher.monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { [weak watcher] event in
            watcher?.takes(event) == true ? nil : event
        }
        #if DEBUG
        // Debug builds: `-driveFeed "down,down,pageup,pullup"` presses these keys and prints where the list is.
        if let keys = UserDefaults.standard.string(forKey: "driveFeed") { Task { await watcher.drive(keys.split(separator: ",").map(String.init)) } }
        #endif
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.keys = self
        Task { context.coordinator.watch() }   // the list may come after this view
    }
    static func dismantleNSView(_ view: NSView, coordinator: Watcher) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
        coordinator.live.forEach(NotificationCenter.default.removeObserver)
        coordinator.live = []
    }

    final class Watcher {
        weak var view: NSView?
        var keys: FeedKeys?
        var monitor: Any?
        private var pull: CGFloat = 0
        /// The list can follow two fingers by itself, so that only the first event comes by here: then the
        /// distance it was pulled past its edge counts.
        var live: [NSObjectProtocol] = []
        private weak var watched: NSScrollView?
        private var stretch: CGFloat = 0
        private var lastPull = Date.distantPast
        /// Where a key is still moving the list to.
        private var target: (y: CGFloat, until: Date)?
        private var goOn: Task<Void, Never>?

        /// The list next to the probe.
        private var list: NSScrollView? {
            func find(_ view: NSView) -> NSScrollView? {
                if let scroll = view as? NSScrollView, scroll.documentView is NSTableView { return scroll }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            var up = view?.superview
            while let here = up { if let found = find(here) { return found }; up = here.superview }
            return nil
        }

        /// The first and last places the list rests at.
        private func ends(_ list: NSScrollView, _ table: NSTableView) -> (first: CGFloat, last: CGFloat) {
            let first = table.frame.minY - list.contentInsets.top
            return (first, max(first, table.frame.maxY + list.contentInsets.bottom - list.contentView.bounds.height))
        }

        private func pulled(top: Bool) {
            guard let keys, keys.active, lastPull.timeIntervalSinceNow < -1.5 else { return }
            lastPull = .now
            keys.beyond(top, true)
        }

        private func stretched(_ list: NSScrollView, to y: CGFloat) {
            guard let table = list.documentView as? NSTableView else { return }
            let (first, last) = ends(list, table), past = y < first ? first - y : y > last ? last - y : 0
            if abs(past) > abs(stretch) { stretch = past }
        }

        /// Follows the list once it exists.
        func watch() {
            guard let list, list !== watched else { return }
            watched = list
            live.forEach(NotificationCenter.default.removeObserver)
            list.verticalScrollElasticity = .allowed
            func on(_ name: NSNotification.Name, _ act: @escaping @MainActor (Watcher, NSScrollView) -> Void) -> NSObjectProtocol {
                NotificationCenter.default.addObserver(forName: name, object: list, queue: .main) { [weak self, weak list] _ in
                    MainActor.assumeIsolated { if let self, let list { act(self, list) } }
                }
            }
            live = [
                on(NSScrollView.willStartLiveScrollNotification) { me, _ in me.stretch = 0; me.keys?.moved() },
                on(NSScrollView.didLiveScrollNotification) { me, list in
                    me.stretched(list, to: list.contentView.bounds.minY)
                },
                on(NSScrollView.didEndLiveScrollNotification) { me, _ in
                    #if DEBUG
                    if UserDefaults.standard.string(forKey: "driveFeed") != nil { print("DRIVE stretched", Int(me.stretch)) }
                    #endif
                    if abs(me.stretch) >= FeedKeys.stretchDistance { me.pulled(top: me.stretch > 0) }
                    me.stretch = 0
                },
            ]
        }

        /// Whether the event was used up here.
        func takes(_ event: NSEvent) -> Bool {
            guard let keys, keys.active, let window = view?.window, event.window === window, window.attachedSheet == nil,
                  let list, !list.isHiddenOrHasHiddenAncestor, let table = list.documentView as? NSTableView else { return false }
            let clip = list.contentView, insets = list.contentInsets
            let (first, last) = ends(list, table)
            let y = clip.bounds.minY
            if event.type == .scrollWheel {
                if event.phase.contains(.began) { pull = 0 }
                if event.phase.contains(.changed), list.bounds.contains(list.convert(event.locationInWindow, from: nil)) {
                    keys.moved()
                    let by = event.scrollingDeltaY
                    if by > 0, y <= first + 1 { pull = max(pull, 0) + by } else if by < 0, y >= last - 1 { pull = min(pull, 0) + by } else if by != 0 { pull = 0 }
                }
                if event.phase.contains(.ended) {
                    if abs(pull) >= FeedKeys.pullDistance { pulled(top: pull > 0) }
                    pull = 0
                }
                return false
            }
            guard event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]), !(window.firstResponder is NSText) else { return false }
            let down: Bool, post: Bool
            switch event.specialKey {
            case .upArrow?: (down, post) = (false, true)
            case .downArrow?: (down, post) = (true, true)
            case .pageUp?: (down, post) = (false, false)
            case .pageDown?: (down, post) = (true, false)
            default: return false
            }
            keys.moved()
            if down ? y >= last - 2 : y <= first + 2 {
                if !event.isARepeat { keys.beyond(!down, false) }
                return true
            }
            let from = target.flatMap { $0.until > .now ? $0.y : nil } ?? y
            let height = clip.bounds.height, seen = (from + insets.top)...max(from + insets.top, from + height - insets.bottom)
            var to = from + (down ? 0.9 : -0.9) * (seen.upperBound - seen.lowerBound)
            if post {
                // Rows further away only have guessed heights.
                let near = table.rows(in: CGRect(x: 0, y: from - height, width: table.bounds.width, height: height * 3))
                let rows = (near.location..<near.location + near.length).map { table.rect(ofRow: $0) }.map { $0.minY...$0.maxY }
                to = PostSteps.next(rows, seen: seen, down: down).map { $0 - insets.top } ?? (down ? last : first)
            }
            // Rows below the window have estimated heights until they're drawn, so the end moves away: go on then.
            goOn?.cancel()
            if to > last { let to = to; goOn = Task { [weak self, weak list, weak table] in
                for _ in 0..<8 {
                    guard (try? await Task.sleep(for: .milliseconds(60))) != nil, let self, let list, let table else { return }
                    let last = self.ends(list, table).last, y = list.contentView.bounds.minY
                    guard y < to - 1 else { return }
                    if last > y + 1 {
                        list.contentView.setBoundsOrigin(CGPoint(x: list.contentView.bounds.minX, y: min(to, last)))
                        list.reflectScrolledClipView(list.contentView)
                    }
                }
            } }
            to = min(max(to, first), last)
            target = (to, .now + 0.2)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = event.isARepeat || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
                clip.animator().setBoundsOrigin(CGPoint(x: clip.bounds.minX, y: to))
            }
            list.reflectScrolledClipView(clip)
            return true
        }

        #if DEBUG
        func drive(_ steps: [String]) async {
            func say(_ what: String) {
                guard let list, let table = list.documentView as? NSTableView else { print("DRIVE no list after", what); return }
                let y = list.contentView.bounds.minY + list.contentInsets.top
                print("DRIVE", what, "y", Int(y), "of", Int(table.frame.height), "window", Int(list.contentView.bounds.height), "rows", table.numberOfRows, "top row", table.row(at: CGPoint(x: 5, y: y + 3)))
            }
            try? await Task.sleep(for: .seconds(4)); say("start")
            for step in steps {
                guard let window = view?.window else { return }
                let codes: [String: (UInt16, Int)] = ["up": (126, NSUpArrowFunctionKey), "down": (125, NSDownArrowFunctionKey), "pageup": (116, NSPageUpFunctionKey), "pagedown": (121, NSPageDownFunctionKey)]
                if let (code, key) = codes[step] {
                    let s = String(UnicodeScalar(key)!)
                    NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.function], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                     context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!, atStart: false)
                } else if step.hasPrefix("cmd") {   // cmd+ cmd- cmd0 cmd=
                    let c = String(step.dropFirst(3)), code: UInt16 = ["-": 27, "0": 29][c] ?? 24
                    NSApp.postEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: c == "+" ? [.command, .shift] : [.command], timestamp: ProcessInfo.processInfo.systemUptime,
                                                     windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!, atStart: false)
                    try? await Task.sleep(for: .milliseconds(400)); print("DRIVE text size", TextSize.shared.scale)
                } else if step.hasPrefix("pull"), let list {   // pullup: two fingers up, towards the end
                    // Real two-finger events can't be made here: reports a stretch like the system's.
                    let post = { NotificationCenter.default.post(name: $0, object: list) }
                    post(NSScrollView.willStartLiveScrollNotification)
                    stretched(list, to: list.contentView.bounds.minY + (step == "pullup" ? 40 : -40))
                    post(NSScrollView.didEndLiveScrollNotification)
                }
                try? await Task.sleep(for: .milliseconds(1200)); say(step)
            }
        }
        #endif
    }
}
#endif
