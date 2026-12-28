import Foundation
import MiOSFlasherCore

/// 智能续航 v2 面板动作（build76）：16869 0x40 查询 / 0x41 写入容量与重置学习。
@MainActor
extension AppModel {
    /// 输入框 Ah 文本 → deci-Ah；非法返回 nil。
    var smartRangeInputDah: Int? {
        let text = smartRangeAhInput.trimmingCharacters(in: .whitespaces)
        guard let ah = Double(text), ah.isFinite else { return nil }
        let dah = Int((ah * 10).rounded())
        return (100...2500).contains(dah) ? dah : nil
    }

    func querySmartRange() { runSmartRange(action: "查询智能续航状态") { try $0.smartRangeStatus() } }

    func saveSmartRange() {
        guard let dah = smartRangeInputDah else {
            smartRangeMessage = "电池容量需在 10.0 ~ 250.0 Ah 之间（如 57 或 140）"
            return
        }
        runSmartRange(action: "写入智能续航容量") { try $0.configureSmartRange(capacityDah: dah, reset: false) }
    }

    func resetSmartRange() {
        let dah = smartRangeStatus?.capacityDah ?? smartRangeInputDah ?? 0
        guard (100...2500).contains(dah) else {
            smartRangeMessage = "先查询状态或填写 10.0 ~ 250.0 Ah 容量，再重置学习数据"
            return
        }
        runSmartRange(action: "重置智能续航学习数据") { try $0.configureSmartRange(capacityDah: dah, reset: true) }
    }

    func disableSmartRange() {
        runSmartRange(action: "关闭智能续航") { try $0.configureSmartRange(capacityDah: 0, reset: false) }
    }

    private func runSmartRange(action: String,
                               _ work: @escaping @Sendable (MthClient) throws -> MthClient.SmartRangeStatus) {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !smartRangeBusy, !themeBusy else {
            if host.isEmpty { smartRangeMessage = "请先在卡片 2 连接车机并确认 Wi-Fi IP" }
            return
        }
        guard beginOperation(.theme) else {
            smartRangeMessage = rejectOperation(.theme, action: action)
            return
        }
        smartRangeBusy = true
        smartRangeMessage = "\(action)中（16869）..."
        Task {
            let outcome: Result<MthClient.SmartRangeStatus, FailureMessage> =
                await Task.detached(priority: .userInitiated) {
                    do {
                        let client = try self.makeThemeClient(host: host)
                        defer { client.close() }
                        return .success(try work(client))
                    } catch {
                        return .failure(FailureMessage(
                            message: FriendlyError.message(for: error, context: action)))
                    }
                }.value
            self.smartRangeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let status):
                self.smartRangeStatus = status
                self.smartRangeUnsupported = false
                if status.capacityDah >= 100 {
                    let ah = status.capacityDah % 10 == 0
                        ? String(status.capacityDah / 10)
                        : String(format: "%.1f", Double(status.capacityDah) / 10)
                    self.smartRangeAhInput = ah
                    UserDefaults.standard.set(ah, forKey: "last_smart_range_ah")
                }
                self.smartRangeMessage = Self.smartRangeText(status)
                self.log("[16869] 智能续航: \(status.capacityDah) dAh seq=\(status.seq)")
            case .failure(let failure):
                if failure.message.contains("不支持") || failure.message.contains("status=1")
                    || failure.message.contains("状态 1") {
                    self.smartRangeUnsupported = true
                    self.smartRangeMessage = "当前车机固件暂不支持智能续航 v2 (0x40/0x41)，请先在卡片 3 刷入 v\(FirmwareCatalog.bundledVersion) 固件"
                } else {
                    self.smartRangeMessage = "\(action)失败: \(failure.message)"
                }
                self.log("[ERR] \(action)失败: \(failure.message)")
            }
        }
    }

    nonisolated static func smartRangeText(_ s: MthClient.SmartRangeStatus) -> String {
        let source = s.isProxyPv ? "功率÷实时总压 (P/V)"
            : s.isLiveCurrOk ? "BMS 实测总电流 (0x3E)"
            : s.isLiveVoltOk ? "DIS 实时总压在线（待骑行锁定电流源）"
            : "等待 DIS 实时电流/总压握手"
        let temp = s.isTempValid ? "\(s.ambientTempC)°C（低温权重 \(s.coldWeightPct)%）"
            : "未同步蓝牙天气 (ALL 综合通道)"
        guard s.isEnabled else {
            return String(format: "当前状态: 未启用（使用原厂续航 %.1f km）\n采样通道: %@ | 环境温度: %@",
                          Double(s.stockRangeDkm) / 10, source, temp)
        }
        let state = (s.state >= 2 ? "已收敛稳态" : "初始收敛中") + (s.isCharging ? " · 充电中" : "")
        let q = Double(s.qEff01mAh) / 10
        let qText = s.liveVoltCv >= 2500
            ? String(format: "%.1f mAh/km（按 %.2fV 折算 ≈ %.1f Wh/km）",
                     q, Double(s.liveVoltCv) / 100, q * Double(s.liveVoltCv) / 100 / 1000)
            : String(format: "%.1f mAh/km", q)
        return String(format: """
            状态: 已启用 [%@] | 标称 %.1f Ah -> 当前温区净可用 %.1f Ah（截止底线 %.2f%%）
            预计满电: %.1f km | 当前智能续航: %.1f km（物理目标 %.1f km | 原厂 %.1f km）
            长期电耗: %@
            采样源: %@ | 温度: %@
            学习成熟度: %.1f / 120.0 km | 累计智能续航里程: %d km (seq=%d)
            """, state, Double(s.capacityDah) / 10, Double(s.cEffDah) / 10,
            Double(s.reservePctX4) / 4, Double(s.fullRangeDkm) / 10,
            Double(s.dispRangeDkm) / 10, Double(s.targetRangeDkm) / 10,
            Double(s.stockRangeDkm) / 10, qText, source, temp,
            Double(s.learnedMaturityDkm) / 10, s.lifetimeKm, s.seq)
    }
}
