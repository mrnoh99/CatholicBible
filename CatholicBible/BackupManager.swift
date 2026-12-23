//
//  BackupManager.swift
//  CatholicBible
//
//  책갈피와 노트의 자동 백업을 관리한다.
//

import Foundation
#if os(iOS)
import UIKit
#else
import AppKit
#endif

enum BackupFrequency: String, CaseIterable {
    case daily = "매일"
    case weekly = "매주"
    case monthly = "매월"

    var id: String { self.rawValue }
}

@Observable
final class BackupManager {
    static let shared = BackupManager()

    private static let defaults = UserDefaults.standard
    private static let backupDirName = "Backups"
    private static let lastBackupKey = "backupManager.lastBackupDate"
    private static let autoBackupEnabledKey = "backupManager.autoBackupEnabled"
    private static let backupFrequencyKey = "backupManager.backupFrequency"
    private static let deviceIdKey = "backupManager.deviceId"
    private static let customBackupDirKey = "backupManager.customBackupDir"
    private static let lastErrorKey = "backupManager.lastError"

    var isAutoBackupEnabled: Bool {
        get {
            Self.defaults.bool(forKey: Self.autoBackupEnabledKey)
        }
        set {
            Self.defaults.set(newValue, forKey: Self.autoBackupEnabledKey)
        }
    }

    var backupFrequency: BackupFrequency {
        get {
            let stored = Self.defaults.string(forKey: Self.backupFrequencyKey) ?? "매주"
            return BackupFrequency(rawValue: stored) ?? .weekly
        }
        set {
            Self.defaults.set(newValue.rawValue, forKey: Self.backupFrequencyKey)
        }
    }

    var lastBackupDate: Date? {
        get {
            Self.defaults.object(forKey: Self.lastBackupKey) as? Date
        }
        set {
            if let date = newValue {
                Self.defaults.set(date, forKey: Self.lastBackupKey)
            } else {
                Self.defaults.removeObject(forKey: Self.lastBackupKey)
            }
        }
    }

    var customBackupDirBookmark: Data? {
        get {
            Self.defaults.data(forKey: Self.customBackupDirKey)
        }
        set {
            if let data = newValue {
                Self.defaults.set(data, forKey: Self.customBackupDirKey)
            } else {
                Self.defaults.removeObject(forKey: Self.customBackupDirKey)
            }
        }
    }

    /// 가장 최근 백업이 실패했으면 그 이유
    private(set) var lastBackupError: String? = BackupManager.defaults.string(forKey: BackupManager.lastErrorKey) {
        didSet { Self.defaults.set(lastBackupError, forKey: Self.lastErrorKey) }
    }

    private let backupDir: URL
    private let deviceId: String
    private var customBackupDir: URL?

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        backupDir = docs.appendingPathComponent(Self.backupDirName, isDirectory: true)
        try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)

        // 기기 ID 설정 (처음 한 번만 생성)
        if let saved = Self.defaults.string(forKey: Self.deviceIdKey) {
            self.deviceId = saved
        } else {
            let newId: String
            #if os(iOS)
            newId = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
            #else
            newId = UUID().uuidString
            #endif
            Self.defaults.set(newId, forKey: Self.deviceIdKey)
            self.deviceId = newId
        }

        // 저장된 커스텀 폴더 복원 시도
        if let bookmark = self.customBackupDirBookmark {
            do {
                var isStale = false
                let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
                if isStale {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let newBookmark = try url.bookmarkData(options: .minimalBookmark)
                    Self.defaults.set(newBookmark, forKey: Self.customBackupDirKey)
                }
                self.customBackupDir = url
            } catch {
                dprint("❌ 저장된 백업 폴더 복원 실패: \(error)")
            }
        }
    }

    // MARK: - 백업 폴더 설정

    func setCustomBackupDirectory(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            // 선택된 폴더에 접근 권한 확인
            _ = try url.resourceValues(forKeys: [.isDirectoryKey])
            let bookmark = try url.bookmarkData(options: .minimalBookmark)
            self.customBackupDirBookmark = bookmark
            self.customBackupDir = url
            dprint("✅ 백업 폴더 설정 완료: \(url.lastPathComponent)")
        } catch {
            dprint("❌ 백업 폴더 설정 실패: \(error)")
        }
    }

    func getBackupDirectory() -> URL {
        if let custom = customBackupDir {
            return custom
        }
        return backupDir
    }

    func getBackupDirectoryName() -> String {
        if let custom = customBackupDir {
            return custom.lastPathComponent
        }
        return "로컬 백업"
    }

    func clearCustomBackupDirectory() {
        self.customBackupDirBookmark = nil
        self.customBackupDir = nil
        dprint("✅ 커스텀 백업 폴더 설정 해제")
    }

    func hasCustomBackupDirectory() -> Bool {
        customBackupDir != nil
    }

    // MARK: - 기기 정보

    func getDeviceIdentifier() -> String {
        deviceId
    }

    func getDeviceName() -> String {
        #if os(iOS)
        return UIDevice.current.name
        #else
        return Host.current().localizedName ?? NSLocalizedString("macOS Device", comment: "Default macOS device name")
        #endif
    }

    // MARK: - Private Helpers

    /// 사용자가 고른 폴더는 앱을 다시 켠 뒤에는 쓸 때마다 접근 권한을 얻어야 한다.
    private func accessingBackupDirectory<T>(_ body: () throws -> T) rethrows -> T {
        let scoped = customBackupDir?.startAccessingSecurityScopedResource() ?? false
        defer { if scoped { customBackupDir?.stopAccessingSecurityScopedResource() } }
        return try body()
    }

    private func copyBackupItem(from source: URL, to destination: URL) throws {
        let tempPath = destination.deletingLastPathComponent().appendingPathComponent(destination.lastPathComponent + ".tmp")

        if FileManager.default.fileExists(atPath: tempPath.path) {
            try? FileManager.default.removeItem(at: tempPath)
        }

        try FileManager.default.copyItem(at: source, to: tempPath)

        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }

        try FileManager.default.moveItem(at: tempPath, to: destination)
    }

    // MARK: - 자동 백업 체크

    func shouldBackup() -> Bool {
        guard isAutoBackupEnabled else { return false }
        guard let lastDate = lastBackupDate else { return true }

        let calendar = Calendar.current
        let now = Date()

        switch backupFrequency {
        case .daily:
            return !calendar.isDateInToday(lastDate)
        case .weekly:
            let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now
            return lastDate < sevenDaysAgo
        case .monthly:
            let thirtyDaysAgo = calendar.date(byAdding: .day, value: -30, to: now) ?? now
            return lastDate < thirtyDaysAgo
        }
    }

    // MARK: - 백업 생성

    func backup(annotationStore: AnnotationStore) -> Result<URL, Error> {
        let result = accessingBackupDirectory { writeBackup(of: annotationStore) }
        switch result {
        case .success: lastBackupError = nil
        case .failure(let error): lastBackupError = error.localizedDescription
        }
        return result
    }

    private func writeBackup(of annotationStore: AnnotationStore) -> Result<URL, Error> {
        let timestamp = ISO8601DateFormatter().string(from: Date()).prefix(19).replacingOccurrences(of: ":", with: "-")
        let backupName = "backup_\(timestamp)"
        let selectedDir = getBackupDirectory()
        let backupPath = selectedDir.appendingPathComponent(backupName, isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: backupPath, withIntermediateDirectories: true)

            // 책갈피 백업
            let bookmarksData = try JSONEncoder().encode(annotationStore.sortedBookmarks)
            try bookmarksData.write(to: backupPath.appendingPathComponent("bookmarks.json"))

            // 노트 백업
            let notesData = try JSONEncoder().encode(annotationStore.notes)
            try notesData.write(to: backupPath.appendingPathComponent("notes.json"))

            // 미디어 파일 백업
            let mediaSourceDir = annotationStore.mediaDir
            if FileManager.default.fileExists(atPath: mediaSourceDir.path) {
                let mediaBackupDir = backupPath.appendingPathComponent("NoteMedia", isDirectory: true)
                try FileManager.default.createDirectory(at: mediaBackupDir, withIntermediateDirectories: true)

                let mediaFiles = try FileManager.default.contentsOfDirectory(at: mediaSourceDir, includingPropertiesForKeys: nil)
                for file in mediaFiles {
                    try FileManager.default.copyItem(at: file, to: mediaBackupDir.appendingPathComponent(file.lastPathComponent))
                }
            }

            // 메타데이터 저장
            let osVersion: String
            let deviceName: String
            #if os(iOS)
            osVersion = UIDevice.current.systemVersion
            deviceName = UIDevice.current.name
            #else
            osVersion = ProcessInfo.processInfo.operatingSystemVersionString
            deviceName = Host.current().localizedName ?? "macOS Device"
            #endif

            let metadata: [String: Any] = [
                "date": ISO8601DateFormatter().string(from: Date()),
                "appVersion": Bundle.main.appVersion,
                "osVersion": osVersion,
                "deviceName": deviceName,
                "deviceId": deviceId,
                "bookmarksCount": annotationStore.sortedBookmarks.count,
                "notesCount": annotationStore.notes.count
            ]
            let metadataData = try JSONSerialization.data(withJSONObject: metadata)
            try metadataData.write(to: backupPath.appendingPathComponent("metadata.json"))

            lastBackupDate = Date()
            return .success(backupPath)
        } catch {
            try? FileManager.default.removeItem(at: backupPath)   // 쓰다 만 백업은 남기지 않는다
            return .failure(error)
        }
    }

    // MARK: - 백업 복원

    func restore(from backupPath: URL, to annotationStore: AnnotationStore) -> Result<Void, Error> {
        accessingBackupDirectory { readBackup(at: backupPath, into: annotationStore) }
    }

    private func readBackup(at backupPath: URL, into annotationStore: AnnotationStore) -> Result<Void, Error> {
        do {
            // 책갈피 복원 (중복 방지)
            let bookmarksFile = backupPath.appendingPathComponent("bookmarks.json")
            if FileManager.default.fileExists(atPath: bookmarksFile.path) {
                let data = try Data(contentsOf: bookmarksFile)
                let bookmarks = try JSONDecoder().decode([VerseRef].self, from: data)

                // 기존 책갈피와 비교하여 새로운 것만 추가
                let existingBookmarks = Set(annotationStore.sortedBookmarks.map { "\($0.bookID),\($0.chapter),\($0.verse)" })
                for bookmark in bookmarks {
                    let key = "\(bookmark.bookID),\(bookmark.chapter),\(bookmark.verse)"
                    if !existingBookmarks.contains(key) {
                        annotationStore.addBookmark(bookmark)
                    }
                }
            }

            // 노트 복원 (중복 방지)
            let notesFile = backupPath.appendingPathComponent("notes.json")
            if FileManager.default.fileExists(atPath: notesFile.path) {
                let data = try Data(contentsOf: notesFile)
                let notes = try JSONDecoder().decode([Note].self, from: data)

                // 기존 노트와 비교하여 새로운 것만 추가
                let existingNoteIds = Set(annotationStore.notes.map { $0.id })
                for note in notes {
                    if !existingNoteIds.contains(note.id) {
                        annotationStore.save(note)
                    }
                }
            }

            // 미디어 파일 복원 (기존 파일이 있으면 건너뜀)
            let mediaBackupDir = backupPath.appendingPathComponent("NoteMedia")
            if FileManager.default.fileExists(atPath: mediaBackupDir.path) {
                try FileManager.default.createDirectory(at: annotationStore.mediaDir, withIntermediateDirectories: true)

                let mediaFiles = try FileManager.default.contentsOfDirectory(at: mediaBackupDir, includingPropertiesForKeys: nil)
                for file in mediaFiles {
                    let targetPath = annotationStore.mediaDir.appendingPathComponent(file.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: targetPath.path) {
                        try FileManager.default.copyItem(at: file, to: targetPath)
                    }
                }
            }

            return .success(())
        } catch {
            return .failure(error)
        }
    }

    // MARK: - 백업 관리

    func listBackups() -> [BackupInfo] {
        accessingBackupDirectory { readBackupList() }
    }

    private func readBackupList() -> [BackupInfo] {
        let selectedDir = getBackupDirectory()
        guard let contents = try? FileManager.default.contentsOfDirectory(at: selectedDir, includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return []
        }

        return contents.compactMap { url in
            let metadataFile = url.appendingPathComponent("metadata.json")
            guard let metadataData = try? Data(contentsOf: metadataFile),
                  let metadata = try? JSONSerialization.jsonObject(with: metadataData) as? [String: Any] else {
                dprint("[BackupManager] Warning: Corrupted backup metadata at \(url.lastPathComponent)")
                return nil
            }

            return BackupInfo(
                path: url,
                name: url.lastPathComponent,
                date: metadata["date"] as? String ?? "Unknown",
                bookmarksCount: metadata["bookmarksCount"] as? Int ?? 0,
                notesCount: metadata["notesCount"] as? Int ?? 0,
                deviceName: getDeviceName(),
                isFromCurrentDevice: true
            )
        }.sorted { ($0.date) > ($1.date) }
    }

    func deleteBackup(_ backup: BackupInfo) -> Result<Void, Error> {
        do {
            try accessingBackupDirectory { try FileManager.default.removeItem(at: backup.path) }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func exportBackup(_ backup: BackupInfo) -> URL? {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("backup.zip")

        do {
            try FileManager.default.copyItem(at: backup.path, to: temp)
            return temp
        } catch {
            return nil
        }
    }
}

struct BackupInfo: Identifiable {
    let id = UUID()
    let path: URL
    let name: String
    let date: String
    let bookmarksCount: Int
    let notesCount: Int
    let deviceName: String?
    let isFromCurrentDevice: Bool

    init(path: URL, name: String, date: String, bookmarksCount: Int, notesCount: Int, deviceName: String? = nil, isFromCurrentDevice: Bool = true) {
        self.path = path
        self.name = name
        self.date = date
        self.bookmarksCount = bookmarksCount
        self.notesCount = notesCount
        self.deviceName = deviceName
        self.isFromCurrentDevice = isFromCurrentDevice
    }
}

extension Bundle {
    var appVersion: String {
        (infoDictionary?["CFBundleShortVersionString"] as? String) ?? "Unknown"
    }
}
