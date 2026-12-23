//
//  ScriptureReferenceTests.swift
//  CatholicBibleTests
//
//  매일미사 독서 참조 파서(ScriptureReference)의 회귀 테스트.
//  2026-09 수집 데이터에서 "1코린 12,31─13,13"처럼 하이픈(-) 대신 horizontal
//  bar(―)·box drawing(─) 문자가 장 넘김 범위에 섞여 들어와, 장을 넘어가는 독서가
//  첫 장만 표시되던 버그의 재발을 막는다.
//

import XCTest
@testable import CatholicBible

@MainActor
final class ScriptureReferenceTests: XCTestCase {

    // MARK: - 기본 파싱

    func testParseSingleChapterRange() {
        let c = ScriptureReference.parse("창세 18,1-10")
        XCTAssertEqual(c?.bookID, "gn")
        XCTAssertEqual(c?.chapter, 18)
        XCTAssertEqual(c?.verseStart, 1)
        XCTAssertEqual(c?.verseEnd, 10)
        XCTAssertNil(c?.endChapter)
    }

    func testParseWholeChapter() {
        let c = ScriptureReference.parse("시편 150")
        XCTAssertEqual(c?.bookID, "ps")
        XCTAssertEqual(c?.chapter, 150)
        XCTAssertEqual(c?.verseStart, 1)
    }

    // MARK: - 장을 넘기는 범위: 하이픈(-)·en dash(–)

    func testParseChapterCrossingWithHyphen() {
        let c = ScriptureReference.parse("1코린 12,31-13,13")
        XCTAssertEqual(c?.bookID, "1cor")
        XCTAssertEqual(c?.chapter, 12)
        XCTAssertEqual(c?.verseStart, 31)
        XCTAssertEqual(c?.endChapter, 13)
        XCTAssertEqual(c?.verseEnd, 13)
    }

    func testParseChapterCrossingWithEnDash() {
        let c = ScriptureReference.parse("1코린 12,31–13,13")
        XCTAssertEqual(c?.chapter, 12)
        XCTAssertEqual(c?.endChapter, 13)
        XCTAssertEqual(c?.verseEnd, 13)
    }

    // MARK: - 장을 넘기는 범위: 수집 데이터에 섞여 들어오는 대체 대시 문자

    /// DailyReadings_2026.json 실제 데이터: "1코린 12,31─13,13" (U+2500 box drawing)
    func testParseChapterCrossingWithBoxDrawingDash() {
        let c = ScriptureReference.parse("1코린 12,31─13,13")
        XCTAssertEqual(c?.bookID, "1cor")
        XCTAssertEqual(c?.chapter, 12)
        XCTAssertEqual(c?.verseStart, 31)
        XCTAssertEqual(c?.endChapter, 13)
        XCTAssertEqual(c?.verseEnd, 13)
    }

    /// DailyReadings 데이터에 함께 섞여 있는 또 다른 대시: U+2015 horizontal bar
    func testParseChapterCrossingWithHorizontalBar() {
        let c = ScriptureReference.parse("마태 26,14―27,66")
        XCTAssertEqual(c?.bookID, "mt")
        XCTAssertEqual(c?.chapter, 26)
        XCTAssertEqual(c?.verseStart, 14)
        XCTAssertEqual(c?.endChapter, 27)
        XCTAssertEqual(c?.verseEnd, 66)
    }

    // MARK: - segmentList: 장 넘김 구간이 여러 장에 걸쳐 모든 장을 채우는지

    func testSegmentListChapterCrossingFillsIntermediateChapters() {
        guard let (bookID, segs) = ScriptureReference.segmentList("1코린 12,31─13,13") else {
            return XCTFail("세그먼트를 만들지 못함")
        }
        XCTAssertEqual(bookID, "1cor")
        // 12장 31절부터 그 장 끝까지, 13장 1절부터 13절까지 두 구간이어야 한다
        // (12장만 보이고 13장이 통째로 빠지던 것이 이번에 고친 버그).
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].chapter, 12)
        XCTAssertEqual(segs[0].low, 31)
        XCTAssertEqual(segs[1].chapter, 13)
        XCTAssertEqual(segs[1].low, 1)
        XCTAssertEqual(segs[1].high, 13)
    }

    /// 세 장 이상 건너뛰는 경우 중간 장도 전부 구간에 포함되는지(본문 생략 방지).
    func testSegmentListSkipsNoIntermediateChapter() {
        guard let (_, segs) = ScriptureReference.segmentList("마태 26,14―28,20") else {
            return XCTFail("세그먼트를 만들지 못함")
        }
        let chapters = Set(segs.map { $0.chapter })
        XCTAssertTrue(chapters.contains(26))
        XCTAssertTrue(chapters.contains(27))  // 건너뛰면 안 되는 중간 장
        XCTAssertTrue(chapters.contains(28))
    }

    // MARK: - 불연속 구간(같은 장 안에서 '.'으로 구분)

    func testSegmentListDiscontinuousVerses() {
        guard let (bookID, segs) = ScriptureReference.segmentList("예레 26,11-16.24") else {
            return XCTFail("세그먼트를 만들지 못함")
        }
        XCTAssertEqual(bookID, "jer")
        XCTAssertEqual(segs.count, 2)
        XCTAssertEqual(segs[0].low, 11); XCTAssertEqual(segs[0].high, 16)
        XCTAssertEqual(segs[1].low, 24); XCTAssertEqual(segs[1].high, 24)
    }

    func testSegmentListMultipleCitations() {
        guard let (bookID, segs) = ScriptureReference.segmentList("나훔 2,1.3; 3,1-3.6-7") else {
            return XCTFail("세그먼트를 만들지 못함")
        }
        XCTAssertEqual(bookID, "na")
        XCTAssertEqual(segs.count, 4)
    }

    // MARK: - 매일미사 자료의 예외 표기

    /// 장이 하나뿐인 책은 절만 적는다. 7을 장 번호로 읽으면 안 된다.
    func testSingleChapterBooks() {
        let c = ScriptureReference.parse("필레 7-20")
        XCTAssertEqual(c?.chapter, 1)
        XCTAssertEqual(c?.verseStart, 7)
        XCTAssertEqual(c?.verseEnd, 20)

        let segs = ScriptureReference.segmentList("유다 17.20ㄴ-25")?.segments ?? []
        XCTAssertEqual(segs.map(\.chapter), [1, 1])
        XCTAssertEqual(segs.map(\.low), [17, 20])
        XCTAssertEqual(segs.map(\.high), [17, 25])
    }

    func testPeriodInsteadOfComma() {
        let segs = ScriptureReference.segmentList("창세 49.1-2.8-10")?.segments ?? []
        XCTAssertEqual(segs.map(\.chapter), [49, 49])
        XCTAssertEqual(segs.map(\.low), [1, 8])

        let crossing = ScriptureReference.segmentList("마르 8,34―9.1")?.segments ?? []
        XCTAssertEqual(crossing.map(\.chapter), [8, 9])
        XCTAssertEqual(crossing.last?.high, 1)
    }

    func testDiscontinuousEndIsNotMistakenForChapter() {
        let segs = ScriptureReference.segmentList("예레 26,11-16.24")?.segments ?? []
        XCTAssertEqual(segs.map(\.chapter), [26, 26])
    }
}
