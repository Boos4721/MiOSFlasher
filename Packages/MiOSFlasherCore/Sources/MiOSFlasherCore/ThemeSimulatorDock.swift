import Foundation

/// NTM program IDs used by the simulator dock probe (mirrors `vm.js` NTM constants).
public enum ThemeDockProgram {
    public static let boot = 0
    public static let cockpit = 1
    public static let leftMenu = 2
    public static let modalPower = 3
    public static let modalMusic = 4
    public static let modalTrip = 5
    public static let modalMessage = 6
    public static let modalNavigation = 7
    public static let charge = 8
    public static let modalSettings = 9
    public static let popup = 10

    public static let popupFlag: UInt32 = 1024

    /// Programs that are not dock modal pages.
    public static let nonDockPrograms: Set<Int> = [boot, cockpit, leftMenu, charge, popup]

    /// ABI canonical dock order documented by `NR_DOCK_CURSOR`
    /// (0=MSG, 1=NAVI, 2=PWR, 3=MUSIC, 4=TRIP, 5=SET).
    public static let canonicalModalOrder: [Int] = [
        modalMessage, modalNavigation, modalPower, modalMusic, modalTrip, modalSettings
    ]

    public static func isModalProgram(_ program: Int) -> Bool {
        program >= 0 && !nonDockPrograms.contains(program)
    }

    /// Semantic Chinese label used when the theme package provides no label.
    public static func defaultLabel(for program: Int) -> String {
        switch program {
        case modalMessage: return "消息"
        case modalNavigation: return "导航"
        case modalPower: return "电量"
        case modalMusic: return "音乐"
        case modalTrip: return "行程"
        case modalSettings: return "设置"
        default: return "程序 \(program)"
        }
    }

    public static func kind(for program: Int) -> ThemeSimulatorDockPage {
        switch program {
        case modalMessage: return .messages
        case modalNavigation: return .navigation
        case modalPower: return .battery
        case modalMusic: return .music
        case modalTrip: return .trip
        case modalSettings: return .settings
        default: return .custom
        }
    }
}

/// One probed bottom-dock entry (home/cockpit entry + theme modal pages).
public struct ThemeSimulatorDockEntry: Equatable, Sendable, Identifiable, Codable {
    public let id: String
    public let kind: ThemeSimulatorDockPage
    public let title: String
    /// Modal program launched by `opts.modal`; nil for cockpit/home and call popup.
    public let program: Int?
    /// `NR_DOCK_CURSOR` slot index reported to the theme.
    public let slot: Int

    public init(id: String,
                kind: ThemeSimulatorDockPage,
                title: String,
                program: Int?,
                slot: Int) {
        self.id = id
        self.kind = kind
        self.title = title
        self.program = program
        self.slot = slot
    }

    public static let homeID = "home"

    /// Home owns no NR_DOCK_CURSOR slot (-1 sentinel): selecting it only
    /// closes the modal back to the cockpit and must never shift the
    /// theme-reported cursor (build36 home-cursor fix).
    public static func home(slot: Int = -1) -> ThemeSimulatorDockEntry {
        ThemeSimulatorDockEntry(id: homeID, kind: .home, title: "仪表", program: nil, slot: slot)
    }

    public var isHome: Bool { id == ThemeSimulatorDockEntry.homeID || kind == .home }

    public var systemImage: String {
        switch kind {
        case .home: return "speedometer"
        case .messages: return "message.fill"
        case .navigation: return "location.north.fill"
        case .music: return "music.note"
        case .settings: return "gearshape.fill"
        case .battery: return "bolt.fill"
        case .phone: return "phone.fill"
        case .trip: return "map.fill"
        case .custom: return "square.grid.2x2.fill"
        }
    }
}

/// Result of probing the loaded NTM package's program table/flags.
public struct ThemeSimulatorDockProbeResult: Equatable, Sendable {
    /// Home entry first, then present modal pages in the theme's dock order.
    public let entries: [ThemeSimulatorDockEntry]
    /// `PROG_POPUP` present and `FLAG_HAS_POPUP` set.
    public let hasCallPopupPage: Bool

    public init(entries: [ThemeSimulatorDockEntry], hasCallPopupPage: Bool) {
        self.entries = entries
        self.hasCallPopupPage = hasCallPopupPage
    }

    public var modalEntries: [ThemeSimulatorDockEntry] {
        entries.filter { !$0.isHome }
    }
}

public enum ThemeSimulatorDockProbe {
    /// Build dock entries from a theme package probe.
    ///
    /// - `programs`: program IDs present in the NTM program table.
    /// - `flags`: NTM header flags.
    /// - `probedOrder`: modal program IDs in the theme's own dock slot order,
    ///   optionally discovered from package dock label draws (`[]` = unknown).
    /// - `labels`: optional Chinese dock labels discovered from the package.
    public static func probe(programs: Set<Int>,
                             flags: UInt32,
                             probedOrder: [Int] = [],
                             labels: [Int: String] = [:]) -> ThemeSimulatorDockProbeResult {
        let presentModals = Set(programs.filter { ThemeDockProgram.isModalProgram($0) })
        guard !presentModals.isEmpty else {
            return ThemeSimulatorDockProbeResult(entries: [.home()], hasCallPopupPage: false)
        }

        var order: [Int] = []
        var slots: [Int: Int] = [:]
        var seen: Set<Int> = []
        let trimmedProbe = probedOrder.filter { presentModals.contains($0) }
        for (slot, program) in trimmedProbe.enumerated() where !seen.contains(program) {
            order.append(program)
            slots[program] = slot
            seen.insert(program)
        }
        var nextSlot = order.count
        for program in ThemeDockProgram.canonicalModalOrder where presentModals.contains(program) && !seen.contains(program) {
            order.append(program)
            slots[program] = nextSlot
            nextSlot += 1
            seen.insert(program)
        }
        for program in presentModals.sorted() where !seen.contains(program) {
            order.append(program)
            slots[program] = nextSlot
            nextSlot += 1
            seen.insert(program)
        }

        var entries: [ThemeSimulatorDockEntry] = [.home()]
        for program in order {
            let label = labels[program]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (label?.isEmpty == false) ? label! : ThemeDockProgram.defaultLabel(for: program)
            entries.append(ThemeSimulatorDockEntry(id: "program:\(program)",
                                                   kind: ThemeDockProgram.kind(for: program),
                                                   title: title,
                                                   program: program,
                                                   slot: slots[program] ?? 0))
        }
        let hasCall = programs.contains(ThemeDockProgram.popup)
            && (flags & ThemeDockProgram.popupFlag) != 0
        return ThemeSimulatorDockProbeResult(entries: entries, hasCallPopupPage: hasCall)
    }
}

extension ThemeSimulatorState {
    /// Cursor entry (wraps around the probed list); nil for legacy states.
    public var dockCursorEntry: ThemeSimulatorDockEntry? {
        guard !dockEntries.isEmpty else { return nil }
        let count = dockEntries.count
        let index = ((dockCursor % count) + count) % count
        return dockEntries[index]
    }

    public var activeDockEntry: ThemeSimulatorDockEntry? {
        guard let id = activeDockEntryID else { return nil }
        return dockEntries.first { $0.id == id }
    }

    /// Entry highlighted in the dock bar: open page, else cursor selection.
    public var selectedDockEntryID: String? {
        activeDockEntryID ?? dockCursorEntry?.id
    }

    /// Replace the dock model from a probed layout, resetting to cockpit.
    public mutating func applyDockLayout(_ result: ThemeSimulatorDockProbeResult) {
        dockEntries = result.entries
        hasCallPopupPage = result.hasCallPopupPage
        resetDockCursorToFirstModal()
        activeDockEntryID = nil
        dockPage = .home
        naviMode = false
        menuPopT = 0
    }

    /// Park the cursor on the first modal entry (home owns no cursor slot).
    public mutating func resetDockCursorToFirstModal() {
        dockCursor = dockEntries.firstIndex { !$0.isHome } ?? 0
    }

    /// NR_DOCK_CURSOR value reported to the theme: the open page slot,
    /// else the modal cursor slot. The home entry never contributes a slot,
    /// so returning to the cockpit cannot shift the cursor onto another page.
    public var reportedDockSlot: Int {
        if let active = activeDockEntry, !active.isHome { return active.slot }
        if let cursor = dockCursorEntry, !cursor.isHome { return cursor.slot }
        return dockEntries.first { !$0.isHome }?.slot ?? 0
    }

    /// Move the dock cursor with wrap-around over modal entries only;
    /// the wheel never lands on the home entry.
    public mutating func moveDockCursor(by delta: Int) {
        let modalIndices = dockEntries.indices.filter { !dockEntries[$0].isHome }
        guard !modalIndices.isEmpty else { return }
        let current = modalIndices.firstIndex(of: dockCursor) ?? 0
        let count = modalIndices.count
        let next = ((current + delta) % count + count) % count
        dockCursor = modalIndices[next]
    }

    /// Open a probed dock entry. Returns true when a modal page was opened.
    @discardableResult
    public mutating func openDockEntry(id: String) -> Bool {
        guard let index = dockEntries.firstIndex(where: { $0.id == id }) else { return false }
        let entry = dockEntries[index]
        if entry.isHome {
            returnToCockpit()
            return false
        }
        dockCursor = index
        activeDockEntryID = entry.id
        dockPage = entry.kind
        naviMode = (entry.kind == .navigation)
        menuPopT = 0
        if entry.kind == .phone && callContact.isEmpty {
            callContact = PreviewTour.callContact
        }
        return true
    }

    /// Return to the cockpit/home entry. The modal cursor is preserved:
    /// home owns no cursor slot, so the theme cursor stays on the last
    /// modal entry instead of jumping to another page.
    public mutating func returnToCockpit() {
        activeDockEntryID = nil
        dockPage = .home
        naviMode = false
        menuPopT = 0
    }
}
