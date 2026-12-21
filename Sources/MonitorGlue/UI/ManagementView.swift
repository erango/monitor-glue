import SwiftUI

struct ManagementView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var permissions: Permissions

    @State private var sets: [MonitorSetRecord] = []
    @State private var expandedSets: Set<String> = []
    @State private var expandedApps: Set<String> = []   // "setKey#bundleID"
    @State private var expandedGroups: Set<String> = []   // desk groups, by model signature
    @State private var confirmDeleteAll = false
    @AppStorage(DeskMatching.defaultsKey) private var groupDesks = true

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if sets.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(entries) { entry in
                            switch entry {
                            case .layout(let set):
                                SetCard(set: set,
                                        expandedSets: $expandedSets,
                                        expandedApps: $expandedApps,
                                        onChange: reload)
                            case .desks(let signature, let desks):
                                DeskGroupCard(signature: signature,
                                              desks: desks,
                                              currentKey: model.currentSetKey,
                                              expandedGroups: $expandedGroups,
                                              expandedSets: $expandedSets,
                                              expandedApps: $expandedApps,
                                              onChange: reload)
                            }
                        }
                    }
                    .padding(14)
                }
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
        .onAppear(perform: firstLoad)
        .onChange(of: groupDesks) { _, _ in reload() }
        .frame(minWidth: 720, minHeight: 520)
    }

    private var entries: [Entry] {
        Entry.list(sets, groupingDesks: groupDesks, currentKey: model.currentSetKey)
    }

    // MARK: Toolbar

    private var toolbar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remembered Monitors").font(.system(size: 15, weight: .semibold))
                Text(permissions.isTrusted ? "Accessibility access granted"
                                           : "Accessibility access needed")
                    .font(.system(size: 11))
                    .foregroundStyle(permissions.isTrusted ? Theme.green : Theme.orange)
            }
            Spacer()
            if !permissions.isTrusted {
                Button("Grant Access…") { permissions.requestAccess() }
                    .buttonStyle(.borderedProminent)
            }
            if !sets.isEmpty {
                Button(role: .destructive) {
                    confirmDeleteAll = true
                } label: {
                    HStack(spacing: 5) {
                        MGIcon.trash.frame(width: 13, height: 13)
                        Text("Delete All…")
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .confirmationDialog("Delete all remembered layouts?",
                            isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete Everything", role: .destructive) {
                LayoutStore.shared.deleteAll(); reload()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This forgets every saved layout and window position. This can't be undone.")
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 10) {
            Spacer()
            MonitorGlyph(lineWidth: 1.5)
                .foregroundStyle(.tertiary)
                .frame(width: 46, height: 46)
            Text("Nothing remembered yet").font(.system(size: 15, weight: .semibold))
            Text("Connect an external monitor and arrange your app windows. Monitor Glue will remember their positions automatically.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    /// Open what the user most likely came for: the desk in front of them (inside its group,
    /// if it has one), else the most recent layout, and its first app.
    private func firstLoad() {
        reload()
        let current = sets.first { $0.key == model.currentSetKey }
        guard let open = current ?? sets.first else { return }
        expandedSets.insert(open.key)
        for case .desks(let signature, let desks) in entries where desks.contains(where: { $0.key == open.key }) {
            expandedGroups.insert(signature)
        }
        if let firstApp = LayoutContents.appsGrouped(open).first {
            expandedApps.insert("\(open.key)#\(firstApp.bundleID)")
        }
    }

    private func reload() {
        sets = LayoutStore.shared.allSets()
        model.refreshStatus()
    }
}

// MARK: - Entries

/// One card in the list: a layout on its own, or every desk with the same monitor models.
private enum Entry: Identifiable {
    case layout(MonitorSetRecord)
    case desks(signature: String, [MonitorSetRecord])

    var id: String {
        switch self {
        case .layout(let set): return set.key
        case .desks(let signature, _): return "desks:" + signature
        }
    }

    /// Most recent first, as today. Layouts with the same monitor models become one group, in
    /// the place of its most recent desk; a model with a single desk keeps its plain card.
    /// Inside a group the desk in use comes first, then the most recent.
    static func list(_ sets: [MonitorSetRecord], groupingDesks: Bool, currentKey: String) -> [Entry] {
        guard groupingDesks else { return sets.map { .layout($0) } }
        var order: [String] = []
        var groups: [String: [MonitorSetRecord]] = [:]
        for set in sets {
            let group = DeskMatching.signature(of: set) ?? "layout:" + set.key
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(set)
        }
        return order.map { group in
            let members = groups[group] ?? []
            guard members.count > 1 else { return .layout(members[0]) }
            let desks = members.filter { $0.key == currentKey } + members.filter { $0.key != currentKey }
            return .desks(signature: group, desks)
        }
    }
}

// MARK: - Set card

private struct SetCard: View {
    let set: MonitorSetRecord
    @Binding var expandedSets: Set<String>
    @Binding var expandedApps: Set<String>
    let onChange: () -> Void

    private var isOpen: Bool { expandedSets.contains(set.key) }

    var body: some View {
        VStack(spacing: 0) {
            setHeader
            if isOpen {
                Divider()
                LayoutContents(set: set, indent: 0, expandedApps: $expandedApps, onChange: onChange)
            }
        }
        .cardBackground()
    }

    private var setHeader: some View {
        Button {
            toggle(&expandedSets, set.key)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.controlFill)
                    .frame(width: 32, height: 32)
                    .overlay(MonitorGlyph(showPin: false)
                        .foregroundStyle(.secondary)
                        .frame(width: 17, height: 17))
                VStack(alignment: .leading, spacing: 2) {
                    Text(set.label.isEmpty ? "Unknown displays" : set.label)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(metaLine).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Text(LayoutContents.counts(set))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                DeleteButton(icon: MGIcon.trash, help: "Forget this entire layout") {
                    LayoutStore.shared.deleteSet(key: set.key); onChange()
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var metaLine: String { LayoutContents.metaLine(set) }
}

// MARK: - Layout contents

/// The apps and windows of one layout, shared by a plain card and a desk inside a group.
private struct LayoutContents: View {
    let set: MonitorSetRecord
    /// Extra leading indent: 0 in a plain card, deeper under a desk row.
    let indent: CGFloat
    @Binding var expandedApps: Set<String>
    let onChange: () -> Void

    static func appsGrouped(_ set: MonitorSetRecord)
        -> [(bundleID: String, name: String, windows: [WindowLayout])] {
        Dictionary(grouping: set.windows, by: { $0.appBundleID })
            .map { (bundleID, wins) in
                (bundleID, wins.first?.appName ?? bundleID, wins.sorted { $0.windowIndex < $1.windowIndex })
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func counts(_ set: MonitorSetRecord) -> String {
        let apps = Set(set.windows.map(\.appBundleID)).count
        return "\(apps) app\(apps == 1 ? "" : "s") · \(set.windows.count) window\(set.windows.count == 1 ? "" : "s")"
    }

    static func metaLine(_ set: MonitorSetRecord) -> String {
        let res = set.displays.map { "\($0.widthPx) × \($0.heightPx)" }.joined(separator: "  ·  ")
        let frozen = set.frozenAt.map { "  ·  Frozen \($0.formatted(date: .abbreviated, time: .shortened))" } ?? ""
        return "\(res)  ·  Last seen \(set.lastSeen.formatted(date: .abbreviated, time: .shortened))\(frozen)"
    }

    var body: some View {
        ForEach(Self.appsGrouped(set), id: \.bundleID) { app in
            appSection(app)
        }
    }

    private func appSection(_ app: (bundleID: String, name: String, windows: [WindowLayout]))
        -> some View {
        let appKey = "\(set.key)#\(app.bundleID)"
        let open = expandedApps.contains(appKey)
        let excluded = LayoutStore.shared.isExcluded(app.bundleID)
        return VStack(spacing: 0) {
            Button {
                toggle(&expandedApps, appKey)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    AppIconTile(bundleID: app.bundleID, appName: app.name, size: 22)
                    Text(app.name).font(.system(size: 13, weight: .medium))
                    Spacer()
                    // Excluded: still remembered, but its windows are never moved. A quiet tag
                    // like "Laptop screen" - a status, not a control; the context menu toggles it.
                    if excluded {
                        Text("Not moved")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(0.06)))
                            .help("Monitor Glue remembers where this app's windows are but never moves them. Right-click to change.")
                    }
                    Text("\(app.windows.count)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    // Forgetting only sticks for an app that is closed: capture re-saves the
                    // windows of a running app seconds later.
                    DeleteButton(icon: MGIcon.trash,
                                 help: "Forget this app's saved windows in this layout (only sticks while the app is closed)") {
                        LayoutStore.shared.deleteApp(setKey: set.key, bundleID: app.bundleID); onChange()
                    }
                }
                .padding(.leading, 40 + indent).padding(.trailing, 13).padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                // One label that never changes, checked when on: the usual macOS toggle.
                Toggle("Don't Move Windows", isOn: Binding(
                    get: { excluded },
                    set: { LayoutStore.shared.setExcluded($0, for: app.bundleID); onChange() }))
                Divider()
                Button("Forget App in This Layout") {
                    LayoutStore.shared.deleteApp(setKey: set.key, bundleID: app.bundleID); onChange()
                }
            }

            if open {
                ForEach(app.windows) { win in windowRow(win) }
            }
        }
    }

    private func windowRow(_ win: WindowLayout) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "macwindow").foregroundStyle(.secondary)
            Text(win.windowTitle.isEmpty ? "Window \(win.windowIndex + 1)" : win.windowTitle)
                .font(.system(size: 12.5)).lineLimit(1)
            Spacer()
            // A monitor layout also remembers windows kept on the laptop screen; say so, or
            // their coordinates read as a spot on the monitor.
            if !DisplayInfo.isBuiltInOnly(set.key), !set.displays.contains(where: { $0.uuid == win.displayUUID }) {
                Text("Laptop screen").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Text(verbatim: "\(Int(win.x)), \(Int(win.y))  ·  \(Int(win.width))×\(Int(win.height))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
            DeleteButton(icon: MGIcon.xCircle,
                         help: "Forget this window's saved place (only sticks while the app is closed)") {
                LayoutStore.shared.deleteWindow(setKey: set.key, windowID: win.id); onChange()
            }
        }
        .padding(.leading, 72 + indent).padding(.trailing, 13).padding(.vertical, 5)
    }
}

/// Expand or collapse a row, keyed by its id.
private func toggle(_ set: inout Set<String>, _ key: String) {
    withAnimation(.easeInOut(duration: 0.15)) {
        if set.contains(key) { set.remove(key) } else { set.insert(key) }
    }
}

private extension View {
    func cardBackground() -> some View {
        background(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(Theme.hairline.opacity(0.6)))
        .shadow(color: .black.opacity(0.07), radius: 2.5, y: 1)
    }
}

// MARK: - Desk group

/// Every desk with the same monitor models, for people who sit at a different desk each day.
/// Each desk is still its own layout; the group only says they are the same monitors, which
/// desk is the one in use, and how to tell the others apart.
private struct DeskGroupCard: View {
    let signature: String
    /// The desk in use first, then the most recent.
    let desks: [MonitorSetRecord]
    let currentKey: String
    @Binding var expandedGroups: Set<String>
    @Binding var expandedSets: Set<String>
    @Binding var expandedApps: Set<String>
    let onChange: () -> Void

    @State private var confirmForget = false
    @State private var renaming: String?
    @State private var draftName = ""
    @FocusState private var nameFieldFocused: Bool

    private var isOpen: Bool { expandedGroups.contains(signature) }
    private var latest: MonitorSetRecord {
        desks.max { $0.lastSeen < $1.lastSeen } ?? desks[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isOpen {
                Divider()
                Label("Each desk keeps its own layout. A desk you haven’t used before starts from the last one you used.",
                      systemImage: "info.circle")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 53).padding(.trailing, 13).padding(.vertical, 8)
                ForEach(desks) { desk in deskRow(desk) }
            }
        }
        .cardBackground()
        .confirmationDialog("Forget all \(desks.count) desks with \(latest.label)?",
                            isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget \(desks.count) Desks", role: .destructive) {
                LayoutStore.shared.deleteSets(keys: desks.map(\.key)); onChange()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This forgets the saved window positions at every one of these desks. This can't be undone.")
        }
    }

    private var header: some View {
        Button {
            toggle(&expandedGroups, signature)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Theme.controlFill)
                    .frame(width: 32, height: 32)
                    .overlay(StackedMonitorGlyph()
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .offset(x: -1, y: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(latest.label).font(.system(size: 13.5, weight: .semibold))
                    Text(LayoutContents.metaLine(latest)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(desks.count) desks").font(.system(size: 11.5)).foregroundStyle(.secondary)
                DeleteButton(icon: MGIcon.trash, help: "Forget every desk with these monitors") {
                    confirmForget = true
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func deskRow(_ desk: MonitorSetRecord) -> some View {
        let open = expandedSets.contains(desk.key)
        let inUse = desk.key == currentKey
        return VStack(spacing: 0) {
            Divider().padding(.leading, 40)
            Button {
                toggle(&expandedSets, desk.key)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(inUse ? Theme.accent.opacity(0.14) : Theme.controlFill)
                        .frame(width: 26, height: 26)
                        .overlay(MonitorGlyph(showPin: false)
                            .foregroundStyle(inUse ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                            .frame(width: 15, height: 15))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 7) {
                            if renaming == desk.key {
                                TextField("Desk name", text: $draftName)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 13))
                                    .frame(maxWidth: 220)
                                    .focused($nameFieldFocused)
                                    .onSubmit { commitRename() }
                                    .onExitCommand { renaming = nil }
                                    // Clicking away keeps what was typed, as in Finder.
                                    .onChange(of: nameFieldFocused) { _, focused in
                                        if !focused { commitRename() }
                                    }
                            } else {
                                Text(Self.title(desk, inUse: inUse))
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            if inUse {
                                Text("In use")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 7).padding(.vertical, 1)
                                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                            }
                        }
                        let detail = Self.detail(desk, inUse: inUse)
                        if !detail.isEmpty {
                            Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(LayoutContents.counts(desk)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    DeleteButton(icon: MGIcon.trash, help: "Forget this desk's saved windows") {
                        LayoutStore.shared.deleteSet(key: desk.key); onChange()
                    }
                }
                .padding(.leading, 40).padding(.trailing, 13).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Rename Desk…") { startRename(desk) }
                Divider()
                Button("Forget This Desk") {
                    LayoutStore.shared.deleteSet(key: desk.key); onChange()
                }
            }

            if open {
                LayoutContents(set: desk, indent: 32, expandedApps: $expandedApps, onChange: onChange)
                    .padding(.bottom, 4)
            }
        }
    }

    // MARK: Rename

    private func startRename(_ desk: MonitorSetRecord) {
        draftName = desk.name ?? ""
        renaming = desk.key
        DispatchQueue.main.async { nameFieldFocused = true }
    }

    private func commitRename() {
        guard let key = renaming else { return }
        renaming = nil
        LayoutStore.shared.rename(setKey: key, to: draftName)
        onChange()
    }

    // MARK: Telling desks apart

    /// Its name if the user gave one, "This desk" for the one in use, else the day it was last
    /// used - which is how a hot-desker remembers a desk.
    static func title(_ desk: MonitorSetRecord, inUse: Bool) -> String {
        if let name = desk.name { return name }
        return inUse ? "This desk" : day(desk.lastSeen)
    }

    /// Where the monitor stood, and (for a desk not in use) when it was last used, without
    /// repeating the day the title already shows.
    static func detail(_ desk: MonitorSetRecord, inUse: Bool) -> String {
        var parts: [String] = []
        if desk.isFrozen { parts.append("frozen") }
        if let placement = placementText(desk) { parts.append(placement) }
        if !inUse {
            let time = desk.lastSeen.formatted(date: .omitted, time: .shortened)
            parts.append(desk.name == nil ? "last seen \(time)" : "last seen \(day(desk.lastSeen).lowercasedIfRelative), \(time)")
        }
        return parts.joined(separator: "  ·  ")
    }

    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let thisYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(thisYear ? .dateTime.weekday(.wide).day().month(.abbreviated)
                                       : .dateTime.day().month(.abbreviated).year())
    }

    static func placementText(_ desk: MonitorSetRecord) -> String? {
        let noun = desk.displays.count == 1 ? "Monitor" : "Monitors"
        switch desk.placement {
        case "left": return "\(noun) left of the laptop"
        case "right": return "\(noun) right of the laptop"
        case "above": return "\(noun) above the laptop"
        case "below": return "\(noun) below the laptop"
        default: return nil
        }
    }
}

private extension String {
    /// "Today" → "today" mid-sentence; a weekday or date keeps its capital.
    var lowercasedIfRelative: String {
        self == "Today" || self == "Yesterday" ? lowercased() : self
    }
}

/// Two monitors, one behind the other: the tile of a group of desks.
private struct StackedMonitorGlyph: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height) / 24
            // The front monitor's screen, grown a little, cut out of the one behind it.
            let screen = CGRect(x: 2.6 * s, y: 3.4 * s, width: 18.8 * s, height: 13 * s).insetBy(dx: -1.6 * s, dy: -1.6 * s)
            ZStack {
                MonitorGlyph(showPin: false)
                    .opacity(0.5)
                    .offset(x: 3.4 * s, y: -3.4 * s)
                    .mask {
                        ZStack {
                            Rectangle().padding(-6 * s)
                            RoundedRectangle(cornerRadius: 3 * s, style: .continuous)
                                .frame(width: screen.width, height: screen.height)
                                .position(x: screen.midX, y: screen.midY)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    }
                MonitorGlyph(showPin: false)
            }
        }
    }
}

/// Tertiary→red delete affordance used at every level of the tree.
private struct DeleteButton: View {
    let icon: SVGIcon
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            icon
                .frame(width: 14, height: 14)
                .foregroundStyle(hovering ? Theme.red : Color.secondary.opacity(0.6))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}
