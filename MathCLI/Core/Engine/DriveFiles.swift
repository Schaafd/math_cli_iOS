import Foundation

/// Only access files with Math CLI's two-ID filename in the directory the
/// user picked. All provider I/O is coordinated and runs off the main actor.
nonisolated struct DriveFiles: Sendable {
    typealias Copies = [String: [String: NotebookReplica]]
    typealias Problem = NotebookReplica.Problem

    let folder: URL

    private func coordinated<T>(_ url: URL, writing: Bool = false, _ action: (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        var error: NSError?
        var result: Result<T, Error>?
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { actual in
                result = Result { try action(actual) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { actual in
                result = Result { try action(actual) }
            }
        }
        if let error { throw error }
        guard let result else { throw Problem.permission }
        return try result.get()
    }

    func read() throws -> Copies {
        let fm = FileManager.default
        let paths = try coordinated(folder) { root in
            try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        }
        var copies: Copies = [:]
        var total = 0
        var waiting = false
        for path in paths {
            let name = path.lastPathComponent
            if name.hasPrefix("."), name.hasSuffix(".icloud"),
               NotebookReplica.matches(String(name.dropFirst().dropLast(7))) {
                try fm.startDownloadingUbiquitousItem(at: path)
                waiting = true
                continue
            }
            guard NotebookReplica.matches(name) else { continue }
            let info = try path.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey,
                .ubiquitousItemDownloadingStatusKey, .ubiquitousItemHasUnresolvedConflictsKey])
            guard info.isSymbolicLink != true, info.ubiquitousItemHasUnresolvedConflicts != true else {
                throw Problem.collision
            }
            if info.ubiquitousItemDownloadingStatus == .notDownloaded {
                try fm.startDownloadingUbiquitousItem(at: path)
                waiting = true
                continue
            }
            let replica = try coordinated(path) { actual in
                let metadata = try actual.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
                      let size = metadata.fileSize, size <= NotebookReplica.limit else { throw Problem.invalid }
                total += size
                guard total <= 256 * 1024 * 1024 else { throw Problem.tooLarge }
                let file = try FileHandle(forReadingFrom: actual)
                defer { try? file.close() }
                let bytes = try file.read(upToCount: NotebookReplica.limit + 1) ?? Data()
                guard bytes.count == size else { throw Problem.invalid }
                return try NotebookReplica.read(bytes, named: name)
            }
            copies[replica.book, default: [:]][replica.writer] = replica
            guard copies.count <= 500 else { throw Problem.tooLarge }
        }
        guard !waiting else { throw Problem.downloading }
        return copies
    }

    func write(_ packets: [NotebookReplica]) throws {
        for packet in packets {
            let data = try packet.encoded()
            let path = folder.appendingPathComponent(packet.filename)
            try coordinated(path, writing: true) { actual in
                if FileManager.default.fileExists(atPath: actual.path) {
                    let metadata = try actual.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                                                                     .ubiquitousItemHasUnresolvedConflictsKey])
                    guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
                          metadata.ubiquitousItemHasUnresolvedConflicts != true else { throw Problem.collision }
                }
                try data.write(to: actual, options: .atomic)
            }
        }
    }
}
