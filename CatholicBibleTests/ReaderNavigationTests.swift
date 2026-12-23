//
//  ReaderNavigationTests.swift
//  CatholicBibleTests
//
//  ReaderNavigation의 대기 이동(pendingChapter/pendingBookID) 소비 규칙 테스트.
//  이 상태 머신의 타이밍 버그(매일미사 '본문 열기'를 처음 누르면 엉뚱한 장이
//  열리고 재시도해야 정상 동작하던 문제) 때문에 올 9월 PR을 세 번 연달아 냈다.
//  같은 class의 핵심 계약(hasPending/consumePending의 책 대조 규칙)을 여기 고정해
//  다음에 이 로직을 건드릴 때 바로 깨지는 걸 알 수 있게 한다.
//

import XCTest
@testable import CatholicBible

@MainActor
final class ReaderNavigationTests: XCTestCase {

    func testHasPendingMatchesExactBook() {
        let nav = ReaderNavigation()
        nav.open(bookID: "lk", chapter: 7)

        XCTAssertTrue(nav.hasPending(forBook: "lk"))
        XCTAssertFalse(nav.hasPending(forBook: "jn"))
    }

    func testHasPendingFalseAfterConsumption() {
        let nav = ReaderNavigation()
        nav.open(bookID: "lk", chapter: 7, verse: 1, verseEnd: 10)
        nav.pendingChapter = nil  // 리더가 장을 반영하면서 소비했다고 가정

        XCTAssertFalse(nav.hasPending(forBook: "lk"))
    }

    /// '본문 열기'로 구간 강조까지 열었을 때, 그 책을 여는 리더가 강조 시작
    /// 절로 한 번 스크롤하도록 consumePending이 시작 절을 돌려줘야 한다.
    func testConsumePendingReturnsHighlightStartVerseForMatchingBook() {
        let nav = ReaderNavigation()
        nav.open(bookID: "1cor", chapter: 12, verse: 31, verseEnd: 13, endChapter: 13)

        let scrollTarget = nav.consumePending(forBook: "1cor")

        XCTAssertEqual(scrollTarget, 31)
        // consumePending은 pendingBookID만 지우고 activeHighlight(강조 색)는 유지해야 한다
        // — 장을 넘기거나 판본을 바꿔도 강조가 이어지는 게 의도된 동작이다.
        XCTAssertNotNil(nav.activeHighlight)
    }

    /// 다른 책을 여는 리더는 이 대기 이동을 가로채면 안 된다(옛 리더가 사라지는
    /// 순간 대기값을 잘못 먹지 않도록 pendingBookID로 목표 책을 대조하는 규칙).
    func testConsumePendingReturnsNilForDifferentBook() {
        let nav = ReaderNavigation()
        nav.open(bookID: "lk", chapter: 7, verse: 31)

        let scrollTarget = nav.consumePending(forBook: "jn")

        XCTAssertNil(scrollTarget)
    }

    func testPendingBookIDNilMeansAnyBookMayConsume() {
        // goBack()/goForward()는 pendingBookID를 세팅하지 않는 경로가 있으므로
        // (history 복원), hasPending이 "대상 무관"으로 동작하는 경우도 지킨다.
        let nav = ReaderNavigation()
        nav.pendingChapter = 5
        nav.pendingBookID = nil

        XCTAssertTrue(nav.hasPending(forBook: "gn"))
        XCTAssertTrue(nav.hasPending(forBook: "mt"))
    }

    func testOpenRecordsHistoryAndSupportsBackForward() {
        let nav = ReaderNavigation()
        nav.open(bookID: "gn", chapter: 1)
        nav.open(bookID: "ex", chapter: 3)

        XCTAssertTrue(nav.canGoBack)
        XCTAssertFalse(nav.canGoForward)

        nav.goBack()
        XCTAssertEqual(nav.selectedBookID, "gn")
        XCTAssertTrue(nav.canGoForward)

        nav.goForward()
        XCTAssertEqual(nav.selectedBookID, "ex")
    }

    func testOpenDoesNotDuplicateConsecutiveHistoryEntries() {
        let nav = ReaderNavigation()
        nav.open(bookID: "gn", chapter: 1)
        nav.open(bookID: "gn", chapter: 1)

        XCTAssertEqual(nav.history.count, 1)
    }
}
