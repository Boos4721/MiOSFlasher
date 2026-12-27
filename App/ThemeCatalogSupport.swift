import Foundation
import MiOSFlasherCore

/// 车机主题目录/清理/批量导入删除/上传入口/开模拟器（自 AppModel.swift 纯移动拆分，行为不变）。
@MainActor
extension AppModel {
    // MARK: - Themes

    /// 打开主题通道：与 Android `ThemeUploadClient.openSession(ctx, host, false)` 一致 ——UDP 16869 优先、TCP 16869 兜底。
    nonisolated private func openThemeChannel(host: String, probeTimeout: TimeInterval = 0.6) throws -> RpcChannel {
        let udp = UdpRpcChannel(host: host, attempts: 2)
        do {
            try udp.open(timeout: 2.0)
            _ = try MthClient(channel: udp).hello(timeout: probeTimeout)
            log("主题通道: UDP 16869 已连通")
            return udp
        } catch {
            udp.close()
            log("UDP 16869 不可用（\(error.localizedDescription)），改用 TCP 16869...")
        }
        let tcp = TcpRpcChannel(host: host)
        do {
            try tcp.open(timeout: 2.5)
            _ = try MthClient(channel: tcp).hello(timeout: 3.0)
            log("主题通道: TCP 16869 已连通")
            return tcp
        } catch {
            tcp.close()
            throw NinebotError.transport("连接车机 \(host):16869 失败（UDP/TCP 均无响应）。若刚刷完固件，请先在卡片 2 重新读取 Wi-Fi 参数并测试连通。")
        }
    }

    /// 每个会话都带 `channelFactory`：上传中途断链时重开通道并从已确认偏移续传，而不是像旧版那样在 52.1% 处直接失败。
    nonisolated func makeThemeClient(host: String) throws -> MthClient {
        let client = MthClient(channel: try openThemeChannel(host: host))
        client.channelFactory = { [weak self] in
            guard let self else { throw NinebotError.transport("会话已结束，无法重连") }
            return try self.openThemeChannel(host: host)
        }
        return client
    }

    func refreshCatalog() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "查询主题目录")
            self.themeFailed = true
            self.themeStage = "主题查询失败: \(reason)"
            return
        }
        themeBusy = true
        themeFailed = false
        themeStage = "主题传输状态: 正在查询 /data/mios 目录..."
        Task {
            let outcome: Result<(MthClient.Catalog, MthClient.FsStat?), FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let catalog = try client.catalog()
                    let stat = try? client.fsStat()
                    client.close()
                    return .success((catalog, stat))
                } catch {
                    return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "读取车机主题目录")))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let (catalog, stat)):
                self.catalog = catalog
                self.dataStat = stat
                self.dataStatUnsupported = stat == nil
                let activeLabel = catalog.activeSlot == MthClient.builtinSlot ? "内置" : "#\(catalog.activeSlot)"
                self.themeStage = "主题传输状态: 目录刷新完成 (seq=\(catalog.seq), 激活槽位 \(activeLabel))"
                self.log("目录刷新: 激活=\(catalog.activeSlot) seq=\(catalog.seq) 上限=\(catalog.maxThemeBytes) B")
            case .failure(let failure):
                self.themeFailed = true
                self.themeProgress = 0
                self.themeStage = "主题查询失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }


    /// 一键清理 /data/mios 残留（旧 A/B 主题与 stage.tmp，FS_STAT cleanOrphans）。
    func cleanDataOrphans() {
        let host = tftIP.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty, !themeBusy else { return }
        guard beginOperation(.theme) else {
            let reason = rejectOperation(.theme, action: "清理 /data 残留")
            self.themeFailed = true
            self.themeStage = "清理残留失败: \(reason)"
            return
        }
        themeBusy = true
        themeFailed = false
        themeStage = "正在扫描并清理 /data/mios 旧残留与临时文件..."
        Task {
            let outcome: Result<MthClient.FsStat, FailureMessage> = await Task.detached(priority: .userInitiated) {
                do {
                    let client = try self.makeThemeClient(host: host)
                    let stat = try client.fsStat(cleanOrphans: true)
                    client.close()
                    return .success(stat)
                } catch {
                    return .failure(FailureMessage(message: FriendlyError.message(for: error, context: "清理车机孤儿文件")))
                }
            }.value
            self.themeBusy = false
            self.endOperation(.theme)
            switch outcome {
            case .success(let stat):
                self.dataStat = stat
                self.dataStatUnsupported = false
                if stat.reclaimedFiles > 0 {
                    self.themeStage = "已清理 \(stat.reclaimedFiles) 个残留文件，释放 \(FileSizeText.format(stat.reclaimedBytes))"
                } else {
                    self.themeStage = "/data/mios 当前无残留临时文件"
                }
                self.log("清理 /data 残留: \(stat.reclaimedFiles) 个文件, \(stat.reclaimedBytes) B")
                self.refreshCatalog()
            case .failure(let failure):
                self.themeFailed = true
                self.themeStage = "清理残留失败: \(failure.message)"
                self.log("[ERR] \(failure.message)")
            }
        }
    }

    func pickThemeFile(url: URL) {
        guard !url.hasDirectoryPath else {
            let message = "选到的是文件夹，请选择 .ntm 主题文件"
            log("[ERR] \(message)")
            notice = message
            return
        }
        let maxBytes = AppModel.maxThemeImportBytes
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                AppModel.importThemeFile(from: url)
            }.value
            switch outcome {
            case .success(let result):
                self.importedThemeData = result.data
                self.importedThemeName = result.name
                self.importedThemePath = result.entry?.path
                if let entry = result.entry {
                    self.replaceLocalThemeFile(entry)
                }
                let validationText: String
                if let info = result.validation.packageInfo {
                    validationText = "校验通过 · \(info.displayLabel)"
                } else {
                    validationText = "校验无效: \(result.validation.failureReason ?? "未知原因")"
                }
                let prefix: String
                if let original = result.renamedFrom {
                    prefix = "已导入为 \(result.name)（与 \(original) 重名，保留两份并追加时间戳后缀）"
                } else if result.copiedToDocuments {
                    prefix = "已导入到 Documents: \(result.name)"
                } else if result.entry != nil {
                    prefix = "已载入本机主题 \(result.name)"
                } else {
                    prefix = "已载入 \(result.name)"
                }
                let message = "\(prefix) (\(result.data.count) B)，\(validationText)"
                self.log(message)
                self.notice = message
                if result.entry != nil {
                    self.refreshLocalThemeFiles()
                }
            case .tooLarge(let size):
                let message = "主题包过大 (\(size) B)，上限 \(maxBytes) B"
                self.log("[ERR] \(message)")
                self.notice = message
            case .failure(let detail):
                let message = "读取主题失败: \(detail)"
                self.log("[ERR] \(message)")
                self.notice = message
            }
        }
    }

    /// 批量结果汇总：日志记全量，弹窗只列前 5 条失败，避免几十个文件把提示撑爆。
    private func batchSummary(_ headline: String, failures: [String]) -> String {
        guard !failures.isEmpty else { return headline }
        let shown = failures.prefix(5).joined(separator: "；")
        let rest = failures.count > 5 ? "；等共 \(failures.count) 个失败，详情见日志" : ""
        return "\(headline)，失败 \(failures.count) 个（\(shown)\(rest)）"
    }

    /// 批量导入 .ntm：去重后逐个校验复制，汇总成功/失败，不因单个坏包中断；进行中拒绝重入。
    func pickThemeFiles(urls: [URL]) {
        guard batchThemeOperation == nil else {
            notice = "批量操作进行中（\(batchThemeOperation ?? "")），请等它完成"
            return
        }
        var seen: Set<String> = []
        let unique = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
        guard !unique.isEmpty else { return }
        if unique.count == 1, let first = unique.first { pickThemeFile(url: first); return }
        batchThemeOperation = "导入 .ntm 文件 0/\(unique.count)"
        Task {
            defer { self.batchThemeOperation = nil }
            var ok: [String] = []
            var bad: [String] = []
            for (index, url) in unique.enumerated() {
                self.batchThemeOperation = "导入 .ntm 文件 \(index + 1)/\(unique.count)：\(url.lastPathComponent)"
                if url.hasDirectoryPath { bad.append("\(url.lastPathComponent)：是文件夹"); continue }
                guard url.pathExtension.lowercased() == "ntm" else {
                    bad.append("\(url.lastPathComponent)：不是 .ntm 主题包"); continue
                }
                let outcome = await Task.detached(priority: .userInitiated) {
                    AppModel.importThemeFile(from: url)
                }.value
                switch outcome {
                case .success(let result):
                    if let entry = result.entry { self.replaceLocalThemeFile(entry) }
                    if result.validation.packageInfo != nil {
                        ok.append(result.renamedFrom == nil ? result.name
                                  : "\(result.name)（重名改名）")
                    } else {
                        bad.append("\(result.name)：校验无效（\(result.validation.failureReason ?? "未知原因")，已保留在列表）")
                    }
                case .tooLarge(let size):
                    bad.append("\(url.lastPathComponent)：过大 \(size) B")
                case .failure(let detail):
                    bad.append("\(url.lastPathComponent)：\(detail)")
                }
            }
            self.refreshLocalThemeFiles()
            let detail = "导入完成：成功 \(ok.count) 个"
                + (bad.isEmpty ? "" : "，失败 \(bad.count) 个（\(bad.joined(separator: "；"))）")
            self.log(detail)
            self.notice = self.batchSummary("导入完成：成功 \(ok.count) 个", failures: bad)
        }
    }

    /// 批量删除本机主题文件：按路径结构化回收结果（不解析文案猜成败），进行中拒绝重入。
    func deleteThemeFiles(_ entries: [ThemeFileEntry]) {
        guard batchThemeOperation == nil else {
            notice = "批量操作进行中（\(batchThemeOperation ?? "")），请等它完成"
            return
        }
        var seen: Set<String> = []
        let unique = entries.filter { seen.insert($0.path).inserted }
        guard !unique.isEmpty else { return }
        batchThemeOperation = "批量删除 \(unique.count) 个文件…"
        Task {
            defer { self.batchThemeOperation = nil }
            let paths = unique.map(\.path)
            // path -> 失败原因；已不存在视为已删除，不算失败。
            let failureByPath: [String: String] = await Task.detached(priority: .userInitiated) {
                var failures: [String: String] = [:]
                for path in paths {
                    do { try FileManager.default.removeItem(atPath: path) }
                    catch {
                        if FileManager.default.fileExists(atPath: path) {
                            failures[path] = FriendlyError.message(for: error, context: "批量删除主题")
                        }
                    }
                }
                return failures
            }.value
            let removedPaths = Set(paths).subtracting(failureByPath.keys)
            let failures = paths.compactMap { path in
                failureByPath[path].map {
                    "\(URL(fileURLWithPath: path).lastPathComponent)：\($0)"
                }
            }
            if let imported = self.importedThemePath, removedPaths.contains(imported) {
                self.importedThemeData = nil; self.importedThemeName = nil; self.importedThemePath = nil
            }
            self.localThemeFiles.removeAll { removedPaths.contains($0.path) }
            let detail = "已批量删除 \(removedPaths.count) 个本机主题文件"
                + (failures.isEmpty ? "" : "，失败 \(failures.count) 个（\(failures.joined(separator: "；"))）")
            self.log(detail)
            self.notice = self.batchSummary("已批量删除 \(removedPaths.count) 个本机主题文件",
                                             failures: failures)
        }
    }

    func uploadTheme(builtinTheme: BuiltinTheme? = nil) {
        let source: ThemeUploadSource = builtinTheme.map { .builtin($0) } ?? .imported
        startThemeUpload(source: source)
    }

    /// 本机主题文件「上传并启用」：先载入该文件到内存，再走现有 uploadTheme 流程。
    func uploadThemeFile(_ entry: ThemeFileEntry) {
        startThemeUpload(source: .file(entry))
    }

    /// 一键刷入主题的前置连接状态（build61）：必须已蓝牙连接并认证车辆、且已读取车机 Wi-Fi 地址；手填 IP 不算连车。
    var vehicleConnectedForOneTap: Bool {
        identity != nil && authenticated
            && !tftIP.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var oneTapBlockedReason: String? {
        if identity == nil { return "未连接车辆，请先在刷机页连接车辆后再一键刷入主题" }
        if !authenticated { return "车辆尚未认证，请先完成配对/认证后再一键刷入主题" }
        if tftIP.trimmingCharacters(in: .whitespaces).isEmpty {
            return "尚未读取车机 Wi-Fi 参数，请先建立 Wi-Fi 通道后再一键刷入主题"
        }
        return nil
    }

    /// 一键启用内置主题：先做只读车辆体检，用户确认后再切回内置槽位 -> 上传 -> 激活新槽位 -> 刷新目录并确认。
    func enableThemeOneTap(builtinTheme: BuiltinTheme) {
        if let reason = oneTapBlockedReason {
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        requestVehicleHealthCheck(purpose: .themeEnable,
                                  subject: "一键启用 \(builtinTheme.title) → \(identity?.serial ?? (tftIP.isEmpty ? "未连接车辆" : tftIP))",
                                  action: .themeOneTapBuiltin(builtinTheme))
    }

    /// 一键启用本机 .ntm 主题文件：同样先经过只读车辆体检确认。
    func enableThemeOneTap(file entry: ThemeFileEntry) {
        if let reason = oneTapBlockedReason {
            notice = reason
            log("[ERR] 一键启用已拦截: \(reason)")
            return
        }
        requestVehicleHealthCheck(purpose: .themeEnable,
                                  subject: "一键启用 \(entry.displayName) → \(identity?.serial ?? (tftIP.isEmpty ? "未连接车辆" : tftIP))",
                                  action: .themeOneTapFile(entry))
    }

    /// 在离线模拟器中打开本机 .ntm 文件：原样读取字节，由内置 VM 解析；无效包显示明确错误。
    func openSimulator(file entry: ThemeFileEntry, autoPlayTour: Bool = false) {
        let url = entry.url
        let name = entry.displayName
        let fileName = entry.fileName
        log("打开主题模拟器: \(fileName)（\(autoPlayTour ? "演示视频" : "手动模拟")）")
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> (Data?, String?) in
                do {
                    return (try Data(contentsOf: url), nil)
                } catch {
                    return (nil, FriendlyError.message(for: error, context: "打开主题模拟器"))
                }
            }.value
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: name,
                data: outcome.0,
                failureMessage: outcome.0 == nil ? "无法读取主题文件: \(outcome.1 ?? "未知错误")" : nil,
                autoPlayTour: autoPlayTour
            )
        }
    }

    /// 在离线模拟器中打开内置主题：从 App 包读取 .ntm 资源。
    func openSimulator(builtinTheme theme: BuiltinTheme, autoPlayTour: Bool = false) {
        log("打开主题模拟器: \(theme.fileLabel)（\(autoPlayTour ? "演示视频" : "手动模拟")）")
        guard let url = AppModel.effectiveBuiltinThemeURL(for: theme) else {
            simulatorRequest = ThemeSimulatorRequest(
                themeName: theme.title,
                data: nil,
                failureMessage: "内置 \(theme.title) 主题缺失，无法预览。请改用本地 .ntm 主题文件。",
                autoPlayTour: autoPlayTour
            )
            return
        }
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> (Data?, String?) in
                do {
                    return (try Data(contentsOf: url), nil)
                } catch {
                    return (nil, FriendlyError.message(for: error, context: "打开主题模拟器"))
                }
            }.value
            self.simulatorRequest = ThemeSimulatorRequest(
                themeName: theme.fileLabel,
                data: outcome.0,
                failureMessage: outcome.0 == nil ? "无法读取内置主题: \(outcome.1 ?? "未知错误")" : nil,
                autoPlayTour: autoPlayTour
            )
        }
    }

    func closeSimulator() {
        simulatorRequest = nil
    }

}
