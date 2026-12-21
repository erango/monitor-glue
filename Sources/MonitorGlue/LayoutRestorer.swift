import AppKit

/// Repositions windows to their saved frames when a known monitor set reconnects.
/// Matching is best-effort: bundle ID is required, then exact title, then window index.
enum LayoutRestorer {

    /// Last logged outcome and how many identical ones followed it. Retries now run several
    /// times a second, and an unchanged failure repeated 25 times is noise, not information.
    private static var lastSignature = ""
    private static var suppressedRepeats = 0

    /// Layouts already placed during the current restore cycle. Retries keep running while some
    /// other window is still missing (its app may yet reopen), and without this they would keep
    /// re-applying the saved frame to windows that are already done - overriding the user every
    /// few seconds when they resize one.
    private static var placedThisCycle = Set<String>()

    /// The frame each layout actually ended up with on the previous attempt. Some apps refuse a
    /// size outright (Slack will not go narrower than its minimum), so the target can never be
    /// reached; when two attempts land on the same frame we accept it instead of retrying for
    /// ever and re-applying it over whatever the user does.
    private static var lastAchieved = [String: CGRect]()

    /// Saved windows this cycle found open on a Space that is not shown, by layout id. They are
    /// placed when their Space is shown (`restoreWaitingForSpace`), and only they: re-applying
    /// the whole layout on every Space switch would undo moves capture has not recorded yet.
    private(set) static var waitingForSpace = Set<String>()

    /// Start a new restore cycle for a display change; forget what was placed in the last one.
    static func beginCycle() {
        placedThisCycle.removeAll()
        lastAchieved.removeAll()
        waitingForSpace.removeAll()
    }

    /// Result of one restore pass. `missing` counts saved windows that had no open window to
    /// place — the signal that the layout on screen is not yet the saved one, so the caller
    /// should keep retrying and must not let capture overwrite the saved layout.
    struct Outcome {
        var placed: Int = 0
        /// Saved windows with no open window to place - nothing can be done until the app
        /// reopens, so this keeps the retries running.
        var missing: Int = 0
        /// Matched windows that are not yet sitting at their saved frame. While this is above
        /// zero we are still actively placing, and capture must not record the half-done state.
        var pendingPlacements: Int = 0
        var isComplete: Bool { missing == 0 && pendingPlacements == 0 }
    }

    /// - Parameter enforce: re-apply saved frames even to windows already placed in this cycle.
    ///   True only for the first seconds after a display change, while macOS is still shuffling
    ///   windows; afterwards a placed window is left alone so resizing it actually sticks.
    /// - Parameter onlyWaitingForSpace: place only the windows that were waiting on another
    ///   Space, and only by window number - never a guess by title or index.
    @discardableResult
    static func restore(setKey: String, enforce: Bool = true, onlyWaitingForSpace: Bool = false) -> Outcome {
        guard AXIsProcessTrusted() else {
            Log.write("restore skipped — no Accessibility access")
            return Outcome()
        }
        guard let record = LayoutStore.shared.record(for: setKey) else {
            Log.write("restore skipped — no saved layout for set '\(setKey)'")
            return Outcome()
        }

        let displays = DisplayInfo.liveDisplays()
        let live = WindowManager.currentWindows()
        let liveByBundle = Dictionary(grouping: live, by: { $0.appBundleID })
        // Only restore to displays that are actually present now, keyed by UUID.
        let displaysByUUID = Dictionary(uniqueKeysWithValues: displays.map { ($0.uuid, $0) })
        // Apps the user excluded: recorded, never moved. Filtered out before matching, which
        // also keeps them out of the "missing window" count — otherwise an excluded app that is
        // closed would hold every restore cycle open for its full retry window.
        let excluded = LayoutStore.shared.excludedApps()
        let excludedWindowCount = record.windows.filter { excluded.contains($0.appBundleID) }.count

        let restorable = record.windows.filter {
            displaysByUUID[$0.displayUUID] != nil && !excluded.contains($0.appBundleID)
                && (!onlyWaitingForSpace || waitingForSpace.contains($0.id))
        }
        let alive = WindowManager.aliveWindowNumbers()
        var assignment = LayoutMatcher.match(restorable, to: live, alive: alive)
        if onlyWaitingForSpace {
            assignment = assignment.filter { restorable[$0.key].windowNumber == $0.value.windowNumber }
            for (i, layout) in restorable.enumerated()
            where assignment[i] == nil && !LayoutMatcher.isOnOtherSpace(layout, alive: alive) {
                waitingForSpace.remove(layout.id)   // closed since: nothing left to wait for
            }
        }

        // Retry passes are usually no-ops; log those as one line so real events stay visible.
        var details: [String] = []
        var alreadyInPlace = 0
        var moved = 0
        var pendingPlacements = 0
        var onOtherSpace = 0
        for (i, layout) in restorable.enumerated() {
            guard let disp = displaysByUUID[layout.displayUUID] else { continue }
            // Saved coords are relative to the display origin → map to its current position.
            let target = CGRect(x: disp.bounds.origin.x + layout.x,
                                y: disp.bounds.origin.y + layout.y,
                                width: layout.width, height: layout.height)
            guard let win = assignment[i] else {
                // Open, but on a Space not shown: it can only be placed once that Space is
                // shown (see AppModel's Space observer). Not missing - the app is not closed.
                if LayoutMatcher.isOnOtherSpace(layout, alive: alive) {
                    onOtherSpace += 1
                    waitingForSpace.insert(layout.id)
                    continue
                }
                details.append("  MISS \(layout.appName) idx=\(layout.windowIndex) '\(layout.windowTitle.prefix(28))' — no open window to place")
                continue
            }
            waitingForSpace.remove(layout.id)   // visible now, placed below
            // Past the settle phase, a window sitting on the built-in screen is there because
            // the user put it there - dragging a window to the laptop must stick even while
            // this cycle is still waiting on some other app. During the settle phase we do move
            // built-in windows, since that is exactly the pile macOS makes on reconnect.
            // (Only for a monitor layout: restoring the laptop layout moves windows *onto* it.)
            // (Not for a window that was on another Space: macOS piled it on the laptop screen at
            // reconnect like the rest, and this is the first time we can see it.)
            if !enforce, !onlyWaitingForSpace, !disp.isBuiltin,
               WindowManager.display(for: win, in: displays)?.isBuiltin == true {
                details.append("  SKIP \(layout.appName) idx=\(layout.windowIndex) '\(win.title.prefix(24))' — user moved it to the built-in screen")
                continue
            }
            // Already done earlier in this cycle: leave it alone, so the user can resize it
            // while we are still waiting for some other app to reopen.
            if !enforce, placedThisCycle.contains(layout.id) {
                moved += 1
                alreadyInPlace += 1
                continue
            }
            if win.frame.matches(target) {
                moved += 1
                alreadyInPlace += 1
                placedThisCycle.insert(layout.id)
                continue
            }
            let ok = WindowManager.setFrame(win.element, target)
            let actual = WindowManager.frame(of: win.element) ?? .zero
            var note = ""
            if ok {
                moved += 1
                placedThisCycle.insert(layout.id)
            } else if let previous = lastAchieved[layout.id], previous.matches(actual) {
                // Second attempt landed in exactly the same place: the app will not accept the
                // saved frame. Take what it gives, remember that, and stop fighting it.
                moved += 1
                placedThisCycle.insert(layout.id)
                let settled = CGRect(x: actual.origin.x - disp.bounds.origin.x,
                                     y: actual.origin.y - disp.bounds.origin.y,
                                     width: actual.width, height: actual.height)
                LayoutStore.shared.replaceFrame(setKey: setKey, windowID: layout.id, with: settled)
                note = " — app refused this frame; saving what it allows"
            } else {
                lastAchieved[layout.id] = actual
                pendingPlacements += 1
            }
            details.append("  \(ok ? "OK  " : "BAD ") \(layout.appName) idx=\(layout.windowIndex) via=\(LayoutMatcher.reason(layout, win)) '\(win.title.prefix(24))' want=\(str(target)) got=\(str(actual))\(note)")
        }

        let missing = restorable.count - assignment.count - onOtherSpace

        // Collapse a run of identical attempts into one line plus a count.
        let signature = "\(setKey)|\(assignment.count)|\(moved)|\(missing)|\(details.count)"
        if signature == lastSignature, missing > 0 {
            suppressedRepeats += 1
            return Outcome(placed: moved, missing: missing, pendingPlacements: pendingPlacements)
        }
        if suppressedRepeats > 0 {
            Log.write("  (\(suppressedRepeats) further identical attempt(s))")
            suppressedRepeats = 0
        }
        lastSignature = signature

        if details.isEmpty {
            Log.write("restore '\(record.label)': nothing to do — \(alreadyInPlace)/\(restorable.count) already in place")
        } else {
            Log.write("restore '\(record.label)': \(record.windows.count) saved, \(restorable.count) on present displays\(excludedWindowCount > 0 ? " (\(excludedWindowCount) left alone on the exclusion list)" : ""), \(assignment.count) matched, \(alreadyInPlace) already in place; AX reported \(live.count) window(s) across \(liveByBundle.count) app(s)")
            details.forEach { Log.write($0) }
            Log.write("restore done: \(moved)/\(restorable.count) placed\(missing > 0 ? ", \(missing) still missing" : "")\(onOtherSpace > 0 ? ", \(onOtherSpace) on another Space" : "")")
        }
        return Outcome(placed: moved, missing: missing, pendingPlacements: pendingPlacements)
    }

    /// How long after placing a launched app's window we keep checking it. Some apps restore
    /// their own idea of the frame a moment after the window appears, undoing ours; anything
    /// later than this is the user moving it, which must stick.
    static let launchSettle: TimeInterval = 1.5

    /// Progress of placing one launched app's windows.
    struct LaunchProgress {
        /// Saved window id → when it was placed.
        var placedAt: [String: Date] = [:]
        /// Saved windows with no open window yet.
        var waiting = 0
        /// True once nothing is waiting and every placement has settled.
        var isDone: Bool {
            waiting == 0 && placedAt.values.allSatisfy { Date().timeIntervalSince($0) >= LayoutRestorer.launchSettle }
        }
    }

    /// Put a just-launched app's windows back where they were saved for the current displays.
    /// Apps open their windows wherever macOS chooses (often the display with the pointer), not
    /// where they were when the app quit.
    ///
    /// Called repeatedly while the app opens its windows. Each saved window is placed, checked
    /// for `launchSettle` seconds in case the app moves it again, and then left alone, so
    /// moving it yourself right after launch sticks.
    static func restoreApp(_ bundleID: String, setKey: String, progress: inout LaunchProgress) {
        progress.waiting = 0
        // Excluded apps open wherever macOS puts them, and that is fine.
        guard !LayoutStore.shared.isExcluded(bundleID) else { return }
        guard AXIsProcessTrusted(), let record = LayoutStore.shared.record(for: setKey) else { return }
        let displays = DisplayInfo.liveDisplays()
        let displaysByUUID = Dictionary(uniqueKeysWithValues: displays.map { ($0.uuid, $0) })
        let saved = record.windows.filter { $0.appBundleID == bundleID && displaysByUUID[$0.displayUUID] != nil }
        let live = WindowManager.currentWindows(bundleID: bundleID)
        let alive = WindowManager.aliveWindowNumbers()
        let assignment = LayoutMatcher.match(saved, to: live, alive: alive)
        let now = Date()

        for (i, layout) in saved.enumerated() {
            if let at = progress.placedAt[layout.id], now.timeIntervalSince(at) >= launchSettle { continue }
            guard let win = assignment[i], let disp = displaysByUUID[layout.displayUUID] else {
                if progress.placedAt[layout.id] == nil, !LayoutMatcher.isOnOtherSpace(layout, alive: alive) {
                    progress.waiting += 1
                }
                continue
            }
            let target = CGRect(x: disp.bounds.origin.x + layout.x, y: disp.bounds.origin.y + layout.y,
                                width: layout.width, height: layout.height)
            if win.frame.matches(target) {
                if progress.placedAt[layout.id] == nil {
                    progress.placedAt[layout.id] = now
                    Log.write("  launch: \(layout.appName) idx=\(layout.windowIndex) opened in place at \(str(target))")
                }
                continue
            }
            let again = progress.placedAt[layout.id] != nil
            let ok = WindowManager.setFrame(win.element, target)
            let actual = WindowManager.frame(of: win.element) ?? .zero
            // Placed even when the app refused the exact frame: take what it allows rather than
            // fight it for the whole launch.
            if !again { progress.placedAt[layout.id] = now }
            Log.write("  launch: \(ok ? "OK  " : "BAD ") \(layout.appName) idx=\(layout.windowIndex) via=\(LayoutMatcher.reason(layout, win)) '\(win.title.prefix(24))'\(again ? " (app moved it back)" : "") from=\(str(win.frame)) want=\(str(target)) got=\(str(actual))")
        }
    }

    private static func str(_ r: CGRect) -> String {
        "(\(Int(r.origin.x)),\(Int(r.origin.y)) \(Int(r.width))x\(Int(r.height)))"
    }

}
