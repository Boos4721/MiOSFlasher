import Foundation

/// W4 输入注入：把「滚轮上/下、确认、返回」等车把按键事件注入主题 VM 输入路径。
///
/// NTM 主题字节码本身没有专用按键寄存器；宿主通过 (1) 事件计数寄存器
/// `EXT_INPUT_*`（新增）与 (2) 既有语义寄存器（设置行/编辑、来电接通/挂断、
/// 音量脉冲、DOCK 光标）把按键落到主题上。App 端把事件翻译成这两部分：
///   - 设置页：滚轮上/下移动行，编辑中调整当前行数值，确认切换编辑态，
///     返回退出编辑/回到仪表；
///   - 来电响铃（EXT285=1）：滚轮下接听 → 通话中；滚轮上拒接 → 空闲；
///   - 通话中（EXT285=2）：确认挂断 → 空闲；滚轮上/下调音量（EXT137 HUD）；
///   - 音乐页：滚轮上/下切歌（进度回退/前进 15 秒），确认播放/暂停；
///   - 主题探测底栏（`dockEntries`）：滚轮上/下移动底栏光标（循环），
///     确认打开光标所在页面，返回回到仪表；画布左右滑动复用同一路径
///     （滑动 = 滚轮事件移动光标，松手 = 确认事件打开页面）；
///   - 无探测底栏（旧状态）：确认打开设置页，返回回仪表；
///   - 声音/电量页滚轮上/下同样发音量脉冲（与主题音量 HUD 一致）。
public enum SimulatorInputEvent: String, CaseIterable, Codable, Sendable, Identifiable {
    case wheelUp = "wheel_up"
    case wheelDown = "wheel_down"
    case confirm = "confirm"
    case back = "back"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .wheelUp: return "滚轮上"
        case .wheelDown: return "滚轮下"
        case .confirm: return "确认"
        case .back: return "返回"
        }
    }

    public var systemImage: String {
        switch self {
        case .wheelUp: return "chevron.up.circle.fill"
        case .wheelDown: return "chevron.down.circle.fill"
        case .confirm: return "checkmark.circle.fill"
        case .back: return "arrow.uturn.backward.circle.fill"
        }
    }

    /// Event codes written into the VM's `opts.input` table so themes can also
    /// read them via EXT_INPUT_EVENT / EXT_INPUT_COUNT / EXT_INPUT_LAST.
    public var code: Int {
        switch self {
        case .wheelUp: return 1
        case .wheelDown: return 2
        case .confirm: return 3
        case .back: return 4
        }
    }
}

/// Outcome of injecting one key event: the new simulator state plus what the
/// host did (for UI feedback / log).
public struct SimulatorInputOutcome: Equatable, Sendable {
    public let state: ThemeSimulatorState
    public let handled: Bool
    public let actionSummary: String

    public init(state: ThemeSimulatorState, handled: Bool, actionSummary: String) {
        self.state = state
        self.handled = handled
        self.actionSummary = actionSummary
    }
}

/// Pure input -> state translation (host-side key semantics).
public enum SimulatorInputInjector {
    /// Canvas horizontal swipe → wheel event used for dock cursor movement.
    /// Swipe left (direction < 0) = next entry (wheel down); swipe right = previous.
    public static func dockSwipeEvent(direction: Int) -> SimulatorInputEvent {
        direction > 0 ? .wheelUp : .wheelDown
    }

    /// Volume pulse helper: increments the EXT137 trigger counter and direction.
    public static func pulseVolume(_ state: inout ThemeSimulatorState, direction: Int) {
        state.volumeDirection = direction == 0 ? 0 : 1
        state.volumeTrigger += 1
        if direction == 0 {
            state.volumePercent = max(0, state.volumePercent - 5)
        } else {
            state.volumePercent = min(100, state.volumePercent + 5)
        }
    }

    public static func inject(_ event: SimulatorInputEvent,
                              into inputState: ThemeSimulatorState) -> SimulatorInputOutcome {
        var state = inputState
        let page = state.effectiveDockPage
        let contact = state.callContact.isEmpty ? PreviewTour.callContact : state.callContact

        // 1) Call popup semantics take priority (mirrors EVA MAGI hints).
        if state.callState == 1 || (page == .phone && state.callState == 1) {
            switch event {
            case .wheelDown:
                state.callState = 2
                state.incomingCall = true
                state.callContact = contact
                state.callElapsedSeconds = 0
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "接听来电 → 通话中")
            case .wheelUp:
                state.callState = 0
                state.incomingCall = false
                state.callContact = ""
                state.callElapsedSeconds = 0
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "拒接来电 → 空闲")
            default:
                break
            }
        }
        if state.callState == 2 {
            switch event {
            case .confirm:
                state.callState = 0
                state.incomingCall = false
                state.callContact = ""
                state.callElapsedSeconds = 0
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "挂断通话 → 空闲")
            case .wheelUp:
                pulseVolume(&state, direction: 1)
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "通话音量 +")
            case .wheelDown:
                pulseVolume(&state, direction: 0)
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "通话音量 -")
            case .back:
                state.callState = 0
                state.incomingCall = false
                state.callContact = ""
                state.callElapsedSeconds = 0
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "结束通话 → 空闲")
            }
        }

        // 2) Settings page semantics.
        if page == .settings {
            switch event {
            case .wheelUp:
                if state.settings.editing {
                    state.cycleCurrentSettingsValue(by: -1)
                    return SimulatorInputOutcome(state: state, handled: true,
                                                 actionSummary: "编辑中滚轮上：上一值")
                }
                state.settings.moveRow(by: -1)
                return SimulatorInputOutcome(state: state, handled: true,
                                             actionSummary: "设置行上移 → 第 \(state.settings.globalRow + 1) 行")
            case .wheelDown:
                if state.settings.editing {
                    state.cycleCurrentSettingsValue(by: 1)
                    return SimulatorInputOutcome(state: state, handled: true,
                                                 actionSummary: "编辑中滚轮下：下一值")
                }
                state.settings.moveRow(by: 1)
                return SimulatorInputOutcome(state: state, handled: true,
                                             actionSummary: "设置行下移 → 第 \(state.settings.globalRow + 1) 行")
            case .confirm:
                if state.settings.editing {
                    state.settings.toggleEditing()
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "确认当前值，退出编辑")
                }
                let row = state.settings.globalRow
                let title = state.settings.currentDefinition?.title ?? "第 \(row + 1) 行"
                if state.settings.currentOptionCount > 1 {
                    state.settings.toggleEditing()
                    // Confirm entering edit is the EXT_SET_EDIT rising edge
                    // themes piggyback on (e.g. accent stepping).
                    state.sendSettingsEditPulse()
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "进入编辑：\(title)")
                }
                // Single-option action row: pulse one cycle.
                state.cycleCurrentSettingsValue(by: 1)
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "执行：\(title)")
            case .back:
                if state.settings.editing {
                    state.settings.toggleEditing()
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "退出编辑")
                }
                state.returnToCockpit()
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "返回仪表")
            }
        }

        // 3) Music page semantics.
        if page == .music {
            switch event {
            case .confirm:
                state.musicPlaying.toggle()
                return SimulatorInputOutcome(state: state, handled: true,
                                             actionSummary: state.musicPlaying ? "音乐播放" : "音乐暂停")
            case .wheelUp:
                pulseVolume(&state, direction: 1)
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "音量 +（HUD）")
            case .wheelDown:
                pulseVolume(&state, direction: 0)
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "音量 -（HUD）")
            case .back:
                state.returnToCockpit()
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "返回仪表")
            }
        }

        // 4) Probed theme dock semantics (single input path for dock + key panel).
        if !state.dockEntries.isEmpty {
            switch event {
            case .wheelUp:
                state.moveDockCursor(by: -1)
                let title = state.dockCursorEntry?.title ?? ""
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "底栏光标 ← \(title)")
            case .wheelDown:
                state.moveDockCursor(by: 1)
                let title = state.dockCursorEntry?.title ?? ""
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "底栏光标 → \(title)")
            case .confirm:
                if let entry = state.dockCursorEntry, !entry.isHome {
                    state.openDockEntry(id: entry.id)
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "打开\(entry.title)")
                }
                if page != .home || state.naviMode {
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "确认")
                }
                return SimulatorInputOutcome(state: state, handled: false, actionSummary: "已在仪表页")
            case .back:
                if page != .home || state.naviMode || state.activeDockEntryID != nil {
                    state.returnToCockpit()
                    return SimulatorInputOutcome(state: state, handled: true, actionSummary: "返回仪表")
                }
                return SimulatorInputOutcome(state: state, handled: false, actionSummary: "已在仪表页")
            }
        }

        // 5) Legacy generic page semantics (no probed dock entries yet).
        switch event {
        case .confirm:
            if page == .home {
                state.dockPage = .settings
                state.menuPopT = 0
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "打开设置页")
            }
            return SimulatorInputOutcome(state: state, handled: true, actionSummary: "确认")
        case .back:
            if page != .home || state.naviMode {
                state.returnToCockpit()
                return SimulatorInputOutcome(state: state, handled: true, actionSummary: "返回仪表")
            }
            return SimulatorInputOutcome(state: state, handled: false, actionSummary: "已在仪表页")
        case .wheelUp:
            pulseVolume(&state, direction: 1)
            return SimulatorInputOutcome(state: state, handled: true, actionSummary: "音量 +（HUD）")
        case .wheelDown:
            pulseVolume(&state, direction: 0)
            return SimulatorInputOutcome(state: state, handled: true, actionSummary: "音量 -（HUD）")
        }
    }
}
