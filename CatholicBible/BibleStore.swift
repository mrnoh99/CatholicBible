//
//  BibleStore.swift
//  CatholicBible
//
//  번들된 판본별 본문 파일(Resources/BibleText_<판본id>.json)을 로드해
//  절 단위로 제공한다. 아직 수집되지 않은 판본/책은 빈 상태로 노출되어
//  서재·리더가 안내 문구를 대신 보여 준다 (scripts/fetch_cbck_bible.py 참고).
//

import Foundation
import Observation

/// BibleText_<판본>.json 파일 구조 (통합된 새 구조)
private nonisolated struct BibleTextFile: Decodable, Sendable {
    struct ChapterData: Decodable, Sendable {
        let verses: [String: String]  // 절 번호(문자열) → 본문
        let headings: [String: String]?  // 절 번호(문자열) → 제목
    }

    struct Metadata: Decodable, Sendable {
        let edition: String
        let source: String?
        let hasHeadings: Bool?
    }

    let metadata: Metadata?
    let translation: String?
    let source: String?
    let bookNames: [String: String]?
    /// 책 id → 장 번호(문자열) → ChapterData (verses + headings)
    let books: [String: [String: ChapterData]]
}

/// 소제목 JSON 파일 구조
private nonisolated struct HeadingsFile: Decodable, Sendable {
    struct Metadata: Decodable, Sendable {
        let edition: String?
        let source: String?
        let description: String?
    }

    let metadata: Metadata?
    let headings: [String: [String: [String: String]]]
}

/// 주석 JSON 파일 구조 (통합된 새 구조)
private nonisolated struct AnnotationFile: Decodable, Sendable {
    struct Metadata: Decodable, Sendable {
        let edition: String?
        let annotationType: String?
    }

    struct AnnotationEntry: Decodable, Sendable {
        let n: String  // 주석 번호
        let text: String  // 주석 텍스트
    }

    struct TitleEntry: Decodable, Sendable {
        let v: Int  // 절 번호
        let text: String  // 제목 텍스트
    }

    let metadata: Metadata?
    /// 책 id → 장(String) → [주석 항목]
    let annotations: [String: [String: [AnnotationEntry]]]?
    /// 책 id → 장(String) → [제목 항목]
    let titles: [String: [String: [TitleEntry]]]?

    enum CodingKeys: String, CodingKey {
        case metadata, annotations, titles
        // intros와 source는 무시됨 - 디코딩할 때 제외
    }
}

nonisolated struct Verse: Identifiable, Hashable, Sendable {
    let number: String
    let text: String

    var id: String { number }
}

nonisolated struct SectionTitle: Identifiable, Hashable, Sendable {
    let verse: String
    let text: String

    var id: String { verse }
}

nonisolated struct SearchHit: Identifiable, Hashable, Sendable {
    let editionID: String
    let bookID: String
    let chapter: Int
    let verse: String
    let text: String
    let annotationNumber: String?  // 주석 검색 결과의 주석 번호

    var id: String { "\(editionID)-\(bookID)-\(chapter)-\(verse)-\(annotationNumber ?? "")" }
}

/// 로드된 한 판본의 본문
nonisolated struct EditionText: Sendable {
    var translation: String
    var source: String
    var bookNames: [String: String]
    /// 책 id → 장 → 절 목록 (절 번호 순 정렬 완료)
    var books: [String: [Int: [Verse]]]
    /// 검색용 원본
    var rawBooks: [String: [String: [String: String]]]
    /// 주석 데이터 (책 id → 장(String) → 절(String) → 주석 텍스트)
    var annotations: [String: [String: [String: String]]] = [:]
    /// 소제목 데이터 (책 id → 장(String) → 절(String) → 제목 텍스트)
    var titles: [String: [String: [String: String]]] = [:]
}

/// 번들 JSON을 메인 스레드 밖에서 한 판본씩 디코딩한다.
private actor EditionDecoder {
    typealias VerseMap = [String: [String: [String: String]]]

    /// 주석 파일명 → 디코딩 결과 (knb와 knbnotes가 같은 파일을 쓴다)
    private var notesCache: [String: (annotations: VerseMap, titles: VerseMap)] = [:]

    func decode(_ editionID: String, from url: URL) -> EditionText? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            dprint("❌ 데이터 읽기 실패: \(editionID)")
            return nil
        }

        guard let file = try? JSONDecoder().decode(BibleTextFile.self, from: data) else {
            dprint("❌ JSON 디코딩 실패: \(editionID)")
            return nil
        }

        var indexed: [String: [Int: [Verse]]] = [:]
        var headingsFromFile: [String: [String: [String: String]]] = [:]

        for (bookID, chapters) in file.books {
            var chapterMap: [Int: [Verse]] = [:]
            var bookHeadings: [String: [String: String]] = [:]

            for (chapterKey, chapterData) in chapters {
                guard let chapterNumber = Int(chapterKey) else { continue }

                // Verse 로드 (새 구조: chapterData.verses)
                let mapped = chapterData.verses
                    .map { key, text in Verse(number: key, text: text) }
                    .sorted { BibleStore.compareVerseKeys($0.number, $1.number) }

                // 중복 절 제거 (같은 번호가 여러 번 나타나면 첫 번째만 유지)
                var seen = Set<String>()
                chapterMap[chapterNumber] = mapped.filter { seen.insert($0.number).inserted }

                // Heading 로드 (새 구조: chapterData.headings)
                // 참고: ncb는 이제 headings가 없음
                if let chapterHeadings = chapterData.headings, !chapterHeadings.isEmpty {
                    bookHeadings[chapterKey] = chapterHeadings
                }
            }

            if !chapterMap.isEmpty { indexed[bookID] = chapterMap }
            if !bookHeadings.isEmpty { headingsFromFile[bookID] = bookHeadings }
        }

        // 새로운 headings 파일 로드 (KnbHeadings_ko.json)
        // knb, knbnotes, ncb 모두 이 파일을 사용
        let shouldLoadCommonHeadings = ["knb", "knbnotes", "ncb"].contains(editionID)
        if shouldLoadCommonHeadings && headingsFromFile.isEmpty {
            if let headingsURL = Bundle.main.url(forResource: "KnbHeadings_ko", withExtension: "json"),
               let headingsData = try? Data(contentsOf: headingsURL, options: .mappedIfSafe),
               let headingsFile = try? JSONDecoder().decode(HeadingsFile.self, from: headingsData) {
                headingsFromFile = headingsFile.headings
                dprint("📖 \(editionID) headings 로드: KnbHeadings_ko.json")
            }
        }

        let notes = notesFile(for: editionID)
        let annotations = notes.annotations
        var titles = notes.titles

        // 파일의 제목과 주석의 제목 합치기
        for (bookID, bookHeadings) in headingsFromFile {
            if titles[bookID] == nil {
                titles[bookID] = [:]
            }
            for (chapterKey, chapterHeadings) in bookHeadings {
                if titles[bookID]![chapterKey] == nil {
                    titles[bookID]![chapterKey] = [:]
                }
                for (verseKey, headingText) in chapterHeadings {
                    var cleanHeading = headingText

                    // 제목이 너무 길면 parenthetical 절 마커 앞부분만 추출
                    // (예: 에스더의 경우 "모르도카이의 꿈 1(1)..." → "모르도카이의 꿈")
                    if headingText.count > 150 {
                        // "1(", "2(" 등의 parenthetical 절 마커로 시작하는 부분 찾기
                        if let regex = try? NSRegularExpression(pattern: "\\s+\\d+\\(", options: []) {
                            if let match = regex.firstMatch(in: headingText, options: [], range: NSRange(headingText.startIndex..., in: headingText)) {
                                if let range = Range(match.range, in: headingText) {
                                    cleanHeading = String(headingText[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                                }
                            }
                        }
                    }

                    // 정제된 제목이 유효한 제목 형식인지 확인 (너무 짧지 않고, 마침표로 끝남 또는 간단한 구문)
                    if cleanHeading.count > 3 && cleanHeading.count < 150 {
                        // 마침표로 끝나거나, 짧은 구문(5-30자 사이)이면 제목으로 인정
                        if cleanHeading.hasSuffix(".") || (cleanHeading.count < 30 && !cleanHeading.contains("\n")) {
                            // 이미 있는 제목이 없을 때만 파일의 제목 사용
                            if titles[bookID]![chapterKey]![verseKey] == nil {
                                titles[bookID]![chapterKey]![verseKey] = cleanHeading
                                // Sirach 1장 특수 제목 디버그
                                if bookID == "sir" && chapterKey == "1" && ["0", "1_intro", "1h"].contains(verseKey) {
                                    dprint("📌 Sirach 1 special heading added: '\(verseKey)' → '\(cleanHeading)'")
                                }
                            }
                        }
                    }
                }
            }
        }

        // knb와 ncb는 headings에서 주석 마크(번호) 제거
        // knbnotes는 주석 마크 유지
        if editionID == "knb" || editionID == "ncb" {
            for bookID in titles.keys {
                for chapterKey in titles[bookID]!.keys {
                    for verseKey in titles[bookID]![chapterKey]!.keys {
                        if let text = titles[bookID]![chapterKey]![verseKey] {
                            titles[bookID]![chapterKey]![verseKey] = BibleStore.removeAnnotationMarkers(from: text)
                        }
                    }
                }
            }
        }

        let annotationCount = annotations.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        let titleCount = titles.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        if annotationCount > 0 {
            dprint("✅ \(editionID) 주석 개수: \(annotationCount)개, 책: \(annotations.count)개")
        } else {
            dprint("⚠️ \(editionID) 주석: 없음")
        }
        if titleCount > 0 {
            dprint("[BibleStore] Edition '\(editionID)' has \(titleCount) titles")
        }

        // Translation과 source 처리 (새 구조 또는 레거시 호환)
        let translation = file.translation ?? file.metadata?.edition ?? editionID
        let source = file.source ?? file.metadata?.source ?? ""

        // rawBooks를 위해 chapterData에서 verse 추출
        var rawBooks: [String: [String: [String: String]]] = [:]
        for (bookID, chapters) in file.books {
            var bookVerses: [String: [String: String]] = [:]
            for (chapterKey, chapterData) in chapters {
                bookVerses[chapterKey] = chapterData.verses
            }
            if !bookVerses.isEmpty {
                rawBooks[bookID] = bookVerses
            }
        }

        return EditionText(translation: translation,
                           source: source,
                           bookNames: file.bookNames ?? [:],
                           books: indexed,
                           rawBooks: rawBooks,
                           annotations: annotations,
                           titles: titles)
    }

    private func notesFile(for editionID: String) -> (annotations: VerseMap, titles: VerseMap) {
        let annotationFileName = BibleStore.annotationFileName(for: editionID)
        // 빈 이름으로 찾으면 Bundle이 아무 json이나 돌려주므로 미리 거른다.
        guard !annotationFileName.isEmpty else { return ([:], [:]) }
        if let cached = notesCache[annotationFileName] { return cached }

        // 주석 로드 (새 구조: Notes 파일도 객체 기반)
        var annotations: [String: [String: [String: String]]] = [:]
        var titles: [String: [String: [String: String]]] = [:]
        dprint("📝 주석 로드 시도: \(editionID) → \(annotationFileName).json")

        if let annotationURL = Bundle.main.url(forResource: annotationFileName, withExtension: "json"),
           let annotationData = try? Data(contentsOf: annotationURL, options: .mappedIfSafe) {
            do {
                let annotationFile = try JSONDecoder().decode(AnnotationFile.self, from: annotationData)
                dprint("✅ \(editionID) 주석 로드 성공")

                // 주석 로드 (새 구조: AnnotationEntry 배열을 텍스트 사전으로 변환)
                if let annots = annotationFile.annotations {
                    for (bookID, chapters) in annots {
                        var bookAnnotations: [String: [String: String]] = [:]
                        for (chapterKey, entries) in chapters {
                            var chapterAnnotations: [String: String] = [:]
                            for entry in entries {
                                chapterAnnotations[entry.n] = entry.text
                            }
                            if !chapterAnnotations.isEmpty {
                                bookAnnotations[chapterKey] = chapterAnnotations
                            }
                        }
                        if !bookAnnotations.isEmpty {
                            annotations[bookID] = bookAnnotations
                        }
                    }
                }

                // 소제목 로드 (새 구조: TitleEntry 배열을 텍스트 사전으로 변환)
                if let ttls = annotationFile.titles {
                    for (bookID, chapters) in ttls {
                        var bookTitles: [String: [String: String]] = [:]
                        for (chapterKey, entries) in chapters {
                            var chapterTitles: [String: String] = [:]
                            for entry in entries {
                                // v는 Int이므로 String으로 변환
                                chapterTitles[String(entry.v)] = entry.text
                            }
                            if !chapterTitles.isEmpty {
                                bookTitles[chapterKey] = chapterTitles
                            }
                        }
                        if !bookTitles.isEmpty {
                            titles[bookID] = bookTitles
                        }
                    }
                }
            } catch {
                dprint("❌ \(editionID) 주석 디코딩 실패: \(error)")
            }
        } else {
            dprint("❌ \(editionID) 주석 파일 읽기 실패")
        }

        notesCache[annotationFileName] = (annotations, titles)
        return (annotations, titles)
    }
}

@Observable
final class BibleStore {
    /// 시작에 필요한 판본이 준비됐는지
    private(set) var isLoaded = false
    /// 전환하려고 불러오는 중인 판본 이름 (editionLoadingOverlay가 표시)
    private(set) var preparingEditionName: String?
    /// 로딩 중 표시할 메시지
    var loadingMessage: String = "준비 중..."
    /// 판본 id → 본문 (아직 읽지 않은 판본은 항목 자체가 없음)
    private(set) var editions: [String: EditionText] = [:]

    @ObservationIgnored private var loadTasks: [String: Task<Void, Never>] = [:]
    /// 주석 판본의 주석을 본문과 함께 준비시키기 위한 참조
    @ObservationIgnored var notesStore: KnbNotesStore?

    private static let decoder = EditionDecoder()
    /// 판본 id → 번들 본문 파일
    private static let textURLs: [String: URL] = Dictionary(uniqueKeysWithValues: Editions.byID.keys.compactMap { id in
        Bundle.main.url(forResource: "BibleText_\(id)", withExtension: "json").map { (id, $0) }
    })

    private nonisolated let referenceRegex = try! NSRegularExpression(pattern: "^(\\d+):(\\d+)(?:-(\\d+))?$")
    private static nonisolated let annotationMarkerRegex = try! NSRegularExpression(pattern: "\\s+\\d+\\).*", options: [])

    /// 시작 화면에 필요한 판본만 읽는다. 나머지는 처음 쓰일 때 읽는다.
    func load(initial: [Edition]) async {
        guard !isLoaded else { return }
        for edition in initial {
            loadingMessage = "\(edition.name) 로드 중..."
            await ensureLoaded([edition])
        }
        isLoaded = true
    }

    /// 이 판본들의 본문(주석 판본이면 KnbNotesStore의 주석까지)이 준비될 때까지 기다린다.
    func ensureLoaded(_ editions: [Edition]) async {
        for task in editions.compactMap({ loadTask(for: $0) }) { await task.value }
    }

    /// 판본이 준비된 뒤에 action을 실행한다. 이미 준비됐으면 바로(동기) 실행한다.
    /// 리더는 절 목록을 캐시하므로, 판본 전환은 본문을 읽은 다음에 해야 한다.
    func whenLoaded(_ editionID: String, perform action: @escaping @MainActor () -> Void) {
        guard let edition = Editions.edition(editionID), isLoading(edition) else {
            action()
            return
        }
        preparingEditionName = edition.name
        Task {
            await ensureLoaded([edition])
            preparingEditionName = nil
            action()
        }
    }

    @discardableResult
    private func loadTask(for edition: Edition) -> Task<Void, Never>? {
        if let task = loadTasks[edition.id] { return task }
        guard let url = Self.textURLs[edition.id] else { return nil }
        let task = Task {
            let notes = notesStore?.loadTask(for: edition.id)
            let text = await Self.decoder.decode(edition.id, from: url)
            await notes?.value
            if let text { self.editions[edition.id] = text }
        }
        loadTasks[edition.id] = task
        return task
    }

    fileprivate static nonisolated func annotationFileName(for editionID: String) -> String {
        switch editionID {
        case "knb", "knbnotes":
            return "KnbNotes"
        case "nabre":
            return "NabreNotes"
        case "ncb":
            return "NcbNotes"
        default:
            return ""
        }
    }

    /// NAB 같이 titles 파일이 없는 판본에서 verse 데이터를 분석해 제목 추출
    private static nonisolated func extractTitlesFromVerses(
        _ books: [String: [String: [String: String]]]
    ) -> [String: [String: [String: String]]] {
        var result: [String: [String: [String: String]]] = [:]

        for (bookID, chapters) in books {
            var bookTitles: [String: [String: String]] = [:]

            for (chapterKey, verses) in chapters {
                var chapterTitles: [String: String] = [:]

                for (verseKey, verseText) in verses {
                    // 제목 판별 기준
                    if Self.isLikelyTitle(verseText) {
                        chapterTitles[verseKey] = verseText
                    }
                }

                if !chapterTitles.isEmpty {
                    bookTitles[chapterKey] = chapterTitles
                }
            }

            if !bookTitles.isEmpty {
                result[bookID] = bookTitles
            }
        }

        return result
    }

    /// Verse 텍스트가 제목인지 판별
    private static nonisolated func isLikelyTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)

        // 기본 길이 체크 (제목은 보통 짧음)
        guard trimmed.count > 3 && trimmed.count < 150 else { return false }

        // 마침표로 끝나야 함
        guard trimmed.hasSuffix(".") else { return false }

        // 숫자가 많으면 제목이 아님
        let digitCount = trimmed.filter { $0.isNumber }.count
        guard digitCount < trimmed.count / 5 else { return false }

        let lowerText = trimmed.lowercased()

        // 제목처럼 보이는 시작 패턴
        let titlePatterns = [
            "the ", "teaching ", "parable ", "vision ", "prayer ", "psalm ",
            "blessed ", "produce ", "proclamation ", "song "
        ]
        let startsWithPattern = titlePatterns.contains { lowerText.hasPrefix($0) }

        // 일반 문장의 동사로 시작하면 제목이 아님
        let commonVerbStarts = [
            "when ", "then ", "said ", "behold ", "and ", "now ", "also ", "but ",
            "so ", "as ", "he ", "she ", "they ", "jesus ", "god ", "the lord "
        ]
        let startsWithVerb = commonVerbStarts.contains { lowerText.hasPrefix($0) }

        // 제목은 동사로 시작하지 않거나, 특정 제목 패턴을 가짐
        if startsWithPattern {
            return true
        }

        if startsWithVerb {
            return false
        }

        // 대문자로 시작하는 짧은 구문 중 쉼표가 없고 마침표로 끝남
        guard trimmed.first?.isUppercase == true else { return false }
        let hasComma = trimmed.filter { $0 == "," }.count > 0
        guard !hasComma || trimmed.filter({ $0 == "," }).count <= 1 else { return false }

        return true
    }

    // MARK: - 조회

    func isAvailable(_ edition: Edition) -> Bool { Self.textURLs[edition.id] != nil }

    func isReady(_ edition: Edition) -> Bool { editions[edition.id] != nil }

    /// 담겨 있지만 아직 읽지 않은 판본인지
    func isLoading(_ edition: Edition) -> Bool { isAvailable(edition) && !isReady(edition) }

    /// 읽지 않은 판본은 범위 안의 책을 모두 담고 있다고 본다(BibleStoreTests가 보장).
    func hasText(edition: Edition, book: BibleBook) -> Bool {
        guard let text = editions[edition.id] else {
            return isAvailable(edition) && edition.scope.contains(book)
        }
        return !(text.books[book.id]?.isEmpty ?? true)
    }

    /// 판본에 실제 담긴 책 수 / 목차상 책 수
    func availability(edition: Edition) -> (loaded: Int, total: Int) {
        let scoped = edition.scope.books
        let loaded = scoped.filter { hasText(edition: edition, book: $0) }.count
        return (loaded, scoped.count)
    }

    /// 아직 읽지 않은 판본이면 빈 목록을 주고 읽기를 시작한다(끝나면 관찰 중인 화면이 갱신됨).
    func verses(edition: Edition, book: BibleBook, chapter: Int) -> [Verse] {
        guard let text = editions[edition.id] else {
            loadTask(for: edition)
            return []
        }
        return text.books[book.id]?[chapter] ?? []
    }

    /// 판본 고유의 책 표시 이름 (없으면 기본 한국어 이름)
    func bookName(edition: Edition, book: BibleBook) -> String {
        editions[edition.id]?.bookNames[book.id] ?? book.name
    }

    func bookShortName(edition: Edition, book: BibleBook) -> String {
        editions[edition.id]?.bookNames[book.id] ?? book.shortName
    }

    /// 장의 소제목 목록 (절 번호 순서로)
    func titles(edition: Edition, book: BibleBook, chapter: Int) -> [SectionTitle] {
        guard let bookTitles = editions[edition.id]?.titles[book.id],
              let chapterTitles = bookTitles[String(chapter)] else { return [] }
        let result = chapterTitles
            .map { SectionTitle(verse: $0.key, text: $0.value) }
            .sorted { Self.compareVerseKeys($0.verse, $1.verse) }
        if edition.id == "nabre" && book.id == "gn" && chapter == 1 {
            dprint("[NABRE] titles() for Genesis Ch1: \(result.count) titles, verses: \(result.map { $0.verse })")
        }
        return result
    }

    fileprivate static nonisolated func compareVerseKeys(_ a: String, _ b: String) -> Bool {
        // "1", "2", "10", "1(1)", "1(2)", "1(10)" 등을 올바르게 정렬
        let aIsParenthetical = a.contains("(")
        let bIsParenthetical = b.contains("(")

        // 기본 번호 추출
        let aBase = Int(a.split(separator: "(").first.map(String.init) ?? a) ?? Int.max
        let bBase = Int(b.split(separator: "(").first.map(String.init) ?? b) ?? Int.max

        // 기본 번호가 다르면 기본 번호로 정렬
        if aBase != bBase { return aBase < bBase }

        // 기본 번호가 같으면 - 일반절 먼저, 그 다음 parenthetical
        if aIsParenthetical != bIsParenthetical {
            return !aIsParenthetical  // a가 일반절이면 true (더 먼저)
        }

        // 둘 다 parenthetical인 경우 괄호 안의 번호로 정렬
        if aIsParenthetical && bIsParenthetical {
            let aInner = Int(a.split(separator: "(").dropFirst().first?.trimmingCharacters(in: CharacterSet(charactersIn: ")")) ?? "") ?? Int.max
            let bInner = Int(b.split(separator: "(").dropFirst().first?.trimmingCharacters(in: CharacterSet(charactersIn: ")")) ?? "") ?? Int.max
            return aInner < bInner
        }

        return a < b
    }

    fileprivate static nonisolated func removeAnnotationMarkers(from text: String) -> String {
        // 주석 마크 제거: "천지 창조 1)" → "천지 창조"
        // 형식: "제목 번호)" 또는 "제목 번호)..." 등
        let range = NSRange(text.startIndex..., in: text)
        if let match = annotationMarkerRegex.firstMatch(in: text, options: [], range: range) {
            if let matchRange = Range(match.range, in: text) {
                return String(text[..<matchRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }

    // MARK: - 검색 (현재 판본 안에서)

    func search(_ query: String, edition: Edition, mode: SearchMode = .text, limit: Int = 200) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }
        await ensureLoaded([edition])
        guard let text = editions[edition.id] else { return [] }
        let snapshot = text.rawBooks
        let order = edition.scope.books.map(\.id)
        let editionID = edition.id

        return await Task.detached(priority: .userInitiated) {
            var hits: [SearchHit] = []

            switch mode {
            case .text:
                hits = self.searchByText(trimmed, snapshot: snapshot, order: order, editionID: editionID, limit: limit)
            case .reference:
                hits = self.searchByReference(trimmed, snapshot: snapshot, order: order, editionID: editionID, limit: limit)
            }

            return hits
        }.value
    }

    nonisolated private func searchByText(_ query: String, snapshot: [String: [String: [String: String]]],
                             order: [String], editionID: String, limit: Int, offset: Int = 0) -> [SearchHit] {
        let (orTerms, andTerms) = parseSearchTerms(query)
        guard !orTerms.isEmpty || !andTerms.isEmpty else { return [] }

        var hits: [SearchHit] = []
        var matched = 0

        outer: for bookID in order {
            guard let chapters = snapshot[bookID] else { continue }
            let chapterNumbers = chapters.keys.compactMap { Int($0) }.sorted()
            for chapterNumber in chapterNumbers {
                guard let verses = chapters[String(chapterNumber)] else { continue }
                let verseKeys = verses.keys.sorted { Self.compareVerseKeys($0, $1) }
                for verseKey in verseKeys {
                    guard let verseText = verses[verseKey] else { continue }
                    let matches = !orTerms.isEmpty
                        ? orTerms.contains { verseText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                        : andTerms.allSatisfy { verseText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }

                    if matches {
                        if matched >= offset && hits.count < limit {
                            hits.append(SearchHit(editionID: editionID, bookID: bookID,
                                                chapter: chapterNumber, verse: verseKey,
                                                text: verseText, annotationNumber: nil))
                        }
                        matched += 1
                        if hits.count >= limit { break outer }
                    }
                }
            }
        }
        return hits
    }

    nonisolated private func searchByReference(_ query: String, snapshot: [String: [String: [String: String]]],
                                   order: [String], editionID: String, limit: Int, offset: Int = 0) -> [SearchHit] {
        guard let (chapter, verse, endVerse) = parseReference(query) else { return [] }

        var hits: [SearchHit] = []
        var matched = 0

        for bookID in order {
            guard let chapters = snapshot[bookID] else { continue }
            guard let verses = chapters[String(chapter)] else { continue }

            for v in verse...min(endVerse, verse + 100) {
                guard let verseText = verses[String(v)] else { continue }
                if matched >= offset && hits.count < limit {
                    hits.append(SearchHit(editionID: editionID, bookID: bookID,
                                        chapter: chapter, verse: String(v),
                                        text: verseText, annotationNumber: nil))
                }
                matched += 1
                if hits.count >= limit { break }
            }
            if !hits.isEmpty { break }
        }
        return hits
    }

    nonisolated private func parseSearchTerms(_ query: String) -> (orTerms: [String], andTerms: [String]) {
        let terms = query.split(separator: " ").filter { !$0.isEmpty }
        let orTerms = terms.count > 1 && query.contains("OR") ? terms.map(String.init) : []
        let andTerms = orTerms.isEmpty ? terms.map(String.init) : []
        return (orTerms, andTerms)
    }

    nonisolated private func parseReference(_ query: String) -> (chapter: Int, verse: Int, endVerse: Int)? {
        let queryNS = query as NSString
        let range = NSRange(location: 0, length: queryNS.length)
        guard let match = referenceRegex.firstMatch(in: query, range: range) else { return nil }

        let chapter = Int(queryNS.substring(with: match.range(at: 1))) ?? 0
        let verse = Int(queryNS.substring(with: match.range(at: 2))) ?? 0
        let endVerse = match.range(at: 3).location != NSNotFound ? Int(queryNS.substring(with: match.range(at: 3))) ?? verse : verse

        guard chapter > 0, verse > 0 else { return nil }
        return (chapter, verse, endVerse)
    }

    /// 여러 판본에서 한꺼번에 검색한다(판본 순서대로, 판본별 상한 적용).
    func searchAll(_ query: String, editions searchEditions: [Edition],
                   mode: SearchMode = .text, limit: Int = 400) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }

        // 판본당 검색 제한을 동적으로 조정 (각 판본에서 충분히 가져오기)
        // 제한 사유: 성능 최적화 및 UI 반응성 (무제한 검색시 메모리/CPU 부담)
        // 예: 3개 판본이면 각 판본에서 150개씩 = 총 450개, 나중에 limit으로 자르기
        //
        // limit 선택: 400개는 균형점
        // - 1개 판본: 400개까지 검색 (대부분의 일반 단어는 충분)
        // - 3개 판본: 각 133개 (총 399개, 균형잡힘)
        // - 대부분의 사용자는 처음 50개 페이지 안에서 찾음
        let perEdition = max(limit / max(1, searchEditions.count), 100)
        var all: [SearchHit] = []

        for edition in searchEditions {
            let hits = await search(trimmed, edition: edition, mode: mode, limit: perEdition)
            all.append(contentsOf: hits)
            // 총 결과가 충분할 때만 종료 (최소 limit의 1.5배까지 수집)
            if all.count >= limit * 2 { break }
        }
        return Array(all.prefix(limit))
    }

    // MARK: - Lazy Loading 검색 (제한 없음)

    /// 검색 결과 총 개수만 파악 (첫 번째 판본)
    func searchCount(_ query: String, edition: Edition, mode: SearchMode = .text) async -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return 0 }
        await ensureLoaded([edition])
        guard let text = editions[edition.id] else { return 0 }
        let snapshot = text.rawBooks
        let order = edition.scope.books.map(\.id)

        return await Task.detached(priority: .userInitiated) {
            switch mode {
            case .text:
                return self.countSearchByText(trimmed, snapshot: snapshot, order: order)
            case .reference:
                return self.countSearchByReference(trimmed, snapshot: snapshot, order: order)
            }
        }.value
    }

    /// Offset과 limit으로 검색 결과 일부 가져오기
    func searchWithOffset(_ query: String, edition: Edition, mode: SearchMode = .text,
                        offset: Int = 0, limit: Int = 50) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }
        await ensureLoaded([edition])
        guard let text = editions[edition.id] else { return [] }
        let snapshot = text.rawBooks
        let order = edition.scope.books.map(\.id)
        let editionID = edition.id

        return await Task.detached(priority: .userInitiated) {
            switch mode {
            case .text:
                return self.searchByText(trimmed, snapshot: snapshot, order: order, editionID: editionID, limit: limit, offset: offset)
            case .reference:
                return self.searchByReference(trimmed, snapshot: snapshot, order: order, editionID: editionID, limit: limit, offset: offset)
            }
        }.value
    }

    /// 여러 판본에서 검색 결과 총 개수만 파악
    func searchAllCount(_ query: String, editions searchEditions: [Edition], mode: SearchMode = .text) async -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return 0 }
        var total = 0
        for edition in searchEditions {
            let count = await searchCount(trimmed, edition: edition, mode: mode)
            total += count
        }
        return total
    }

    /// 여러 판본에서 offset과 limit으로 검색 결과 일부 가져오기
    func searchAllWithOffset(_ query: String, editions searchEditions: [Edition],
                           mode: SearchMode = .text, offset: Int = 0, limit: Int = 50) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }
        var all: [SearchHit] = []
        var currentOffset = offset
        let perEdition = limit

        for edition in searchEditions {
            let hits = await searchWithOffset(trimmed, edition: edition, mode: mode, offset: currentOffset, limit: perEdition)
            all.append(contentsOf: hits)
            if hits.count < perEdition {
                currentOffset = 0
            } else {
                currentOffset -= hits.count
                if currentOffset < 0 {
                    currentOffset = 0
                }
            }
            if all.count >= limit { break }
        }
        return Array(all.prefix(limit))
    }

    // MARK: - 검색 결과 개수 카운팅

    nonisolated private func countSearchByText(_ query: String, snapshot: [String: [String: [String: String]]],
                                          order: [String]) -> Int {
        let (orTerms, andTerms) = parseSearchTerms(query)
        guard !orTerms.isEmpty || !andTerms.isEmpty else { return 0 }

        var count = 0

        for bookID in order {
            guard let chapters = snapshot[bookID] else { continue }
            let chapterNumbers = chapters.keys.compactMap { Int($0) }.sorted()
            for chapterNumber in chapterNumbers {
                guard let verses = chapters[String(chapterNumber)] else { continue }
                let verseNumbers = verses.keys.compactMap { Int($0) }.sorted()
                for verseNumber in verseNumbers {
                    guard let verseText = verses[String(verseNumber)] else { continue }
                    let matches = !orTerms.isEmpty
                        ? orTerms.contains { verseText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
                        : andTerms.allSatisfy { verseText.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }

                    if matches {
                        count += 1
                    }
                }
            }
        }
        return count
    }

    nonisolated private func countSearchByReference(_ query: String, snapshot: [String: [String: [String: String]]],
                                              order: [String]) -> Int {
        guard let (chapter, verse, endVerse) = parseReference(query) else { return 0 }

        var count = 0
        for bookID in order {
            guard let chapters = snapshot[bookID] else { continue }
            guard let verses = chapters[String(chapter)] else { continue }

            for v in verse...min(endVerse, verse + 100) {
                guard verses[String(v)] != nil else { continue }
                count += 1
            }
            if count > 0 { break }
        }
        return count
    }

    // MARK: - 주석 검색

    /// 주석에서 검색 결과 총 개수 파악
    func searchAnnotationsCount(_ query: String, edition: Edition) async -> Int {
        await ensureLoaded([edition])
        guard !query.isEmpty, let text = editions[edition.id] else {
            dprint("🔍 검색 실패: edition.id=\(edition.id), 가용한 판본: \(editions.keys)")
            return 0
        }
        dprint("🔍 검색 시도: '\(query)' in \(edition.id)")
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return 0 }
        let order = edition.scope.books.map(\.id)

        return await Task.detached(priority: .userInitiated) {
            // 정확한 구문 검색 (큰따옴표로 감싸진 경우)
            let isPhrase = trimmed.starts(with: "\"") && trimmed.hasSuffix("\"")
            let searchQuery = isPhrase ? String(trimmed.dropFirst().dropLast()) : trimmed

            guard !searchQuery.isEmpty else { return 0 }

            var count = 0
            dprint("  - 검색 범위: \(order.count)개 책, 주석 데이터 책: \(text.annotations.keys.count)개")

            for bookID in order {
                guard let chapters = text.annotations[bookID] else { continue }
                for (_, verses) in chapters {
                    for (_, annotationText) in verses {
                        let matches: Bool
                        if isPhrase {
                            // 정확한 문구 검색
                            matches = annotationText.range(of: searchQuery, options: [.caseInsensitive]) != nil
                        } else {
                            // AND 검색 (모든 단어 포함)
                            let terms = searchQuery.split(separator: " ").map(String.init).filter { !$0.isEmpty }
                            matches = terms.allSatisfy { annotationText.range(of: $0, options: [.caseInsensitive]) != nil }
                        }
                        if matches {
                            count += 1
                        }
                    }
                }
            }
            dprint("📊 검색 결과: '\(searchQuery)' in \(edition.id) = \(count)개")
            return count
        }.value
    }

    /// 주석에서 offset과 limit으로 검색 결과 일부 가져오기
    func searchAnnotationsWithOffset(_ query: String, edition: Edition, offset: Int = 0, limit: Int = 50) async -> [SearchHit] {
        guard !query.isEmpty else { return [] }
        await ensureLoaded([edition])
        guard let text = editions[edition.id] else { return [] }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }
        let order = edition.scope.books.map(\.id)

        return await Task.detached(priority: .userInitiated) {
            // 정확한 구문 검색 (큰따옴표로 감싸진 경우)
            let isPhrase = trimmed.starts(with: "\"") && trimmed.hasSuffix("\"")
            let searchQuery = isPhrase ? String(trimmed.dropFirst().dropLast()) : trimmed

            guard !searchQuery.isEmpty else { return [] }

            var hits: [SearchHit] = []
            var matched = 0

            outer: for bookID in order {
                guard let chapters = text.annotations[bookID] else { continue }
                let chapterNumbers = chapters.keys.sorted()
                for chapterKey in chapterNumbers {
                    guard let verses = chapters[chapterKey] else { continue }
                    guard let chapterNumber = Int(chapterKey) else { continue }
                    let verseNumbers = verses.keys.sorted { Self.compareVerseKeys($0, $1) }
                    for verseKey in verseNumbers {
                        guard let annotationText = verses[verseKey] else { continue }

                        let matches: Bool
                        if isPhrase {
                            // 정확한 문구 검색
                            matches = annotationText.range(of: searchQuery, options: [.caseInsensitive]) != nil
                        } else {
                            // AND 검색 (모든 단어 포함)
                            let terms = searchQuery.split(separator: " ").map(String.init).filter { !$0.isEmpty }
                            matches = terms.allSatisfy { annotationText.range(of: $0, options: [.caseInsensitive]) != nil }
                        }
                        if matches {
                            if matched >= offset && hits.count < limit {
                                hits.append(SearchHit(editionID: edition.id, bookID: bookID,
                                                    chapter: chapterNumber, verse: verseKey,
                                                    text: annotationText, annotationNumber: verseKey))
                            }
                            matched += 1
                            if hits.count >= limit { break outer }
                        }
                    }
                }
            }
            return hits
        }.value
    }

    /// 여러 판본에서 주석 검색 결과 총 개수 파악
    func searchAllAnnotationsCount(_ query: String, editions searchEditions: [Edition]) async -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return 0 }
        var total = 0
        for edition in searchEditions {
            let count = await searchAnnotationsCount(trimmed, edition: edition)
            total += count
        }
        return total
    }

    /// 여러 판본에서 offset과 limit으로 주석 검색 결과 일부 가져오기
    func searchAllAnnotationsWithOffset(_ query: String, editions searchEditions: [Edition],
                                       offset: Int = 0, limit: Int = 50) async -> [SearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 1 else { return [] }
        var all: [SearchHit] = []
        var currentOffset = offset
        let perEdition = limit

        for edition in searchEditions {
            let hits = await searchAnnotationsWithOffset(trimmed, edition: edition, offset: currentOffset, limit: perEdition)
            all.append(contentsOf: hits)
            if hits.count < perEdition {
                currentOffset = 0
            } else {
                currentOffset -= hits.count
                if currentOffset < 0 {
                    currentOffset = 0
                }
            }
            if all.count >= limit { break }
        }
        return Array(all.prefix(limit))
    }

    /// 본문이 앱에 담긴 판본 (읽었는지와 무관)
    var availableEditions: [Edition] { Editions.all.filter(isAvailable) }
}
