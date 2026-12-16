import AppKit
import CoreGraphics

/// A live, currently-connected display.
struct LiveDisplay {
    var displayID: CGDirectDisplayID
    var uuid: String
    var isBuiltin: Bool
    var localizedName: String
    var bounds: CGRect            // Global CG coords (top-left origin), in points.
    var widthPx: Int
    var heightPx: Int
}

enum DisplayInfo {
    /// Enumerate all online displays with stable UUIDs.
    static func liveDisplays() -> [LiveDisplay] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }

        let screensByNumber: [CGDirectDisplayID: NSScreen] = Dictionary(
            uniqueKeysWithValues: NSScreen.screens.compactMap { screen in
                guard let n = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                else { return nil }
                return (CGDirectDisplayID(truncating: n), screen)
            }
        )

        return ids.compactMap { id in
            guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
            let uuid = CFUUIDCreateString(nil, cfUUID) as String? ?? "\(id)"
            let bounds = CGDisplayBounds(id)
            let screen = screensByNumber[id]
            let name = screen?.localizedName ?? (CGDisplayIsBuiltin(id) != 0 ? "Built-in Display" : "Display \(id)")
            return LiveDisplay(
                displayID: id,
                uuid: uuid,
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                localizedName: name,
                bounds: bounds,
                widthPx: Int(CGDisplayPixelsWide(id)),
                heightPx: Int(CGDisplayPixelsHigh(id))
            )
        }
    }

    /// External (non-builtin) displays only — those macOS mishandles on reconnect.
    static func externalDisplays() -> [LiveDisplay] {
        liveDisplays().filter { !$0.isBuiltin }
    }

    /// The displays a layout covers: the external monitors when any are connected (the case
    /// macOS mishandles on reconnect), otherwise the built-in screen on its own, so unplugging
    /// puts windows back the way they were on the laptop.
    static func managedDisplays(_ displays: [LiveDisplay]) -> [LiveDisplay] {
        let externals = displays.filter { !$0.isBuiltin }
        return externals.isEmpty ? displays.filter { $0.isBuiltin } : externals
    }

    private static let builtInPrefix = "builtin:"

    /// Stable key for the current layout: the sorted UUIDs of the connected external monitors,
    /// or "builtin:<uuid>" for the laptop screen alone (prefixed so it can never collide with a
    /// monitor set). Empty only on a Mac with no display at all.
    static func monitorSetKey(for displays: [LiveDisplay]) -> String {
        let externals = displays.filter { !$0.isBuiltin }
        if externals.isEmpty {
            return displays.first(where: { $0.isBuiltin }).map { builtInPrefix + $0.uuid } ?? ""
        }
        return externals.map { $0.uuid }.sorted().joined(separator: "|")
    }

    static func isBuiltInOnly(_ key: String) -> Bool { key.hasPrefix(builtInPrefix) }

    static func records(for displays: [LiveDisplay]) -> [DisplayInfoRecord] {
        managedDisplays(displays).map {
            DisplayInfoRecord(uuid: $0.uuid, localizedName: $0.localizedName,
                              widthPx: $0.widthPx, heightPx: $0.heightPx,
                              originX: $0.bounds.origin.x, originY: $0.bounds.origin.y)
        }
    }

    /// Where the external monitors sit relative to the laptop screen: "left", "right", "above"
    /// or "below". Nil with no monitor, or with the lid closed.
    static func placement(of displays: [LiveDisplay]) -> String? {
        guard let builtIn = displays.first(where: { $0.isBuiltin })?.bounds else { return nil }
        let externals = displays.filter { !$0.isBuiltin }.map(\.bounds)
        guard let first = externals.first else { return nil }
        let monitors = externals.dropFirst().reduce(first) { $0.union($1) }
        // CG coordinates grow downwards.
        if monitors.maxY <= builtIn.minY + 1 { return "above" }
        if monitors.minY >= builtIn.maxY - 1 { return "below" }
        return monitors.midX < builtIn.midX ? "left" : "right"
    }
}
