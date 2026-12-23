//
//  AnnotationStoreMergeTests.swift
//  CatholicBibleTests
//
//  AnnotationStore.mergingDuplicates(_:)의 회귀 테스트.
//  같은 절에 노트가 둘 이상 있으면(예: 다른 기기의 백업 복원) rebuildCache()의
//  Dictionary(uniqueKeysWithValues:)가 트랩해 앱이 시작하자마자 크래시했다
//  (2026-09 PR #4). 이 순수 함수가 중복을 안전하게 병합하는지 여기서 고정한다.
//

import XCTest
@testable import CatholicBible

@MainActor
final class AnnotationStoreMergeTests: XCTestCase {

    private func note(_ verse: VerseRef, text: String, minutesAgo: Double,
                       attachments: [Attachment] = []) -> Note {
        Note(verse: verse, text: text, attachments: attachments,
             created: Date().addingTimeInterval(-minutesAgo * 60 - 60),
             modified: Date().addingTimeInterval(-minutesAgo * 60))
    }

    func testNoDuplicatesLeavesListUntouched() {
        let notes = [
            note(VerseRef(bookID: "jn", chapter: 3, verse: "16"), text: "A", minutesAgo: 10),
            note(VerseRef(bookID: "lk", chapter: 7, verse: "1"), text: "B", minutesAgo: 5),
        ]

        let result = AnnotationStore.mergingDuplicates(notes)

        XCTAssertFalse(result.changed)
        XCTAssertEqual(result.notes.count, 2)
    }

    /// 핵심 회귀 케이스: 같은 절에 노트가 둘이면 하나로 줄어야 하고(=다음 실행 때
    /// rebuildCache가 더 이상 트랩하지 않고), 최근 글이 보존돼야 한다.
    func testDuplicateVerseMergesIntoOne() {
        let verse = VerseRef(bookID: "jn", chapter: 3, verse: "16")
        let older = note(verse, text: "예전 메모", minutesAgo: 30)
        let newer = note(verse, text: "최근 메모", minutesAgo: 1)

        let result = AnnotationStore.mergingDuplicates([older, newer])

        XCTAssertTrue(result.changed)
        XCTAssertEqual(result.notes.count, 1)
        let merged = result.notes[0]
        XCTAssertTrue(merged.text.contains("최근 메모"))
        XCTAssertTrue(merged.text.contains("예전 메모"))
    }

    /// 중복에 달린 사진·오디오 등 첨부는 하나도 잃으면 안 된다.
    func testMergeKeepsAttachmentsFromBothDuplicates() {
        let verse = VerseRef(bookID: "mt", chapter: 5, verse: "3")
        let photo = Attachment(kind: .photo, filename: "photo1.jpg")
        let audio = Attachment(kind: .audio, filename: "audio1.m4a")
        let older = note(verse, text: "", minutesAgo: 20, attachments: [photo])
        let newer = note(verse, text: "", minutesAgo: 1, attachments: [audio])

        let result = AnnotationStore.mergingDuplicates([older, newer])

        XCTAssertEqual(result.notes.count, 1)
        let filenames = Set(result.notes[0].attachments.map(\.filename))
        XCTAssertEqual(filenames, ["photo1.jpg", "audio1.m4a"])
    }

    /// 중복이 아닌 노트의 순서·내용은 그대로 보존돼야 한다(여러 절이 섞여 있을 때).
    func testMergePreservesUnrelatedNotes() {
        let dupVerse = VerseRef(bookID: "jn", chapter: 3, verse: "16")
        let otherVerse = VerseRef(bookID: "gn", chapter: 1, verse: "1")
        let notes = [
            note(dupVerse, text: "첫번째", minutesAgo: 10),
            note(otherVerse, text: "안 겹침", minutesAgo: 8),
            note(dupVerse, text: "두번째", minutesAgo: 1),
        ]

        let result = AnnotationStore.mergingDuplicates(notes)

        XCTAssertEqual(result.notes.count, 2)
        XCTAssertTrue(result.notes.contains { $0.verse == otherVerse && $0.text == "안 겹침" })
    }
}
