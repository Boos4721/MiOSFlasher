import Foundation

/// 用户可见错误文案统一入口：把系统/网络/文件原始异常翻成「原因 + 下一步」人话。
/// 原始错误仍应写入运行日志供排查，不要直接把 localizedDescription 砸给用户，
/// 也不要掩盖真实失败——这里只翻译展示文案，不改变失败本身。
enum FriendlyError {
    /// 通用翻译：context 是正在做的事（如「连接车辆」「下载主题」）。
    static func message(for error: Error, context: String) -> String {
        if let failure = error as? FailureMessage {
            return message(forRaw: failure.message, context: context)
        }
        let ns = error as NSError
        switch ns.domain {
        case NSURLErrorDomain:
            return networkMessage(code: ns.code, context: context)
        case NSCocoaErrorDomain:
            return fileMessage(code: ns.code, context: context)
        case NSPOSIXErrorDomain:
            return posixMessage(code: ns.code, context: context)
        default:
            break
        }
        // 已是中文人话的业务错误（LocalizedError）直接保留，避免二次加工丢信息。
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           description.contains(where: { $0.isChineseCharacter }) {
            return description
        }
        let raw = error.localizedDescription
        if raw.contains(where: { $0.isChineseCharacter }) {
            return raw
        }
        return "\(context)失败：出了点意外状况。请重试一次；若反复失败，把日志页的记录导出发给开发者排查。"
    }

    /// 原始字符串版：上游已拼成字符串时，识别常见技术腔关键词并翻成人话，
    /// 识别不了且已是中文的原文保留，纯英文/技术串则给通用下一步。
    static func message(forRaw raw: String, context: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("timed out") || lower.contains("timeout") || raw.contains("超时") {
            return "\(context)超时：对方没有及时回应。请确认车辆/网络在附近且信号稳定后重试。"
        }
        if lower.contains("not connected to the internet")
            || lower.contains("network connection was lost")
            || lower.contains("offline") {
            return "\(context)失败：网络连接中断。请检查 Wi-Fi/蜂窝网络后重试。"
        }
        if lower.contains("could not connect to the server")
            || lower.contains("cannot connect")
            || lower.contains("connection refused") {
            return "\(context)失败：连不上对方服务。可能是车机热点未建立或服务暂时不可用，稍后重试。"
        }
        if lower.contains("cancelled") || lower.contains("canceled") || raw.contains("已取消") {
            return "\(context)已取消。"
        }
        if raw.contains(where: { $0.isChineseCharacter }) {
            return raw
        }
        return "\(context)失败：出了点意外状况。请重试一次；若反复失败，把日志页的记录导出发给开发者排查。"
    }

    /// HTTP 状态码人话：保留代码供排查，但先说清发生了什么、下一步做什么。
    static func httpMessage(status: Int, context: String) -> String {
        switch status {
        case 400:
            return "\(context)失败：提交的内容不被接受（HTTP 400）。检查填写内容后重试。"
        case 401, 403:
            return "\(context)失败：没有权限或被服务拒绝（HTTP \(status)）。确认令牌/账号无误后重试。"
        case 404:
            return "\(context)失败：要找的内容不存在（HTTP 404）。可能已被下架或链接失效，刷新后重试。"
        case 409:
            return "\(context)失败：与已有内容冲突（HTTP 409）。换个名称/slug 后重试。"
        case 413:
            return "\(context)失败：文件太大了（HTTP 413）。压缩或换小一点的文件后重试。"
        case 429:
            return "\(context)失败：操作太频繁被限流了（HTTP 429）。等一会儿再重试。"
        case 500...599:
            return "\(context)失败：服务暂时出了问题（HTTP \(status)）。稍后重试，不是你的网络问题。"
        default:
            return "\(context)失败：服务返回异常状态（HTTP \(status)）。稍后重试；反复失败请导出日志排查。"
        }
    }

    private static func networkMessage(code: Int, context: String) -> String {
        switch code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return "\(context)失败：网络连接中断。请检查 Wi-Fi/蜂窝网络，确认连上车机热点或互联网后重试。"
        case NSURLErrorTimedOut:
            return "\(context)超时：对方没有及时回应。请确认车辆/网络在附近且信号稳定后重试。"
        case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "\(context)失败：找不到或连不上对方。可能是车机热点未建立、域名解析失败或服务暂时不可用，稍后重试。"
        case NSURLErrorCancelled:
            return "\(context)已取消。"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
            return "\(context)失败：安全连接校验没通过。可能是网络被拦截或系统时间不对，换个网络后重试。"
        case NSURLErrorBadServerResponse, NSURLErrorCannotParseResponse:
            return "\(context)失败：对方返回了看不懂的数据。稍后重试；若反复出现，可能是服务正在更新。"
        case NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            return "\(context)失败：当前网络不允许传输数据。请在系统设置里允许本 App 使用蜂窝数据，或连上 Wi-Fi 后重试。"
        default:
            return "\(context)失败：网络出了点问题（代码 \(code)）。检查网络后重试；反复失败请导出日志排查。"
        }
    }

    private static func fileMessage(code: Int, context: String) -> String {
        switch code {
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
            return "\(context)失败：要用的文件不见了。可能已被删除或移动，请重新选择文件。"
        case NSFileWriteOutOfSpaceError:
            return "\(context)失败：手机存储空间不足。清理出一些空间后重试。"
        case NSFileWriteNoPermissionError, NSFileReadNoPermissionError:
            return "\(context)失败：没有权限读写这个文件。请重新选择文件，或检查系统设置里的文件访问权限。"
        case NSFileWriteFileExistsError:
            return "\(context)失败：同名文件已存在。换个名字或先删除旧文件再重试。"
        case NSFileReadCorruptFileError, NSFileReadInapplicableStringEncodingError:
            return "\(context)失败：文件内容损坏或格式不对。请确认选的是正确的 .ntm/.bin 文件，重新下载或导入。"
        default:
            return "\(context)失败：文件读写出了点问题（代码 \(code)）。重试一次；反复失败请导出日志排查。"
        }
    }

    private static func posixMessage(code: Int, context: String) -> String {
        switch Int32(code) {
        case ECONNREFUSED, EHOSTUNREACH, ENETUNREACH:
            return "\(context)失败：连不上对方。确认已连上车机热点、车辆在附近后重试。"
        case ETIMEDOUT:
            return "\(context)超时：对方没有及时回应。确认车辆在附近、信号稳定后重试。"
        case ECONNRESET, EPIPE:
            return "\(context)失败：连接中途断开了。靠近车辆、确认热点稳定后重试。"
        case ENOSPC:
            return "\(context)失败：存储空间不足。清理出一些空间后重试。"
        case EACCES, EPERM:
            return "\(context)失败：没有足够权限。请检查系统设置里本 App 的蓝牙/本地网络权限后重试。"
        default:
            return "\(context)失败：系统层面出了点问题（代码 \(code)）。重试一次；反复失败请导出日志排查。"
        }
    }
}

private extension Character {
    var isChineseCharacter: Bool {
        unicodeScalars.contains { (0x4E00...0x9FFF).contains(Int($0.value)) }
    }
}
