import Foundation

/// Recognising monitors by model, for people who work at many desks with the same monitors
/// (hot-desking). macOS gives every physical monitor its own UUID, so each desk is a set of
/// monitors Monitor Glue has never seen, and would start with no layout at all.
///
/// An exact match by UUID always wins, so nothing changes for a desk Monitor Glue already
/// knows. Only a set of monitors never seen before is matched by model: it starts as its own
/// layout, copied from the most recent desk with the same models at the same resolutions. The
/// copy is independent from then on, so different desks can still keep different layouts.
enum DeskMatching {
    static let defaultsKey = "recognizeMonitorsByModel"

    /// On unless turned off in the menu.
    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }

    private static func model(_ d: DisplayInfoRecord) -> String {
        "\(d.localizedName)@\(d.widthPx)x\(d.heightPx)"
    }

    /// The monitor models of a layout, duplicates counted: "DELL P2720DC@2560x1440+…".
    static func signature(_ displays: [DisplayInfoRecord]) -> String? {
        guard !displays.isEmpty else { return nil }
        return displays.map(model).sorted().joined(separator: "+")
    }

    /// Nil for the laptop screen alone: there is only ever one of those.
    static func signature(of record: MonitorSetRecord) -> String? {
        DisplayInfo.isBuiltInOnly(record.key) ? nil : signature(record.displays)
    }

    /// A starting layout for monitors never seen before, or nil when no desk has the same
    /// monitors, or when it cannot tell which saved monitor is which.
    ///
    /// - Parameters:
    ///   - current: the connected external monitors, with their positions.
    ///   - builtInUUID: the laptop screen, if the lid is open. Windows saved on the other
    ///     desk's laptop screen go to this one, or are left out with the lid closed.
    static func startingLayout(for key: String, current: [DisplayInfoRecord],
                               builtInUUID: String?, placement: String?,
                               from sets: [MonitorSetRecord], now: Date) -> MonitorSetRecord? {
        guard !DisplayInfo.isBuiltInOnly(key), let wanted = signature(current) else { return nil }
        guard let source = sets
            .filter({ $0.key != key && signature(of: $0) == wanted })
            .max(by: { $0.lastSeen < $1.lastSeen }),
              let monitorFor = pairMonitors(saved: source.displays, current: current)
        else { return nil }

        let savedMonitors = Set(source.displays.map(\.uuid))
        var windows: [WindowLayout] = []
        for var window in source.windows {
            if let monitor = monitorFor[window.displayUUID] {
                window.displayUUID = monitor
            } else if !savedMonitors.contains(window.displayUUID) {
                guard let builtInUUID else { continue }   // laptop screen, now closed
                window.displayUUID = builtInUUID
            }
            // New to this desk as of now, or the 30-day cleanup would measure from the old one.
            window.updatedAt = now
            windows.append(window)
        }
        return MonitorSetRecord(key: key, displays: current, lastSeen: now, windows: windows,
                                placement: placement, seededFrom: source.key)
    }

    /// Saved monitor UUID → connected monitor UUID. A model that appears once pairs directly.
    /// Two or more of the same model pair up by position, left to right then top to bottom,
    /// so the left monitor's windows go to the left monitor. Nil if positions are unknown
    /// (a layout saved before positions were recorded) and so the pairing would be a guess.
    static func pairMonitors(saved: [DisplayInfoRecord],
                             current: [DisplayInfoRecord]) -> [String: String]? {
        let savedByModel = Dictionary(grouping: saved, by: model)
        let currentByModel = Dictionary(grouping: current, by: model)
        guard Set(savedByModel.keys) == Set(currentByModel.keys) else { return nil }

        func byPosition(_ displays: [DisplayInfoRecord]) -> [DisplayInfoRecord]? {
            var positioned: [(x: Double, y: Double, display: DisplayInfoRecord)] = []
            for d in displays {
                guard let x = d.originX, let y = d.originY else { return nil }
                positioned.append((x, y, d))
            }
            return positioned.sorted { ($0.x, $0.y) < ($1.x, $1.y) }.map(\.display)
        }

        var pairs: [String: String] = [:]
        for (model, savedOnes) in savedByModel {
            guard let currentOnes = currentByModel[model], currentOnes.count == savedOnes.count
            else { return nil }
            if savedOnes.count == 1 {
                pairs[savedOnes[0].uuid] = currentOnes[0].uuid
                continue
            }
            guard let s = byPosition(savedOnes), let c = byPosition(currentOnes) else { return nil }
            for (a, b) in zip(s, c) { pairs[a.uuid] = b.uuid }
        }
        return pairs
    }
}
