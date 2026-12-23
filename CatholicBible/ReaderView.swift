//
//  ReaderView.swift
//  CatholicBible
//
//  ebook 리더. iPad(가로 넓은 화면)에서는 두 개의 독립된 열을 나란히 보여 준다.
//  각 열은 판본·책·장을 따로 고를 수 있어, 같은 성경을 서로 다른 곳에 펼치거나
//  다른 성경을 나란히 볼 수 있다. iPhone에서는 한 열만 보여 준다.
//  절마다 판본 공통 책갈피·노트를 달 수 있다.
//

import SwiftUI
import UIKit

/// 노트 편집 시트 대상 (절 + 참고 본문)
private struct NoteTarget: Identifiable {
    let ref: VerseRef
    let text: String
    var id: String { ref.id }
}

struct ReaderView: View {
    /// 사이드바에서 고른 책 — 첫째 열의 책이 된다.
    let book: BibleBook

    @Environment(BibleStore.self) private var store
    @Environment(ReaderSettings.self) private var settings
    @Environment(ReadingState.self) private var readingState
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(AnnotationStore.self) private var annotations
    @Environment(KnbNotesStore.self) private var knbNotes
    @Environment(LiturgyStore.self) private var liturgy
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var showMass = false
    @State private var showSearch = false
    @State private var showBookmarks = false
    @State private var showNotes = false
    @State private var showAppearance = false
    @State private var noteTarget: NoteTarget?
    @State private var markerNote: MarkerNoteTarget?
    @State private var xrefTarget: XrefTarget?
    /// 첫째 열의 현재 장(판본 전환 시 유지됨).
    @State private var primaryChapter = 0
    /// 두 판본 비교에서 두 열이 공유하는 장(연동 시 양쪽이 같은 장을 본다).
    @State private var compareChapter = 0
    /// 주석 성경(본문·주석) 모드의 장 (다른 모드와 독립적으로 유지)
    @State private var annotatedChapter = 0
    /// primaryChapter/annotatedChapter가 지금 어느 책 것인지. book.id와 다르면
    /// "이 책 것이 아님"으로 보고 즉시(지연 없이) 대기 장 또는 0으로 다시 계산한다.
    /// 예전에는 책이 바뀔 때 .onChange에서 두 값을 0으로 리셋했는데, 그 리셋은
    /// SwiftUI가 책이 바뀐 자식 화면을 먼저 그리고 리셋을 그 다음 프레임에야 반영해서,
    /// 자식이 아직 이전 책의 장을 그대로 읽어버려 '본문 열기'를 처음 열면 엉뚱한
    /// 장(대개 1장)으로 갔다가 재시도해야 정상으로 열리는 문제가 있었다. 이 플래그로
    /// "지금 값이 이 책 것인지"를 읽는 시점에 바로 판단하면 그런 지연이 없어진다.
    @State private var chaptersOwnerBookID = ""
    /// 책 선택 시 마지막 장을 복원하지 않도록 하는 플래그 (picker에서 특정 장 선택 시 사용)
    @State private var skipChapterRestore = false
    /// 비교 모드에서 secondary 패널의 책 선택 시 마지막 장을 복원하지 않도록 하는 플래그
    @State private var skipSecondaryChapterRestore = false
    /// 연동 비교에서 두 열이 맞추는 '맨 위 절'.
    @State private var compareTopVerse: String?

    /// 책이 바뀔 때 상태를 초기화하기 위한 추적용 state
    @State private var previousBookID = ""

    private var selectedEditionIDBinding: Binding<String> {
        Binding(get: { readingState.selectedEditionID },
                set: { id in store.whenLoaded(id) { readingState.selectedEditionID = id } })
    }

    private var secondaryEditionIDBinding: Binding<String> {
        Binding(get: { readingState.secondaryEditionID },
                set: { id in store.whenLoaded(id) { readingState.secondaryEditionID = id } })
    }

    private var canDual: Bool { hSize == .regular }
    /// 좁은 화면(iPhone)에서는 항상 한 페이지
    private var layout: ReaderLayout { canDual ? readingState.readerLayout : .single }
    /// 주석 판본(주석성경·NABRE) 본문|주석 화면을 쓸지 (본문·주석 옵션 선택 시)
    private var showAnnotated: Bool {
        (Editions.edition(readingState.selectedEditionID)?.isAnnotated ?? false)
            && readingState.showAnnotatedNotes
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                settings.theme.background.ignoresSafeArea()
                if showAnnotated {
                    // 주석 성경: 왼쪽 본문 · 오른쪽 주석 (입문 접근 포함)
                    // 독립적인 annotatedChapter 사용: 다른 모드로 전환했다가 돌아와도 같은 장 유지
                    AnnotatedReader(editionID: selectedEditionIDBinding,
                                    bookID: primaryBookBinding,
                                    currentBook: book,
                                    sharedChapter: annotatedChapterBinding,
                                    ownerBookID: book.id,
                                    showHeader: true,
                                    fullWidth: true,
                                    onOpenNote: openNote,
                                    onOpenXref: { xrefTarget = $0 })
                } else {
                    switch layout {
                    case .single:
                        ReaderPane(role: .primary,
                                   editionID: selectedEditionIDBinding,
                                   bookID: primaryBookBinding,
                                   linkedChapter: primaryChapterBinding,
                                   skipChapterRestore: $skipChapterRestore,
                                   ownerBookID: book.id,
                                   fullWidth: true,
                                   onOpenNote: openNote,
                                   onOpenXref: { xrefTarget = $0 })
                    case .spread:
                        SpreadReader(editionID: selectedEditionIDBinding,
                                     bookID: primaryBookBinding,
                                     sharedChapter: primaryChapterBinding,
                                     ownerBookID: book.id,
                                     onOpenNote: openNote,
                                     onOpenXref: { xrefTarget = $0 })
                    case .compare:
                        let linked = readingState.compareLinked
                        let compareBook = Bible.book(navigation.selectedBookID ?? book.id) ?? book
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                ReaderPane(role: .primary,
                                           editionID: selectedEditionIDBinding,
                                           bookID: primaryBookBinding,
                                           linkedChapter: $compareChapter,
                                           skipChapterRestore: $skipChapterRestore,
                                           showChapterBar: !linked,
                                           ownerBookID: book.id,
                                           syncVerse: linked ? $compareTopVerse : nil,
                                           onOpenNote: openNote,
                                           onOpenXref: { xrefTarget = $0 })
                                Divider()
                                ReaderPane(role: .secondary,
                                           editionID: secondaryEditionIDBinding,
                                           bookID: linked ? primaryBookBinding : secondaryBookBinding,
                                           onClose: { readingState.readerLayout = .single },
                                           linkedChapter: linked ? $compareChapter : nil,
                                           skipChapterRestore: $skipSecondaryChapterRestore,
                                           isFollower: linked,
                                           showChapterBar: !linked,
                                           syncVerse: linked ? $compareTopVerse : nil,
                                           onOpenNote: openNote,
                                           onOpenXref: { xrefTarget = $0 })
                                    // 연동 ↔ 분리를 바꾸면 둘째 열을 새로 만들어 위치를 다시 잡는다.
                                    .id(linked)
                            }
                            // 연동 시: 두 열을 함께 움직이는 공용 이동줄 하나만 아래에 둔다.
                            if linked {
                                ChapterNavBar(book: compareBook, chapter: $compareChapter,
                                              onChange: { compareTopVerse = nil })
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: book.id) { _, newBookID in
            // 책이 바뀌면 상태를 초기화 (성능 최적화: .id() 제거로 인한 상태 관리)
            // primaryChapter/annotatedChapter 자체는 여기서 건드리지 않는다 — 두 값 모두
            // primaryChapterBinding/annotatedChapterBinding(resolvedChapter)을 통해서만
            // 노출되므로, chaptersOwnerBookID 불일치를 읽는 시점에 바로 감지해 대기 장 또는
            // 0으로 계산한다(지연되는 리셋에 기대지 않는다).
            if previousBookID != newBookID {
                navigation.selectedBookID = newBookID  // AnnotatedReader에 전파
                compareChapter = 0
                compareTopVerse = nil
                previousBookID = newBookID
            }
        }
        .onChange(of: navigation.selectedBookID) { _, newBookID in
            // 사이드 패널에서 책이 선택될 때 직접 감지
            if let newBookID, previousBookID != newBookID {
                compareChapter = 0
                compareTopVerse = nil
                // skipChapterRestore는 책 선택기에서만 사용되므로, 사이드패널 선택 시 무조건 해제
                // (이전 선택기 동작의 영향을 받지 않도록)
                skipChapterRestore = false
                previousBookID = newBookID
            }
        }
        .onChange(of: readingState.readerLayout) { _, newLayout in
            if newLayout == .compare && compareChapter == 0 {
                compareChapter = primaryChapter
            }
        }
        .onChange(of: readingState.showAnnotatedNotes) { _, isShowingAnnotated in
            // 모드 전환 시 chapter 동기화
            // 한페이지/펼침 ↔ 본문·주석 전환할 때 현재 장을 보존했다가 복원
            if isShowingAnnotated {
                // 한페이지/펼침 → 본문·주석으로 전환
                // annotatedChapter가 0이면 primaryChapter 값으로 초기화 (처음 진입)
                if annotatedChapter == 0 && primaryChapter > 0 {
                    annotatedChapter = primaryChapter
                    dprint("📖 Switching to annotated: syncing chapter \(primaryChapter)")
                }
            } else {
                // 본문·주석 → 한페이지/펼침으로 전환
                // primaryChapter가 0이면 annotatedChapter 값으로 초기화 (처음 진입)
                if primaryChapter == 0 && annotatedChapter > 0 {
                    primaryChapter = annotatedChapter
                    dprint("📖 Switching from annotated: syncing chapter \(annotatedChapter)")
                }
            }
        }
        .toolbar { readerToolbar }
        .preferredColorScheme(settings.theme.colorScheme)
        .sheet(isPresented: $showAppearance) {
            injectShared(AppSettingsView())
        }
        .sheet(isPresented: $showSearch) {
            injectShared(SearchView().environment(navigation))
        }
        .sheet(isPresented: $showBookmarks) {
            injectShared(BookmarksView().environment(navigation))
        }
        .sheet(isPresented: $showNotes) {
            injectShared(NotesListView().environment(navigation))
        }
        .fullScreenCover(isPresented: $showMass) {
            injectShared(DailyMassView().environment(navigation))
        }
        .sheet(item: $noteTarget) { target in
            injectShared(NoteEditorView(verse: target.ref,
                                        verseText: target.text,
                                        existing: annotations.noteOrNew(for: target.ref)))
        }
        // 각주 마커 'N)' 탭 → 해당 주석 팝업, 소제목 cross link → xref 이동
        .environment(\.openURL, OpenURLAction { url in
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func q(_ k: String) -> String? { items.first { $0.name == k }?.value }

            if url.scheme == "catholicbible", url.host == "xref" {
                if let b = q("b"), let cs = q("c"), let c = Int(cs),
                   let vs = q("v"), let v = Int(vs) {
                    xrefTarget = XrefTarget(bookID: b, chapter: c, verse: v,
                                            endChapter: q("ec").flatMap { Int($0) } ?? 0,
                                            endVerse: q("ev").flatMap { Int($0) } ?? 0)
                }
                return .handled
            }

            if url.scheme == "catholicbible", url.host == "note" {
                if let b = q("b"), let cs = q("c"), let c = Int(cs), let n = q("n") {
                    let note = knbNotes.notes(edition: readingState.selectedEditionID,
                                              bookID: b, chapter: c).first { $0.n == n }
                    markerNote = MarkerNoteTarget(n: n, text: note?.text ?? "이 주석을 찾지 못했습니다.", bookID: b, chapter: c)
                }
                return .handled
            }

            return .systemAction
        })
        .fullScreenCover(item: $markerNote) { mn in
            injectShared(MarkerNoteSheet(n: mn.n, text: mn.text, bookID: mn.bookID, chapter: mn.chapter))
        }
        .fullScreenCover(item: $xrefTarget) { t in
            injectShared(RefPreviewSheet(target: t).environment(navigation))
        }
    }

    /// 모달에 공유 저장소를 다시 주입(Mac Catalyst 환경 전파 끊김 대비).
    private func injectShared<V: View>(_ view: V) -> some View {
        view.injectSharedStores(store, settings, readingState, annotations, knbNotes, liturgy)
            .environment(navigation)
    }

    /// 첫째 열의 책은 사이드바 선택(navigation)과 연동된다.
    private var primaryBookBinding: Binding<String> {
        Binding(get: { navigation.selectedBookID ?? book.id },
                set: { navigation.selectedBookID = $0 })
    }

    /// 둘째 열은 독립적인 책(비어 있으면 첫째 열과 같은 책으로 시작).
    private var secondaryBookBinding: Binding<String> {
        Binding(get: { readingState.secondaryBookID.isEmpty ? book.id : readingState.secondaryBookID },
                set: { readingState.secondaryBookID = $0 })
    }

    private func openNote(ref: VerseRef, text: String) {
        let noteText = knbNotes.notes(edition: readingState.selectedEditionID,
                                      bookID: ref.bookID,
                                      chapter: ref.chapter)
            .first(where: { $0.n == ref.verse })?.text ?? "이 주석을 찾지 못했습니다."
        markerNote = MarkerNoteTarget(n: ref.verse, text: noteText,
                                      bookID: ref.bookID, chapter: ref.chapter)
    }

    /// 지금 첫째 열이 봐야 할 책. navigation.selectedBookID를 직접 읽는다 — ReaderView 자신의
    /// `book`(let 파라미터)은 상위(ContentView)가 다시 그려줘야 갱신되는 한 프레임 지연된 값이라,
    /// 이 지연 자체가 기존 버그의 원인이었다(자식이 새 책으로 다시 그려지는 그 프레임에 아직
    /// 이전 값을 보고 있었음). selectedBookID는 @Observable 프로퍼티라 대입 즉시(다시 그려지길
    /// 기다릴 필요 없이) 어디서 읽어도 최신값이라 이 지연이 없다.
    private var currentPrimaryBookID: String { navigation.selectedBookID ?? book.id }

    /// primaryChapter/annotatedChapter의 원값이 지금 책(currentPrimaryBookID) 것이 아니면
    /// (chaptersOwnerBookID 불일치) 대기 중인 이동이 있는 그 장으로, 없으면 0으로 즉석에서
    /// 다시 계산한다. .onChange 부작용이 아니라 값을 읽는 바로 그 순간 계산하므로 지연이 없다.
    private func resolvedChapter(_ raw: Int) -> Int {
        if skipChapterRestore { return raw }  // 책 선택기가 이미 정확한 장을 넣어 둔 경우 그대로 신뢰
        let targetBookID = currentPrimaryBookID
        guard chaptersOwnerBookID == targetBookID else {
            guard navigation.hasPending(forBook: targetBookID), let p = navigation.pendingChapter else { return 0 }
            let chapterCount = Bible.book(targetBookID)?.chapterCount ?? book.chapterCount
            return min(max(p, 1), chapterCount)
        }
        return raw
    }

    /// 한 페이지·펼침 모드가 공유하는 장 바인딩(위 resolvedChapter로 책 전환 시 즉시 재계산).
    private var primaryChapterBinding: Binding<Int> {
        Binding(get: { resolvedChapter(primaryChapter) },
                set: { primaryChapter = $0; chaptersOwnerBookID = currentPrimaryBookID })
    }

    /// 주석(본문·주석) 모드 전용 장 바인딩(위 resolvedChapter로 책 전환 시 즉시 재계산).
    private var annotatedChapterBinding: Binding<Int> {
        Binding(get: { resolvedChapter(annotatedChapter) },
                set: { annotatedChapter = $0; chaptersOwnerBookID = currentPrimaryBookID })
    }

    @ToolbarContentBuilder
    private var readerToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Button { navigation.selectedBookID = nil } label: {
                Label("첫화면으로", systemImage: "house.fill")
            }
            .help("첫화면으로")
        }

        ToolbarItem(placement: .principal) {
            HStack(spacing: 8) {
                Button { navigation.goBack() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .contentShape(Circle())
                }
                .disabled(!navigation.canGoBack)
                .help("이전 페이지")
                .opacity(navigation.canGoBack ? 1 : 0.4)

                Text("성경 읽기")
                    .font(.system(size: 16, weight: .semibold, design: .default))

                Button { navigation.goForward() } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 16, weight: .semibold))
                        .contentShape(Circle())
                }
                .disabled(!navigation.canGoForward)
                .help("다음 페이지")
                .opacity(navigation.canGoForward ? 1 : 0.4)
            }
        }

        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                    let isAnnotated = Editions.edition(readingState.selectedEditionID)?.isAnnotated ?? false

                    if canDual {
                        if isAnnotated {
                            Section("보기") {
                                Button(action: {
                                    readingState.readerLayout = .single
                                    readingState.showAnnotatedNotes = false
                                }) { Label("한 페이지", systemImage: "rectangle.portrait") }

                                Button(action: {
                                    readingState.readerLayout = .spread
                                    readingState.showAnnotatedNotes = false
                                }) { Label("두 페이지 (펼침)", systemImage: "book.pages") }

                                Button(action: {
                                    readingState.readerLayout = .single
                                    readingState.showAnnotatedNotes = true
                                }) { Label("본문·주석", systemImage: "books.vertical") }

                                Button(action: {
                                    readingState.readerLayout = .compare
                                    readingState.showAnnotatedNotes = false
                                }) { Label("판본 비교", systemImage: "rectangle.split.2x1") }
                            }
                        } else {
                            Section("페이지") {
                                Picker("페이지", selection: Binding(
                                    get: { readingState.readerLayout },
                                    set: { readingState.readerLayout = $0 })) {
                                    ForEach(ReaderLayout.allCases) { l in
                                        Label(l.label, systemImage: l.systemImage).tag(l)
                                    }
                                }
                            }
                        }
                    }
                    if canDual && readingState.readerLayout == .compare {
                        Section {
                            Button(action: { readingState.compareLinked.toggle() }) {
                                Label(readingState.compareLinked ? "두 열 연동됨" : "두 열 분리됨",
                                      systemImage: readingState.compareLinked ? "link.circle.fill" : "link.circle")
                            }
                        }
                    }
                    Section("도구") {
                        Button(action: { showMass = true }) {
                            Label("매일미사", systemImage: "sun.max")
                        }
                        Button(action: { showSearch = true }) {
                            Label("찾기", systemImage: "magnifyingglass")
                        }
                        Button(action: { navigation.lookUp() }) {
                            Label("사전", systemImage: "character.book.closed")
                        }
                        Button(action: { showBookmarks = true }) {
                            Label("책갈피", systemImage: "bookmark")
                        }
                        Button(action: { showNotes = true }) {
                            Label("노트", systemImage: "note.text")
                        }
                        Button(action: { showAppearance = true }) {
                            Label("설정", systemImage: "gear")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .semibold))
                }
        }
    }
}

