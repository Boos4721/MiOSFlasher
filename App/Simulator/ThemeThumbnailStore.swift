import Foundation
import UIKit
import MiOSFlasherCore

private final class ThumbnailImageBox: @unchecked Sendable {
    let image: UIImage
    init(_ image: UIImage) { self.image = image }
}

private enum ThumbnailRenderResult: @unchecked Sendable {
    case image(ThumbnailImageBox, Data)
    case failed
}

@MainActor
final class ThemeThumbnailRenderer {
    private struct Job {
        let key: String
        let data: Data
        let completion: (UIImage?, Data?) -> Void
    }

    private var engine: ThemeSimulatorEngine?
    private var jobs: [Job] = []
    private var busy = false
    private let cacheDirectory: URL

    init(cacheDirectory: URL) {
        self.cacheDirectory = cacheDirectory
    }

    func render(key: String, data: Data, completion: @escaping (UIImage?, Data?) -> Void) {
        jobs.append(Job(key: key, data: data, completion: completion))
        pump()
    }

    private func pump() {
        guard !busy, !jobs.isEmpty else { return }
        let job = jobs.removeFirst()
        busy = true
        let engine: ThemeSimulatorEngine
        if let existing = self.engine {
            engine = existing
        } else {
            let created = ThemeSimulatorEngine()
            self.engine = created
            engine = created
        }
        engine.loadTheme(data: job.data, title: "thumbnail") { [weak self] ok in
            guard let self else { return }
            guard ok else {
                self.finish(job, image: nil, pngData: nil)
                return
            }
            let (telemetryJSON, optionsJSON) = ThemeSimulatorBridge.encodeState(.cockpitDefault)
            engine.captureFrame(telemetryJSON: telemetryJSON,
                                optionsJSON: optionsJSON,
                                frames: ThemeSimulatorBridge.defaultWarmupFrames,
                                dt: ThemeSimulatorBridge.defaultFrameInterval) { [weak self] dataURL in
                guard let self else { return }
                guard let dataURL = dataURL,
                      let pngData = ThemeThumbnailRenderer.decodeDataURL(dataURL) else {
                    self.finish(job, image: nil, pngData: nil)
                    return
                }
                let cacheDir = self.cacheDirectory
                let key = job.key
                Task { @MainActor [weak self] in
                    let result = await Task.detached(priority: .utility) { () -> ThumbnailRenderResult in
                        guard let image = UIImage(data: pngData) else { return .failed }
                        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                        let fileURL = cacheDir.appendingPathComponent(ThemeThumbnailCache.cacheFileName(for: key))
                        try? pngData.write(to: fileURL, options: .atomic)
                        return .image(ThumbnailImageBox(image), pngData)
                    }.value
                    guard let self else { return }
                    switch result {
                    case .image(let box, let png):
                        self.finish(job, image: box.image, pngData: png)
                    case .failed:
                        self.finish(job, image: nil, pngData: nil)
                    }
                }
            }
        }
    }

    private func finish(_ job: Job, image: UIImage?, pngData: Data?) {
        busy = false
        job.completion(image, pngData)
        if !jobs.isEmpty {
            pump()
        }
    }

    private static func decodeDataURL(_ dataURL: String) -> Data? {
        guard let range = dataURL.range(of: "base64,") else { return nil }
        return Data(base64Encoded: String(dataURL[range.upperBound...]), options: .ignoreUnknownCharacters)
    }
}

@MainActor
final class ThemeThumbnailStore: ObservableObject {
    @Published private(set) var images: [String: UIImage] = [:]
    @Published private(set) var failedPaths: Set<String> = []

    private let renderer: ThemeThumbnailRenderer
    private var memoryCache: [String: UIImage] = [:]
    private var requestedID: [String: String] = [:]
    private var inFlight: [String: String] = [:]

    nonisolated static var cacheDirectory: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("ThemeThumbnails", isDirectory: true)
    }

    init(cacheDirectory: URL = ThemeThumbnailStore.cacheDirectory) {
        self.renderer = ThemeThumbnailRenderer(cacheDirectory: cacheDirectory)
    }

    private enum FileResult: @unchecked Sendable {
        case skip
        case failed
        case cached(ThumbnailImageBox, String)
        case render(Data, String)
    }

    private static func taskID(for entry: ThemeFileEntry) -> String {
        "\(entry.path)|\(entry.size)|\(entry.modifiedAt.timeIntervalSince1970)|\(entry.isValid ? "v" : "i")"
    }

    /// 调用方（卡片 `.task(id:)`）按 path+size+mtime+validity 触发；内容变化由 SHA-256 key 自动失效。
    func request(_ entry: ThemeFileEntry) {
        let path = entry.path
        let id = ThemeThumbnailStore.taskID(for: entry)
        if requestedID[path] == id,
           images[path] != nil || inFlight[path] != nil || failedPaths.contains(path) || !entry.isValid {
            return
        }
        requestedID[path] = id
        guard entry.isValid else {
            inFlight.removeValue(forKey: path)
            failedPaths.remove(path)
            images.removeValue(forKey: path)
            return
        }
        inFlight[path] = id
        failedPaths.remove(path)

        let url = entry.url
        let validation = entry.validation
        let cacheDir = ThemeThumbnailStore.cacheDirectory
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> FileResult in
                guard let data = try? Data(contentsOf: url), !data.isEmpty else { return .failed }
                let bytes = [UInt8](data)
                let key = ThemeThumbnailCache.key(for: bytes)
                let cacheURL = cacheDir.appendingPathComponent(ThemeThumbnailCache.cacheFileName(for: key))
                let exists = FileManager.default.fileExists(atPath: cacheURL.path)
                let plan = ThemeThumbnailCache.plan(validation: validation,
                                                    data: bytes,
                                                    existingKeys: exists ? [key] : [])
                switch plan {
                case .skipInvalid:
                    return .skip
                case .useCache(let key):
                    if let png = try? Data(contentsOf: cacheURL), let image = UIImage(data: png) {
                        return .cached(ThumbnailImageBox(image), key)
                    }
                    return .render(data, key)
                case .generate(let key):
                    return .render(data, key)
                }
            }.value
            if self.inFlight[path] == id {
                self.inFlight.removeValue(forKey: path)
            }
            guard self.requestedID[path] == id else { return }
            switch result {
            case .skip:
                self.images.removeValue(forKey: path)
                self.failedPaths.remove(path)
            case .failed:
                self.failedPaths.insert(path)
            case .cached(let box, let key):
                self.memoryCache[key] = box.image
                self.images[path] = box.image
                self.failedPaths.remove(path)
            case .render(let data, let key):
                if let cached = self.memoryCache[key] {
                    self.images[path] = cached
                    self.failedPaths.remove(path)
                    return
                }
                self.renderer.render(key: key, data: data) { [weak self] image, _ in
                    guard let self, self.requestedID[path] == id else { return }
                    if let image {
                        self.memoryCache[key] = image
                        self.images[path] = image
                        self.failedPaths.remove(path)
                    } else {
                        self.failedPaths.insert(path)
                    }
                }
            }
        }
    }
}
