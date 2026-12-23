//
//  BibleDataIntegrityTests.swift
//  CatholicBibleTests
//
//  Bible.booksByID / Editions.byID는 Dictionary(_, uniquingKeysWith:)로 중복 id가
//  있어도 더 이상 앱을 트랩시키지 않지만(릴리스에서는), 중복 자체는 여전히 버그다
//  (두 책이 같은 id를 공유하면 하나가 조용히 가려진다). assert는 디버그 빌드에서만
//  동작하므로, CI에서 항상 돌아가는 이 테스트로 "중복 없음"을 고정해 둔다.
//

import XCTest
@testable import CatholicBible

@MainActor
final class BibleDataIntegrityTests: XCTestCase {

    func testNoDuplicateBookIDs() {
        let ids = Bible.books.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Bible.books에 중복된 책 id가 있습니다: \(ids)")
    }

    func testNoDuplicateEditionIDs() {
        let ids = Editions.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Editions.all에 중복된 판본 id가 있습니다: \(ids)")
    }

    /// 73권(구약 46 + 신약 27)이라는 정본 권수가 깨지지 않는지(docs/DATA.md 기준).
    func testTotalBookCountMatchesCanon() {
        XCTAssertEqual(Bible.books.count, 73)
    }

    /// booksByID가 books 배열과 정확히 같은 id 집합을 담고 있는지.
    func testBooksByIDCoversAllBooks() {
        for book in Bible.books {
            XCTAssertEqual(Bible.booksByID[book.id]?.id, book.id, "\(book.id) 누락")
        }
    }
}
