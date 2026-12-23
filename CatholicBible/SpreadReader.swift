//
//  SpreadReader.swift
//  CatholicBible
//
//  책 펼침면(두 페이지) 레이아웃: 같은 성경을 좌→우로 이어서 보여준다.
//  ReaderView.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 책 펼침면 (같은 성경을 좌→우 두 페이지로)

struct SpreadReader: View {
    @Binding var editionID: String
    @Binding var bookID: String
    /// 공유하는 장 바인딩(없으면 자체 장 관리).
    var sharedChapter: Binding<Int>? = nil
    /// 이 리더가 담당하는 책(대기 이동 가로채기 방지용).
    var ownerBookID: String = ""
    let onOpenNote: (VerseRef, String) -> Void
    let onOpenXref: (XrefTarget) -> Void

    @Environment(BibleStore.self) private var store
    @Environment(ReaderSettings.self) private var settings
    @Environment(ReadingState.self) private var readingState
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(KnbNotesStore.self) private var knbNotes

    @State private var localChapter = 0
    @State private var spreadIndex = 0
    @State private var wantLastSpread = false
    /// 대기 이동 직후 그 절이 있는 펼침면으로 한 번 이동하기 위한 목표 절.
    @State private var scrollTarget: Int?
    @State private var contentSize: CGSize = .zero
    @State private var showBookPicker = false
    @State private var showChapterPicker = false
    @State private var skipChapterRestore = false

    private var edition: Edition { Editions.edition(editionID) ?? Editions.all[0] }
    private var book: BibleBook { Bible.book(bookID) ?? Bible.books[0] }
    /// 공유 장이 있으면 그것을 사용, 없으면 로컬 장
    private var chapter: Int {
        get { sharedChapter?.wrappedValue ?? localChapter }
        set {
            if let sharedChapter { sharedChapter.wrappedValue = newValue } else { localChapter = newValue }
        }
    }
    private func setChapter(_ value: Int) {
        dprint("🔧 SpreadReader.setChapter(\(value)): sharedChapter=\(sharedChapter != nil)")
        if let sharedChapter { sharedChapter.wrappedValue = value } else { localChapter = value }
    }
    private var verses: [Verse] {
        guard chapter > 0 else { return [] }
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
            return sortedPrologue + regular
        }
        return rawVerses
    }
    private var pages: [[Verse]] { paginate(verses, size: contentSize) }
    private var spreadCount: Int { max(1, Int(ceil(Double(pages.count) / 2.0))) }

    private var showsTitles: Bool { true }
    private var titleMap: [String: String] {
        guard showsTitles, chapter > 0 else { return [:] }

        // KNB Notes의 제목 먼저 확인 (Int 키를 String으로 변환)
        var titlesByVerse: [String: String] = knbNotes.titlesByVerse(edition: edition.id, bookID: book.id, chapter: chapter)
            .mapValues { AnnotationMarkup.stripMarkers($0) }
            .reduce(into: [:]) { result, pair in result[String(pair.key)] = pair.value }

        // BibleStore의 제목 추가 (NABRE 등)
        let storeTitle = store.titles(edition: edition, book: book, chapter: chapter)
        for title in storeTitle {
            if titlesByVerse[title.verse] == nil {
                titlesByVerse[title.verse] = title.text
            }
        }

        return titlesByVerse
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            spreadContent
            bottomBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { initChapterIfNeeded() }
        .onChange(of: bookID) { _, _ in
            // 대기 이동이 없을 때만 마지막 장을 복원 (applyPending()이 대기 장을 처리함)
            if navigation.pendingChapter == nil && !skipChapterRestore {
                setChapter(readingState.lastChapter(edition: edition, book: book))
                spreadIndex = 0
            }
            skipChapterRestore = false
        }
        .onChange(of: editionID) { _, _ in
            setChapter(min(max(chapter, 1), book.chapterCount)); spreadIndex = 0
        }
        .onChange(of: chapter) { _, new in
            guard new > 0 else { return }
            // Reset spreadIndex when chapter changes (unless scrollTarget is set for pending navigation)
            if scrollTarget == nil {
                spreadIndex = 0
            }
            readingState.savePosition(edition: edition, book: book, chapter: new)
        }
        .onChange(of: navigation.pendingChapter) { _, _ in applyPending() }
        .onChange(of: pages.count) { _, _ in reconcileSpreadIndex() }
        .sheet(isPresented: $showBookPicker) {
            BookPickerView(edition: edition, current: bookID) { picked in
                parseBookSelection(picked)
                showBookPicker = false
            }
            .environment(store)   // Mac Catalyst: 모달 환경 전파 대비
        }
        .sheet(isPresented: $showChapterPicker) {
            ChapterPickerView(book: book, current: max(chapter, 1)) { picked in
                setChapter(picked); spreadIndex = 0; showChapterPicker = false
            }
        }
    }

    // MARK: 위치

    private func initChapterIfNeeded() {
        guard navigation.hasPending(forBook: ownerBookID), let p = navigation.pendingChapter else {
            if chapter == 0 {
                setChapter(readingState.lastChapter(edition: edition, book: book))
            }
            return
        }
        // 상위 ReaderView의 장 바인딩이 책 전환 시 대기 장을 이미 계산해 보여주고 있을 수
        // 있다(chapter != 0). 그래도 setChapter는 항상 호출해야 한다 — 그 값을 실제로
        // 저장하고 "이 책 것"으로 표시해야, 다음 렌더에서 대기 이동이 사라진 뒤에도
        // (아래에서 pendingChapter를 지운다) 장이 0으로 되돌아가지 않는다.
        let c = clampChapter(p)
        setChapter(c)
        navigation.pendingChapter = nil
        scrollTarget = navigation.consumePending(forBook: ownerBookID)
    }

    private func applyPending() {
        guard let p = navigation.pendingChapter else { return }
        // 대기 이동이 이 리더용인지 확인: pendingBookID가 nil이거나 현재 책과 같음
        // (bookID 바인딩이 아직 업데이트되지 않았을 수 있으므로 book.id 대신 bookID 사용)
        guard navigation.pendingBookID == nil || navigation.pendingBookID == bookID else { return }
        setChapter(clampChapter(p)); navigation.pendingChapter = nil
        scrollTarget = navigation.consumePending(forBook: bookID)
        spreadIndex = 0
    }

    private func refreshCache() {
        guard chapter <= 0 else { return }
        let validChapter = readingState.lastChapter(edition: edition, book: book)
        setChapter(validChapter)
        spreadIndex = 0
    }

    private func clampChapter(_ c: Int) -> Int { min(max(c, 1), book.chapterCount) }

    /// 페이지 수가 바뀌면 목표 스프레드(마지막/강조 절)로 맞춘다.
    private func reconcileSpreadIndex() {
        if wantLastSpread {
            spreadIndex = max(0, spreadCount - 1); wantLastSpread = false
        } else if let h = scrollTarget,
                  let pageIdx = pages.firstIndex(where: { $0.contains { $0.number == String(h) } }) {
            spreadIndex = pageIdx / 2
            scrollTarget = nil
        } else {
            spreadIndex = min(spreadIndex, max(0, spreadCount - 1))
        }
    }

    private func nextSpread() {
        if spreadIndex + 1 < spreadCount { spreadIndex += 1 }
        else { stepChapter(1) }
    }

    private func prevSpread() {
        if spreadIndex > 0 { spreadIndex -= 1 }
        else { wantLastSpread = true; stepChapter(-1) }
    }

    private func stepChapter(_ delta: Int) {
        let n = chapter + delta
        guard (1...book.chapterCount).contains(n) else { wantLastSpread = false; return }
        spreadIndex = 0
        setChapter(n)
    }

    private var atFirst: Bool { spreadIndex == 0 && chapter <= 1 }
    private var atLast: Bool { spreadIndex >= spreadCount - 1 && chapter >= book.chapterCount }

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
            Button { refreshCache() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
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

    // MARK: 펼침 본문 (좌·우 두 페이지)

    private var spreadContent: some View {
        GeometryReader { geo in
            let ps = pages
            let leftIdx = spreadIndex * 2
            HStack(spacing: 0) {
                page(ps.indices.contains(leftIdx) ? ps[leftIdx] : nil, isFirst: leftIdx == 0)
                Divider()
                page(ps.indices.contains(leftIdx + 1) ? ps[leftIdx + 1] : nil, isFirst: false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { g in
                        if g.translation.width < -40 { withAnimation(.easeInOut(duration: 0.2)) { nextSpread() } }
                        else if g.translation.width > 40 { withAnimation(.easeInOut(duration: 0.2)) { prevSpread() } }
                    }
            )
            .onAppear { if contentSize != geo.size { contentSize = geo.size } }
            .onChange(of: geo.size) { _, s in contentSize = s }
        }
    }

    @ViewBuilder
    private func page(_ verses: [Verse]?, isFirst: Bool) -> some View {
        let firstRegularVerseNumber = verses?.first(where: { !$0.number.contains("(") && !$0.number.contains(")") })?.number

        VStack(alignment: .leading, spacing: settings.lineSpacing * 0.9) {
            if isFirst { chapterHeader }

            // Sirach 1장 특수 제목들 (첫 페이지에만 표시)
            if isFirst && ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" {
                if let title = titleMap["1_intro"] {
                    SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
                        .padding(.bottom, 12)
                }
            }

            if let verses {
                ForEach(verses) { verse in
                    // Sirach 1장: 첫 번째 일반 절 앞에 "제 1 부 지혜와 금언들" (0)
                    if isFirst && ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir"
                        && verse.number == firstRegularVerseNumber {
                        if let title = titleMap["0"] {
                            SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
                                .padding(.bottom, 12)
                        }
                    }
                    if let title = titleMap[verse.number] {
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

                    // Sirach 1장: 절 11 앞에 "지혜의 신비" (1h)
                    if isFirst && ["knb", "knbnotes"].contains(editionID) && chapter == 1 && book.id == "sir" && verse.number == "11" {
                        if let title = titleMap["1h"] {
                            SectionTitleView(text: title, bookID: book.id, chapter: chapter, linkable: true)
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
            } else if isFirst && pages.isEmpty {
                MissingTextView(edition: edition, book: book).padding(.top, 24)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 30)
        .padding(.vertical, 22)
        .clipped()
    }

    private var chapterHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(store.bookName(edition: edition, book: book))
                .font(settings.fontChoice.font(size: settings.fontSize * 0.8, relativeTo: .subheadline))
                .foregroundStyle(settings.theme.secondary)
            Text(book.chapterLabel(max(chapter, 1)))
                .font(settings.fontChoice.font(size: settings.fontSize * 1.7, relativeTo: .largeTitle, bold: true))
                .foregroundStyle(settings.theme.text)
            Rectangle().fill(settings.theme.secondary.opacity(0.35)).frame(width: 40, height: 1)
        }
        .padding(.bottom, 6)
    }

    // MARK: 하단 (펼침·장 이동)

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { prevSpread() } } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(atFirst)
            Spacer()
            Button { showChapterPicker = true } label: {
                Text("\(book.chapterLabel(chapter)) · 펼침 \(spreadIndex + 1)/\(spreadCount)")
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(settings.theme.secondary)
            Spacer()
            Button { withAnimation(.easeInOut(duration: 0.2)) { nextSpread() } } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(atLast)
        }
        .padding(.horizontal, 20).padding(.vertical, 7)
        .background(settings.theme.background.opacity(0.94))
        .overlay(alignment: .top) {
            Rectangle().fill(settings.theme.secondary.opacity(0.2)).frame(height: 0.5)
        }
    }

    // MARK: 페이지 나누기 (추정 기반)

    private func paginate(_ verses: [Verse], size: CGSize) -> [[Verse]] {
        guard !verses.isEmpty else { return [] }
        // 각 페이지는 전체 폭의 절반(좌·우). 좌우 여백 제외.
        let usableW = max(120, size.width / 2 - 72)
        let usableH = (size.height - 40) * 0.96
        guard usableH > 60 else { return [verses] }

        let fs = settings.fontSize
        let charsPerLine = max(6, Int(usableW / (fs * 0.98)))   // 한글 한 글자 ≈ 1em
        let lineH = fs + settings.lineSpacing
        let gap = settings.lineSpacing * 0.9
        let headerH = fs * 3.4    // 첫 페이지의 장 머리글 높이

        var pages: [[Verse]] = []
        var cur: [Verse] = []
        var curH: CGFloat = 0
        for v in verses {
            let chars = v.text.count + 4
            let lines = max(1, Int(ceil(Double(chars) / Double(charsPerLine))))
            let h = CGFloat(lines) * lineH + gap
            let budget = usableH - (pages.isEmpty ? headerH : 0)
            if !cur.isEmpty && curH + h > budget {
                pages.append(cur); cur = []; curH = 0
            }
            cur.append(v); curH += h
        }
        if !cur.isEmpty { pages.append(cur) }
        return pages
    }

    private func parseBookSelection(_ picked: String) {
        let components = picked.split(separator: "-", maxSplits: 1).map(String.init)
        if components.count == 2, let chapterNum = Int(components[1]) {
            dprint("📖 parseBookSelection(SpreadReader): picked=\(picked), chapterNum=\(chapterNum), book=\(components[0])")
            dprint("   → setting skipChapterRestore=true (prevent lastChapter restore)")
            skipChapterRestore = true

            dprint("   → setting chapter=\(chapterNum) first")
            // Set chapter FIRST (before bookID) so onChange(of: chapter) triggers with correct value
            setChapter(chapterNum)
            spreadIndex = 0

            dprint("   → setting bookID=\(picked)")
            // Change bookID last - this triggers onChange(of: bookID) which handles cache/restore
            bookID = components[0]

            dprint("   ✓ Done. onChange handlers will handle state updates")
        } else {
            dprint("   → setting bookID=\(picked)")
            bookID = picked
        }
    }
}

