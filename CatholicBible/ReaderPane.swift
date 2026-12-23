//
//  ReaderPane.swift
//  CatholicBible
//
//  리더의 한 열(column): 판본·책·장을 스스로 관리하며 본문을 보여준다.
//  ReaderView.swift에서 분리됨(한 페이지·비교 모드 공용).
//

import SwiftUI
import UIKit

// MARK: - 독립 열 (판본·책·장을 스스로 관리)

struct ReaderPane: View {
    enum Role { case primary, secondary }
    let role: Role
    @Binding var editionID: String
    @Binding var bookID: String
    var onClose: (() -> Void)? = nil
    /// 공유하는 장 바인딩(없으면 자체 장 관리). 판본 전환 시 장을 유지하는 데 사용됨.
    var linkedChapter: Binding<Int>? = nil
    /// 책 선택 시 마지막 장을 복원하지 않도록 하는 플래그 (picker에서 특정 장 선택 시)
    @Binding var skipChapterRestore: Bool
    /// 연동된 둘째 열: 장을 스스로 정하지 않고 첫째 열을 따라가기만 한다.
    var isFollower: Bool = false
    /// 하단 장 이동줄을 이 열 안에 표시할지 (연동 비교에서는 공용 줄 하나만 쓰므로 끈다).
    var showChapterBar: Bool = true
    /// 첫 열 헤더를 표시할지 (False면 상단 툴바에서 판본·책을 선택).
    var showHeader: Bool = true
    /// 이 리더가 담당하는 책(리더가 다시 만들어질 때 고정). 책이 바뀌는 순간
    /// 사라지는 옛 리더가 대기 이동을 가로채지 않도록 목표 책과 대조한다.
    var ownerBookID: String = ""
    /// 연동 비교에서 두 열이 맞추는 '맨 위 절'. nil이면 스크롤 연동 안 함(각 열 독립).
    var syncVerse: Binding<String?>? = nil
    /// 한 페이지 모드에서 전체 너비 사용 (기본: false - 720 제한)
    var fullWidth: Bool = false
    let onOpenNote: (VerseRef, String) -> Void
    let onOpenXref: (XrefTarget) -> Void

    @Environment(BibleStore.self) private var store
    @Environment(ReaderSettings.self) private var settings
    @Environment(ReadingState.self) private var readingState
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(KnbNotesStore.self) private var knbNotes

    /// 원본 헤딩 데이터 (Sirach 프롤로그용, BibleStore의 정제 로직 우회)
    @State private var rawHeadings: [String: [String: [String: String]]] = [:]

    @State private var localChapter = 0
    /// 대기 이동 직후 한 번 스크롤할 절(강조 색은 navigation.activeHighlight가 담당).
    @State private var scrollTarget: Int?
    /// 지금 맨 위에 보이는 절(연동 스크롤 공유용으로 읽는다).
    @State private var topVerse: String?
    @State private var showBookPicker = false
    /// ReaderPane 초기화 완료 후 책 선택 변경만 감지하기 위한 플래그
    @State private var isInitialized = false
    /// 캐시된 소제목 맵 (성능 최적화)
    @State private var cachedTitleMap: [String: String] = [:]
    @State private var cachedTitleChapter: Int = -1
    @State private var cachedTitleEditionID: String = ""
    @State private var cachedTitleBookID: String = ""
    /// 캐시된 절 목록 (성능 최적화 - 반복적인 store.verses() 호출 방지)
    @State private var cachedVerses: [Verse] = []
    @State private var cachedChapter: Int = -1
    @State private var cachedEditionID: String = ""
    @State private var cachedBookID: String = ""

    private var edition: Edition { Editions.edition(editionID) ?? Editions.all[0] }
    private var book: BibleBook { Bible.book(bookID) ?? Bible.books[0] }

    /// 소제목 표시 여부 판단
    private var showsTitles: Bool {
        // JSON headings에서 제목 표시
        chapter > 0
    }

    /// 절 번호 → 소제목 맵 (캐시됨)
    private var titleMap: [String: String] {
        showsTitles ? cachedTitleMap : [:]
    }

    /// 원본 헤딩 데이터에서 프롤로그 추출 (knb 판본에만 표시)
    private var prologueText: String? {
        guard chapter == 1 && book.id == "sir" else { return nil }
        guard editionID == "knb" else { return nil }
        let sirHeadings = rawHeadings["sir"] ?? [:]
        guard let headingsForCh1 = sirHeadings["1"] else { return nil }
        guard let rawText = headingsForCh1["1"] else { return nil }
        return isPrologueText(rawText) ? rawText : nil
    }

    /// 프롤로그 텍스트 여부 (verse markers like (1), (5), (10)... 포함)
    private func isPrologueText(_ text: String) -> Bool {
        let verseMarkerPattern = try? NSRegularExpression(pattern: "\\(\\d+\\)", options: [])
        guard let regex = verseMarkerPattern else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    /// knb 판본에서만 프롤로그로 인한 중복 제목 제외
    private func filteredTitleMap() -> [String: String] {
        var result = titleMap
        if editionID == "knb" && chapter == 1 && book.id == "sir" && prologueText != nil {
            result.removeValue(forKey: "1")
        }
        return result
    }

    /// 프롤로그 절인지 확인 (key가 "1(1)", "1(5)" 등인지 확인)
    private func isPrologueVerse(verseKey: String) -> Bool {
        if !["knb", "knbnotes"].contains(editionID) || chapter != 1 || book.id != "sir" { return false }
        return verseKey.contains("(") && verseKey.contains(")")
    }

    /// 프롤로그 절 번호 추출 (예: "1(5)" → 5)
    private func prologueVerseNumber(verseKey: String) -> Int? {
        guard let match = verseKey.range(of: "\\((\\d+)\\)", options: .regularExpression) else { return nil }
        let numStr = String(verseKey[match]).dropFirst().dropLast()
        return Int(numStr)
    }

    /// 프롤로그 절들을 정렬된 순서로 반환
    private var prologueVerses: [Verse] {
        let verses = cachedVerses
        let prologue = verses.filter { isPrologueVerse(verseKey: $0.number) }
        return prologue.sorted { a, b in
            let numA = prologueVerseNumber(verseKey: a.number) ?? 0
            let numB = prologueVerseNumber(verseKey: b.number) ?? 0
            return numA < numB
        }
    }

    /// 일반 절들 (프롤로그 절 제외)
    private var regularVerses: [Verse] {
        let verses = cachedVerses
        return verses.filter { !isPrologueVerse(verseKey: $0.number) }
    }

    /// 표시 중인 장. 연동 시 공유 장, 아니면 이 열의 자기 장.
    private var chapter: Int {
        get { linkedChapter?.wrappedValue ?? localChapter }
        set {
            if let linkedChapter { linkedChapter.wrappedValue = newValue } else { localChapter = newValue }
        }
    }
    private func setChapter(_ value: Int) {
        if let linkedChapter {
            dprint("      📌 setChapter(\(value)): updating linkedChapter (role=\(role))")
            let oldValue = linkedChapter.wrappedValue
            linkedChapter.wrappedValue = value
            dprint("         ✓ linkedChapter updated: \(oldValue) → \(linkedChapter.wrappedValue)")
            dprint("         ✓ chapter property now returns: \(chapter)")
        } else {
            dprint("      📌 setChapter(\(value)): updating localChapter (role=\(role))")
            let oldValue = localChapter
            localChapter = value
            dprint("         ✓ localChapter updated: \(oldValue) → \(localChapter)")
            dprint("         ✓ chapter property now returns: \(chapter)")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if showHeader {
                paneHeader
            }
            versesScroll
            chapterBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            let linkedValue = linkedChapter?.wrappedValue ?? -1
            dprint("📱 ReaderPane.onAppear: role=\(role), book=\(book.id), chapter=\(chapter), linked=\(linkedValue), local=\(localChapter)")
            loadRawHeadings()
            initChapterIfNeeded()
            updateTitleMapCache()
            updateVersesCache()
            isInitialized = true

            // 초기화 후 상태 불일치 재검사: chapter=0, linked≤0, local=0 시 자동 새로고침
            if chapter == 0 && linkedValue <= 0 && localChapter == 0 {
                dprint("⚠️  State mismatch detected after init (chap0 linked\(linkedValue) local0) - auto-refreshing")
                refreshCache()
            }
        }
        .onChange(of: bookID) { _, _ in
            let roleStr = role == .secondary ? "Secondary" : "Primary"
            dprint("📖 \(roleStr) bookID changed: \(book.id), chapter=\(chapter), isFollower=\(isFollower), skipChapterRestore=\(skipChapterRestore), pendingChapter=\(navigation.pendingChapter ?? -1)")
            // 캐시 무효화 (새 책의 장이 이전 책과 같은 번호일 수 있으므로 항상 무효화)
            cachedBookID = ""
            // 대기 이동이 없을 때만 장 복원 (applyPending()이 대기 장을 처리함)
            if navigation.pendingChapter == nil {
                dprint("   ✓ No pending chapter, restoring from history")
                if !isFollower && !skipChapterRestore {
                    dprint("   → Restoring chapter")
                    let restoredChapter = readingState.lastChapter(edition: edition, book: book)
                    dprint("   → Restoring chapter \(restoredChapter) for \(book.id)")
                    setChapter(restoredChapter)
                    // 처음 로드 이후 책 선택 변경만 히스토리에 추가
                    if isInitialized && role == .primary {
                        navigation.open(bookID: book.id, chapter: restoredChapter)
                    }
                } else if isFollower && chapter <= 0 {
                    // Linked secondary: ensure chapter is valid (shouldn't be 0)
                    let validChapter = max(1, readingState.lastChapter(edition: edition, book: book))
                    setChapter(validChapter)
                    dprint("   ✓ Secondary linked: set chapter to \(validChapter) for \(book.id)")
                }
                // 또는: skipChapterRestore가 true인데도 chapter가 0이면 강제로 초기화
                // (사이드패널 선택 후 책 선택기 선택 순서 변경 등의 엣지 케이스)
                if skipChapterRestore && chapter == 0 {
                    dprint("⚠️  skipChapterRestore=true but chapter=0 - force initializing for \(book.id)")
                    let validChapter = max(1, readingState.lastChapter(edition: edition, book: book))
                    setChapter(validChapter)
                }
            } else {
                dprint("   ⏳ Pending chapter \(navigation.pendingChapter ?? -1), skipping restoration")
            }
            // 캐시 업데이트 (chapter가 같아서 onChange(of: chapter)가 안 될 수 있으므로 여기서도 함)
            updateTitleMapCache()
            updateVersesCache()
            skipChapterRestore = false
        }
        .onChange(of: editionID) { _, _ in
            if !isFollower {
                // 판본 전환 시 현재 장을 유지하되, 해당 장이 없으면 첫 장으로 이동
                setChapter(clampChapter(chapter))
            }
            // Always update cache for new edition, clearing cache to force refresh
            cachedEditionID = ""  // Invalidate cache to force update
            updateTitleMapCache()
            updateVersesCache()
        }
        .onChange(of: store.isReady(edition)) { _, ready in
            // 비교 보기로 바꾸면 둘째 판본은 이 열이 뜬 뒤에 읽히므로, 그때 빈 캐시를 다시 채운다.
            guard ready else { return }
            cachedEditionID = ""
            cachedTitleEditionID = ""
            updateTitleMapCache()
            updateVersesCache()
        }
        .onChange(of: chapter) { _, new in
            // 장이 0인 경우 자동 새로고침 (경고 상태 "ch:0 linked:0 local:0" 감지)
            if new == 0 {
                let linkedValue = linkedChapter?.wrappedValue ?? -1
                if linkedValue <= 0 && localChapter == 0 {
                    dprint("⚠️  Chapter became 0 with linked:\(linkedValue) local:0 - auto-refreshing")
                    refreshCache()
                    return
                }
            }

            guard new > 0 else { return }
            // 캐시 업데이트 (모든 pane에서 필요)
            updateTitleMapCache()
            updateVersesCacheWithChapter(new)

            // Follower가 아닌 경우만 추가 처리
            guard !isFollower else { return }
            // 장 네비게이션으로 변경: 첫 절로 (위의 네비게이션 chevron은 scrollTarget을 이미 설정함)
            if isInitialized && scrollTarget == nil {
                scrollTarget = 1
            }
            readingState.savePosition(edition: edition, book: book, chapter: new)
        }
        .modifier(PendingChapterModifier(active: role == .primary, apply: applyPending))
        .sheet(isPresented: $showBookPicker) {
            BookPickerView(edition: edition, current: bookID) { picked in
                parseBookSelection(picked)
                showBookPicker = false
            }
            .environment(store)   // Mac Catalyst: 모달로 환경이 전파되지 않아 다시 주입
        }
    }

    // MARK: 시작/이동 위치

    private func initChapterIfNeeded() {
        // 연동된 둘째 열: 장은 첫째 열을 따라가되, 강조 독서로의 첫 스크롤은 스스로 한다
        // (교차 열 동기화는 처음엔 상대 열 절이 아직 안 그려져 실패하므로, 각자 확실히 이동).
        if isFollower {
            if let h = navigation.activeHighlight, h.bookID == book.id { scrollTarget = h.startVerse }
            return
        }
        guard role == .primary, let pending = navigation.pendingChapter,
              navigation.hasPending(forBook: book.id) else {
            if chapter == 0 {
                setChapter(readingState.lastChapter(edition: edition, book: book))
            }
            return
        }
        // 상위 ReaderView의 장 바인딩이 책 전환 시 대기 장을 이미 계산해 보여주고 있을 수
        // 있다(chapter != 0). 그래도 setChapter는 항상 호출해야 한다 — 그 값을 실제로
        // 저장하고 "이 책 것"으로 표시해야, 다음 렌더에서 대기 이동이 사라진 뒤에도
        // (아래에서 pendingChapter를 지운다) 장이 0으로 되돌아가지 않는다.
        let c = clampChapter(pending)
        setChapter(c)
        navigation.pendingChapter = nil
        scrollTarget = navigation.consumePending(forBook: book.id)
    }

    private func applyPending() {
        guard role == .primary, let pending = navigation.pendingChapter else { return }
        // 대기 이동이 이 리더용인지 확인: pendingBookID가 nil이거나 현재 책과 같음
        // (bookID 바인딩이 아직 업데이트되지 않았을 수 있으므로 book.id 대신 bookID 사용)
        guard navigation.pendingBookID == nil || navigation.pendingBookID == bookID else { return }
        let c = clampChapter(pending)
        dprint("🔍 ReaderPane.applyPending: pending=\(pending), bookID=\(bookID), clamped=\(c), chapter before=\(chapter)")
        setChapter(c)
        dprint("🔍 ReaderPane.applyPending: chapter after=\(chapter)")
        navigation.pendingChapter = nil
        scrollTarget = navigation.consumePending(forBook: bookID)
    }

    private func clampChapter(_ c: Int) -> Int { min(max(c, 1), book.chapterCount) }

    private func step(_ delta: Int) {
        let next = chapter + delta
        guard (1...book.chapterCount).contains(next) else { return }
        scrollTarget = 1
        withAnimation(.easeInOut(duration: 0.2)) { setChapter(next) }
    }

    private func updateTitleMapCache() {
        guard chapter > 0 else {
            cachedTitleMap = [:]
            return
        }
        if cachedTitleChapter == chapter && cachedTitleEditionID == editionID && cachedTitleBookID == book.id {
            return
        }
        cachedTitleChapter = chapter
        cachedTitleEditionID = editionID
        cachedTitleBookID = book.id
        let titles = store.titles(edition: edition, book: book, chapter: chapter)
        var newMap: [String: String] = [:]
        for title in titles {
            newMap[title.verse] = title.text
        }
        cachedTitleMap = newMap
    }

    private func updateVersesCache() {
        updateVersesCacheWithChapter(chapter)
    }

    private func loadRawHeadings() {
        guard rawHeadings.isEmpty else { return }
        if let headingsURL = Bundle.main.url(forResource: "KnbHeadings_ko", withExtension: "json"),
           let headingsData = try? Data(contentsOf: headingsURL) {
            struct HeadingsFile: Decodable {
                let headings: [String: [String: [String: String]]]
            }
            if let file = try? JSONDecoder().decode(HeadingsFile.self, from: headingsData) {
                rawHeadings = file.headings
            }
        }
    }

    private func updateVersesCacheWithChapter(_ ch: Int) {
        if cachedChapter == ch && cachedEditionID == editionID && cachedBookID == book.id {
            if role == .secondary && ch > 0 {
                dprint("   📚 Secondary cache hit: ch=\(ch), book=\(book.id), ed=\(editionID)")
            }
            return
        }
        cachedChapter = ch
        cachedEditionID = editionID
        cachedBookID = book.id
        if ch > 0 {
            cachedVerses = store.verses(edition: edition, book: book, chapter: ch)
            if role == .secondary {
                dprint("   📚 Secondary loaded: ch=\(ch), book=\(book.id), ed=\(editionID), verses=\(cachedVerses.count)")
                if cachedVerses.isEmpty {
                    dprint("      ⚠️  EMPTY: Check if \(edition.id):\(book.id):ch\(ch) exists in store")
                }
            }
        } else {
            cachedVerses = []
            if role == .secondary {
                dprint("   📚 Secondary cleared: ch=\(ch)")
            }
        }
    }

    // MARK: 헤더 (판본 · 책 선택)

    private var paneHeader: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("판본", selection: $editionID) {
                    ForEach(Editions.all) { ed in Text(ed.name).tag(ed.id) }
                }
            } label: {
                labelChip(edition.shortName)
            }

            Button { showBookPicker = true } label: {
                labelChip(store.bookShortName(edition: edition, book: book))
            }

            Spacer(minLength: 0)

            // Refresh button - clears cache and reloads content
            Button { refreshCache() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .accessibilityLabel("새로고침")

            if let onClose {
                Button { onClose() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("이 열 닫기")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(settings.theme.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(settings.theme.secondary.opacity(0.2)).frame(height: 0.5)
        }
    }

    private func labelChip(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).fontWeight(.semibold)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .foregroundStyle(Color.accentColor)
    }

    // MARK: 본문

    private func verseRowContent(verse: Verse) -> some View {
        let filteredTitles = filteredTitleMap()
        return VStack(alignment: .leading, spacing: settings.lineSpacing * 0.9) {
            if let title = filteredTitles[verse.number] {
                SectionTitleView(text: title, bookID: book.id, chapter: chapter,
                                 linkable: true)
                    .environment(\.openURL, OpenURLAction { url in
                        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                        func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
                        if url.scheme == "catholicbible" {
                            // 주석 마커 링크 (N))
                            if url.host == "note" {
                                if let b = q("b"), let cs = q("c"), let c = Int(cs), let n = q("n") {
                                    onOpenNote(VerseRef(bookID: b, chapter: c, verse: n), "")
                                }
                                return .handled
                            }
                            // 교차 참조 링크 (cross-reference)
                            if url.host == "xref" {
                                if let b = q("b"), let cs = q("c"), let c = Int(cs),
                                   let vs = q("v"), let v = Int(vs) {
                                    onOpenXref(XrefTarget(bookID: b, chapter: c, verse: v,
                                                          endChapter: q("ec").flatMap { Int($0) } ?? 0,
                                                          endVerse: q("ev").flatMap { Int($0) } ?? 0))
                                }
                                return .handled
                            }
                        }
                        return .systemAction
                    })
            }
            VerseRowView(edition: edition, book: book, chapter: chapter,
                         verse: verse,
                         highlighted: navigation.activeHighlight?.matches(bookID: book.id, chapter: chapter, verse: verse.number) ?? false,
                         onOpenNote: onOpenNote,
                         markerColor: UIColor(Color.accentColor))
                .environment(\.openURL, OpenURLAction { url in
                    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                    func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
                    if url.scheme == "catholicbible", url.host == "xref" {
                        if let b = q("b"), let cs = q("c"), let c = Int(cs),
                           let vs = q("v"), let v = Int(vs) {
                            onOpenXref(XrefTarget(bookID: b, chapter: c, verse: v,
                                                  endChapter: q("ec").flatMap { Int($0) } ?? 0,
                                                  endVerse: q("ev").flatMap { Int($0) } ?? 0))
                        }
                        return .handled
                    }
                    if url.scheme == "catholicbible", url.host == "note" {
                        if let b = q("b"), let cs = q("c"), let c = Int(cs), let n = q("n") {
                            onOpenNote(VerseRef(bookID: b, chapter: c, verse: n), "")
                        }
                        return .handled
                    }
                    return .systemAction
                })
        }
    }

    private var versesContent: some View {
        let verses = cachedVerses
        let prologue = prologueVerses
        let regular = regularVerses
        return VStack(alignment: .leading, spacing: 0) {
            chapterHeader
            if verses.isEmpty {
                MissingTextView(edition: edition, book: book).padding(.top, 40)
            } else {
                LazyVStack(alignment: .leading, spacing: settings.lineSpacing * 0.9) {
                    // Sirach 1장 특수 제목 처리
                    if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" {
                        // "시라의 지혜" (1_intro)
                        if let title = titleMap["1_intro"] {
                            SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
                                .padding(.bottom, 12)
                        }
                    }

                    // 프롤로그 절들 표시
                    if !prologue.isEmpty {
                        ForEach(prologue) { verse in
                            prologueVerseView(verse: verse)
                                .id(verse.number)
                        }
                    }

                    // Sirach 1장: "제 1 부 지혜와 금언들" (0)
                    if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" {
                        if let title = titleMap["0"] {
                            SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
                                .padding(.top, prologue.isEmpty ? 0 : 12)
                                .padding(.bottom, 12)
                        }
                    }

                    // 일반 절들 표시
                    ForEach(regular) { verse in
                        // Sirach 1장: 절 11 앞에 "지혜의 신비" (1h)
                        if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" && verse.number == "11" {
                            if let title = titleMap["1h"] {
                                SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
                                    .padding(.bottom, 12)
                            }
                        }
                        verseRowContent(verse: verse)
                            .id(verse.number)
                    }
                }
                .scrollTargetLayout()
                .padding(.top, 24)
                copyrightFooter
            }
        }
        .frame(maxWidth: fullWidth ? .infinity : 720, alignment: .leading)
        .padding(.horizontal, fullWidth ? 16 : 28)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity)
        .onChange(of: verses) { _, newVerses in
            if newVerses.isEmpty && role == .secondary {
                dprint("🔴 Secondary panel empty: edition=\(editionID), book=\(book.id), chapter=\(chapter), cachedBookID=\(cachedBookID), cachedChapter=\(cachedChapter)")
            }
        }
    }

    private func prologueView(text: String) -> some View {
        Text(text)
            .font(.system(size: settings.fontSize, weight: .regular, design: .default))
            .lineSpacing(settings.lineSpacing * 0.5)
            .foregroundStyle(settings.theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 8)
            .padding(.vertical, 12)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.accentColor.opacity(0.3)).frame(width: 3)
            }
    }

    /// 프롤로그 절 표시 (verse 객체 기반) - 본문과 동일한 스타일
    private func prologueVerseView(verse: Verse) -> some View {
        VerseRowView(edition: edition, book: book, chapter: chapter,
                     verse: verse,
                     highlighted: navigation.activeHighlight?.matches(bookID: book.id, chapter: chapter, verse: verse.number) ?? false,
                     onOpenNote: onOpenNote,
                     markerColor: UIColor(Color.accentColor))
    }

    private var versesScroll: some View {
        let verses = cachedVerses
        return ScrollViewReader { proxy in
            ScrollView {
                versesContent
            }
            .scrollPosition(id: $topVerse, anchor: .top)
            .onChange(of: topVerse) { _, v in
                guard let sync = syncVerse, let v, v != sync.wrappedValue else { return }
                sync.wrappedValue = v
            }
            .onChange(of: scrollTarget) { _, _ in performScroll(proxy, verses: verses) }
            .onChange(of: verses) { _, new in performScroll(proxy, verses: new) }
            .onChange(of: chapter) { _, _ in topVerse = nil; performScroll(proxy, verses: verses) }
            .task(id: syncVerse?.wrappedValue) {
                guard let sync = syncVerse, let v = sync.wrappedValue, v != topVerse else { return }
                DispatchQueue.main.async {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        proxy.scrollTo(v, anchor: .top)
                    }
                }
            }
            .onAppear { performScroll(proxy, verses: verses) }
        }
    }

    /// 대기 이동 직후 강조 시작 절로 한 번 스크롤한다(레이아웃 뒤로 미룸). 한 번 하면 지운다.
    private func performScroll(_ proxy: ScrollViewProxy, verses: [Verse]) {
        guard let n = scrollTarget, verses.contains(where: { $0.number == String(n) }) else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(String(n), anchor: .center) }
            scrollTarget = nil
        }
    }

    private var chapterHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                Text(store.bookName(edition: edition, book: book))
                    .font(.system(size: settings.fontSize * 0.85, weight: .regular, design: .default))
                    .foregroundStyle(settings.theme.secondary)
                Spacer()
                // DEBUG: Show actual chapter value
                if chapter == 0 {
                    Text("⚠️ ch:\(chapter) linked:\(linkedChapter?.wrappedValue ?? -1) local:\(localChapter)")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Text(book.chapterLabel(max(chapter, 1)))
                .font(.system(size: settings.fontSize * 1.85, weight: .bold, design: .default))
                .foregroundStyle(settings.theme.text)

            HStack(spacing: 8) {
                Capsule()
                    .fill(Color.accentColor.opacity(0.4))
                    .frame(width: 44, height: 3)
                Spacer()
            }
        }
        .padding(.top, 28)
        .padding(.bottom, 8)
    }

    private var copyrightFooter: some View {
        Text(edition.copyright)
            .font(.caption2)
            .foregroundStyle(settings.theme.secondary.opacity(0.8))
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 40)
    }

    private func parseBookSelection(_ picked: String) {
        let components = picked.split(separator: "-", maxSplits: 1).map(String.init)
        dprint("🎯 parseBookSelection: role=\(role), picked=\(picked)")
        if components.count == 2, let chapterNum = Int(components[1]) {
            let newBookID = components[0]
            dprint("   → setting skipChapterRestore=true (prevent lastChapter restore)")
            skipChapterRestore = true

            dprint("   → setting chapter=\(chapterNum) first")
            // Set chapter FIRST (before bookID) so onChange(of: chapter) triggers with correct value
            if let linked = linkedChapter {
                linked.wrappedValue = chapterNum
            } else {
                localChapter = chapterNum
            }

            dprint("   → setting bookID=\(newBookID)")
            // Change bookID last - this triggers onChange(of: bookID) which handles cache
            bookID = newBookID

            dprint("   ✓ Done. onChange handlers will handle cache updates")
        } else {
            dprint("   → setting bookID=\(picked)")
            bookID = picked
        }
    }

    /// 캐시를 완전히 무효화하고 데이터를 다시 로드 (상태 불일치, 본문준비중 해결용)
    private func refreshCache() {
        dprint("🔄 Refreshing cache for role=\(role), book=\(book.id), chapter=\(chapter), edition=\(editionID)")

        // 1. Clear all caches
        cachedBookID = ""
        cachedChapter = -1
        cachedEditionID = ""
        cachedVerses = []
        cachedTitleMap = [:]
        cachedTitleChapter = -1
        cachedTitleEditionID = ""
        cachedTitleBookID = ""

        // 2. Ensure chapter is valid (not 0)
        let validChapter = chapter > 0 ? chapter : 1
        if chapter <= 0 {
            dprint("   ⚠️  Chapter was \(chapter), setting to 1")
            if let linked = linkedChapter {
                linked.wrappedValue = validChapter
            } else {
                localChapter = validChapter
            }
        }

        // 3. Reload everything with valid chapter
        updateTitleMapCache()
        updateVersesCacheWithChapter(validChapter)

        dprint("✅ Cache refreshed: got \(cachedVerses.count) verses for \(book.id) ch.\(validChapter)")
    }

    // MARK: 하단 장 이동 바

    @ViewBuilder
    private var chapterBar: some View {
        if showChapterBar {
            ChapterNavBar(book: book,
                          chapter: Binding(get: { chapter }, set: { setChapter($0) }))
        }
    }
}

// MARK: - 하단 장 이동줄 (한 열용 · 연동 비교 공용)

/// 슬라이더·앞뒤 버튼·장 선택으로 장을 옮기는 하단 바.
/// 연동 비교에서는 이 바 하나가 두 열의 공유 장을 함께 움직인다.
struct ChapterNavBar: View {
    let book: BibleBook
    @Binding var chapter: Int
    /// 사용자가 장을 옮길 때(예: 강조 해제) 부가 동작.
    var onChange: () -> Void = {}

    @Environment(ReaderSettings.self) private var settings
    @State private var showPicker = false

    var body: some View {
        if book.chapterCount > 1 && chapter > 0 {
            HStack(spacing: 12) {
                Button { step(-1) } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .semibold))
                }
                .disabled(chapter <= 1)
                .opacity(chapter <= 1 ? 0.4 : 1)

                Slider(value: Binding(get: { Double(chapter) },
                                      set: { move(to: Int($0.rounded())) }),
                       in: 1...Double(book.chapterCount), step: 1)
                    .accessibilityLabel("장 이동")
                    .accessibilityValue(book.chapterLabel(chapter))

                Button { step(1) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 15, weight: .semibold))
                }
                .disabled(chapter >= book.chapterCount)
                .opacity(chapter >= book.chapterCount ? 0.4 : 1)

                Button { showPicker = true } label: {
                    Text(book.chapterLabel(chapter))
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .frame(minWidth: 44, alignment: .center)
                }
                .foregroundStyle(settings.theme.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(settings.theme.background.opacity(0.95))
            .overlay(alignment: .top) {
                Rectangle().fill(settings.theme.secondary.opacity(0.15)).frame(height: 1)
            }
            .sheet(isPresented: $showPicker) {
                ChapterPickerView(book: book, current: max(chapter, 1)) { picked in
                    move(to: picked)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        showPicker = false
                    }
                }
            }
        }
    }

    private func setChapter(_ value: Int) {
        chapter = value
    }

    private func step(_ delta: Int) {
        let n = chapter + delta
        guard (1...book.chapterCount).contains(n) else { return }
        withAnimation(.easeInOut(duration: 0.2)) { move(to: n) }
    }

    private func move(to n: Int) {
        // 상태 동기화 문제를 피하기 위해 조건 없이 항상 chapter을 업데이트
        onChange()
        setChapter(n)
    }
}

/// 첫째 열에서만 검색·책갈피에서 넘어온 이동 요청(pendingChapter)에 반응한다.
private struct PendingChapterModifier: ViewModifier {
    let active: Bool
    let apply: () -> Void
    @Environment(ReaderNavigation.self) private var navigation

    func body(content: Content) -> some View {
        if active {
            content.onChange(of: navigation.pendingChapter) { _, _ in apply() }
        } else {
            content
        }
    }
}

