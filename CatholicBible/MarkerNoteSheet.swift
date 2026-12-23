//
//  MarkerNoteSheet.swift
//  CatholicBible
//
//  주석 성경 본문의 각주 마커('N)')를 탭했을 때 뜨는 주석 팝업.
//  여러 리더 화면이 공유해 쓴다. AnnotatedReader.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 각주 마커 팝업

struct MarkerNoteSheet: View {
    let n: String
    let text: String
    let bookID: String  // 소제목 링크의 각주 마커를 위해 필요
    let chapter: Int    // 소제목 링크의 각주 마커를 위해 필요
    @Environment(\.dismiss) private var dismiss
    @Environment(ReaderSettings.self) private var settings
    @Environment(BibleStore.self) private var store
    @Environment(AnnotationStore.self) private var annotations
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(KnbNotesStore.self) private var knb
    @Environment(\.openURL) private var parentOpenURL
    @State private var xrefTarget: XrefTarget?
    @State private var noteTarget: MarkerNoteTarget?

    private var bodyUIFont: UIFont {
        let size = settings.fontSize
        switch settings.fontChoice {
        case .myeongjo: return UIFont(name: "NanumMyeongjo", size: size) ?? .systemFont(ofSize: size)
        case .gothic:   return .systemFont(ofSize: size)
        }
    }

    /// 인용 링크/주석 마커 탭 → 구절 미리보기/주석 팝업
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

    private func processNoteText(_ text: String, bookID: String, chapter: Int) -> String {
        let normalizedText = ScriptureRefNormalizer.normalize(text, currentBookID: bookID, chapter: chapter)
        return ScriptureRefNormalizer.addVerseMarkers(normalizedText)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                // 단어 선택(네이티브) 가능한 뷰로 렌더한다.
                let textToDisplay = processNoteText(text, bookID: bookID, chapter: chapter)
                SelectableNoteText(text: textToDisplay, currentBook: bookID, chapter: chapter,
                                   font: bodyUIFont,
                                   color: UIColor(settings.theme.text),
                                   linkColor: UIColor(Color.accentColor),
                                   lineSpacing: settings.lineSpacing,
                                   onOpenURL: { _ = handleURL($0) })
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .background(settings.theme.background.ignoresSafeArea())
            .navigationTitle("주석 \(n)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } } }
            .preferredColorScheme(settings.theme.colorScheme)
            .fullScreenCover(item: $xrefTarget) { t in
                RefPreviewSheet(target: t)
                    .environment(store)
                    .environment(settings)
                    .environment(annotations)
                    .environment(navigation)
                    .environment(knb)
            }
            // 중첩된 presentation 상황에서 sheet 표시 지연을 피하기 위해 fullScreenCover 사용
            .fullScreenCover(item: $noteTarget) { t in
                MarkerNoteSheet(n: t.n, text: t.text, bookID: t.bookID, chapter: t.chapter)
                    .environment(store)
                    .environment(settings)
                    .environment(annotations)
                    .environment(navigation)
                    .environment(knb)
            }
            // NavigationStack 내부에서 openURL 환경 오버라이드
            .environment(\.openURL, OpenURLAction { url in
                return handleURL(url)
            })
        }
        .task { await knb.ensureLoaded("knbnotes") }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)   // 드래그로 위치·크기 변경
    }
}

