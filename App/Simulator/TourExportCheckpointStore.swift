import Foundation
import MiOSFlasherCore

/// Single-checkpoint on-disk store for native demo-video export (build72).
///
/// Layout under Application Support (excluded from backup):
/// `MiOSFlasher/TourExportCheckpoint/<exportId>/`
///   - manifest.json (TourExportCheckpoint, atomically rewritten per segment)
///   - theme.ntm     (theme copy, so resume does not depend on the source)
///   - jobs.json     ([TourExportFrameJob], the exact deterministic tour)
///   - segment-<startFrame>.mp4 (committed segments)
///
/// Only one checkpoint is kept: starting a new export replaces the old one
/// after the user explicitly chooses to restart.
enum TourExportCheckpointStore {
    struct Loaded {
        var checkpoint: TourExportCheckpoint
        var jobs: [TourExportFrameJob]
        var themeData: Data
        var directory: URL
    }

    static var rootDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MiOSFlasher/TourExportCheckpoint", isDirectory: true)
    }

    static func directory(for checkpoint: TourExportCheckpoint) -> URL {
        rootDirectory.appendingPathComponent(checkpoint.exportId, isDirectory: true)
    }

    static func segmentFileName(startFrame: Int) -> String {
        "segment-\(startFrame).mp4"
    }

    /// Create a fresh checkpoint, replacing any previous one.
    static func create(checkpoint: TourExportCheckpoint,
                       jobs: [TourExportFrameJob],
                       themeData: Data) throws -> URL {
        deleteAll()
        let dir = directory(for: checkpoint)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        excludeFromBackup(dir)
        try themeData.write(to: dir.appendingPathComponent(checkpoint.themeFileName),
                            options: .atomic)
        let jobsData = try JSONEncoder().encode(jobs)
        try jobsData.write(to: dir.appendingPathComponent(checkpoint.jobsFileName),
                           options: .atomic)
        try save(checkpoint, in: dir)
        return dir
    }

    static func save(_ checkpoint: TourExportCheckpoint, in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(checkpoint)
        try data.write(to: directory.appendingPathComponent("manifest.json"),
                       options: .atomic)
    }

    /// Load the newest valid checkpoint. Segments whose files are missing or
    /// empty are truncated away (the manifest may have been written just
    /// before a kill), so resume restarts at the last intact segment.
    static func loadLatest() -> Loaded? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: rootDirectory, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return nil }
        let dirs = entries.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return a > b
        }
        for dir in dirs {
            if let loaded = load(from: dir) { return loaded }
        }
        return nil
    }

    private static func load(from dir: URL) -> Loaded? {
        let fm = FileManager.default
        guard let manifestData = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              var checkpoint = try? JSONDecoder().decode(TourExportCheckpoint.self,
                                                         from: manifestData),
              checkpoint.schemaVersion == 1,
              checkpoint.totalFrames > 0,
              let jobsData = try? Data(contentsOf: dir.appendingPathComponent(checkpoint.jobsFileName)),
              let jobs = try? JSONDecoder().decode([TourExportFrameJob].self, from: jobsData),
              jobs.count >= checkpoint.totalFrames,
              let themeData = try? Data(contentsOf: dir.appendingPathComponent(checkpoint.themeFileName)),
              themeData.count == checkpoint.themeByteCount
        else { return nil }
        // Keep only the contiguous prefix of segments with intact files.
        var cursor = 0
        var intact: [TourExportCheckpoint.Segment] = []
        for segment in checkpoint.segments.sorted(by: { $0.startFrame < $1.startFrame }) {
            guard segment.startFrame == cursor, segment.frameCount > 0 else { break }
            let url = dir.appendingPathComponent(segment.fileName)
            let size = (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            guard size > 0 else { break }
            intact.append(segment)
            cursor += segment.frameCount
        }
        if intact.count != checkpoint.segments.count {
            checkpoint.segments = intact
            try? save(checkpoint, in: dir)
        }
        return Loaded(checkpoint: checkpoint, jobs: jobs,
                      themeData: themeData, directory: dir)
    }

    static func delete(directory: URL) {
        try? FileManager.default.removeItem(at: directory)
    }

    static func deleteAll() {
        try? FileManager.default.removeItem(at: rootDirectory)
    }

    static func diskBytes(in directory: URL) -> Int {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: directory,
                                             includingPropertiesForKeys: [.fileSizeKey])
        else { return 0 }
        var total = 0
        for case let url as URL in enumerator {
            total += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        }
        return total
    }

    private static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }
}
