import Foundation

/// Only a wait that was already scheduled can resume automatically.
/// Once paste may have begun there is no reliable way to prove non-delivery.
struct SavedWake: Codable, Equatable {
    enum Phase: Codable, Equatable {
        case waiting(until: Date, minutes: Int)
        case watching(Watch)
        case retry
        case checkDraft
    }

    struct Watch: Codable, Equatable {
        let windowID: UInt32
        let pid: Int32
        let bundleID: String
        let launched: Date
        let deadline: Date
        let stillSeconds: Int

        func matches(_ window: WindowRef, launchedAt: Date?) -> Bool {
            window.id == windowID && window.pid == pid && window.bundle == bundleID && launched == launchedAt
        }
    }

    let bundle: URL
    let message: String
    let text: String
    let phase: Phase
}

/// One writer per login. Put the temporary file and its replacement in a
/// private directory on the same volume. No clipboard or image data is saved.
final class WakeStore {
    static var standardDirectory: URL {
        URL.applicationSupportDirectory.appending(path: "Tandem", directoryHint: .isDirectory)
    }

    private let file: URL
    private let lock: Int32
    private let temporary: URL

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        file = directory.appending(path: "pending-wake.json")
        temporary = directory.appending(path: "pending-wake.tmp")
        let fd = open(directory.appending(path: "wake.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw TandemError("Couldn’t open Tandem’s wake storage.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw TandemError("Another copy of Tandem is already managing wakes.")
        }
        lock = fd
        // An interrupted replacement never supersedes the last complete record.
        if unlink(temporary.path) != 0 && errno != ENOENT {
            throw TandemError("Couldn’t clean up the temporary wake file.")
        }
    }

    deinit { close(lock) }

    func load() throws -> SavedWake? {
        do {
            return try JSONDecoder().decode(SavedWake.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ wake: SavedWake) throws {
        let data = try JSONEncoder().encode(wake)
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw TandemError("Couldn’t save the wake. Check available disk space.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
        guard rename(temporary.path, file.path) == 0 else {
            throw TandemError("Couldn’t replace the pending wake.")
        }
    }

    func clear() throws {
        do { try FileManager.default.removeItem(at: file) }
        catch CocoaError.fileNoSuchFile {}
    }
}
