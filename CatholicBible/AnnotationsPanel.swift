//
//  AnnotationsPanel.swift
//  CatholicBible
//
//  주석 성경(본문·주석) 화면의 오른쪽 주석 열과 그 안의 주석·상호참조 목록.
//  AnnotatedReader 전용 내부 뷰(다른 화면에서는 쓰지 않음).
//  AnnotatedReader.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 주석 열/목록

/// 오른쪽 주석 열(스크롤 포함)
struct NotesColumn: View {
    let title: String
    let notes: [ChapterNote]
    let emptyHint: String
    /// 인용의 '이어지는 절' 기준 책 id (링크 연결용).
    var bookID: String = ""
    var chapter: Int = 0
    var editionID: String = "knbnotes"
    @Environment(ReaderSettings.self) private var settings

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                NotesList(title: title, notes: notes, emptyHint: emptyHint, bookID: bookID, chapter: chapter, editionID: editionID)
            }
            .padding(.horizontal, 22).padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(settings.theme.background)
    }
}

/// 주석 / 상호참조 탭 패널. 상호참조(xrefs)가 있으면 세그먼트로 전환한다.
/// wide=true 면 자체 스크롤·배경을 가진 오른쪽 칼럼, false 면 인라인(상위 스크롤).
struct AnnotationsPane: View {
    let notes: [ChapterNote]
    let xrefs: [ChapterNote]
    let emptyHint: String
    var bookID: String = ""
    var chapter: Int = 0
    var wide: Bool = false
    var searchQuery: String = ""
    var selectedAnnotationNumber: String? = nil
    var editionID: String = "knbnotes"
    @State private var tab = 0        // 0=주석, 1=상호참조
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.openURL) private var openURL

    private var hasXrefs: Bool { !xrefs.isEmpty }

    @ViewBuilder private var inner: some View {
        VStack(alignment: .leading, spacing: 14) {
            if hasXrefs {
                Picker("보기", selection: $tab) {
                    Text("주석").tag(0)
                    Text("상호참조").tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                NotesList(title: "",
                          notes: tab == 1 ? xrefs : notes,
                          emptyHint: tab == 1 ? "이 장에는 상호참조가 없습니다." : emptyHint,
                          bookID: bookID,
                          chapter: chapter,
                          searchQuery: searchQuery,
                          selectedAnnotationNumber: selectedAnnotationNumber,
                          editionID: editionID)
            } else {
                NotesList(title: "주석", notes: notes, emptyHint: emptyHint, bookID: bookID,
                          chapter: chapter,
                          searchQuery: searchQuery,
                          selectedAnnotationNumber: selectedAnnotationNumber,
                          editionID: editionID)
            }
        }
        .environment(\.openURL, openURL)
    }

    var body: some View {
        Group {
            if wide {
                ScrollViewReader { proxy in
                    ScrollView {
                        inner
                            .padding(.horizontal, 22).padding(.vertical, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .background(settings.theme.background)
                    .onChange(of: selectedAnnotationNumber) { _, newNumber in
                        if let number = newNumber {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                withAnimation {
                                    proxy.scrollTo("annotation-\(number)", anchor: .top)
                                }
                            }
                        }
                    }
                }
            } else {
                ScrollViewReader { proxy in
                    inner
                        .onChange(of: selectedAnnotationNumber) { _, newNumber in
                            if let number = newNumber {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                    withAnimation {
                                        proxy.scrollTo("annotation-\(number)", anchor: .top)
                                    }
                                }
                            }
                        }
                }
            }
        }
        .environment(\.openURL, openURL)
    }
}

/// 주석 목록 본문(제목 + 항목들)
struct NotesList: View {
    let title: String
    let notes: [ChapterNote]
    let emptyHint: String
    /// 인용의 '이어지는 절'(예: "33:6")이 이을 기준 책 id.
    var bookID: String = ""
    /// 각주 마커 링크를 위해 필요
    var chapter: Int = 0
    var searchQuery: String = ""
    var selectedAnnotationNumber: String? = nil
    var editionID: String = "knbnotes"
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.openURL) private var openURL

    @State private var processedNotesCache: [String: String] = [:]

    private var edition: Edition { Editions.edition(editionID) ?? Editions.all[0] }

    private var noteUIFont: UIFont {
        let size = settings.fontSize * 0.9
        if edition.language == "en" {
            switch settings.englishFontChoice {
            case .georgia: return UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
            case .sanfrancisco: return .systemFont(ofSize: size)
            case .palatino: return UIFont(name: "Palatino", size: size) ?? UIFont(name: "Palatino Linotype", size: size) ?? .systemFont(ofSize: size)
            case .charter: return UIFont(name: "Charter", size: size) ?? UIFont(name: "Bitstream Charter", size: size) ?? .systemFont(ofSize: size)
            }
        } else {
            switch settings.fontChoice {
            case .myeongjo: return UIFont(name: "NanumMyeongjo", size: size) ?? .systemFont(ofSize: size)
            case .gothic:   return .systemFont(ofSize: size)
            }
        }
    }

    private func processNoteText(_ text: String, editionID: String, bookID: String, chapter: Int) -> String {
        if editionID == "nabre" {
            return ScriptureRef.normalizeEnglishReferences(text)
        } else {
            // 마크다운 링크를 정규화 전에 추출하여 보존
            let (textWithoutLinks, markdownLinks) = extractMarkdownLinks(text)

            // 정규화 처리
            let normalizedText = ScriptureRefNormalizer.normalize(textWithoutLinks, currentBookID: bookID, chapter: chapter)
            let markedText = ScriptureRefNormalizer.addVerseMarkers(normalizedText)

            // 마크다운 링크 다시 삽입
            return reinsertMarkdownLinks(markedText, links: markdownLinks)
        }
    }

    /// 마크다운 링크를 추출하고 텍스트에서 제거한다.
    /// - Returns: (마크다운 링크가 제거된 텍스트, 추출된 마크다운 링크 정보)
    private func extractMarkdownLinks(_ text: String) -> (String, [(text: String, url: String, placeholder: String)]) {
        let pattern = "\\[([^\\]]+)\\]\\(([^)]+)\\)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return (text, [])
        }

        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))

        var links: [(text: String, url: String, placeholder: String)] = []
        let result = NSMutableString(string: text)

        // 역순으로 처리하여 위치 변화 방지
        for match in matches.reversed() {
            let fullRange = match.range
            let textRange = match.range(at: 1)
            let urlRange = match.range(at: 2)
            let linkText = ns.substring(with: textRange)
            let urlString = ns.substring(with: urlRange)
            let placeholder = "📎LINK_\(links.count)📎"

            links.insert((text: linkText, url: urlString, placeholder: placeholder), at: 0)
            result.replaceCharacters(in: fullRange, with: placeholder)
        }

        return (result as String, links)
    }

    /// 추출했던 마크다운 링크를 다시 텍스트에 삽입한다.
    private func reinsertMarkdownLinks(_ text: String, links: [(text: String, url: String, placeholder: String)]) -> String {
        var result = text
        for link in links {
            result = result.replacingOccurrences(of: link.placeholder, with: "[\(link.text)](\(link.url))")
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !title.isEmpty {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(settings.theme.secondary)
            }
            if notes.isEmpty {
                Text(emptyHint)
                    .font(.footnote)
                    .foregroundStyle(settings.theme.secondary.opacity(0.8))
            } else {
                ForEach(notes) { note in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(note.n)
                            .font(settings.fontChoice.font(size: settings.fontSize * 0.72, bold: true))
                            .foregroundStyle(Color.accentColor)
                            .frame(minWidth: settings.fontSize * 1.3, alignment: .trailing)
                        // 캐시에서 이미 처리된 텍스트를 사용 (성능 개선)
                        let processedText = processedNotesCache[note.n] ?? processNoteText(note.text, editionID: editionID, bookID: bookID, chapter: chapter)
                        SelectableNoteText(text: processedText, currentBook: bookID, chapter: chapter,
                                           font: noteUIFont,
                                           color: UIColor(settings.theme.text),
                                           linkColor: UIColor(Color.accentColor),
                                           lineSpacing: settings.lineSpacing,
                                           searchQuery: searchQuery,
                                           onOpenURL: { openURL($0) })
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id("annotation-\(note.n)")
                }
            }
        }
        .onAppear {
            updateProcessedNotesCacheAsync()
        }
        .onChange(of: notes) { _, _ in
            updateProcessedNotesCacheAsync()
        }
    }

    /// 백그라운드에서 주석 텍스트를 처리하여 UI 블로킹 방지
    private func updateProcessedNotesCacheAsync() {
        Task.detached(priority: .userInitiated) { [notes, editionID, bookID, chapter] in
            var cache: [String: String] = [:]
            for note in notes {
                cache[note.n] = Self.processNoteTextStatic(note.text, editionID: editionID, bookID: bookID, chapter: chapter)
            }
            await MainActor.run {
                self.processedNotesCache = cache
            }
        }
    }

    /// 정적 메서드로 작성하여 Task.detached에서 사용 가능
    private static func processNoteTextStatic(_ text: String, editionID: String, bookID: String, chapter: Int) -> String {
        if editionID == "nabre" {
            return ScriptureRef.normalizeEnglishReferences(text)
        } else {
            let (textWithoutLinks, markdownLinks) = extractMarkdownLinksStatic(text)
            let normalizedText = ScriptureRefNormalizer.normalize(textWithoutLinks, currentBookID: bookID, chapter: chapter)
            let markedText = ScriptureRefNormalizer.addVerseMarkers(normalizedText)
            return reinsertMarkdownLinksStatic(markedText, links: markdownLinks)
        }
    }

    private static func extractMarkdownLinksStatic(_ text: String) -> (String, [(text: String, url: String, placeholder: String)]) {
        let pattern = "\\[([^\\]]+)\\]\\(([^)]+)\\)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return (text, [])
        }

        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))

        var links: [(text: String, url: String, placeholder: String)] = []
        let result = NSMutableString(string: text)

        for match in matches.reversed() {
            let fullRange = match.range
            let textRange = match.range(at: 1)
            let urlRange = match.range(at: 2)
            let linkText = ns.substring(with: textRange)
            let urlString = ns.substring(with: urlRange)
            let placeholder = "📎LINK_\(links.count)📎"

            links.insert((text: linkText, url: urlString, placeholder: placeholder), at: 0)
            result.replaceCharacters(in: fullRange, with: placeholder)
        }

        return (result as String, links)
    }

    private static func reinsertMarkdownLinksStatic(_ text: String, links: [(text: String, url: String, placeholder: String)]) -> String {
        var result = text
        for link in links {
            result = result.replacingOccurrences(of: link.placeholder, with: "[\(link.text)](\(link.url))")
        }
        return result
    }
}

