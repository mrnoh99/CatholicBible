//
//  LiturgyStoreTests.swift
//  CatholicBibleTests
//
//  매일미사 자료가 빠지거나 다른 해 독서로 잘못 채워지지 않는지.
//

import XCTest
@testable import CatholicBible

@MainActor
final class LiturgyStoreTests: XCTestCase {

    private func loadedStore() async -> LiturgyStore {
        let store = LiturgyStore()
        await store.load()
        return store
    }

    func testEveryDayOf2027HasItsOwnReadings() async {
        let store = await loadedStore()
        let holySaturday = LDate.addDays(LiturgicalCalendar.easterDate(2027), -1)   // 낮 미사가 없는 날

        for offset in 0..<365 {
            let date = LDate.addDays(LDate.make(2027, 1, 1), offset)
            if date == holySaturday { continue }
            let day = store.stored(date)
            XCTAssertFalse(day?.title?.isEmpty ?? true, LDate.key(date))
            for role in ["제1독서", "복음"] {
                let reading = day?.readings.first { $0.role == role }
                XCTAssertNotNil(reading.flatMap { ScriptureReference.segmentList($0.reference) },
                                "\(LDate.key(date)) \(role): \(reading?.reference ?? "없음")")
            }
        }
    }

    func testStoredTitleIsUsed() async {
        let store = await loadedStore()
        XCTAssertEqual(store.title(LDate.make(2026, 12, 23)), "12월 23일")
        XCTAssertEqual(store.title(LDate.make(2027, 1, 25)), "성 바오로 사도의 회심 축일")
    }

    /// 자료가 없는 해는 그날 축일이 겹치지 않은 해의 독서로 채운다.
    func testYearWithoutDataUsesPlainWeekday() async {
        let store = await loadedStore()
        // 2030-01-22 연중 제2주간 화요일(짝수해)
        let date = LDate.make(2030, 1, 22)
        XCTAssertNil(store.stored(date))
        XCTAssertTrue(store.isReconstructed(date))
        XCTAssertEqual(store.title(date), "연중 제2주간 화요일")
    }
}
