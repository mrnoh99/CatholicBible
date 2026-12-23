//
//  AnnotationStorePersistenceTests.swift
//  CatholicBibleTests
//
//  노트 파일이 손상되거나 백업·복원을 거쳐도 노트를 잃지 않는지.
//

import XCTest
@testable import CatholicBible

@MainActor
final class AnnotationStorePersistenceTests: XCTestCase {

    private func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func note(_ verse: String, _ text: String) -> Note {
        Note(verse: VerseRef(bookID: "jn", chapter: 3, verse: verse), text: text)
    }

    func testNotesSurviveReload() throws {
        let dir = try makeDirectory()
        AnnotationStore(directory: dir).save(note("16", "메모"))

        let reloaded = AnnotationStore(directory: dir)
        XCTAssertEqual(reloaded.notes.map(\.text), ["메모"])
        XCTAssertNil(reloaded.unreadableNotesFile)
    }

    func testUnreadableNotesAreKeptInsteadOfOverwritten() throws {
        let dir = try makeDirectory()
        let broken = Data("[{\"text\":".utf8)
        try broken.write(to: dir.appendingPathComponent("notes.json"))

        let store = AnnotationStore(directory: dir)
        store.save(note("16", "새 메모"))

        let kept = try XCTUnwrap(store.unreadableNotesFile)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(kept)), broken)
        XCTAssertEqual(AnnotationStore(directory: dir).notes.map(\.text), ["새 메모"])
    }

    func testKeptNotesAreMergedBackOnceReadable() throws {
        let dir = try makeDirectory()
        AnnotationStore(directory: dir).save(note("16", "새 메모"))
        let kept = dir.appendingPathComponent("notes-unreadable-1.json")
        try JSONEncoder().encode([note("17", "옛 메모")]).write(to: kept)

        XCTAssertEqual(Set(AnnotationStore(directory: dir).notes.map(\.text)), ["새 메모", "옛 메모"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertEqual(AnnotationStore(directory: dir).notes.count, 2)
    }

    func testDeletedNoteStaysDeleted() throws {
        let dir = try makeDirectory()
        let store = AnnotationStore(directory: dir)
        store.save(note("16", "지울 메모"))
        store.delete(try XCTUnwrap(store.notes.first))

        XCTAssertTrue(AnnotationStore(directory: dir).notes.isEmpty)
    }

    func testBackupRoundTrip() throws {
        let manager = BackupManager()
        let lastDate = manager.lastBackupDate
        let source = AnnotationStore(directory: try makeDirectory())
        source.save(note("16", "백업할 메모"))

        let path = try manager.backup(annotationStore: source).get()
        defer {
            try? FileManager.default.removeItem(at: path)
            manager.lastBackupDate = lastDate
        }
        XCTAssertNil(manager.lastBackupError)
        XCTAssertTrue(manager.listBackups().contains { $0.name == path.lastPathComponent })

        let target = AnnotationStore(directory: try makeDirectory())
        try manager.restore(from: path, to: target).get()
        XCTAssertEqual(target.notes.map(\.text), ["백업할 메모"])
    }
}
