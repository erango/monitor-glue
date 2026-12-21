// Development harness: screenshots, sample data and test modes. Compiled into debug builds
// only (`swift build` without `-c release`), so none of it ships.
#if DEBUG
import SwiftUI
import AppKit
import ServiceManagement

/// Gated screenshot/preview harness. Activated only when launched with the env var
/// `MG_PREVIEW=manager` (or `=onboarding`). No effect in normal use.
enum DebugPreview {
    static var requested: String? { ProcessInfo.processInfo.environment["MG_PREVIEW"] }

    @MainActor static func runIfRequested() {
        guard let what = requested else { return }
        if what == "glyph" { dumpMenuBarGlyph(); return }
        if what == "diag" { diag(); return }
        if what == "decodetest" { decodeTest(); return }
        if what == "desktest" { deskTest(); return }
        if what == "sandboxprobe" { sandboxProbe(); return }
        if what == "bugurl" {
            let url = BugReport.previewURL()
            write("length=\(url?.absoluteString.count ?? 0)\n\(url?.absoluteString ?? "nil")\n")
            NSApp.terminate(nil); return
        }
        if what == "axprompt" {
            // Ask for Accessibility the way the app does, and report what macOS answered.
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            let trusted = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            let home = NSHomeDirectory()
            write("sandboxed=\(home.contains("/Library/Containers/")) home=\(home)\ntrustedAfterPrompt=\(trusted)\n")
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) }
            return
        }
        if what == "testmove" { testMove(); return }
        if what == "e2e" { e2e(); return }
        if what == "simulate" { simulateReconnect(); return }
        if what == "scatter" { scatter(); return }
        if what == "fullsize" { fullsize(); return }
        if what == "testwake" {
            // Start the real app model, then post the wake notification AppKit would post, and
            // let the log show whether the recheck ran. Verifies the observers are wired and the
            // burst debounce works, without sleeping the displays.
            AppModel.shared.start()
            let center = NSWorkspace.shared.notificationCenter
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) {
                Log.write("--- posting synthetic wake burst ---")
                center.post(name: NSWorkspace.didWakeNotification, object: nil)
                center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
                center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 32) {
                write("posted wake burst; see monitor-glue.log\n")
                NSApp.terminate(nil)
            }
            return
        }
        if what == "testgeometry" {
            // A fresh watcher has an empty key AND empty geometry, so the first poll reports a
            // set change. After start() both are primed, so a poll with nothing changed must be
            // silent — that silence is what makes the wake/lid recheck cheap.
            let w = DisplayWatcher()
            var changes: [String] = []
            w.onChange = { changes.append("setChange(\($0.prefix(8)))") }
            w.onGeometryChange = { changes.append("geometryChange") }
            w.start()
            w.poll()
            w.poll()
            var out = "after start + 2 polls with no change: \(changes.isEmpty ? "silent (correct)" : changes.joined(separator: ","))\n"
            // Prove the signature actually distinguishes arrangements: clamshell (external at
            // origin) vs lid open (built-in present, external shifted) must differ.
            let real = DisplayInfo.liveDisplays()
            out += "displays now: \(real.map { "\($0.localizedName)@\(Int($0.bounds.origin.x)),\(Int($0.bounds.origin.y))" }.joined(separator: " | "))\n"
            write(out); NSApp.terminate(nil); return
        }
        if what == "testpoll" {
            // A fresh watcher starts with an empty key, so poll() must notice the currently
            // connected external display and report it — the same path that recovers a
            // reconfiguration event the app never received.
            let w = DisplayWatcher()
            var fired: String? = nil
            w.onChange = { fired = $0 }
            w.poll()
            let expected = DisplayInfo.monitorSetKey(for: DisplayInfo.liveDisplays())
            write("expected=\(expected)\npollFired=\(fired ?? "nil")\nmatch=\(fired == expected)\n")
            NSApp.terminate(nil); return
        }
        if what == "testrestore" {
            let key = DisplayInfo.monitorSetKey(for: DisplayInfo.liveDisplays())
            var out = "trusted=\(AXIsProcessTrusted())\ncurrentSetKey=\(key)\n"
            out += "record found=\(LayoutStore.shared.record(for: key) != nil)\n"
            if let rec = LayoutStore.shared.record(for: key) {
                out += "saved windows=\(rec.windows.count)\n"
                let live = WindowManager.currentWindows()
                for l in rec.windows {
                    let cands = live.filter { $0.appBundleID == l.appBundleID }
                    out += "  layout \(l.appName) idx=\(l.windowIndex) '\(l.windowTitle.prefix(24))' -> liveCandidates=\(cands.count)\n"
                }
            }
            let moved = LayoutRestorer.restore(setKey: key).placed
            out += "restore moved=\(moved)\n"
            write(out); NSApp.terminate(nil); return
        }
        if what == "loginstatus" {
            let s = SMAppService.mainApp.status
            let name: String
            switch s {
            case .enabled: name = "enabled"
            case .requiresApproval: name = "requiresApproval"
            case .notRegistered: name = "notRegistered"
            case .notFound: name = "notFound"
            @unknown default: name = "unknown(\(s.rawValue))"
            }
            write("status=\(name) raw=\(s.rawValue)\n"); NSApp.terminate(nil); return
        }
        if what == "loginoff" {
            do { try SMAppService.mainApp.unregister(); write("unregistered ok\n") }
            catch { write("unregister error: \(error)\n") }
            NSApp.terminate(nil); return
        }
        if what == "testlogin" {
            var out = "before status enabled=\(LoginItem.shared.isEnabled)\n"
            LoginItem.shared.setEnabled(true)
            out += "after register enabled=\(LoginItem.shared.isEnabled)\n"
            LoginItem.shared.setEnabled(false)
            out += "after unregister enabled=\(LoginItem.shared.isEnabled)\n"
            write(out); NSApp.terminate(nil); return
        }
        seedSampleData()
        if what == "menu" { Permissions.shared._setPreviewTrusted(true) }
        if let v = ProcessInfo.processInfo.environment["MG_UPDATE"] { Updater.shared._setPreviewAvailable(v) }
        AppModel.shared.currentSetKey = ProcessInfo.processInfo.environment["MG_CURRENT"] ?? "UUID-DESK-A"
        AppModel.shared.refreshStatus()
        // Sample status counts (no live displays in the harness).
        func sampleStatus() {
            AppModel.shared.connectedExternalDisplays = 1
            AppModel.shared.currentSetLabel = "Dell U2720Q"
            AppModel.shared.currentSetWindowCount = 5
        }
        sampleStatus()
        if what == "manager" { showManager() }
        if what == "menu" { showMenu() }
    }

    private static func seedSampleData() {
        func win(_ bundle: String, _ name: String, _ uuid: String, _ title: String,
                 _ idx: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> WindowLayout {
            WindowLayout(appBundleID: bundle, appName: name, displayUUID: uuid,
                         windowTitle: title, windowIndex: idx,
                         x: x, y: y, width: w, height: h, updatedAt: Date(timeIntervalSince1970: 1_780_000_000))
        }
        let u1 = "UUID-DELL", u2 = "UUID-DELL"
        let setA = MonitorSetRecord(
            key: u1,
            displays: [
                DisplayInfoRecord(uuid: u1, localizedName: "Dell U2720Q", widthPx: 3840, heightPx: 2160),
            ],
            lastSeen: Date(timeIntervalSince1970: 1_780_000_000),
            windows: [
                win("com.apple.Safari", "Safari", u1, "Apple — Start Page", 0, 40, 64, 1280, 900),
                win("com.apple.Safari", "Safari", u1, "GitHub", 1, 1340, 64, 1180, 900),
                win("com.apple.dt.Xcode", "Xcode", u2, "MonitorGlue.xcodeproj", 0, 0, 0, 1920, 1200),
                win("com.tinyspeck.slackmacgap", "Slack", u2, "Bizzabo", 0, 1920, 100, 1400, 1000),
                win("com.apple.mail", "Mail", u1, "Inbox", 0, 200, 1000, 1100, 760),
            ]
        )
        let setB = MonitorSetRecord(
            key: "UUID-HOME",
            displays: [DisplayInfoRecord(uuid: "UUID-HOME", localizedName: "Studio Display", widthPx: 5120, heightPx: 2880)],
            lastSeen: Date(timeIntervalSince1970: 1_779_000_000),
            windows: [
                win("com.figma.Desktop", "Figma", "UUID-HOME", "Monitor Glue UI", 0, 100, 120, 2400, 1500),
                win("com.googlecode.iterm2", "iTerm", "UUID-HOME", "zsh", 0, 2600, 120, 1200, 900),
                win("com.apple.Terminal", "Terminal", "UUID-HOME", "swift build", 0, 2600, 1100, 1200, 700),
            ]
        )
        // Hot-desking: four desks with the same monitor, the first one in use.
        let day: TimeInterval = 24 * 60 * 60
        let now = Date()
        func desk(_ key: String, _ seen: Date, _ placement: String, name: String? = nil, started: Bool = false) -> MonitorSetRecord {
            MonitorSetRecord(
                key: key,
                displays: [DisplayInfoRecord(uuid: key, localizedName: "DELL P2720DC", widthPx: 2560, heightPx: 1440,
                                             originX: placement == "left" ? -2560 : 1512, originY: 0)],
                lastSeen: seen,
                windows: [
                    win("com.apple.Safari", "Safari", key, "Pull requests · GitHub", 0, 0, 25, 1280, 1415),
                    win("com.apple.Safari", "Safari", key, "Monitor Glue — Docs", 1, 1280, 25, 1280, 1415),
                    win("com.tinyspeck.slackmacgap", "Slack", key, "Bizzabo", 0, 200, 120, 1400, 1000),
                    win("com.apple.Terminal", "Terminal", key, "swift build", 0, 600, 300, 1200, 800),
                ],
                placement: placement, name: name, seededFrom: started ? "UUID-DESK-B" : nil)
        }
        let desks = [
            desk("UUID-DESK-A", now.addingTimeInterval(-600), "left", started: true),
            desk("UUID-DESK-B", now.addingTimeInterval(-2 * day), "above"),
            desk("UUID-DESK-C", now.addingTimeInterval(-7 * day), "right", name: "Home office"),
            desk("UUID-DESK-D", now.addingTimeInterval(-14 * day), "left", started: true),
        ]
        var all = [setA.key: setA, setB.key: setB]
        for d in desks { all[d.key] = d }
        LayoutStore.shared.injectForPreview(LayoutStoreData(
            monitorSets: all,
            excludedApps: ["com.tinyspeck.slackmacgap"]   // one app showing the exclusion badge
        ))
    }

    private static func showManager() {
        let view = ManagementView()
            .environmentObject(AppModel.shared)
            .environmentObject(Permissions.shared)
        let hosting = NSHostingController(rootView: view)
        let win = NSWindow(contentViewController: hosting)
        win.setContentSize(NSSize(width: 760, height: 548))
        win.title = "Monitor Glue"
        win.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        win.titlebarAppearsTransparent = true
        if ProcessInfo.processInfo.environment["MG_APPEARANCE"] == "dark" {
            win.appearance = NSAppearance(named: .darkAqua)
        }
        placeOnBuiltIn(win)
    }

    /// Guard the on-disk migration: a layouts.json written before the exclusion list existed has
    /// no `excludedApps` key, and must still load rather than be discarded as unreadable — which
    /// would silently forget every remembered window.
    /// The rules for starting a new desk from one with the same monitors.
    @MainActor private static func deskTest() {
        var out = ""
        func check(_ name: String, _ ok: Bool) { out += "\(ok ? "PASS" : "FAIL")  \(name)\n" }
        let t0 = Date(timeIntervalSince1970: 1_790_000_000)
        func mon(_ uuid: String, _ model: String = "DELL P2720DC", x: Double? = 0, y: Double? = 0) -> DisplayInfoRecord {
            DisplayInfoRecord(uuid: uuid, localizedName: model, widthPx: 2560, heightPx: 1440, originX: x, originY: y)
        }
        func win(_ app: String, on uuid: String, _ x: Double) -> WindowLayout {
            WindowLayout(appBundleID: app, appName: app, displayUUID: uuid, windowTitle: "", windowIndex: 0,
                         x: x, y: 25, width: 800, height: 600, updatedAt: t0)
        }
        func set(_ monitors: [DisplayInfoRecord], _ windows: [WindowLayout], seen: Date = t0) -> MonitorSetRecord {
            MonitorSetRecord(key: monitors.map(\.uuid).sorted().joined(separator: "|"), displays: monitors,
                             lastSeen: seen, windows: windows)
        }

        // One monitor, new desk: windows move to the new UUID, laptop windows to this laptop.
        let old = set([mon("A")], [win("safari", on: "A", 10), win("mail", on: "LAPTOP-OLD", 20)])
        let new = DeskMatching.startingLayout(for: "B", current: [mon("B")], builtInUUID: "LAPTOP",
                                              placement: "left", from: [old], now: t0.addingTimeInterval(60))
        check("single monitor matched by model", new != nil)
        check("window moved to new monitor", new?.windows.first { $0.appBundleID == "safari" }?.displayUUID == "B")
        check("laptop window moved to this laptop", new?.windows.first { $0.appBundleID == "mail" }?.displayUUID == "LAPTOP")
        check("marked as started from the old desk", new?.seededFrom == old.key)
        check("windows dated now", new?.windows.allSatisfy { $0.updatedAt == t0.addingTimeInterval(60) } == true)

        // Lid closed: laptop windows are left out rather than put on a monitor.
        let closed = DeskMatching.startingLayout(for: "B", current: [mon("B")], builtInUUID: nil,
                                                 placement: nil, from: [old], now: t0)
        check("lid closed drops laptop windows", closed?.windows.count == 1)

        // A different model or resolution never matches.
        var lg = mon("C"); lg.localizedName = "LG HDR 4K"
        check("other model not matched", DeskMatching.startingLayout(for: "C", current: [lg], builtInUUID: nil, placement: nil, from: [old], now: t0) == nil)
        var hiRes = mon("D"); hiRes.widthPx = 3840
        check("other resolution not matched", DeskMatching.startingLayout(for: "D", current: [hiRes], builtInUUID: nil, placement: nil, from: [old], now: t0) == nil)

        // Two of the same monitor: paired by position, left with left.
        let pair = set([mon("L1", x: -2560), mon("R1", x: 0)], [win("left-app", on: "L1", 5), win("right-app", on: "R1", 6)])
        let pairNew = DeskMatching.startingLayout(for: "L2|R2", current: [mon("R2", x: 1512), mon("L2", x: -1048)],
                                                  builtInUUID: nil, placement: nil, from: [pair], now: t0)
        check("two identical monitors paired left to left", pairNew?.windows.first { $0.appBundleID == "left-app" }?.displayUUID == "L2")
        check("two identical monitors paired right to right", pairNew?.windows.first { $0.appBundleID == "right-app" }?.displayUUID == "R2")

        // Positions unknown (saved before 1.5): two identical monitors would be a guess.
        let legacyPair = set([mon("L1", x: nil, y: nil), mon("R1", x: nil, y: nil)], [])
        check("unknown positions not guessed", DeskMatching.startingLayout(for: "L2|R2", current: [mon("L2", x: 0), mon("R2", x: 2560)], builtInUUID: nil, placement: nil, from: [legacyPair], now: t0) == nil)
        // ...but a single monitor without a position still matches.
        check("single legacy monitor still matched", DeskMatching.startingLayout(for: "B", current: [mon("B")], builtInUUID: nil, placement: nil, from: [set([mon("A", x: nil, y: nil)], [])], now: t0) != nil)

        // The most recent desk with the same monitors is the one copied.
        let older = set([mon("O")], [win("old", on: "O", 1)], seen: t0)
        let newer = set([mon("N")], [win("new", on: "N", 1)], seen: t0.addingTimeInterval(3600))
        let picked = DeskMatching.startingLayout(for: "X", current: [mon("X")], builtInUUID: nil, placement: nil, from: [older, newer], now: t0)
        check("copies the most recent desk", picked?.seededFrom == "N")

        // The laptop screen alone is never grouped or matched.
        check("built-in key not matched", DeskMatching.startingLayout(for: "builtin:Z", current: [mon("Z")], builtInUUID: nil, placement: nil, from: [old], now: t0) == nil)

        // Spaces: capture merges by window number, and never overwrites a window that is open
        // on a Space not shown.
        func w(_ app: String, idx: Int, n: UInt32?, x: Double) -> WindowLayout {
            WindowLayout(appBundleID: app, appName: app, displayUUID: "A", windowTitle: "", windowIndex: idx,
                         x: x, y: 0, width: 100, height: 100, updatedAt: t0, windowNumber: n)
        }
        let later = t0.addingTimeInterval(60)
        // Chrome has windows 11 (Space 1) and 22 (Space 2). On Space 2, window 22 is index 0.
        let saved = [w("chrome", idx: 0, n: 11, x: 10), w("chrome", idx: 1, n: 22, x: 20)]
        let onSpace2 = LayoutStore.merge(saved, captured: [w("chrome", idx: 0, n: 22, x: 25)], alive: [11, 22], now: later)
        check("switching Space keeps the hidden window", onSpace2.first { $0.windowNumber == 11 }?.x == 10)
        check("switching Space updates the shown window by number", onSpace2.first { $0.windowNumber == 22 }?.x == 25)
        check("no duplicate entries", onSpace2.count == 2)
        check("hidden window kept fresh for cleanup", onSpace2.first { $0.windowNumber == 11 }?.updatedAt == later)
        // After a relaunch the numbers are new; the old entries' windows are gone, so the slot is reused.
        let relaunched = LayoutStore.merge(saved, captured: [w("chrome", idx: 0, n: 33, x: 30)], alive: [33], now: later)
        check("relaunch reuses the slot", relaunched.count == 2 && relaunched.first { $0.windowIndex == 0 }?.windowNumber == 33)
        // A new window while the slot's window is open elsewhere is added, not written over it.
        let added = LayoutStore.merge([w("chrome", idx: 0, n: 11, x: 10)], captured: [w("chrome", idx: 0, n: 44, x: 40)], alive: [11, 44], now: later)
        check("new window added beside one on another Space", added.count == 2 && added.first { $0.windowNumber == 11 }?.x == 10)
        // Layouts saved before window numbers merge by slot, as before.
        let legacy1 = LayoutStore.merge([w("chrome", idx: 0, n: nil, x: 10)], captured: [w("chrome", idx: 0, n: 55, x: 50)], alive: [55], now: later)
        check("legacy entry replaced by slot", legacy1.count == 1 && legacy1[0].windowNumber == 55)

        // Matching: a saved window open on another Space is not guessed by index.
        check("other-Space window detected", LayoutMatcher.isOnOtherSpace(w("chrome", idx: 0, n: 11, x: 0), alive: [11]))
        check("closed window not on another Space", !LayoutMatcher.isOnOtherSpace(w("chrome", idx: 0, n: 11, x: 0), alive: [22]))

        // Old documents still decode, with the new fields empty.
        let legacy = #"{"monitorSets":{"k":{"key":"k","displays":[{"uuid":"A","localizedName":"X","widthPx":1,"heightPx":1}],"lastSeen":"2026-01-01T00:00:00Z","windows":[]}}}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let decoded = try? decoder.decode(LayoutStoreData.self, from: Data(legacy.utf8))
        check("1.4 document decodes", decoded?.monitorSets["k"]?.displays.first?.originX == nil && decoded?.monitorSets["k"]?.name == nil)

        write(out); NSApp.terminate(nil)
    }

    @MainActor private static func decodeTest() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let legacy = #"{"monitorSets":{"k":{"key":"k","displays":[],"lastSeen":"2026-01-01T00:00:00Z","windows":[]}}}"#
        var out = ""
        do {
            let d = try decoder.decode(LayoutStoreData.self, from: Data(legacy.utf8))
            out += "legacy document without excludedApps: sets=\(d.monitorSets.count) excluded=\(d.excludedApps) — decoded\n"
        } catch {
            out += "legacy document FAILED to decode: \(error)\n"
        }
        let current = LayoutStoreData(excludedApps: ["com.example.app", "com.apple.Safari"])
        let raw = (try? encoder.encode(current)).flatMap { try? decoder.decode(LayoutStoreData.self, from: $0) }
        out += "round trip: excluded=\(raw?.excludedApps ?? [])\n"
        write(out)
        NSApp.terminate(nil)
    }

    /// Render the menu-bar template glyph onto a white tile at menu-bar scale, then exit.
    /// Print AX trust, displays, and filtered/mapped windows, then exit. Writes to MG_DIAG_OUT.
    @MainActor private static func diag() {
        var out = "trusted=\(AXIsProcessTrusted())\n"
        for d in DisplayInfo.liveDisplays() {
            out += "DISPLAY \(d.isBuiltin ? "[builtin]" : "[external]") \(d.localizedName) uuid=\(d.uuid.prefix(8)) bounds=\(d.bounds)\n"
        }
        let displays = DisplayInfo.liveDisplays()
        for w in WindowManager.currentWindows() {
            let disp = WindowManager.display(for: w, in: displays)
            let rel = disp.map { CGPoint(x: w.frame.origin.x - $0.bounds.origin.x, y: w.frame.origin.y - $0.bounds.origin.y) }
            out += "WIN \(w.appName) | '\(w.title.prefix(30))' idx=\(w.index) frame=\(w.frame) -> disp=\(disp?.localizedName ?? "none") rel=\(rel.map{"(\(Int($0.x)),\(Int($0.y)))"} ?? "-")\n"
        }
        write(out)
        NSApp.terminate(nil)
    }

    /// Sandbox feasibility check, launched like a real app (not from a shell, which would lend it
    /// the shell's Accessibility permission). Requests Accessibility for itself, then shows - and
    /// keeps refreshing - whether it is sandboxed, whether it is trusted, and how many other apps'
    /// windows it can actually see. A sandboxed app cannot write anywhere outside its container,
    /// so the result is shown in a window to be read off the screen.
    @MainActor private static func sandboxProbe() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)   // adds it to the list

        let label = NSTextField(labelWithString: "probing…")
        label.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
        label.maximumNumberOfLines = 0
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 230),
                           styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "Sandbox Probe"
        let pad = NSView(frame: win.contentView!.bounds)
        label.frame = pad.bounds.insetBy(dx: 18, dy: 14)
        label.autoresizingMask = [.width, .height]
        pad.addSubview(label)
        win.contentView = pad
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        objc_setAssociatedObject(NSApplication.shared, "mg_preview_win", win, .OBJC_ASSOCIATION_RETAIN)

        func refresh() {
            let sandboxed = NSHomeDirectory().contains("/Library/Containers/")
            let trusted = AXIsProcessTrusted()
            let live = WindowManager.currentWindows()
            let apps = Set(live.map { $0.appBundleID }).count
            var moved = "-"
            if let w = live.first {
                let before = w.frame
                let nudged = before.offsetBy(dx: 40, dy: 40)
                let ok = WindowManager.setFrame(w.element, nudged)
                _ = WindowManager.setFrame(w.element, before)
                moved = ok ? "yes (\(w.appName))" : "no"
            }
            // The raw answer from the Accessibility API, asked of an app that certainly has a window.
            var probeErr = "-"
            if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
                var value: AnyObject?
                let err = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(finder.processIdentifier),
                                                        kAXWindowsAttribute as CFString, &value)
                probeErr = "\(err.rawValue) (\(err == .success ? "success" : err == .apiDisabled ? "apiDisabled" : err == .cannotComplete ? "cannotComplete" : err == .notImplemented ? "notImplemented" : "other"))"
            }
            label.stringValue = """
            AX error asking Finder for windows: \(probeErr)
            sandboxed:        \(sandboxed ? "YES" : "no")
            trusted:          \(trusted ? "YES" : "no — grant Accessibility to this app")
            windows visible:  \(live.count)  (from \(apps) apps)
            can move one:     \(moved)

            updated \(Date().formatted(date: .omitted, time: .standard))
            """
        }
        refresh()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in MainActor.assumeIsolated { refresh() } }
    }

    /// Repair aid: fill the external display with every window that belongs to it (below the
    /// menu bar). Used to put a layout back after a failed restore left windows at built-in
    /// sizes; the app's normal capture then records the corrected layout.
    @MainActor private static func fullsize() {
        let displays = DisplayInfo.liveDisplays()
        guard let ext = displays.first(where: { !$0.isBuiltin }) else {
            write("no external display\n"); NSApp.terminate(nil); return
        }
        let key = DisplayInfo.monitorSetKey(for: displays)
        guard let rec = LayoutStore.shared.record(for: key) else {
            write("no record for current set\n"); NSApp.terminate(nil); return
        }
        let target = CGRect(x: ext.bounds.origin.x, y: ext.bounds.origin.y + 30,
                            width: ext.bounds.width, height: ext.bounds.height - 30)
        var out = "filling \(ext.localizedName) → \(fmt(target))\n"
        let live = WindowManager.currentWindows()
        var used = Set<Int>()
        for l in rec.windows {
            let cands = live.enumerated().filter { $0.element.appBundleID == l.appBundleID && !used.contains($0.offset) }
            guard let pick = cands.first(where: { $0.element.index == l.windowIndex }) ?? cands.first else {
                out += "  no open window for \(l.appName) idx=\(l.windowIndex)\n"; continue
            }
            used.insert(pick.offset)
            let ok = WindowManager.setFrame(pick.element.element, target)
            let got = WindowManager.frame(of: pick.element.element) ?? .zero
            out += "  \(ok ? "OK  " : "BAD ") \(l.appName) idx=\(l.windowIndex) '\(pick.element.title.prefix(22))' → \(fmt(got))\n"
        }
        write(out); NSApp.terminate(nil)
    }

    /// Mimic what macOS leaves behind after a reconnect, WITHOUT capturing: most saved windows
    /// shoved onto the built-in display, one left on the external. Used to test what the app
    /// does when it is launched into that state (quit → connect monitor → open).
    @MainActor private static func scatter() {
        let displays = DisplayInfo.liveDisplays()
        guard let builtin = displays.first(where: { $0.isBuiltin }) else {
            write("no built-in display\n"); NSApp.terminate(nil); return
        }
        let key = DisplayInfo.monitorSetKey(for: displays)
        guard let rec = LayoutStore.shared.record(for: key) else {
            write("no record for current set\n"); NSApp.terminate(nil); return
        }
        var out = "scattering \(rec.windows.count) saved window(s) of '\(rec.label)'\n"
        let live = WindowManager.currentWindows()
        for (n, l) in rec.windows.enumerated() {
            let cands = live.filter { $0.appBundleID == l.appBundleID }
            guard let w = cands.first(where: { $0.index == l.windowIndex }) ?? cands.first else { continue }
            if n == 0 {
                out += "  leaving \(l.appName) idx=\(l.windowIndex) on the external display\n"
                continue
            }
            let squeezed = CGRect(x: builtin.bounds.origin.x + CGFloat(30 * n),
                                  y: builtin.bounds.origin.y + CGFloat(30 * n) + 40,
                                  width: 900, height: 600)
            _ = WindowManager.setFrame(w.element, squeezed)
            out += "  moved \(l.appName) idx=\(l.windowIndex) to built-in \(fmt(squeezed))\n"
        }
        write(out); NSApp.terminate(nil)
    }

    /// Reproduce the real complaint without unplugging: shove every window that belongs on the
    /// external display onto the built-in (shrunk, like macOS does on disconnect), then restore
    /// and report per-window whether it matched and whether position/size came back exactly.
    @MainActor private static func simulateReconnect() {
        let displays = DisplayInfo.liveDisplays()
        guard let builtin = displays.first(where: { $0.isBuiltin }),
              let ext = displays.first(where: { !$0.isBuiltin }) else {
            write("need both a built-in and an external display\n"); NSApp.terminate(nil); return
        }
        let key = DisplayInfo.monitorSetKey(for: displays)
        LayoutCapturer.shared.capture(force: true)   // snapshot the good layout first
        guard let rec = LayoutStore.shared.record(for: key) else {
            write("no record for current set\n"); NSApp.terminate(nil); return
        }
        var out = "set=\(rec.label) saved=\(rec.windows.count)\n"

        // 1. Simulate the disconnect reshuffle: everything to the built-in, shrunk.
        for (n, l) in rec.windows.enumerated() {
            let live = WindowManager.currentWindows().filter { $0.appBundleID == l.appBundleID }
            guard let w = live.first(where: { $0.index == l.windowIndex }) ?? live.first else { continue }
            let squeezed = CGRect(x: builtin.bounds.origin.x + CGFloat(20 * n),
                                  y: builtin.bounds.origin.y + CGFloat(20 * n) + 40,
                                  width: 900, height: 600)
            _ = WindowManager.setFrame(w.element, squeezed)
        }
        out += "-- after simulated disconnect --\n"
        for w in WindowManager.currentWindows() where rec.windows.contains(where: { $0.appBundleID == w.appBundleID }) {
            out += "   \(w.appName) idx=\(w.index) '\(w.title.prefix(20))' \(fmt(w.frame))\n"
        }

        // 2. Restore.
        let moved = LayoutRestorer.restore(setKey: key).placed
        out += "-- restore moved=\(moved) --\n"

        // 3. Grade every saved layout.
        let after = WindowManager.currentWindows()
        var okCount = 0
        for l in rec.windows {
            let expected = CGRect(x: ext.bounds.origin.x + l.x, y: ext.bounds.origin.y + l.y,
                                  width: l.width, height: l.height)
            let hit = after.first { $0.appBundleID == l.appBundleID && $0.frame.equalish(expected) }
            let anyOfApp = after.filter { $0.appBundleID == l.appBundleID }
            if hit != nil { okCount += 1 }
            out += "  \(hit != nil ? "OK  " : "FAIL") \(l.appName) idx=\(l.windowIndex) '\(l.windowTitle.prefix(18))'\n"
            out += "       expected \(fmt(expected))\n"
            for c in anyOfApp {
                out += "       actual   idx=\(c.index) \(fmt(c.frame)) posOK=\(abs(c.frame.origin.x-expected.origin.x)<3 && abs(c.frame.origin.y-expected.origin.y)<3) sizeOK=\(abs(c.frame.width-expected.width)<3 && abs(c.frame.height-expected.height)<3)\n"
            }
        }
        out += "RESULT \(okCount)/\(rec.windows.count) restored exactly\n"
        write(out); NSApp.terminate(nil)
    }

    private static func fmt(_ r: CGRect) -> String {
        "(\(Int(r.origin.x)),\(Int(r.origin.y)) \(Int(r.width))x\(Int(r.height)))"
    }

    /// Full round-trip check that BOTH size and position are captured and restored:
    /// set a distinctive frame on an external window → capture → move+resize it away →
    /// restore → compare the restored frame against the captured one.
    @MainActor private static func e2e() {
        var out = "trusted=\(AXIsProcessTrusted())\n"
        let displays = DisplayInfo.liveDisplays()
        guard let ext = displays.first(where: { !$0.isBuiltin }),
              let builtin = displays.first(where: { $0.isBuiltin }) else {
            out += "need both a built-in and an external display\n"; write(out); NSApp.terminate(nil); return
        }
        guard let w = WindowManager.currentWindows().first(where: {
            WindowManager.display(for: $0, in: displays).map { !$0.isBuiltin } ?? false
        }) else { out += "no window on the external display\n"; write(out); NSApp.terminate(nil); return }

        let original = w.frame
        // 1. Distinctive frame — deliberately WIDER than the built-in display, which is what
        //    triggered the clamping bug (a 2560-wide window came back as 1998).
        let distinctive = CGRect(x: ext.bounds.origin.x, y: ext.bounds.origin.y + 30,
                                width: ext.bounds.width, height: ext.bounds.height - 30)
        _ = WindowManager.setFrame(w.element, distinctive)
        let placed = WindowManager.frame(of: w.element) ?? .zero
        out += "target=\(w.appName) '\(w.title.prefix(24))'\n1 placed=\(placed)\n"

        // 2. Capture it.
        LayoutCapturer.shared.capture(force: true)
        let key = DisplayInfo.monitorSetKey(for: displays)
        let saved = LayoutStore.shared.record(for: key)?.windows.first {
            $0.appBundleID == w.appBundleID && $0.windowIndex == w.index
        }
        out += "2 saved rel=(\(Int(saved?.x ?? -1)),\(Int(saved?.y ?? -1))) size=\(Int(saved?.width ?? -1))x\(Int(saved?.height ?? -1))\n"

        // 3. Move + resize away, onto the small built-in display (what macOS does on disconnect).
        _ = WindowManager.setFrame(w.element, CGRect(x: builtin.bounds.origin.x + 60,
                                                     y: builtin.bounds.origin.y + 80,
                                                     width: 700, height: 500))
        out += "3 disturbed=\(WindowManager.frame(of: w.element) ?? .zero)\n"

        // 4. Restore and compare.
        let moved = LayoutRestorer.restore(setKey: key).placed
        let after = WindowManager.frame(of: w.element) ?? .zero
        out += "4 restored=\(after) moved=\(moved)\n"
        let posOK = abs(after.origin.x - placed.origin.x) < 3 && abs(after.origin.y - placed.origin.y) < 3
        let sizeOK = abs(after.width - placed.width) < 3 && abs(after.height - placed.height) < 3
        out += "positionRestored=\(posOK)\nsizeRestored=\(sizeOK)\n"

        _ = WindowManager.setFrame(w.element, original)   // put it back
        write(out); NSApp.terminate(nil)
    }

    /// Verify AX write: nudge the first external window by (150,150), read it back, restore.
    @MainActor private static func testMove() {
        let displays = DisplayInfo.liveDisplays()
        var out = "trusted=\(AXIsProcessTrusted())\n"
        guard let w = WindowManager.currentWindows().first(where: {
            WindowManager.display(for: $0, in: displays).map { !$0.isBuiltin } ?? false
        }) else { out += "no external window found\n"; write(out); NSApp.terminate(nil); return }

        let before = w.frame
        let nudged = CGRect(x: before.origin.x + 150, y: before.origin.y + 150,
                            width: before.width, height: before.height)
        let ok = WindowManager.setFrame(w.element, nudged)
        let after = WindowManager.frame(of: w.element) ?? .zero
        out += "target=\(w.appName) '\(w.title.prefix(24))'\n"
        out += "setFrame returned=\(ok)\nbefore=\(before)\nafter =\(after)\nmoved=\(after.origin != before.origin)\n"
        _ = WindowManager.setFrame(w.element, before)   // put it back
        write(out); NSApp.terminate(nil)
    }

    private static func write(_ s: String) {
        // Also print: a sandboxed build cannot write outside its container, and stdout is the
        // one channel that always reaches whoever launched it.
        print(s, terminator: "")
        fflush(stdout)
        let path = ProcessInfo.processInfo.environment["MG_DIAG_OUT"] ?? "/tmp/mg_diag.txt"
        try? s.write(toFile: path, atomically: true, encoding: .utf8)
    }

    @MainActor private static func dumpMenuBarGlyph() {
        // Every menu-bar style side by side, on a light and a dark strip; above them the same
        // with the "update available" dot, drawn under each appearance as the menu bar would.
        let styles = MenuBarIconStyle.allCases
        let tileH = 44.0, tileW = 60.0, g = 18.0
        let tile = NSImage(size: NSSize(width: tileW * Double(styles.count), height: tileH * 4))
        tile.lockFocus()
        for (row, (bg, ink)) in [(NSColor.white, NSColor.black), (NSColor(white: 0.16, alpha: 1), NSColor.white)].enumerated() {
            bg.setFill()
            NSRect(x: 0, y: Double(row) * tileH, width: tileW * Double(styles.count), height: tileH).fill()
            for (i, style) in styles.enumerated() {
                let tmpl = AppGlyph.menuBarTemplate(style)
                let r = NSRect(x: Double(i) * tileW + (tileW - g) / 2, y: Double(row) * tileH + (tileH - g) / 2, width: g, height: g)
                // A template image is a mask: tint a copy, the way the menu bar does.
                let tinted = NSImage(size: NSSize(width: g, height: g))
                tinted.lockFocus()
                let local = NSRect(x: 0, y: 0, width: g, height: g)
                tmpl.draw(in: local, from: .zero, operation: .sourceOver, fraction: 1.0)
                ink.set()
                local.fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
        }
        for (row, (bg, name)) in [(NSColor.white, NSAppearance.Name.aqua), (NSColor(white: 0.16, alpha: 1), .darkAqua)].enumerated() {
            let y = Double(row + 2) * tileH
            bg.setFill()
            NSRect(x: 0, y: y, width: tileW * Double(styles.count), height: tileH).fill()
            for (i, style) in styles.enumerated() {
                let badged = AppGlyph.menuBarBadged(style)
                let r = NSRect(x: Double(i) * tileW + (tileW - badged.size.width) / 2, y: y + (tileH - badged.size.height) / 2,
                               width: badged.size.width, height: badged.size.height)
                NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                    badged.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1.0)
                }
            }
        }
        tile.unlockFocus()
        if let tiff = tile.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            let path = ProcessInfo.processInfo.environment["MG_GLYPH_OUT"] ?? "/tmp/mg_glyph.png"
            try? png.write(to: URL(fileURLWithPath: path))
        }
        NSApp.terminate(nil)
    }

    /// Open the real status-item menu, the same NSMenu users see.
    private static func showMenu() {
        if ProcessInfo.processInfo.environment["MG_APPEARANCE"] == "light" { NSApp.appearance = NSAppearance(named: .aqua) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            // The status item may sit behind the notch on a crowded menu bar, so pop its menu
            // up at a fixed spot on screen rather than clicking the item.
            let menu = NSApp.windows
                .filter { String(describing: type(of: $0)).contains("StatusBar") }
                .compactMap { ($0.value(forKey: "statusItem") as? NSStatusItem)?.menu }
                .first
            // SwiftUI fills the menu lazily, when AppKit asks for it.
            if let menu { menu.delegate?.menuNeedsUpdate?(menu) }
            // On the built-in Retina screen, so screenshots come out at 2x.
            let builtIn = NSScreen.screens.first {
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                    .map { CGDisplayIsBuiltin(CGDirectDisplayID(truncating: $0)) != 0 } ?? false
            } ?? NSScreen.main
            let f = builtIn?.visibleFrame ?? .zero
            menu?.popUp(positioning: nil, at: NSPoint(x: f.midX, y: f.maxY - 40), in: nil)
        }
    }

    /// Screenshots should come out at 2x, so put preview windows on the built-in Retina screen.
    private static func placeOnBuiltIn(_ win: NSWindow) {
        let builtIn = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDisplayIsBuiltin(CGDirectDisplayID(truncating: $0)) != 0 } ?? false
        } ?? NSScreen.main
        if let f = builtIn?.visibleFrame {
            win.setFrameOrigin(NSPoint(x: f.midX - win.frame.width / 2, y: f.midY - win.frame.height / 2))
        }
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        objc_setAssociatedObject(NSApplication.shared, "mg_preview_win", win, .OBJC_ASSOCIATION_RETAIN)
    }
}

extension CGRect {
    /// Tolerant frame comparison (AX rounds and some apps snap by a pixel or two).
    func equalish(_ o: CGRect, tol: CGFloat = 3) -> Bool {
        abs(origin.x - o.origin.x) < tol && abs(origin.y - o.origin.y) < tol &&
        abs(width - o.width) < tol && abs(height - o.height) < tol
    }
}
#endif
