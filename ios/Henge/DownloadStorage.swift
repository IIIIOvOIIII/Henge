import Foundation
import Combine
import SwiftUI

/// Keeps security-scoped access alive for the lifetime of the process.
/// A bookmark can resolve to a URL while a removable drive is unplugged, so
/// callers can report the disconnected volume instead of silently using an
/// internal path with the same machine UUID.
private final class BookmarkAccess: @unchecked Sendable {
    static let shared = BookmarkAccess()

    private let lock = NSLock()
    private var resolved: [String: URL] = [:]

    func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolve(_ bookmark: Data) -> URL? {
        let key = bookmark.base64EncodedString()
        lock.lock()
        if let url = resolved[key] {
            lock.unlock()
            return url
        }
        lock.unlock()

        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        // A disconnected drive can still resolve to its last URL. Reachability
        // is checked by DownloadStorage before an install starts.
        _ = url.startAccessingSecurityScopedResource()
        lock.lock()
        resolved[key] = url
        lock.unlock()
        return url
    }
}

private final class DownloadStorageState: @unchecked Sendable {
    let lock = NSLock()
    var externalRoot: URL?
    var externalBookmark: Data?
    var customIPSW: URL?
    var customIPSWBookmark: Data?
    var external = false
}

private let downloadStorageState = DownloadStorageState()

/// User-selected storage for restore images and newly installed VM disks.
/// Henge creates `Restore images` and `Henge Macs/<UUID>` below the selected
/// root. Existing internal Macs keep their original paths.
@MainActor
final class DownloadStorage: ObservableObject {
    static let shared = DownloadStorage()

    private static let rootBookmarkKey = "henge.storageRootBookmark"
    private static let rootNameKey = "henge.storageRootName"
    private static let ipswBookmarkKey = "henge.customIPSWBookmark"
    private static let ipswNameKey = "henge.customIPSWName"

    @Published private(set) var customDirectoryURL: URL?
    @Published private(set) var customDirectoryName: String?
    @Published private(set) var isExternal = false
    @Published private(set) var isReachable = true
    @Published private(set) var customIPSWURL: URL?
    @Published private(set) var customIPSWName: String?
    @Published private(set) var customIPSWReachable = false

    private init() {
        restoreRootBookmark()
        restoreIPSWBookmark()
    }

    nonisolated static var defaultDirectory: URL {
        Machines.root.appendingPathComponent("Restore images", isDirectory: true)
    }

    nonisolated static var usingExternalStorage: Bool {
        downloadStorageState.lock.lock()
        defer { downloadStorageState.lock.unlock() }
        return downloadStorageState.external
    }

    /// The selected root, or the internal Application Support directory.
    nonisolated static var currentRoot: URL {
        downloadStorageState.lock.lock()
        defer { downloadStorageState.lock.unlock() }
        return downloadStorageState.externalRoot ?? Machines.root
    }

    /// The directory in which restore images are kept.
    nonisolated static var currentDirectory: URL {
        currentRoot.appendingPathComponent("Restore images", isDirectory: true)
    }

    /// The directory for a newly installed VM.
    nonisolated static func machineDirectory(for id: UUID) -> URL {
        let root = currentRoot
        let parent = usingExternalStorage
            ? root.appendingPathComponent("Henge Macs", isDirectory: true)
            : root
        return parent.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    nonisolated static var currentRootBookmark: Data? {
        downloadStorageState.lock.lock()
        defer { downloadStorageState.lock.unlock() }
        return downloadStorageState.external ? downloadStorageState.externalBookmark : nil
    }

    nonisolated static func resolveBookmark(_ bookmark: Data) -> URL? {
        BookmarkAccess.shared.resolve(bookmark)
    }

    nonisolated static var currentIPSW: URL? {
        downloadStorageState.lock.lock()
        defer { downloadStorageState.lock.unlock() }
        return downloadStorageState.customIPSW
    }

    nonisolated static var currentIPSWReachable: Bool {
        downloadStorageState.lock.lock()
        defer { downloadStorageState.lock.unlock() }
        guard let url = downloadStorageState.customIPSW else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    var locationDisplayName: String {
        isExternal ? "External: \(customDirectoryName ?? "Storage")" : "Internal Storage"
    }

    nonisolated static func availableSpace(at url: URL) -> Int64? {
        let values = try? url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ])
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        if let available = values?.volumeAvailableCapacity, available > 0 {
            return Int64(available)
        }
        return nil
    }

    var internalAvailableSpace: Int64? {
        Self.availableSpace(at: URL(fileURLWithPath: NSHomeDirectory()))
    }

    var externalAvailableSpace: Int64? {
        guard isExternal, isReachable, let url = customDirectoryURL else { return nil }
        return Self.availableSpace(at: url)
    }

    var availableSpace: Int64? {
        isExternal ? externalAvailableSpace : internalAvailableSpace
    }

    /// Selects a folder from Files. The folder remains the root for both
    /// restore images and newly installed VM disks.
    @discardableResult
    func setCustomDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            HengeLog.log("storage", "selected storage is not a directory")
            return false
        }
        let started = url.startAccessingSecurityScopedResource()
        guard started || FileManager.default.fileExists(atPath: url.path) else {
            HengeLog.log("storage", "selected storage is not accessible")
            return false
        }
        guard let bookmark = try? BookmarkAccess.shared.bookmark(for: url) else {
            HengeLog.log("storage", "could not create storage bookmark")
            return false
        }

        let name = url.lastPathComponent.isEmpty ? "External Storage" : url.lastPathComponent
        downloadStorageState.lock.lock()
        downloadStorageState.externalRoot = url
        downloadStorageState.externalBookmark = bookmark
        downloadStorageState.external = true
        downloadStorageState.lock.unlock()
        UserDefaults.standard.set(bookmark, forKey: Self.rootBookmarkKey)
        UserDefaults.standard.set(name, forKey: Self.rootNameKey)

        customDirectoryURL = url
        customDirectoryName = name
        isExternal = true
        isReachable = true
        HengeLog.log("storage", "external storage selected: \(name)")
        return true
    }

    func resetToDefault() {
        downloadStorageState.lock.lock()
        downloadStorageState.externalRoot = nil
        downloadStorageState.externalBookmark = nil
        downloadStorageState.external = false
        downloadStorageState.lock.unlock()
        UserDefaults.standard.removeObject(forKey: Self.rootBookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.rootNameKey)
        customDirectoryURL = nil
        customDirectoryName = nil
        isExternal = false
        isReachable = true
        HengeLog.log("storage", "storage reset to internal")
    }

    /// Selects an existing IPSW. Henge never deletes a user-selected file.
    @discardableResult
    func setCustomIPSW(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            HengeLog.log("storage", "selected IPSW is not a file")
            return false
        }
        let started = url.startAccessingSecurityScopedResource()
        guard started || FileManager.default.fileExists(atPath: url.path) else {
            HengeLog.log("storage", "selected IPSW is not accessible")
            return false
        }
        guard let bookmark = try? BookmarkAccess.shared.bookmark(for: url) else {
            HengeLog.log("storage", "could not create IPSW bookmark")
            return false
        }

        downloadStorageState.lock.lock()
        downloadStorageState.customIPSW = url
        downloadStorageState.customIPSWBookmark = bookmark
        downloadStorageState.lock.unlock()
        UserDefaults.standard.set(bookmark, forKey: Self.ipswBookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: Self.ipswNameKey)
        customIPSWURL = url
        customIPSWName = url.lastPathComponent
        customIPSWReachable = true
        HengeLog.log("storage", "custom IPSW selected: \(url.lastPathComponent)")
        return true
    }

    func clearCustomIPSW() {
        downloadStorageState.lock.lock()
        downloadStorageState.customIPSW = nil
        downloadStorageState.customIPSWBookmark = nil
        downloadStorageState.lock.unlock()
        UserDefaults.standard.removeObject(forKey: Self.ipswBookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.ipswNameKey)
        customIPSWURL = nil
        customIPSWName = nil
        customIPSWReachable = false
    }

    /// Called before an install and when the app returns to the foreground.
    func checkReachability() {
        if isExternal, let url = customDirectoryURL {
            isReachable = FileManager.default.fileExists(atPath: url.path)
        }
        if let url = customIPSWURL {
            customIPSWReachable = FileManager.default.fileExists(atPath: url.path)
        }
    }

    private func restoreRootBookmark() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.rootBookmarkKey) else { return }
        let name = UserDefaults.standard.string(forKey: Self.rootNameKey) ?? "External Storage"
        guard let url = BookmarkAccess.shared.resolve(bookmark) else {
            customDirectoryName = name
            isExternal = true
            isReachable = false
            downloadStorageState.lock.lock()
            downloadStorageState.externalBookmark = bookmark
            downloadStorageState.external = true
            downloadStorageState.lock.unlock()
            return
        }
        let reachable = FileManager.default.fileExists(atPath: url.path)
        downloadStorageState.lock.lock()
        downloadStorageState.externalRoot = url
        downloadStorageState.externalBookmark = bookmark
        downloadStorageState.external = true
        downloadStorageState.lock.unlock()
        customDirectoryURL = url
        customDirectoryName = name
        isExternal = true
        isReachable = reachable
    }

    private func restoreIPSWBookmark() {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.ipswBookmarkKey) else { return }
        let name = UserDefaults.standard.string(forKey: Self.ipswNameKey) ?? "Selected IPSW"
        guard let url = BookmarkAccess.shared.resolve(bookmark) else {
            customIPSWName = name
            customIPSWReachable = false
            downloadStorageState.lock.lock()
            downloadStorageState.customIPSWBookmark = bookmark
            downloadStorageState.lock.unlock()
            return
        }
        downloadStorageState.lock.lock()
        downloadStorageState.customIPSW = url
        downloadStorageState.customIPSWBookmark = bookmark
        downloadStorageState.lock.unlock()
        customIPSWURL = url
        customIPSWName = name
        customIPSWReachable = FileManager.default.fileExists(atPath: url.path)
    }
}
