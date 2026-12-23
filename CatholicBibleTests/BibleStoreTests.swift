//
//  BibleStoreTests.swift
//  CatholicBibleTests
//
//  판본 지연 로딩 테스트. 앱에 담긴 실제 JSON을 읽는다.
//

import XCTest
@testable import CatholicBible

@MainActor
final class BibleStoreTests: XCTestCase {

    private func edition(_ id: String) throws -> Edition { try XCTUnwrap(Editions.edition(id)) }

    func testInitialLoadReadsOnlyRequestedEdition() async throws {
        let store = BibleStore()
        await store.load(initial: [try edition("pslitur")])

        XCTAssertTrue(store.isLoaded)
        XCTAssertEqual(Array(store.editions.keys), ["pslitur"])
        XCTAssertEqual(store.availableEditions.map(\.id), Editions.all.map(\.id))
    }

    func testReadingUnloadedEditionStartsLoading() async throws {
        let store = BibleStore()
        let psalter = try edition("pscms"), psalms = try XCTUnwrap(Bible.book("ps"))

        XCTAssertTrue(store.verses(edition: psalter, book: psalms, chapter: 1).isEmpty)
        await store.ensureLoaded([psalter])

        XCTAssertTrue(store.isReady(psalter))
        XCTAssertFalse(store.verses(edition: psalter, book: psalms, chapter: 1).isEmpty)
    }

    func testWhenLoadedWaitsThenRunsSynchronouslyOnceReady() async throws {
        let store = BibleStore()
        let psalter = try edition("pslitur")
        let ran = expectation(description: "action")

        store.whenLoaded(psalter.id) {
            XCTAssertTrue(store.isReady(psalter))
            XCTAssertNil(store.preparingEditionName)
            ran.fulfill()
        }
        XCTAssertEqual(store.preparingEditionName, psalter.name)
        await fulfillment(of: [ran], timeout: 30)

        var ranAgain = false
        store.whenLoaded(psalter.id) { ranAgain = true }
        XCTAssertTrue(ranAgain)
    }

    func testSearchLoadsEditionOnDemand() async throws {
        let store = BibleStore()
        let hits = await store.searchAllWithOffset("주님", editions: [try edition("pslitur"), try edition("pscms")])
        XCTAssertFalse(hits.isEmpty)
    }

    func testAnnotatedEditionIsReadyTogetherWithItsNotes() async throws {
        let store = BibleStore(), notes = KnbNotesStore()
        store.notesStore = notes
        await store.ensureLoaded([try edition("nabre")])

        XCTAssertTrue(notes.hasData(edition: "nabre"))
        XCTAssertFalse(notes.hasData(edition: "knbnotes"))
    }

    /// hasText는 아직 읽지 않은 판본이 범위 안의 책을 모두 담고 있다고 가정한다.
    func testEveryEditionCoversItsScope() async {
        let store = BibleStore()
        await store.ensureLoaded(Editions.all)

        for edition in Editions.all {
            for book in edition.scope.books {
                for chapter in 1...book.chapterCount {
                    XCTAssertFalse(store.verses(edition: edition, book: book, chapter: chapter).isEmpty,
                                   "\(edition.id) \(book.id) \(chapter)")
                }
            }
        }
    }
}
