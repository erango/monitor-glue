import Foundation

// MARK: - Persisted models

/// One physical display, keyed by its stable UUID.
struct DisplayInfoRecord: Codable, Hashable {
    var uuid: String
    var localizedName: String
    var widthPx: Int
    var heightPx: Int
    /// Top-left corner in the display arrangement (global points). Tells two monitors of the
    /// same model apart - left one, right one - when a desk is matched by model. Missing in
    /// layouts saved before 1.5.
    var originX: Double? = nil
    var originY: Double? = nil
}

/// A remembered window's saved frame on a specific external display.
struct WindowLayout: Codable, Hashable, Identifiable {
    var id: String { "\(appBundleID)#\(displayUUID)#\(windowIndex)#\(windowTitle)" }

    var appBundleID: String
    var appName: String
    var displayUUID: String
    var windowTitle: String
    var windowIndex: Int
    // Frame in AX global (top-left origin) coordinates.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var updatedAt: Date
    /// The window's number in the window server (`CGWindowID`) when it was saved. It stays the
    /// same while the app runs, also on other Spaces, where the Accessibility API does not list
    /// the window; it changes when the app relaunches. Missing in layouts saved before.
    var windowNumber: UInt32? = nil

    var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set { x = newValue.origin.x; y = newValue.origin.y; width = newValue.size.width; height = newValue.size.height }
    }
}

/// All remembered windows for one unique set of connected external monitors.
struct MonitorSetRecord: Codable, Identifiable {
    var id: String { key }
    /// Sorted, joined display UUIDs — the persistence key.
    var key: String
    var displays: [DisplayInfoRecord]
    var lastSeen: Date
    var windows: [WindowLayout]
    /// Where the monitors stood relative to the laptop screen ("left", "right", "above",
    /// "below"), shown to tell desks with the same monitors apart. Nil with the lid closed.
    var placement: String? = nil
    /// A name the user gave this desk in the Manager.
    var name: String? = nil
    /// Set when this layout was started from another desk with the same monitor models (its
    /// key). Such desks are pruned to the most recent few; the mark is cleared once the user
    /// comes back to the desk or names it, which makes it a desk of their own.
    var seededFrom: String? = nil
    /// Set when the user froze this layout: it is then kept exactly as frozen. Capture no
    /// longer changes it, restore puts windows back to it, and saved windows that are not
    /// open are skipped instead of holding a restore open.
    var frozenAt: Date? = nil

    var isFrozen: Bool { frozenAt != nil }

    /// Human label like "DELL U2720Q + LG HDR 4K".
    var label: String {
        displays.map { $0.localizedName }.sorted().joined(separator: " + ")
    }
}

/// Top-level persisted document.
struct LayoutStoreData: Codable {
    var monitorSets: [String: MonitorSetRecord] = [:]
    /// Bundle IDs the user has excluded: their windows are still remembered, but Monitor Glue
    /// never moves them. Global rather than per monitor set — "leave this app alone" is a
    /// statement about the app, not about one desk.
    var excludedApps: [String] = []

    init(monitorSets: [String: MonitorSetRecord] = [:], excludedApps: [String] = []) {
        self.monitorSets = monitorSets
        self.excludedApps = excludedApps
    }

    /// Hand-written so a document written by an older version — which has no `excludedApps` —
    /// still decodes. (Synthesized decoding ignores property defaults and would throw
    /// `keyNotFound`, which `LayoutStore.load` turns into "no layouts at all".)
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A damaged layouts file must fail to decode, not quietly read as "no layouts".
        monitorSets = try c.decode([String: MonitorSetRecord].self, forKey: .monitorSets)
        excludedApps = try c.decodeIfPresent([String].self, forKey: .excludedApps) ?? []
    }
}

// MARK: - Store

/// Loads/saves the layout document to Application Support with atomic writes.
final class LayoutStore {
    static let shared = LayoutStore()

    private let queue = DispatchQueue(label: "com.erango.monitorglue.store")
    private(set) var data: LayoutStoreData

    private let fileURL: URL

    init() {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                appropriateFor: nil, create: true))
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let dir = base.appendingPathComponent("MonitorGlue", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("layouts.json")
        self.data = LayoutStore.load(from: fileURL)
    }

    private static func load(from url: URL) -> LayoutStoreData {
        guard let raw = try? Data(contentsOf: url) else { return LayoutStoreData() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: LayoutStoreData
        do {
            loaded = try decoder.decode(LayoutStoreData.self, from: raw)
        } catch {
            // Starting empty would overwrite the file on the next save; keep a copy to recover from.
            let backup = url.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            Log.write("layouts file could not be read (\(error)); starting empty, kept a copy at \(backup.lastPathComponent)")
            loaded = LayoutStoreData()
        }
        for (key, record) in loaded.monitorSets { loaded.monitorSets[key] = pruned(record) }
        return loaded
    }

    /// A saved window is forgotten once it has gone 30 days without being seen on a monitor
    /// that was itself in use - i.e. its window was closed or moved away for good.
    ///
    /// Measured against the monitor set's own `lastSeen`, not the clock: a monitor that simply
    /// was not plugged in for a month (a holiday) keeps its whole layout, because its windows
    /// and its `lastSeen` aged together. Captures merge, so without this, closed windows would
    /// accumulate for ever and every reconnect would spend its full retry window on them.
    static let staleAfter: TimeInterval = 30 * 24 * 60 * 60

    private static func pruned(_ record: MonitorSetRecord) -> MonitorSetRecord {
        // A frozen layout is the user's explicit choice; it is never thinned out.
        guard !record.isFrozen else { return record }
        var record = record
        let before = record.windows.count
        record.windows.removeAll { record.lastSeen.timeIntervalSince($0.updatedAt) > staleAfter }
        let dropped = before - record.windows.count
        if dropped > 0 {
            Log.write("forgot \(dropped) window(s) on \(record.label) not seen there for over 30 days")
        }
        return record
    }

    func save() {
        queue.sync {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let raw = try? encoder.encode(data) else { return }
            try? raw.write(to: fileURL, options: .atomic)
        }
    }

    /// Upsert a monitor set's metadata and merge in freshly captured windows.
    ///
    /// Merges rather than replaces. A snapshot only sees the windows that are open right now,
    /// so replacing wholesale would forget every app that is currently closed. Entries not in
    /// this snapshot are kept as they were, and are what an app gets back when it reopens.
    func upsert(setKey: String, displays: [DisplayInfoRecord], placement: String?,
                windows: [WindowLayout]) {
        queue.sync {
            var record = data.monitorSets[setKey]
                ?? MonitorSetRecord(key: setKey, displays: displays, lastSeen: Date(), windows: [])
            record.displays = displays
            record.placement = placement ?? record.placement   // lid closed: keep what we knew
            record.lastSeen = Date()

            // Frozen: the desk is still in use (lastSeen), but its windows stay as frozen.
            guard !record.isFrozen else {
                data.monitorSets[setKey] = record
                return
            }

            // Key by app + window index, which is how restore matches them back up.
            func slot(_ w: WindowLayout) -> String { "\(w.appBundleID)#\(w.windowIndex)" }
            var merged = record.windows
            for captured in windows {
                if let existing = merged.firstIndex(where: { slot($0) == slot(captured) }) {
                    merged[existing] = captured
                } else {
                    merged.append(captured)
                }
            }
            record.windows = merged
            data.monitorSets[setKey] = LayoutStore.pruned(record)
        }
        save()
    }

    /// Record the frame a window actually ended up with, when the app refused the saved one
    /// (Slack will not go below its minimum width, for example). Without this the app would
    /// keep trying to apply a size that can never be reached.
    func replaceFrame(setKey: String, bundleID: String, windowIndex: Int, with frame: CGRect) {
        queue.sync {
            guard var record = data.monitorSets[setKey] else { return }
            guard let i = record.windows.firstIndex(where: {
                $0.appBundleID == bundleID && $0.windowIndex == windowIndex
            }) else { return }
            record.windows[i].frame = frame
            record.windows[i].updatedAt = Date()
            data.monitorSets[setKey] = record
        }
        save()
    }

    // MARK: - Freeze

    /// Freeze the layout of a monitor set: replace its saved windows with exactly the ones on
    /// screen now (no merge, so windows that are closed or gone are dropped) and stop capture
    /// from changing it. Freezing again replaces the frozen layout.
    func freeze(setKey: String, displays: [DisplayInfoRecord], placement: String?,
                windows: [WindowLayout]) {
        queue.sync {
            var record = data.monitorSets[setKey]
                ?? MonitorSetRecord(key: setKey, displays: displays, lastSeen: Date(), windows: [])
            record.displays = displays
            record.placement = placement ?? record.placement
            record.lastSeen = Date()
            record.windows = windows
            record.frozenAt = Date()
            data.monitorSets[setKey] = record
        }
        save()
    }

    /// Back to continuous capture. The frozen windows stay as the starting point.
    func unfreeze(setKey: String) {
        queue.sync {
            guard var record = data.monitorSets[setKey] else { return }
            record.frozenAt = nil
            data.monitorSets[setKey] = record
        }
        save()
    }

    func record(for setKey: String) -> MonitorSetRecord? {
        queue.sync { data.monitorSets[setKey] }
    }

    #if DEBUG
    /// Load in-memory records without persisting — used by the gated UI preview harness.
    func injectForPreview(_ injected: LayoutStoreData) {
        queue.sync { data = injected }
    }
    #endif

    func allSets() -> [MonitorSetRecord] {
        queue.sync { Array(data.monitorSets.values).sorted { $0.lastSeen > $1.lastSeen } }
    }

    func deleteAll() {
        queue.sync { data.monitorSets.removeAll() }
        save()
    }

    func deleteSet(key: String) {
        queue.sync { data.monitorSets[key] = nil }
        save()
    }

    func deleteSets(keys: [String]) {
        queue.sync { for key in keys { data.monitorSets[key] = nil } }
        save()
    }

    func deleteWindow(setKey: String, windowID: String) {
        queue.sync {
            guard var record = data.monitorSets[setKey] else { return }
            record.windows.removeAll { $0.id == windowID }
            data.monitorSets[setKey] = record
        }
        save()
    }

    func deleteApp(setKey: String, bundleID: String) {
        queue.sync {
            guard var record = data.monitorSets[setKey] else { return }
            record.windows.removeAll { $0.appBundleID == bundleID }
            data.monitorSets[setKey] = record
        }
        save()
    }

    // MARK: - Desks (layouts matched by monitor model)

    /// Desks started from another desk that are kept per model, most recent first. A desk the
    /// user came back to or named is never counted or pruned.
    static let startedDesksKept = 3

    /// Add a layout started from another desk with the same monitors, and prune older ones
    /// started the same way, so a hot-desker does not collect a desk per day for ever.
    func insertStartedDesk(_ record: MonitorSetRecord) {
        var dropped: [MonitorSetRecord] = []
        queue.sync {
            data.monitorSets[record.key] = record
            let signature = DeskMatching.signature(of: record)
            let started = data.monitorSets.values
                .filter { $0.seededFrom != nil && DeskMatching.signature(of: $0) == signature }
                .sorted { $0.lastSeen > $1.lastSeen }
            for old in started.dropFirst(LayoutStore.startedDesksKept) {
                data.monitorSets[old.key] = nil
                dropped.append(old)
            }
        }
        save()
        for old in dropped {
            Log.write("forgot an older desk with \(old.label) (last seen \(old.lastSeen.formatted(date: .abbreviated, time: .shortened))): never returned to")
        }
    }

    /// The user is back at a desk that was started from another one: after a real absence
    /// (not a laptop unplugged over lunch), it is a desk they use, so keep it for good.
    func noteReturned(to key: String, after absence: TimeInterval = 8 * 60 * 60) {
        var kept = false
        queue.sync {
            guard var record = data.monitorSets[key], record.seededFrom != nil,
                  Date().timeIntervalSince(record.lastSeen) > absence else { return }
            record.seededFrom = nil
            data.monitorSets[key] = record
            kept = true
        }
        if kept { save(); Log.write("back at a desk with \(record(for: key)?.label ?? key) — keeping it") }
    }

    /// Name a desk; an empty name goes back to the date. Naming one keeps it for good.
    func rename(setKey: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        queue.sync {
            guard var record = data.monitorSets[setKey] else { return }
            record.name = trimmed.isEmpty ? nil : trimmed
            record.seededFrom = nil
            data.monitorSets[setKey] = record
        }
        save()
    }

    // MARK: - Exclusion list

    /// Apps whose position is recorded but never restored. Capture keeps running for them, so
    /// taking an app off the list gives it back the position it had while it was excluded.
    func excludedApps() -> Set<String> {
        queue.sync { Set(data.excludedApps) }
    }

    func isExcluded(_ bundleID: String) -> Bool {
        queue.sync { data.excludedApps.contains(bundleID) }
    }

    /// Add to / remove from the exclusion list. Persisted immediately: the list is a user
    /// decision, and losing it to a crash before the next save would undo it.
    func setExcluded(_ excluded: Bool, for bundleID: String) {
        guard !bundleID.isEmpty else { return }
        queue.sync {
            var list = Set(data.excludedApps)
            if excluded { list.insert(bundleID) } else { list.remove(bundleID) }
            data.excludedApps = list.sorted()
        }
        save()
        Log.write(excluded
                  ? "excluded \(bundleID) — still recording its position, never moving it"
                  : "included \(bundleID) again — its saved position will be restored")
    }
}
