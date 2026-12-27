import Foundation
import UIKit
import JavaScriptCore
import MiOSFlasherCore

/// Native demo-video frame renderer (build72).
///
/// Runs the bundled vm.js bytecode VM in JavaScriptCore (in-process, so it
/// keeps running in the background where WKWebView JS is suspended) and
/// replays the recorded drawing ops through CoreGraphics with the same
/// semantics as vm.js `CanvasGfx`. Dynamic-text measurement is a synchronous
/// native callback because the VM uses measured widths for layout.
///
/// All JSContext and CGContext work is confined to one serial queue; callers
/// invoke the synchronous API from a detached task.
final class NativeTourRenderer {
    enum RendererError: LocalizedError {
        case resourceMissing(String)
        case scriptFailed(String)
        case themeInvalid(String)
        case renderFailed(String)

        var errorDescription: String? {
            switch self {
            case .resourceMissing(let name): return "内置模拟器资源缺失（\(name)）"
            case .scriptFailed(let message): return "原生模拟器脚本失败：\(message)"
            case .themeInvalid(let message): return "无法解析主题包：\(message)"
            case .renderFailed(let message): return "原生帧渲染失败：\(message)"
            }
        }
    }

    private let queue = DispatchQueue(label: "com.mios.flasher.native-tour-renderer",
                                      qos: .userInitiated)
    private var context: JSContext?
    private var lastException: String?
    private var dashboardStorage: Data?
    private var dashboardContext: CGContext?
    private struct Mask { let width: Int; let height: Int; let alpha: Data }
    private var masks: [Int: Mask] = [:]
    private var tintCache: [String: CGImage] = [:]
    private var clipDepth = 0
    private(set) var themeInfo: SimulatorThemeInfo?

    // MARK: - Public API (synchronous, call off the main actor)

    func load(themeData: Data, title: String) throws -> SimulatorThemeInfo {
        try queue.sync {
            let context = try makeContext()
            self.context = context
            masks = [:]
            tintCache = [:]
            dashboardContext = nil
            dashboardStorage = nil
            let result = try callNative(context, method: "loadThemeBase64",
                                        arguments: [themeData.base64EncodedString()])
            guard let text = result?.toString(),
                  let data = text.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw RendererError.themeInvalid("原生模拟器未返回结果")
            }
            let ok = (object["ok"] as? Bool) ?? (object["ok"] as? NSNumber)?.boolValue ?? false
            guard ok else {
                throw RendererError.themeInvalid(object["error"] as? String ?? "主题包无效")
            }
            let info = Self.parseThemeInfo(object)
            themeInfo = info
            return info
        }
    }

    func resetCapture() throws {
        try queue.sync {
            guard let context else { throw RendererError.renderFailed("主题未加载") }
            masks = [:]
            tintCache = [:]
            dashboardContext = nil
            dashboardStorage = nil
            let result = try callNative(context, method: "resetCapture", arguments: [])
            guard result?.toString() == "ok" else {
                throw RendererError.renderFailed("重置原生帧捕获失败")
            }
        }
    }

    /// Evolve VM state through already-exported frames (checkpoint resume)
    /// without recording drawing ops.
    func fastForward(jobs: [TourExportFrameJob], dt: Double) throws {
        guard !jobs.isEmpty else { return }
        try queue.sync {
            guard let context else { throw RendererError.renderFailed("主题未加载") }
            // Chunk so a long resume does not build one giant JS string.
            for chunk in jobs.chunked(into: 300) {
                let result = try callNative(
                    context, method: "fastForward",
                    arguments: [Self.jobsJSON(chunk, key: \.telemetryJSON), dt,
                                Self.jobsJSON(chunk, key: \.optionsJSON)])
                guard result?.toString() == "ok" else {
                    throw RendererError.renderFailed("断点续导状态恢复失败")
                }
            }
        }
    }

    /// Render one batch, returning a dashboard image per job.
    func renderBatch(jobs: [TourExportFrameJob], dt: Double) throws -> [CGImage] {
        try queue.sync {
            guard let context else { throw RendererError.renderFailed("主题未加载") }
            let result = try callNative(
                context, method: "captureBatch",
                arguments: [Self.jobsJSON(jobs, key: \.telemetryJSON), dt,
                            Self.jobsJSON(jobs, key: \.optionsJSON)])
            guard let text = result?.toString(), !text.isEmpty,
                  let data = text.data(using: .utf8),
                  let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let frames = payload["frames"] as? [Any] else {
                throw RendererError.renderFailed(lastException ?? "原生批量渲染无返回")
            }
            registerMasks(payload["masks"] as? [Any] ?? [])
            guard frames.count == jobs.count else {
                throw RendererError.renderFailed("原生批量渲染帧数不一致（\(frames.count)/\(jobs.count)）")
            }
            return try frames.map { frame in
                guard let ops = frame as? [Any] else {
                    throw RendererError.renderFailed("原生绘制指令格式错误")
                }
                return try drawFrame(ops: ops)
            }
        }
    }

    // MARK: - JSContext setup

    private func makeContext() throws -> JSContext {
        guard let context = JSContext() else {
            throw RendererError.scriptFailed("JavaScriptCore 上下文创建失败")
        }
        context.exceptionHandler = { [weak self] _, exception in
            self?.lastException = exception?.toString() ?? "未知脚本错误"
        }
        let measure: @convention(block) (String, Double) -> Double = { text, size in
            Double(Self.measureText(text, size: CGFloat(size)))
        }
        context.setObject(measure, forKeyedSubscript: "__nativeMeasure" as NSString)
        try evaluate(context, script: Self.polyfillScript, name: "polyfill")
        try evaluate(context, resource: "vm", name: "vm.js")
        if let catalog = ThemeSimulatorSettingsCatalog.rawJSONString() {
            let script = "NTMVM.setSettingsCatalog(JSON.parse(\(ThemeSimulatorBridge.jsStringLiteral(catalog))));"
            try evaluate(context, script: script, name: "settings-catalog")
        }
        try evaluate(context, resource: "native-gfx", name: "native-gfx.js")
        return context
    }

    private func evaluate(_ context: JSContext, resource: String, name: String) throws {
        let url = Bundle.main.url(forResource: resource, withExtension: "js", subdirectory: "Simulator")
            ?? Bundle.main.url(forResource: resource, withExtension: "js")
        guard let url, let script = try? String(contentsOf: url, encoding: .utf8) else {
            throw RendererError.resourceMissing(name)
        }
        try evaluate(context, script: script, name: name)
    }

    private func evaluate(_ context: JSContext, script: String, name: String) throws {
        lastException = nil
        _ = context.evaluateScript(script, withSourceURL: URL(string: "mios://\(name)"))
        if let lastException {
            throw RendererError.scriptFailed("\(name)：\(lastException)")
        }
    }

    private func callNative(_ context: JSContext, method: String, arguments: [Any]) throws -> JSValue? {
        lastException = nil
        guard let api = context.objectForKeyedSubscript("NTMNative"),
              !api.isUndefined, !api.isNull else {
            throw RendererError.scriptFailed("NTMNative 未初始化")
        }
        let result = api.invokeMethod(method, withArguments: arguments)
        if let lastException {
            throw RendererError.scriptFailed(lastException)
        }
        return result
    }

    private static func jobsJSON(_ jobs: [TourExportFrameJob],
                                 key: KeyPath<TourExportFrameJob, String>) -> String {
        "[" + jobs.map { $0[keyPath: key] }.joined(separator: ",") + "]"
    }

    private static func parseThemeInfo(_ object: [String: Any]) -> SimulatorThemeInfo {
        let programs = Set((object["programs"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
        var dockPrograms: [Int] = []
        var dockLabels: [Int: String] = [:]
        for item in object["dock"] as? [[String: Any]] ?? [] {
            guard let program = (item["program"] as? NSNumber)?.intValue else { continue }
            dockPrograms.append(program)
            if let label = item["label"] as? String, !label.isEmpty {
                dockLabels[program] = label
            }
        }
        return SimulatorThemeInfo(
            title: object["title"] as? String ?? "",
            slug: object["slug"] as? String ?? "",
            size: (object["size"] as? NSNumber)?.intValue ?? 0,
            flags: UInt32(truncatingIfNeeded: (object["flags"] as? NSNumber)?.uint64Value ?? 0),
            programs: programs,
            dockPrograms: dockPrograms,
            dockLabels: dockLabels)
    }

    private static let polyfillScript = """
    var window = globalThis;
    if (typeof atob !== 'function') {
      var atob = function (b64) {
        var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        var out = '', buf = 0, bits = 0;
        for (var i = 0; i < b64.length; i++) {
          var c = b64[i];
          if (c === '=') break;
          var v = chars.indexOf(c);
          if (v < 0) continue;
          buf = (buf << 6) | v; bits += 6;
          if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
        }
        return out;
      };
    }
    if (typeof TextDecoder !== 'function') {
      var TextDecoder = function () {};
      TextDecoder.prototype.decode = function (bytes) {
        var out = '', i = 0;
        while (i < bytes.length) {
          var b = bytes[i++];
          if (b < 0x80) { out += String.fromCharCode(b); }
          else if (b >= 0xC2 && b < 0xE0 && i < bytes.length) {
            out += String.fromCharCode(((b & 0x1F) << 6) | (bytes[i++] & 0x3F));
          } else if (b >= 0xE0 && b < 0xF0 && i + 1 < bytes.length) {
            out += String.fromCharCode(((b & 0x0F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F));
          } else if (b >= 0xF0 && i + 2 < bytes.length) {
            var cp = ((b & 0x07) << 18) | ((bytes[i++] & 0x3F) << 12) | ((bytes[i++] & 0x3F) << 6) | (bytes[i++] & 0x3F);
            cp -= 0x10000;
            out += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
          } else { out += '\\uFFFD'; }
        }
        return out;
      };
    }
    """

    // MARK: - Text measurement (CanvasGfx font: 700 PingFang SC)

    static func font(size: CGFloat) -> UIFont {
        UIFont(name: "PingFangSC-Semibold", size: size)
            ?? UIFont.systemFont(ofSize: size, weight: .bold)
    }

    static func measureText(_ text: String, size: CGFloat) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font(size: size)]).width
    }

    // MARK: - Op replay (CanvasGfx semantics, y-down user space)

    private func registerMasks(_ rawMasks: [Any]) {
        for raw in rawMasks {
            guard let mask = raw as? [String: Any],
                  let id = (mask["id"] as? NSNumber)?.intValue,
                  let width = (mask["w"] as? NSNumber)?.intValue,
                  let height = (mask["h"] as? NSNumber)?.intValue,
                  let encoded = mask["data"] as? String,
                  let alpha = Data(base64Encoded: encoded),
                  width > 0, height > 0, alpha.count >= width * height else { continue }
            masks[id] = Mask(width: width, height: height, alpha: alpha)
        }
    }

    private func makeDashboardContext() throws -> CGContext {
        if let dashboardContext { return dashboardContext }
        var storage = Data(count: TourVideoPlan.width * TourVideoPlan.height * 4)
        let context = storage.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress,
                      width: TourVideoPlan.width,
                      height: TourVideoPlan.height,
                      bitsPerComponent: 8,
                      bytesPerRow: TourVideoPlan.width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue
                        | CGBitmapInfo.byteOrder32Little.rawValue)
        }
        guard let context else { throw RendererError.renderFailed("画布创建失败") }
        // Base transform: canvas-style y-down user space for all ops.
        context.translateBy(x: 0, y: CGFloat(TourVideoPlan.height))
        context.scaleBy(x: 1, y: -1)
        dashboardStorage = storage
        dashboardContext = context
        return context
    }

    private func drawFrame(ops: [Any]) throws -> CGImage {
        let ctx = try makeDashboardContext()
        for rawOp in ops {
            guard let op = rawOp as? [Any], let code = (op.first as? NSNumber)?.intValue else { continue }
            try drawOp(ctx, code: code, args: Array(op.dropFirst()))
        }
        while clipDepth > 0 {
            ctx.restoreGState()
            clipDepth -= 1
        }
        guard let image = ctx.makeImage() else {
            throw RendererError.renderFailed("帧图像生成失败")
        }
        return image
    }

    private func num(_ args: [Any], _ index: Int) -> CGFloat {
        guard index < args.count, let value = args[index] as? NSNumber else { return 0 }
        return CGFloat(value.doubleValue)
    }

    private func int(_ args: [Any], _ index: Int) -> Int {
        guard index < args.count, let value = args[index] as? NSNumber else { return 0 }
        return value.intValue
    }

    /// Packed RGBA from native-gfx.js; -1 means no color. Colors are
    /// packed unsigned (r >= 128 sets the top bit), so reinterpret any
    /// other negative value as its UInt32 bit pattern instead of
    /// dropping the op.
    private func color(_ args: [Any], _ index: Int) -> (r: Int, g: Int, b: Int, a: Int)? {
        guard index < args.count, let value = args[index] as? NSNumber else { return nil }
        let raw = value.int64Value
        guard raw != -1 else { return nil }
        let packed = raw >= 0 ? raw : Int64(UInt32(bitPattern: Int32(truncatingIfNeeded: raw)))
        return (Int((packed >> 24) & 255), Int((packed >> 16) & 255),
                Int((packed >> 8) & 255), Int(packed & 255))
    }

    private func cgColor(_ color: (r: Int, g: Int, b: Int, a: Int),
                         alphaScale: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(color.r) / 255, green: CGFloat(color.g) / 255,
                blue: CGFloat(color.b) / 255,
                alpha: CGFloat(color.a) / 255 * alphaScale)
    }

    private func points(_ args: [Any], _ index: Int) -> [CGPoint] {
        guard index < args.count, let flat = args[index] as? [Any] else { return [] }
        var result: [CGPoint] = []
        result.reserveCapacity(flat.count / 2)
        var i = 0
        while i + 1 < flat.count {
            let x = (flat[i] as? NSNumber)?.doubleValue ?? 0
            let y = (flat[i + 1] as? NSNumber)?.doubleValue ?? 0
            result.append(CGPoint(x: x, y: y))
            i += 2
        }
        return result
    }

    private func path(_ ctx: CGContext, _ pts: [CGPoint], close: Bool) {
        guard let first = pts.first else { return }
        ctx.beginPath()
        ctx.move(to: first)
        for point in pts.dropFirst() { ctx.addLine(to: point) }
        if close { ctx.closePath() }
    }

    private func drawOp(_ ctx: CGContext, code: Int, args: [Any]) throws {
        let width = CGFloat(TourVideoPlan.width)
        let height = CGFloat(TourVideoPlan.height)
        switch code {
        case 1: // beginFrame
            while clipDepth > 0 { ctx.restoreGState(); clipDepth -= 1 }
            ctx.setAlpha(1)
            ctx.setBlendMode(.normal)
            ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        case 2: // endFrame
            break
        case 3: // clear (alpha ignored, CanvasGfx rgb fill)
            if let col = color(args, 0) {
                ctx.setAlpha(1)
                ctx.setFillColor(CGColor(red: CGFloat(col.r) / 255,
                                         green: CGFloat(col.g) / 255,
                                         blue: CGFloat(col.b) / 255, alpha: 1))
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            }
        case 4: // fillRect
            if let col = color(args, 4) {
                ctx.setAlpha(1)
                ctx.setFillColor(cgColor(col))
                ctx.fill(CGRect(x: num(args, 0), y: num(args, 1),
                                width: num(args, 2), height: num(args, 3)))
            }
        case 5, 6: // pasteMask / pasteMaskScaled
            let maskId = int(args, 0)
            let dx = num(args, 1), dy = num(args, 2)
            let scaled = code == 6
            let dw = scaled ? num(args, 3) : CGFloat(masks[maskId]?.width ?? 0)
            let dh = scaled ? num(args, 4) : CGFloat(masks[maskId]?.height ?? 0)
            let colIndex = scaled ? 5 : 3
            let scan = int(args, colIndex + 1) != 0
            if let col = color(args, colIndex),
               let image = tintedImage(maskId: maskId, color: col, scan: scan, dy: dy) {
                drawImageUpright(ctx, image: image,
                                 rect: CGRect(x: dx, y: dy, width: dw, height: dh),
                                 alpha: CGFloat(col.a) / 255,
                                 smoothing: scaled)
            }
        case 7: // poly
            let pts = points(args, 0)
            guard pts.count >= 2 else { return }
            path(ctx, pts, close: true)
            if let fill = color(args, 1) {
                ctx.setFillColor(cgColor(fill))
                ctx.fillPath()
                path(ctx, pts, close: true)
            }
            if let stroke = color(args, 2) {
                ctx.setStrokeColor(cgColor(stroke))
                ctx.setLineWidth(max(1, num(args, 3).rounded()))
                ctx.setLineJoin(.round)
                ctx.strokePath()
            } else {
                ctx.beginPath()
            }
        case 8: // polyline
            let pts = points(args, 0)
            guard pts.count >= 2, let col = color(args, 1), col.a > 2 else { return }
            path(ctx, pts, close: int(args, 3) != 0)
            ctx.setStrokeColor(cgColor(col))
            ctx.setLineWidth(max(1, num(args, 2).rounded()))
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.strokePath()
        case 9: // arc
            try drawArc(ctx, args: args)
        case 10: // rrect
            let x = num(args, 0), y = num(args, 1), w = num(args, 2), h = num(args, 3)
            guard w > 0, h > 0 else { return }
            let radius = max(0, min(num(args, 4), w / 2, h / 2))
            let rect = CGRect(x: x, y: y, width: w, height: h)
            if let fill = color(args, 5) {
                ctx.setFillColor(cgColor(fill))
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius,
                                   cornerHeight: radius, transform: nil))
                ctx.fillPath()
            }
            if let stroke = color(args, 6) {
                ctx.setStrokeColor(cgColor(stroke))
                ctx.setLineWidth(max(1, num(args, 7).rounded()))
                ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius,
                                   cornerHeight: radius, transform: nil))
                ctx.strokePath()
            }
        case 11: // radialGlow
            drawRadialGlow(ctx, args: args)
        case 12: // linearGrad
            drawLinearGradient(ctx, args: args)
        case 13: // spriteRot
            drawSpriteRot(ctx, args: args)
        case 14: // dynText
            if let text = args.first as? String, let col = color(args, 4) {
                drawText(ctx, text: text, x: num(args, 1), y: num(args, 2),
                         size: num(args, 3), color: col, align: int(args, 5))
            }
        case 15: // naviIcon
            if let col = color(args, 3) {
                drawNaviIcon(ctx, cx: num(args, 0), cy: num(args, 1),
                             size: num(args, 2), color: col, icon: int(args, 4))
            }
        case 16: // hostBodyText
            if let text = args.first as? String {
                drawText(ctx, text: text, x: 427, y: 226, size: 18,
                         color: (238, 229, 214, 255), align: 1)
            }
        case 17: // clipPush
            ctx.saveGState()
            clipDepth += 1
            ctx.clip(to: CGRect(x: num(args, 0), y: num(args, 1),
                                width: num(args, 2), height: num(args, 3)))
        case 18: // clipPop
            if clipDepth > 0 {
                ctx.restoreGState()
                clipDepth -= 1
            }
        default:
            break
        }
    }

    private func drawArc(_ ctx: CGContext, args: [Any]) throws {
        let cx = num(args, 0), cy = num(args, 1), radius = num(args, 2)
        let a0 = num(args, 3), a1 = num(args, 4)
        guard let col = color(args, 5), col.a > 2, radius > 0.5 else { return }
        let mode = int(args, 7)
        if mode == 3 {
            ctx.setFillColor(cgColor(col))
            ctx.fillEllipse(in: CGRect(x: cx - radius, y: cy - radius,
                                       width: radius * 2, height: radius * 2))
            return
        }
        let sweep = a1 - a0
        guard abs(sweep) >= 0.05 else { return }
        let segments = max(8, Int(abs(sweep) / 4) + 1)
        var pts: [CGPoint] = []
        for i in 0...segments {
            let angle = (a0 + sweep * CGFloat(i) / CGFloat(segments)) * .pi / 180
            pts.append(CGPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle)))
        }
        path(ctx, pts, close: false)
        ctx.setStrokeColor(cgColor(col))
        ctx.setLineWidth(max(1, num(args, 6).rounded()))
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.strokePath()
    }

    private func drawRadialGlow(_ ctx: CGContext, args: [Any]) {
        let cx = num(args, 0), cy = num(args, 1), radius = num(args, 2)
        guard let col = color(args, 3), radius > 1, col.a > 2 else { return }
        let alpha = CGFloat(col.a) / 255
        let stops: [(CGFloat, CGFloat)] = [(0, 1), (0.5, 0.56), (0.8, 0.13), (1, 0)]
        let colors = stops.map { cgColor(col, alphaScale: $0.1) } as CFArray
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors,
                                        locations: stops.map { $0.0 }) else { return }
        _ = alpha
        ctx.saveGState()
        ctx.setBlendMode(.plusLighter)
        ctx.addEllipse(in: CGRect(x: cx - radius, y: cy - radius,
                                  width: radius * 2, height: radius * 2))
        ctx.clip()
        ctx.drawRadialGradient(gradient,
                               startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                               endCenter: CGPoint(x: cx, y: cy), endRadius: radius,
                               options: [])
        ctx.restoreGState()
    }

    private func drawLinearGradient(_ ctx: CGContext, args: [Any]) {
        let x = num(args, 0), y = num(args, 1), w = num(args, 2), h = num(args, 3)
        guard w > 0, h > 0, let c0 = color(args, 4), let c1 = color(args, 5) else { return }
        let vertical = int(args, 6) != 0
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: [cgColor(c0), cgColor(c1)] as CFArray,
                                        locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.clip(to: CGRect(x: x, y: y, width: w, height: h))
        ctx.drawLinearGradient(gradient,
                               start: vertical ? CGPoint(x: 0, y: y) : CGPoint(x: x, y: 0),
                               end: vertical ? CGPoint(x: 0, y: y + h) : CGPoint(x: x + w, y: 0),
                               options: [])
        ctx.restoreGState()
    }

    private func drawSpriteRot(_ ctx: CGContext, args: [Any]) {
        let maskId = int(args, 0)
        let maskWidth = num(args, 1), maskHeight = num(args, 2)
        let cx = num(args, 3), cy = num(args, 4)
        let angle = num(args, 5), sx = num(args, 6), sy = num(args, 7)
        let pivX = num(args, 8), pivY = num(args, 9)
        guard let col = color(args, 10),
              let image = tintedImage(maskId: maskId, color: col, scan: false, dy: 0) else { return }
        let ox = maskWidth * 0.5 + pivX
        let oy = maskHeight * 0.5 + pivY
        let ca = cos(angle), sa = sin(angle)
        ctx.saveGState()
        ctx.setAlpha(CGFloat(col.a) / 255)
        ctx.interpolationQuality = .low
        ctx.translateBy(x: cx, y: cy)
        ctx.concatenate(CGAffineTransform(a: ca * sx, b: sa * sx,
                                          c: -sa * sy, d: ca * sy, tx: 0, ty: 0))
        // Upright-image flip inside the rotated frame (see drawImageUpright).
        ctx.translateBy(x: -ox, y: -oy + maskHeight)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: maskWidth, height: maskHeight))
        ctx.restoreGState()
    }

    /// Draw a CGImage upright in the y-down user space established by the
    /// dashboard context base transform; images/text need this local flip
    /// so their pixels/glyphs are not mirrored.
    private func drawImageUpright(_ ctx: CGContext, image: CGImage, rect: CGRect,
                                  alpha: CGFloat, smoothing: Bool) {
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.interpolationQuality = smoothing ? .low : .none
        ctx.translateBy(x: rect.minX, y: rect.minY + rect.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
        ctx.restoreGState()
    }

    private func tintedImage(maskId: Int, color col: (r: Int, g: Int, b: Int, a: Int),
                             scan: Bool, dy: CGFloat) -> CGImage? {
        guard let mask = masks[maskId] else { return nil }
        let phase = scan ? (((Int(dy) % 3) + 3) % 3) : -1
        let key = "\(maskId)|\(col.r),\(col.g),\(col.b)|\(phase)"
        if let cached = tintCache[key] { return cached }
        let dark = ((col.r * 184) >> 8, (col.g * 184) >> 8, (col.b * 184) >> 8)
        var pixels = Data(count: mask.width * mask.height * 4)
        pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            mask.alpha.withUnsafeBytes { alphaRaw in
                guard let alphaBase = alphaRaw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
                for y in 0..<mask.height {
                    let useDark = scan && ((phase + y) % 3 == 0)
                    let r = useDark ? dark.0 : col.r
                    let g = useDark ? dark.1 : col.g
                    let b = useDark ? dark.2 : col.b
                    for x in 0..<mask.width {
                        let i = y * mask.width + x
                        let a = Int(alphaBase[i])
                        let o = i * 4
                        // Premultiplied to match Canvas ImageData compositing.
                        base[o] = UInt8(r * a / 255)
                        base[o + 1] = UInt8(g * a / 255)
                        base[o + 2] = UInt8(b * a / 255)
                        base[o + 3] = UInt8(a)
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: mask.width, height: mask.height,
                                  bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: mask.width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil,
                                  shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        if tintCache.count > 4000 { tintCache = [:] }
        tintCache[key] = image
        return image
    }

    private func drawText(_ ctx: CGContext, text: String, x: CGFloat, y: CGFloat,
                          size: CGFloat, color col: (r: Int, g: Int, b: Int, a: Int),
                          align: Int) {
        let font = Self.font(size: size)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(red: CGFloat(col.r) / 255,
                                      green: CGFloat(col.g) / 255,
                                      blue: CGFloat(col.b) / 255,
                                      alpha: CGFloat(col.a) / 255),
        ]
        let nsText = text as NSString
        let textSize = nsText.size(withAttributes: attributes)
        let originX: CGFloat
        switch align {
        case 1: originX = -textSize.width / 2
        case 2: originX = -textSize.width
        default: originX = 0
        }
        // The dashboard context already has a y-down (UIKit-style) base
        // transform, and NSString drawing accounts for that itself.
        // Adding another scaleBy(1, -1) here flipped glyphs vertically
        // (build72 exports showed upside-down dynamic text), so draw
        // directly in y-down user space, vertically centered on y
        // (CanvasGfx textBaseline = 'middle').
        ctx.saveGState()
        UIGraphicsPushContext(ctx)
        nsText.draw(at: CGPoint(x: x + originX, y: y - textSize.height / 2),
                    withAttributes: attributes)
        UIGraphicsPopContext()
        ctx.restoreGState()
    }

    private func drawNaviIcon(_ ctx: CGContext, cx: CGFloat, cy: CGFloat,
                              size: CGFloat, color col: (r: Int, g: Int, b: Int, a: Int),
                              icon: Int) {
        let sz = min(200, max(12, size > 0 ? size : 52))
        let r = sz * 0.44
        let lw = max(1, (sz >= 40 ? 4.4 : 2.2).rounded())
        let hd = r * 0.62
        ctx.setStrokeColor(cgColor(col))
        ctx.setFillColor(cgColor(col))
        ctx.setLineWidth(lw)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        func chevron(tx: CGFloat, ty: CGFloat, dx: CGFloat, dy: CGFloat) {
            let bx = tx - dx * hd, by = ty - dy * hd
            let px = -dy * hd * 0.78, py = dx * hd * 0.78
            ctx.beginPath()
            ctx.move(to: CGPoint(x: bx + px, y: by + py))
            ctx.addLine(to: CGPoint(x: tx, y: ty))
            ctx.addLine(to: CGPoint(x: bx - px, y: by - py))
            ctx.strokePath()
        }
        func strokeCircle(centerX: CGFloat, centerY: CGFloat, radius: CGFloat) {
            ctx.strokeEllipse(in: CGRect(x: centerX - radius, y: centerY - radius,
                                         width: radius * 2, height: radius * 2))
        }
        if [8, 11, 12, 13, 14].contains(icon) {
            ctx.setLineWidth(max(1, (lw * 0.75).rounded(.down)))
            strokeCircle(centerX: cx, centerY: cy, radius: r * 0.72)
            ctx.fillEllipse(in: CGRect(x: cx - r * 0.34, y: cy - r * 0.34,
                                       width: r * 0.68, height: r * 0.68))
        } else if [9, 10, 15, 16].contains(icon) {
            strokeCircle(centerX: cx, centerY: cy + r * 0.14, radius: r * 0.44)
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx, y: cy - r * 0.30))
            ctx.addLine(to: CGPoint(x: cx, y: cy - r * 0.84))
            ctx.strokePath()
            chevron(tx: cx, ty: cy - r * 0.84, dx: 0, dy: -1)
        } else if [6, 17].contains(icon) {
            let sx: CGFloat = icon == 6 ? 1 : -1
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx + sx * r * 0.42, y: cy + r * 0.86))
            ctx.addLine(to: CGPoint(x: cx + sx * r * 0.42, y: cy - r * 0.25))
            for k in 1...8 {
                let angle = (sx > 0 ? 0 : CGFloat.pi)
                    + (sx > 0 ? -CGFloat.pi : CGFloat.pi) * CGFloat(k) / 8
                ctx.addLine(to: CGPoint(x: cx + r * 0.42 * cos(angle),
                                        y: cy - r * 0.25 + r * 0.42 * sin(angle)))
            }
            ctx.addLine(to: CGPoint(x: cx - sx * r * 0.42, y: cy + r * 0.56))
            ctx.strokePath()
            chevron(tx: cx - sx * r * 0.42, ty: cy + r * 0.64, dx: 0, dy: 1)
        } else {
            let segs: [[CGFloat]] = [
                [10, 29, 10, -3, -27, -3, -64, 0], [-10, 29, -10, -3, 27, -3, 64, 0],
                [10, 29, 10, 4, -22, -27, -45, -45], [-10, 29, -10, 4, 22, -27, 45, -45],
                [10, 29, 10, -14, -22, 17, -45, 45], [-10, 29, -10, -14, 22, 17, 45, 45],
                [0, 29, 0, 0, 0, -27, 0, -64],
            ]
            let row = icon == 20 ? 0 : (icon == 21 ? 1 : (icon >= 0 && icon <= 5 ? icon : 6))
            let g = segs[row]
            let scale = r / 32
            ctx.beginPath()
            ctx.move(to: CGPoint(x: cx + g[0] * scale, y: cy + g[1] * scale))
            ctx.addLine(to: CGPoint(x: cx + g[2] * scale, y: cy + g[3] * scale))
            ctx.addLine(to: CGPoint(x: cx + g[4] * scale, y: cy + g[5] * scale))
            ctx.strokePath()
            chevron(tx: cx + g[4] * scale, ty: cy + g[5] * scale,
                    dx: g[6] / 64, dy: g[7] / 64)
        }
    }
}

extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        return stride(from: 0, to: count, by: size).map {
            Array(self[$0..<Swift.min($0 + size, count)])
        }
    }
}
