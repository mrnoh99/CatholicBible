//
//  AnnotationStore.swift
//  CatholicBible
//
//  판본 공통 책갈피와 노트를 관리한다.
//  - 책갈피: VerseRef 집합 (UserDefaults에 JSON)
//  - 노트: [Note] (Documents/notes.json), 미디어 파일은 Documents/NoteMedia/
//
//  절 하나(VerseRef)에는 노트가 하나 대응한다(있으면 편집, 없으면 새로 만듦).
//

import Foundation
import Observation
import UIKit

@Observable
final class AnnotationStore {
    private static let defaults = UserDefaults.standard
    private static let bookmarksKey = "annotation.bookmarks"

    private(set) var bookmarks: Set<VerseRef> = []
    private(set) var notes: [Note] = []
    private var notesByVerse: [VerseRef: Note] = [:]
    private var sortedNotesByRecency: [Note]?

    private let docs: URL
    private let notesURL: URL
    let mediaDir: URL
    /// 저장된 노트를 읽지 못해 원본을 따로 보관했을 때 그 파일 이름
    private(set) var unreadableNotesFile: String?

    init(directory: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]) {
        docs = directory
        notesURL = docs.appendingPathComponent("notes.json")
        mediaDir = docs.appendingPathComponent("NoteMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        loadBookmarks()
        loadNotes()
    }

    private func rebuildCache() {
        // 같은 절에 노트가 둘 이상 있어도 크래시하지 않도록(uniqueKeysWithValues 는
        // 중복 키에서 트랩) 최근 수정본을 남긴다. 중복 자체는 loadNotes 에서 병합한다.
        notesByVerse = Dictionary(notes.map { ($0.verse, $0) },
                                  uniquingKeysWith: { a, b in a.modified >= b.modified ? a : b })
        sortedNotesByRecency = notes.sorted { $0.modified > $1.modified }
    }

    /// 같은 절에 대한 노트가 여럿이면 하나로 합친다(내용·첨부를 잃지 않게).
    /// 가장 최근에 고친 노트를 바탕으로, 다른 노트의 글과 첨부를 덧붙인다.
    /// 백업 복원 등으로 생긴 중복이 앱 시작 크래시를 일으키던 문제 대비.
    /// internal(기본 접근 수준)인 이유: 순수 함수라 유닛 테스트로 직접 검증한다.
    static func mergingDuplicates(_ notes: [Note]) -> (notes: [Note], changed: Bool) {
        var order: [VerseRef] = []
        var groups: [VerseRef: [Note]] = [:]
        for note in notes {
            if groups[note.verse] == nil { order.append(note.verse) }
            groups[note.verse, default: []].append(note)
        }
        guard order.count != notes.count else { return (notes, false) }

        let merged: [Note] = order.map { verse in
            let group = groups[verse]!.sorted { $0.modified > $1.modified }
            var base = group[0]
            for other in group.dropFirst() {
                let text = other.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty && !base.text.contains(text) {
                    base.text = base.text.isEmpty ? other.text : base.text + "\n\n" + other.text
                }
                for att in other.attachments where !base.attachments.contains(where: { $0.filename == att.filename }) {
                    base.attachments.append(att)
                }
                base.created = min(base.created, other.created)
            }
            return base
        }
        return (merged, true)
    }

    // MARK: - 책갈피 (판본 공통)

    func isBookmarked(_ ref: VerseRef) -> Bool { bookmarks.contains(ref) }

    func toggleBookmark(_ ref: VerseRef) {
        if bookmarks.contains(ref) { bookmarks.remove(ref) } else { bookmarks.insert(ref) }
        saveBookmarks()
    }

    func removeBookmark(_ ref: VerseRef) {
        bookmarks.remove(ref)
        saveBookmarks()
    }

    func addBookmark(_ ref: VerseRef) {
        bookmarks.insert(ref)
        saveBookmarks()
    }

    /// 성경 목차 순서로 정렬된 책갈피 목록
    var sortedBookmarks: [VerseRef] {
        bookmarks.sorted { $0.sortKey < $1.sortKey }
    }

    private func loadBookmarks() {
        guard let data = Self.defaults.data(forKey: Self.bookmarksKey),
              let saved = try? JSONDecoder().decode([VerseRef].self, from: data) else { return }
        bookmarks = Set(saved)
    }

    private func saveBookmarks() {
        if let data = try? JSONEncoder().encode(Array(bookmarks)) {
            Self.defaults.set(data, forKey: Self.bookmarksKey)
        }
    }

    // MARK: - 노트 (판본 공통)

    func note(for ref: VerseRef) -> Note? {
        notesByVerse[ref]
    }

    func hasNote(_ ref: VerseRef) -> Bool {
        guard let n = notesByVerse[ref] else { return false }
        return !n.isEmpty
    }

    /// 절에 대한 노트를 가져오거나 새로 만든다(저장은 save(_:)에서).
    func noteOrNew(for ref: VerseRef) -> Note {
        note(for: ref) ?? Note(verse: ref)
    }

    /// 노트를 저장(있으면 갱신, 없으면 추가). 빈 노트는 삭제한다.
    func save(_ note: Note) {
        var updated = note
        updated.modified = Date()
        if let idx = notes.firstIndex(where: { $0.id == note.id }) {
            if updated.isEmpty {
                deleteMedia(of: notes[idx])
                notes.remove(at: idx)
                notesByVerse.removeValue(forKey: updated.verse)
            } else {
                notes[idx] = updated
                notesByVerse[updated.verse] = updated
            }
        } else if let idx = notes.firstIndex(where: { $0.verse == updated.verse }) {
            // 다른 id 로 같은 절의 노트가 이미 있다(백업 복원 등). 새 항목을 끼워 넣으면
            // 같은 절 노트가 둘이 되어 다음 실행 때 크래시하므로 기존 노트에 합친다.
            if !updated.isEmpty {
                var merged = Self.mergingDuplicates([notes[idx], updated]).notes[0]
                merged.modified = updated.modified
                notes[idx] = merged
                notesByVerse[updated.verse] = merged
            }
        } else if !updated.isEmpty {
            notes.insert(updated, at: 0)
            notesByVerse[updated.verse] = updated
        }
        sortedNotesByRecency = nil
        persistNotes()
    }

    func delete(_ note: Note) {
        deleteMedia(of: note)
        notes.removeAll { $0.id == note.id }
        notesByVerse.removeValue(forKey: note.verse)
        sortedNotesByRecency = nil
        persistNotes()
    }

    /// 최근 수정순 노트 목록
    var notesByRecency: [Note] {
        if let cached = sortedNotesByRecency { return cached }
        let sorted = notes.sorted { $0.modified > $1.modified }
        sortedNotesByRecency = sorted
        return sorted
    }

    private func loadNotes() {
        var saved: [Note] = []
        if FileManager.default.fileExists(atPath: notesURL.path) {
            if let notes = Self.readNotes(notesURL) {
                saved = notes
            } else {
                // 그대로 두면 다음 저장이 덮어써 노트를 모두 잃는다. 원본을 옮겨 두고,
                // 다음 실행부터 다시 읽어 본다.
                let name = "\(Self.unreadablePrefix)\(Int(Date().timeIntervalSince1970)).json"
                try? FileManager.default.moveItem(at: notesURL, to: docs.appendingPathComponent(name))
                unreadableNotesFile = name
            }
        }
        let recovered = recoverUnreadableNotes()
        let deduped = Self.mergingDuplicates(saved + recovered.notes)
        notes = deduped.notes
        rebuildCache()
        if deduped.changed || !recovered.files.isEmpty {
            // 합친 결과가 저장된 뒤에만 보관본을 지운다.
            if persistNotes() { recovered.files.forEach { try? FileManager.default.removeItem(at: $0) } }
        }
    }

    private static let unreadablePrefix = "notes-unreadable-"

    private static func readNotes(_ url: URL) -> [Note]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([Note].self, from: data)
    }

    /// 예전에 읽지 못해 보관한 노트 파일 중 이제 읽히는 것
    private func recoverUnreadableNotes() -> (notes: [Note], files: [URL]) {
        let files = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: nil)) ?? []
        var result: (notes: [Note], files: [URL]) = ([], [])
        for file in files where file.lastPathComponent.hasPrefix(Self.unreadablePrefix) {
            guard let notes = Self.readNotes(file) else { continue }
            result.notes += notes
            result.files.append(file)
        }
        return result
    }

    @discardableResult
    private func persistNotes() -> Bool {
        guard let data = try? JSONEncoder().encode(notes) else { return false }
        return (try? data.write(to: notesURL, options: .atomic)) != nil
    }

    // MARK: - 미디어 파일

    func mediaURL(_ filename: String) -> URL {
        mediaDir.appendingPathComponent(filename)
    }

    func url(for attachment: Attachment) -> URL {
        mediaURL(attachment.filename)
    }

    /// 데이터를 미디어 폴더에 저장하고 첨부를 만든다.
    @discardableResult
    func addAttachment(kind: AttachmentKind, data: Data, ext: String) -> Attachment {
        let filename = "\(UUID().uuidString).\(ext)"
        try? data.write(to: mediaURL(filename), options: .atomic)
        return Attachment(kind: kind, filename: filename)
    }

    /// 기존 첨부 파일을 새 데이터로 덮어쓴다(손글씨 이어 그리기 등).
    func overwrite(_ attachment: Attachment, with data: Data) {
        try? data.write(to: mediaURL(attachment.filename), options: .atomic)
    }

    /// 첨부 파일의 원본 데이터를 읽는다.
    func data(for attachment: Attachment) -> Data? {
        try? Data(contentsOf: mediaURL(attachment.filename))
    }

    /// 외부 URL(카메라/피커 결과)을 미디어 폴더로 복사하고 첨부를 만든다.
    func addAttachment(kind: AttachmentKind, copyingFrom source: URL) -> Attachment? {
        let ext = source.pathExtension.isEmpty ? defaultExt(for: kind) : source.pathExtension
        let filename = "\(UUID().uuidString).\(ext)"
        let dest = mediaURL(filename)
        do {
            if source.startAccessingSecurityScopedResource() {
                defer { source.stopAccessingSecurityScopedResource() }
                try FileManager.default.copyItem(at: source, to: dest)
            } else {
                try FileManager.default.copyItem(at: source, to: dest)
            }
            return Attachment(kind: kind, filename: filename)
        } catch {
            return nil
        }
    }

    private func defaultExt(for kind: AttachmentKind) -> String {
        switch kind {
        case .photo:   return "jpg"
        case .drawing: return "png"
        case .audio:   return "m4a"
        case .video:   return "mov"
        }
    }

    private func deleteMedia(of note: Note) {
        for att in note.attachments {
            try? FileManager.default.removeItem(at: mediaURL(att.filename))
        }
    }

    // MARK: - 백업 / 복원 (외부 저장 — 버전 업·재설치에도 유지)

    /// 책갈피·노트·미디어를 한 파일로 묶어 내보낼 데이터를 만든다.
    /// 미디어 파일은 base64로 함께 담기므로 파일 하나만 보관하면 된다.
    func exportBackup() -> Data? {
        var mediaBlobs: [String: Data] = [:]
        for note in notes {
            for att in note.attachments where mediaBlobs[att.filename] == nil {
                if let bytes = try? Data(contentsOf: mediaURL(att.filename)) {
                    mediaBlobs[att.filename] = bytes
                }
            }
        }
        let backup = NoteBackup(exportedAt: Date(),
                                bookmarks: Array(bookmarks),
                                notes: notes,
                                media: mediaBlobs)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(backup)
    }

    /// 백업 데이터를 불러와 현재 자료에 병합한다(같은 절의 기존 노트는 보존).
    /// 돌려주는 값: (추가된 노트 수, 추가된 책갈피 수). 실패 시 nil.
    @discardableResult
    func importBackup(_ data: Data) -> (notes: Int, bookmarks: Int)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let backup = try? decoder.decode(NoteBackup.self, from: data) else { return nil }

        // 미디어 파일 복원(없는 것만 씀)
        for (filename, bytes) in backup.media {
            let url = mediaURL(filename)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? bytes.write(to: url, options: .atomic)
            }
        }
        // 노트 병합: 같은 id 또는 같은 절에 이미 노트가 있으면 건너뜀
        var addedNotes = 0
        for note in backup.notes {
            let exists = notes.contains { $0.id == note.id || $0.verse == note.verse }
            if !exists && !note.isEmpty {
                notes.append(note)
                addedNotes += 1
            }
        }
        // 책갈피 병합(합집합)
        let before = bookmarks.count
        bookmarks.formUnion(backup.bookmarks)
        let addedBookmarks = bookmarks.count - before

        rebuildCache()
        persistNotes()
        saveBookmarks()
        return (addedNotes, addedBookmarks)
    }

    /// 노트에서 첨부를 지우고(파일도 삭제) 갱신된 노트를 돌려준다.
    func removingAttachment(_ attachment: Attachment, from note: Note) -> Note {
        try? FileManager.default.removeItem(at: mediaURL(attachment.filename))
        var updated = note
        updated.attachments.removeAll { $0.id == attachment.id }
        return updated
    }
}
