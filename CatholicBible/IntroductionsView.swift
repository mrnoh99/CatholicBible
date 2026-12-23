//
//  IntroductionsView.swift
//  CatholicBible
//
//  '입문(Introduction)' 목록과 상세 화면(책 앞 해설, 본문+주석 형식).
//  AnnotatedReader.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 입문 목록

struct IntroductionsView: View {
    let currentBookID: String
    var editionID: String = "knbnotes"
    var fullWidth: Bool = false
    @Environment(KnbNotesStore.self) private var knb
    @Environment(ReaderSettings.self) private var settings
    @Environment(BibleStore.self) private var store
    @Environment(AnnotationStore.self) private var annotations
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Introduction?

    var body: some View {
        NavigationStack {
            Group {
                if !knb.hasIntros(edition: editionID) {
                    ContentUnavailableView(
                        "입문 자료 없음",
                        systemImage: "text.book.closed",
                        description: Text("이 판본의 입문 자료가 아직 없습니다.")
                    )
                } else {
                    List {
                        if let book = knb.intro(edition: editionID, forBook: currentBookID) {
                            Section("현재 책") { introRow(book) }
                        }
                        section("성경 전체", .bible)
                        section("구약·신약", .testament)
                        section("분류별", .category)
                        section("책별", .book)
                    }
                }
            }
            .navigationTitle("입문")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } } }
            .fullScreenCover(item: $selected) { intro in
                IntroDetailView(intro: intro, editionID: editionID, fullWidth: self.fullWidth)
                    .environment(settings)
                    .environment(store)
                    .environment(annotations)
                    .environment(navigation)
                    .environment(knb)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ level: IntroLevel) -> some View {
        let items = knb.intros(edition: editionID, of: level)
        if !items.isEmpty {
            Section(title) { ForEach(items) { introRow($0) } }
        }
    }

    private func introRow(_ intro: Introduction) -> some View {
        Button { selected = intro } label: {
            HStack {
                Text(intro.title.isEmpty ? "입문 \(intro.id)" : intro.title)
                Spacer()
                if !intro.notes.isEmpty {
                    Label("\(intro.notes.count)", systemImage: "text.append")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 입문 상세 (본문 + 주석)

struct IntroDetailView: View {
    let intro: Introduction
    var editionID: String = "knbnotes"
    var fullWidth: Bool = false
    @Environment(ReaderSettings.self) private var settings
    @Environment(BibleStore.self) private var store
    @Environment(AnnotationStore.self) private var annotations
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(KnbNotesStore.self) private var knb
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dismiss) private var dismiss
    @State private var xrefTarget: XrefTarget?
    @State private var noteTarget: MarkerNoteTarget?
    @State private var showNotes = true

    private var wide: Bool { hSize == .regular }

    private var bodyUIFont: UIFont {
        let size = settings.fontSize
        switch settings.fontChoice {
        case .myeongjo: return UIFont(name: "NanumMyeongjo", size: size) ?? .systemFont(ofSize: size)
        case .gothic:   return .systemFont(ofSize: size)
        }
    }

    /// 입문 본문·주석의 성경 인용(catholicbible://xref) 탭 → 구절 미리보기.
    private func handleURL(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == "catholicbible" else { return .discarded }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func q(_ k: String) -> String? { items.first { $0.name == k }?.value }

        if url.host == "xref" {
            if let b = q("b"), let cs = q("c"), let c = Int(cs), let vs = q("v"), let v = Int(vs) {
                xrefTarget = XrefTarget(bookID: b, chapter: c, verse: v,
                                        endChapter: q("ec").flatMap { Int($0) } ?? 0,
                                        endVerse: q("ev").flatMap { Int($0) } ?? 0)
                return .handled
            }
        } else if url.host == "note" {
            if let b = q("b"), let cs = q("c"), let c = Int(cs), let n = q("n"),
               let noteText = knb.notes(edition: "knbnotes", bookID: b, chapter: c)
                .first(where: { $0.n == n })?.text {
                noteTarget = MarkerNoteTarget(n: n, text: noteText, bookID: b, chapter: c)
                return .handled
            }
        }
        return .discarded
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if wide {
                    wideLayout
                } else {
                    narrowLayout
                }
            }
            .background(settings.theme.background.ignoresSafeArea())
            .navigationTitle(intro.title.isEmpty ? "입문" : intro.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    HStack(spacing: 2) {
                        Button("입문") {
                            showNotes = false
                        }
                        .buttonStyle(.bordered)
                        .foregroundColor(showNotes ? .gray : .accentColor)

                        Button("입문+주석") {
                            showNotes = true
                        }
                        .buttonStyle(.bordered)
                        .foregroundColor(showNotes ? .accentColor : .gray)
                    }
                    .font(.caption)

                    Button("닫기") { dismiss() }
                }
            }
            .preferredColorScheme(settings.theme.colorScheme)
            .environment(\.openURL, OpenURLAction { url in handleURL(url); return .handled })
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
            .task { await knb.ensureLoaded("knbnotes") }
        }
    }

    private var wideLayout: some View {
        HStack(spacing: 0) {
            bodyColumn
            if showNotes {
                Divider()
                NotesColumn(title: "주석", notes: intro.notes,
                            emptyHint: "이 입문에는 주석이 없습니다.", editionID: editionID)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var narrowLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                bodyText
                if showNotes {
                    Divider().padding(.vertical, 16)
                    NotesList(title: "주석", notes: intro.notes, emptyHint: "이 입문에는 주석이 없습니다.", editionID: editionID)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
        }
    }

    private var bodyColumn: some View {
        ScrollView {
            bodyText
                .padding(.horizontal, fullWidth ? 16 : 28).padding(.vertical, 24)
                .frame(maxWidth: fullWidth ? .infinity : 720, alignment: .leading)
                .frame(maxWidth: .infinity)
        }
    }

    private var bodyText: some View {
        let displayText: String
        if intro.body.isEmpty {
            displayText = "본문이 비어 있습니다."
        } else {
            // Introduction body도 성경 참조 정규화 (chapter 정보 없으므로 0 전달)
            let normalized = ScriptureRefNormalizer.normalize(intro.body,
                                                           currentBookID: intro.bookID ?? "",
                                                           chapter: 0)
            displayText = ScriptureRefNormalizer.addVerseMarkers(normalized)
        }

        return SelectableNoteText(text: displayText,
                           currentBook: intro.bookID,
                           font: bodyUIFont,
                           color: UIColor(settings.theme.text),
                           linkColor: UIColor(Color.accentColor),
                           lineSpacing: settings.lineSpacing,
                           onOpenURL: { handleURL($0) })
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
