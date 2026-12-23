//
//  AnnotatedReader.swift
//  CatholicBible
//
//  주석 성경(knbnotes) 전용 리더: 왼쪽에 본문(주석 마커 포함), 오른쪽에 주석.
//  '입문(Introduction)'도 같은 방식(본문 + 주석)으로 본다.
//  넓은 화면(iPad)은 좌·우 나란히, 좁은 화면(iPhone)은 본문 아래 주석.
//

import SwiftUI
import UIKit

struct AnnotatedReader: View {
    @Binding var editionID: String
    @Binding var bookID: String
    /// 사이드바에서 선택한 실제 book object (변경 감지용)
    var currentBook: BibleBook
    /// 공유하는 장 바인딩(없으면 자체 장 관리).
    var sharedChapter: Binding<Int>? = nil
    /// 이 리더가 담당하는 책(대기 이동 가로채기 방지용).
    var ownerBookID: String = ""
    /// 헤더를 표시할지 (False면 상단 툴바에서 판본·책을 선택).
    var showHeader: Bool = true
    /// 한 페이지 모드에서 전체 너비 사용 (기본: false - 720 제한)
    var fullWidth: Bool = false
    let onOpenNote: (VerseRef, String) -> Void
    let onOpenXref: (XrefTarget) -> Void

    @Environment(BibleStore.self) private var store
    @Environment(ReaderSettings.self) private var settings
    @Environment(ReadingState.self) private var readingState
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(KnbNotesStore.self) private var knb
    @Environment(AnnotationStore.self) private var annotations
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var localChapter = 0
    /// 현재 추적 중인 bookID (binding 변경 감지용)
    @State private var trackedBookID = ""
    /// 대기 이동 직후 한 번 스크롤할 절(강조 색은 navigation.activeHighlight가 담당).
    @State private var scrollTarget: Int?
    @State private var showBookPicker = false
    @State private var showChapterPicker = false
    @State private var showIntros = false
    /// AnnotatedReader 초기화 완료 후 장 선택 변경만 감지하기 위한 플래그
    @State private var isInitialized = false
    /// 책 전환 중 상태 동기화를 추적하기 위한 이전 책 ID
    @State private var previousBookID = ""
    /// 주석·상호참조에서 탭한 인용 구절 미리보기 대상
    @State private var xrefTarget: XrefTarget?
    /// 각주 마커 팝업 대상
    @State private var noteTarget: MarkerNoteTarget?
    /// 제목 맵 캐시
    @State private var cachedTitleMap: [String: String] = [:]
    @State private var cachedTitleMapChapter: Int = -1
    @State private var cachedTitleMapEditionID: String = ""
    @State private var cachedTitleMapBookID: String = ""
    /// 절 목록 캐시 (성능 최적화)
    @State private var cachedVerses: [Verse] = []
    @State private var cachedVersesChapter: Int = -1
    @State private var cachedVersesEditionID: String = ""
    @State private var cachedVersesBookID: String = ""
    /// 주석 캐시 (성능 최적화)
    @State private var cachedNotes: [ChapterNote] = []
    @State private var cachedNotesChapter: Int = -1
    @State private var cachedNotesEditionID: String = ""
    @State private var cachedNotesBookID: String = ""
    /// 부모(ReaderView 등)가 설치한 각주 마커 처리 액션에 위임하기 위해 보관
    @Environment(\.openURL) private var parentOpenURL

    private var edition: Edition { Editions.edition(editionID) ?? Editions.all[0] }
    private var book: BibleBook { Bible.book(bookID) ?? Bible.books[0] }
    private var wide: Bool { hSize == .regular }
    /// 공유 장이 있으면 그것을 사용, 없으면 로컬 장
    private var chapter: Int {
        get { sharedChapter?.wrappedValue ?? localChapter }
        set {
            if let sharedChapter { sharedChapter.wrappedValue = newValue } else { localChapter = newValue }
        }
    }

    private func setChapter(_ value: Int) {
        if let sharedChapter { sharedChapter.wrappedValue = value } else { localChapter = value }
    }

    private func isPrologueVerse(verseKey: String) -> Bool {
        verseKey.hasPrefix("(") && verseKey.hasSuffix(")")
    }

    private func isPrologueText(_ text: String) -> Bool {
        let verseMarkerPattern = try? NSRegularExpression(pattern: "\\(\\d+\\)", options: [])
        guard let regex = verseMarkerPattern else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if showHeader { header }
            content
            chapterBar
        }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(currentBook.id)
            .onAppear {
                dprint("🔍 AnnotatedReader.onAppear: currentBook.id=\(currentBook.id), bookID=\(bookID), chapter=\(chapter)")
                trackedBookID = currentBook.id
                bookID = currentBook.id
                previousBookID = currentBook.id

                // If chapter is already set (e.g., from sharedChapter binding), use it immediately
                // This handles view restoration when mode switches (본문·주석 ↔ 한페이지)
                if chapter > 0 {
                    dprint("🔄 Chapter already set to \(chapter) - updating caches directly")
                    // 상위 ReaderView의 장 바인딩이 대기 이동을 이미 이 장으로 계산해 보여주고
                    // 있을 수 있다(책이 바뀌며 이 화면이 새로 생성된 경우). 그래도 setChapter는
                    // 항상 호출해 그 값을 "이 책 것"으로 실제 저장해야 한다 — 그래야 아래에서
                    // pendingChapter를 지운 뒤에도 다음 렌더에서 장이 0으로 되돌아가지 않는다.
                    // 절 스크롤·강조 소비도 여기서 마저 처리한다.
                    if navigation.hasPending(forBook: ownerBookID), let p = navigation.pendingChapter {
                        setChapter(min(max(p, 1), book.chapterCount))
                        navigation.pendingChapter = nil
                        scrollTarget = navigation.consumePending(forBook: ownerBookID)
                    }
                    updateVersesCache()
                    updateNotesCache()
                    updateTitleMapCache()
                } else {
                    dprint("🔄 Chapter is 0, initializing from history...")
                    initChapterIfNeeded()
                    dprint("📚 Updating caches for book \(currentBook.id)...")
                    updateVersesCache()
                    updateNotesCache()
                    updateTitleMapCache()
                }

                dprint("✅ Cache update complete. Chapter: \(chapter), CachedVerses: \(cachedVerses.count)")
                isInitialized = true
            }
            .onChange(of: bookID) { oldBookID, newBookID in
                // 책이 바뀌면 열려있는 장선택 창을 닫고 상태를 정리
                showChapterPicker = false
                showBookPicker = false
                scrollTarget = nil

                // 책 변경 시 캐시를 강제로 초기화 (동기 처리)
                cachedVersesChapter = -1
                cachedNotesChapter = -1
                cachedTitleMapChapter = -1
                cachedVersesBookID = ""
                cachedNotesBookID = ""
                cachedTitleMapBookID = ""

                // 대기 이동이 없을 때만 장 복원 (applyPending()이 대기 장을 처리함)
                let newBook = Bible.book(newBookID) ?? Bible.books[0]
                if navigation.pendingChapter == nil {
                    if chapter > newBook.chapterCount || chapter == 0 {
                        setChapter(readingState.lastChapter(edition: edition, book: newBook))
                    }
                }

                previousBookID = newBookID
                // 캐시 업데이트 시 새 bookID를 직접 사용하여 바인딩 지연 회피
                // 강제 업데이트로 책 선택 시 즉시 내용 변경
                updateVersesCacheForBook(newBook, forcing: true)
                updateNotesCacheForBook(newBook, forcing: true)
                updateTitleMapCacheForBook(newBook, forcing: true)
            }
            .onChange(of: editionID) { _, _ in
                updateVersesCache()
                updateNotesCache()
                updateTitleMapCache()
            }
            .onChange(of: chapter) { _, new in
                guard new > 0 else { return }
                if isInitialized && scrollTarget == nil {
                    scrollTarget = 1
                }
                readingState.savePosition(edition: edition, book: book, chapter: new)
                updateVersesCache(forcing: true)
                updateNotesCache(forcing: true)
                updateTitleMapCache(forcing: true)
            }
            .onChange(of: navigation.pendingChapter) { _, _ in applyPending() }
            .sheet(isPresented: $showBookPicker) {
                BookPickerView(edition: edition, current: bookID) { picked in
                    parseBookSelection(picked)
                    showBookPicker = false
                }
                .environment(store)
            }
            .fullScreenCover(isPresented: $showChapterPicker) {
                ChapterPickerView(book: book, current: max(chapter, 1)) { picked in
                    setChapter(picked)
                    scrollTarget = 1
                    showChapterPicker = false
                }
            }
            .fullScreenCover(isPresented: $showIntros) {
                IntroductionsView(currentBookID: bookID, editionID: editionID, fullWidth: fullWidth)
                    .environment(knb)
                    .environment(settings)
                    .environment(store)
                    .environment(annotations)
                    .environment(navigation)
            }
            .fullScreenCover(item: $xrefTarget) { t in
                RefPreviewSheet(target: t)
                    .environment(store)
                    .environment(settings)
                    .environment(annotations)
                    .environment(navigation)
                    .environment(knb)
            }
            .fullScreenCover(item: $noteTarget) { t in
                MarkerNoteSheet(n: t.n, text: t.text, bookID: t.bookID, chapter: t.chapter)
                    .environment(store)
                    .environment(settings)
                    .environment(annotations)
                    .environment(navigation)
                    .environment(knb)
            }
    }

    private func handleURLInternal(_ url: URL) -> OpenURLAction.Result {
        dprint("📱 [AnnotatedReader] handleURLInternal: \(url.scheme ?? "?")://\(url.host ?? "?") - \(url.absoluteString)")
        if url.scheme == "catholicbible", url.host == "xref" {
            dprint("  ✓ xref handler")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
            if let b = q("b"), let cs = q("c"), let c = Int(cs),
               let vs = q("v"), let v = Int(vs) {
                let target = XrefTarget(bookID: b, chapter: c, verse: v,
                                        endChapter: q("ec").flatMap { Int($0) } ?? 0,
                                        endVerse: q("ev").flatMap { Int($0) } ?? 0)
                onOpenXref(target)
                dprint("  ✓ onOpenXref called")
            }
            return .handled
        }
        if url.scheme == "catholicbible", url.host == "note" {
            dprint("  ✓ note handler")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func q(_ k: String) -> String? { items.first { $0.name == k }?.value }
            if let b = q("b"), let cs = q("c"), let c = Int(cs), let n = q("n") {
                dprint("  ✓ parsed: book=\(b), ch=\(c), note=\(n)")
                let note = knb.notes(edition: editionID, bookID: b, chapter: c)
                    .first(where: { $0.n == n })
                DispatchQueue.main.async {
                    noteTarget = MarkerNoteTarget(n: n, text: note?.text ?? "주석없음", bookID: b, chapter: c)
                    dprint("  ✓ noteTarget SET")
                }
            } else {
                dprint("  ✗ failed to parse")
            }
            return .handled
        }
        dprint("  → delegating to parentOpenURL")
        parentOpenURL(url)
        return .systemAction
    }

    // MARK: 위치

    private func initChapterIfNeeded() {
        guard chapter == 0 else { return }
        if navigation.hasPending(forBook: ownerBookID), let p = navigation.pendingChapter {
            setChapter(min(max(p, 1), book.chapterCount))
            navigation.pendingChapter = nil
            scrollTarget = navigation.consumePending(forBook: ownerBookID)
        } else {
            setChapter(readingState.lastChapter(edition: edition, book: book))
        }
    }

    private func applyPending() {
        guard let p = navigation.pendingChapter else { return }
        // 대기 이동이 이 리더용인지 확인: pendingBookID가 nil이거나 현재 책과 같음
        // (bookID 바인딩이 아직 업데이트되지 않았을 수 있으므로 book.id 대신 bookID 사용)
        guard navigation.pendingBookID == nil || navigation.pendingBookID == bookID else { return }
        setChapter(min(max(p, 1), book.chapterCount))
        navigation.pendingChapter = nil
        scrollTarget = navigation.consumePending(forBook: bookID)
    }

    private func parseBookSelection(_ picked: String) {
        let components = picked.split(separator: "-", maxSplits: 1).map(String.init)
        if components.count == 2, let chapterNum = Int(components[1]) {
            bookID = components[0]
            setChapter(chapterNum)
        } else {
            bookID = picked
        }
    }

    private func step(_ d: Int) {
        let n = chapter + d
        guard (1...book.chapterCount).contains(n) else { return }
        scrollTarget = 1
        withAnimation(.easeInOut(duration: 0.2)) { setChapter(n) }
    }

    // MARK: 헤더

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("판본", selection: $editionID) {
                    ForEach(Editions.all) { ed in Text(ed.name).tag(ed.id) }
                }
            } label: { chip(edition.shortName) }
            Button { showBookPicker = true } label: {
                chip(store.bookShortName(edition: edition, book: book))
            }
            Spacer(minLength: 0)
            if knb.hasIntros(edition: editionID) {
                Button { showIntros = true } label: {
                    Label("입문", systemImage: "text.book.closed")
                }
                .font(.subheadline)
            }
            Button { refreshCache() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .accessibilityLabel("새로고침")
        }
        .font(.subheadline)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(settings.theme.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(settings.theme.secondary.opacity(0.2)).frame(height: 0.5)
        }
    }

    private func chip(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).fontWeight(.semibold)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .foregroundStyle(Color.accentColor)
    }

    // MARK: 본문 | 주석

    private var content: some View {
        // 책 미스매치 감지: 캐시된 책이 현재 책과 다르면 강제 업데이트
        if cachedVersesBookID != book.id || cachedNotesBookID != book.id {
            dprint("⚠️ Content mismatch! cachedVersesBookID=\(cachedVersesBookID), book.id=\(book.id) - scheduling update")
            DispatchQueue.main.async {
                dprint("   → Forcing cache update for book mismatch")
                self.updateVersesCache(forcing: true)
                self.updateNotesCache(forcing: true)
                self.updateTitleMapCache(forcing: true)
                dprint("✅ Mismatch fixed. Verses: \(self.cachedVerses.count)")
            }
        }

        let verses = cachedVerses
        let notes = cachedNotes
        let xrefs = chapter > 0 ? knb.crossrefs(edition: editionID, bookID: book.id, chapter: chapter) : []
        dprint("📄 Rendering content for \(book.id) ch.\(chapter): \(verses.count) verses, \(notes.count) notes")
        if book.id == "sir" && chapter == 1 {
            dprint("   📍 Sirach 1 verse order: \(verses.prefix(10).map { $0.number }.joined(separator: ", "))")
        }
        return Group {
            if wide {
                HStack(spacing: 0) {
                    textColumn(verses)
                    Divider()
                    AnnotationsPane(notes: notes, xrefs: xrefs,
                                    emptyHint: emptyNotesHint, bookID: book.id, chapter: chapter, wide: true,
                                    searchQuery: navigation.searchQuery, editionID: editionID)
                        .frame(maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        versesBlock(verses)
                        Divider().padding(.vertical, 16)
                        AnnotationsPane(notes: notes, xrefs: xrefs,
                                        emptyHint: emptyNotesHint, bookID: book.id, chapter: chapter,
                                        searchQuery: navigation.searchQuery, editionID: editionID)
                    }
                    .frame(maxWidth: fullWidth ? .infinity : 720, alignment: .leading)
                    .padding(.horizontal, fullWidth ? 16 : 28).padding(.bottom, 40)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var emptyNotesHint: String {
        knb.hasData(edition: editionID) ? "이 장에는 주석이 없습니다." : "주석 자료 준비 중입니다."
    }

    private func textColumn(_ verses: [Verse]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    versesBlock(verses)
                }
                .frame(maxWidth: fullWidth ? .infinity : 720, alignment: .leading)
                .padding(.horizontal, fullWidth ? 16 : 28).padding(.bottom, 40)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: scrollTarget) { _, _ in performScroll(proxy, verses: verses) }
            .onChange(of: chapter) { _, _ in
                performScroll(proxy, verses: verses)
                // 장 변경 시 맨 위로 스크롤 (프롤로그를 위에서 보도록)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if let firstVerse = verses.first {
                        proxy.scrollTo(firstVerse.number, anchor: .top)
                    }
                }
            }
            .onAppear { performScroll(proxy, verses: verses) }
        }
        .frame(maxWidth: .infinity)
    }

    /// 대기 이동 직후 강조 시작 절로 한 번 스크롤(레이아웃 뒤로 미룸). 한 번 하면 지운다.
    private func performScroll(_ proxy: ScrollViewProxy, verses: [Verse]) {
        guard let n = scrollTarget, verses.contains(where: { $0.number == String(n) }) else { return }
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(String(n), anchor: .center) }
            scrollTarget = nil
        }
    }

    @ViewBuilder
    private func versesBlock(_ verses: [Verse]) -> some View {
        let prologueVerses = verses.filter { isPrologueVerse(verseKey: $0.number) }
        let regularVerses = verses.filter { !isPrologueVerse(verseKey: $0.number) }
        let firstRegularVerseNumber = regularVerses.first?.number

        chapterHeader
        if verses.isEmpty {
            MissingTextView(edition: edition, book: book).padding(.top, 32)
        } else {
            LazyVStack(alignment: .leading, spacing: settings.lineSpacing * 0.9) {
                // Sirach 1장: "시라의 지혜" (1_intro)
                if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" {
                    if let title = cachedTitleMap["1_intro"] {
                        SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true,
                                         searchQuery: navigation.searchQuery)
                            .environment(\.openURL, OpenURLAction { url in
                                return handleURLInternal(url)
                            })
                            .padding(.bottom, 12)
                    }
                }

                ForEach(verses) { verse in
                    VStack(alignment: .leading, spacing: settings.lineSpacing * 0.9) {
                        // Sirach 1장: 첫 번째 일반 절 앞에 "제 1 부 지혜와 금언들" (0)
                        if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir"
                            && !isPrologueVerse(verseKey: verse.number)
                            && verse.number == firstRegularVerseNumber {
                            if let title = cachedTitleMap["0"] {
                                SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true,
                                                 searchQuery: navigation.searchQuery)
                                    .environment(\.openURL, OpenURLAction { url in
                                        return handleURLInternal(url)
                                    })
                                    .padding(.top, 8)
                                    .padding(.bottom, 12)
                            }
                        }

                        if let title = cachedTitleMap[String(verse.number)] {
                            SectionTitleView(text: title, bookID: book.id, chapter: chapter,
                                             linkable: true, searchQuery: navigation.searchQuery)
                                .environment(\.openURL, OpenURLAction { url in
                                    return handleURLInternal(url)
                                })
                        }
                        if isPrologueVerse(verseKey: verse.number) {
                            prologueVerseView(verse: verse)
                        } else {
                            // Sirach 1장: 절 11 앞에 "지혜의 신비" (1h)
                            if ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" && verse.number == "11" {
                                if let title = cachedTitleMap["1h"] {
                                    SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true,
                                                     searchQuery: navigation.searchQuery)
                                        .environment(\.openURL, OpenURLAction { url in
                                            return handleURLInternal(url)
                                        })
                                        .padding(.top, 12)
                                        .padding(.bottom, 12)
                                }
                            }

                            VerseRowView(edition: edition, book: book, chapter: chapter,
                                         verse: verse,
                                         highlighted: navigation.activeHighlight?.matches(bookID: book.id, chapter: chapter, verse: verse.number) ?? false,
                                         onOpenNote: onOpenNote,
                                         markerColor: UIColor(Color.accentColor))
                                .environment(\.openURL, OpenURLAction { url in
                                    dprint("🔗 [VerseRowView] openURL called: \(url)")
                                    return handleURLInternal(url)
                                })
                        }
                    }
                    .id(verse.number)
                }
            }
            .scrollTargetLayout()
            .padding(.top, 20)
        }
    }

    @ViewBuilder
    private func prologueVerseView(verse: Verse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 첫 번째 프롤로그 절에 "머리글" 헤딩만 표시
            if verse.number == "(1)" {
                Text("머리글")
                    .font(.system(size: settings.fontSize, weight: .regular, design: .default))
                    .foregroundStyle(settings.theme.secondary)
                    .padding(.bottom, 4)
            }
            // 일반 절과 동일한 스타일로 표시
            VerseRowView(edition: edition, book: book, chapter: chapter,
                        verse: verse,
                        highlighted: navigation.activeHighlight?.matches(bookID: book.id, chapter: chapter, verse: verse.number) ?? false,
                        onOpenNote: onOpenNote,
                        markerColor: UIColor(Color.accentColor))
                .environment(\.openURL, OpenURLAction { url in
                    dprint("🔗 [VerseRowView] openURL called: \(url)")
                    return handleURLInternal(url)
                })
        }
    }

    private func getTitleMap() -> [String: String] {
        let ch = max(chapter, 1)

        var titleMap: [String: String] = [:]

        // JSON headings 필드에서 로드
        let storeTitle = store.titles(edition: edition, book: book, chapter: ch)
        for title in storeTitle {
            titleMap[title.verse] = title.text
        }

        // knbnotes에서 Sirach 1장 프롤로그 제목 중복 제거
        if (editionID == "knb" || editionID == "knbnotes") && chapter == 1 && book.id == "sir" {
            // 프롤로그 절이 있는지 확인 (verse marker like "(1)", "(5)" 등이 있으면 프롤로그 있음)
            let hasProloguePart = cachedVerses.contains { isPrologueVerse(verseKey: $0.number) }
            if hasProloguePart {
                // 프롤로그가 있으면 verse "1"의 제목을 제거하여 "머리글" 헤더와 중복되지 않도록 함
                titleMap.removeValue(forKey: "1")
            }
        }

        return titleMap
    }

    private var chapterHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.bookName(edition: edition, book: book))
                .font(settings.fontChoice.font(size: settings.fontSize * 0.8, relativeTo: .subheadline))
                .foregroundStyle(settings.theme.secondary)
            Text(book.chapterLabel(max(chapter, 1)))
                .font(settings.fontChoice.font(size: settings.fontSize * 1.8, relativeTo: .largeTitle, bold: true))
                .foregroundStyle(settings.theme.text)
            Rectangle().fill(settings.theme.secondary.opacity(0.35)).frame(width: 40, height: 1)
        }
        .padding(.top, 24)
    }

    // MARK: 하단 장 이동

    @ViewBuilder
    private var chapterBar: some View {
        if book.chapterCount > 1 && chapter > 0 {
            HStack(spacing: 10) {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }.disabled(chapter <= 1)
                Slider(value: Binding(get: { Double(chapter) }, set: { setChapter(Int($0.rounded())) }),
                       in: 1...Double(book.chapterCount), step: 1)
                Button { step(1) } label: { Image(systemName: "chevron.right") }.disabled(chapter >= book.chapterCount)
                Button { showChapterPicker = true } label: {
                    Text(book.chapterLabel(chapter)).font(.caption.monospacedDigit()).frame(minWidth: 40)
                }
                .foregroundStyle(settings.theme.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(settings.theme.background.opacity(0.94))
            .overlay(alignment: .top) {
                Rectangle().fill(settings.theme.secondary.opacity(0.2)).frame(height: 0.5)
            }
        }
    }

    // MARK: - 캐시 업데이트

    private func updateVersesCache(forcing: Bool = false) {
        if !forcing && cachedVersesChapter == chapter && cachedVersesEditionID == editionID && cachedVersesBookID == book.id {
            dprint("📖 updateVersesCache: cache hit (skipped)")
            return
        }
        dprint("📖 updateVersesCache: fetching for \(book.id) ch.\(chapter) (forcing=\(forcing))")
        cachedVersesChapter = chapter
        cachedVersesEditionID = editionID
        cachedVersesBookID = book.id
        if chapter > 0 {
            let rawVerses = store.verses(edition: edition, book: book, chapter: chapter)
            // Sirach 1장: 프롤로그 절들을 먼저, 일반 절들을 나중에 표시
            if book.id == "sir" && chapter == 1 {
                let prologue = rawVerses.filter { $0.number.contains("(") && $0.number.contains(")") }
                let regular = rawVerses.filter { !($0.number.contains("(") && $0.number.contains(")")) }
                // 프롤로그 절들을 번호 순서대로 정렬
                let sortedPrologue = prologue.sorted { a, b in
                    let numA = Int(a.number.dropFirst().dropLast()) ?? 0
                    let numB = Int(b.number.dropFirst().dropLast()) ?? 0
                    return numA < numB
                }
                cachedVerses = sortedPrologue + regular
            } else {
                cachedVerses = rawVerses
            }
            dprint("   → Loaded \(cachedVerses.count) verses")
        } else {
            cachedVerses = []
            dprint("   → Chapter 0, no verses")
        }
    }

    private func updateNotesCache(forcing: Bool = false) {
        if !forcing && cachedNotesChapter == chapter && cachedNotesEditionID == editionID && cachedNotesBookID == book.id {
            return
        }
        cachedNotesChapter = chapter
        cachedNotesEditionID = editionID
        cachedNotesBookID = book.id
        if chapter > 0 {
            cachedNotes = knb.notes(edition: editionID, bookID: book.id, chapter: chapter)
        } else {
            cachedNotes = []
        }
    }

    private func updateTitleMapCache(forcing: Bool = false) {
        guard chapter > 0 else {
            cachedTitleMap = [:]
            return
        }
        if !forcing && cachedTitleMapChapter == chapter && cachedTitleMapEditionID == editionID && cachedTitleMapBookID == book.id {
            return
        }
        cachedTitleMapChapter = chapter
        cachedTitleMapEditionID = editionID
        cachedTitleMapBookID = book.id
        let titles = store.titles(edition: edition, book: book, chapter: chapter)
        var newMap: [String: String] = [:]
        for title in titles {
            newMap[title.verse] = title.text
        }
        // knbnotes에서 Sirach 1장 프롤로그 제목 중복 제거
        if (editionID == "knb" || editionID == "knbnotes") && chapter == 1 && book.id == "sir" {
            let hasProloguePart = cachedVerses.contains { isPrologueVerse(verseKey: $0.number) }
            if hasProloguePart {
                newMap.removeValue(forKey: "1")
            }
        }
        cachedTitleMap = newMap
    }

    private func updateVersesCacheForBook(_ book: BibleBook, forcing: Bool = false) {
        if !forcing && cachedVersesChapter == chapter && cachedVersesEditionID == editionID && cachedVersesBookID == book.id {
            return
        }
        cachedVersesChapter = chapter
        cachedVersesEditionID = editionID
        cachedVersesBookID = book.id
        if chapter > 0 {
            let rawVerses = store.verses(edition: edition, book: book, chapter: chapter)
            // Sirach 1장: 프롤로그 절들을 먼저, 일반 절들을 나중에 표시
            if book.id == "sir" && chapter == 1 {
                let prologue = rawVerses.filter { $0.number.contains("(") && $0.number.contains(")") }
                let regular = rawVerses.filter { !($0.number.contains("(") && $0.number.contains(")")) }
                // 프롤로그 절들을 번호 순서대로 정렬
                let sortedPrologue = prologue.sorted { a, b in
                    let numA = Int(a.number.dropFirst().dropLast()) ?? 0
                    let numB = Int(b.number.dropFirst().dropLast()) ?? 0
                    return numA < numB
                }
                cachedVerses = sortedPrologue + regular
            } else {
                cachedVerses = rawVerses
            }
        } else {
            cachedVerses = []
        }
    }

    private func updateNotesCacheForBook(_ book: BibleBook, forcing: Bool = false) {
        if !forcing && cachedNotesChapter == chapter && cachedNotesEditionID == editionID && cachedNotesBookID == book.id {
            return
        }
        cachedNotesChapter = chapter
        cachedNotesEditionID = editionID
        cachedNotesBookID = book.id
        if chapter > 0 {
            cachedNotes = knb.notes(edition: editionID, bookID: book.id, chapter: chapter)
        } else {
            cachedNotes = []
        }
    }

    private func updateTitleMapCacheForBook(_ book: BibleBook, forcing: Bool = false) {
        guard chapter > 0 else {
            cachedTitleMap = [:]
            return
        }
        if !forcing && cachedTitleMapChapter == chapter && cachedTitleMapEditionID == editionID && cachedTitleMapBookID == book.id {
            return
        }
        cachedTitleMapChapter = chapter
        cachedTitleMapEditionID = editionID
        cachedTitleMapBookID = book.id
        let titles = store.titles(edition: edition, book: book, chapter: chapter)
        var newMap: [String: String] = [:]
        for title in titles {
            newMap[title.verse] = title.text
        }
        // knbnotes에서 Sirach 1장 프롤로그 제목 중복 제거
        if (editionID == "knb" || editionID == "knbnotes") && chapter == 1 && book.id == "sir" {
            let hasProloguePart = cachedVerses.contains { isPrologueVerse(verseKey: $0.number) }
            if hasProloguePart {
                newMap.removeValue(forKey: "1")
            }
        }
        cachedTitleMap = newMap
    }

    private func refreshCache() {
        dprint("🔄 Refreshing cache for book=\(book.id), chapter=\(chapter), edition=\(editionID)")

        // 1. Clear all caches
        cachedVersesChapter = -1
        cachedVersesEditionID = ""
        cachedVersesBookID = ""
        cachedVerses = []

        cachedNotesChapter = -1
        cachedNotesEditionID = ""
        cachedNotesBookID = ""
        cachedNotes = []

        cachedTitleMapChapter = -1
        cachedTitleMapEditionID = ""
        cachedTitleMapBookID = ""
        cachedTitleMap = [:]

        // 2. Ensure chapter is valid (not 0)
        let validChapter = chapter > 0 ? chapter : 1
        if chapter <= 0 {
            dprint("   ⚠️  Chapter was \(chapter), setting to 1")
            setChapter(validChapter)
        }

        // 3. Reload everything with valid chapter
        updateVersesCache(forcing: true)
        updateNotesCache(forcing: true)
        updateTitleMapCache(forcing: true)

        dprint("✅ Cache refreshed: got \(cachedVerses.count) verses for \(book.id) ch.\(validChapter)")
    }
}

