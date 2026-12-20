import Foundation
import MiOSFlasherCore

/// 录制文件存储：Documents/Recordings/*.json；另有打包的合成示例录制。
struct TelemetryRecordingStore {
    static let folderName = "Recordings"

    let rootDirectory: URL

    init(rootDirectory: URL? = nil) {
        if let rootDirectory = rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.rootDirectory = docs.appendingPathComponent(Self.folderName, isDirectory: true)
        }
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
    }

    func save(_ recording: TelemetryRecording) throws -> URL {
        ensureDirectory()
        let data = try recording.encodeJSON()
        let url = rootDirectory.appendingPathComponent("\(recording.id.uuidString).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    func delete(_ recording: TelemetryRecording) {
        let url = rootDirectory.appendingPathComponent("\(recording.id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
    }

    /// Saved recordings, newest first.
    func list() -> [TelemetryRecording] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(at: rootDirectory,
                                                     includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else {
            return []
        }
        var recordings: [TelemetryRecording] = []
        for url in urls where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let recording = try? TelemetryRecording.decodeJSON(data) {
                recordings.append(recording)
            }
        }
        return recordings.sorted { $0.createdAt > $1.createdAt }
    }

    /// Bundled synthetic sample recording (works without a vehicle).
    static func loadBundledSample() -> TelemetryRecording? {
        let candidates = [
            Bundle.main.url(forResource: "sample_recording", withExtension: "json", subdirectory: "Simulator"),
            Bundle.main.url(forResource: "sample_recording", withExtension: "json"),
        ].compactMap { $0 }
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let recording = try? TelemetryRecording.decodeJSON(data) {
                return recording
            }
        }
        return nil
    }
}
