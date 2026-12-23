//
//  VerseRowView.swift
//  CatholicBible
//
//  절 한 줄(판본 공통 책갈피·노트) 렌더링과, 그 본문에 쓰이는 선택 가능한
//  UIKit 텍스트 뷰, 본문 미수집 안내. 여러 리더 화면이 공유해 쓴다
//  (AnnotatedReader·DailyMassView·ScriptureRefLink 등). ReaderView.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 선택 가능한 본문 (UIKit)

/// 낱말을 선택하면 네이티브 하이라이트가 보이고, 선택 메뉴의 ‘찾아보기’로
/// 시스템 사전이 열리는 본문 뷰. SwiftUI Text의 .textSelection보다 선택이
/// 확실히 보이고 스크롤 안에서도 잘 동작한다.
struct SelectableVerseText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let color: UIColor
    let lineSpacing: CGFloat
    /// 각주 마커('N)')를 강조·링크로 만들 때의 색(주석 성경일 때만 지정). nil이면 강조 안 함.
    var markerColor: UIColor? = nil
    var bookID: String = ""
    var chapter: Int = 0
    /// 마커를 눌렀을 때 열 URL 처리(주석 팝업). SwiftUI의 openURL 액션을 넘긴다.
    var onOpenURL: ((URL) -> Void)? = nil
    /// 검색 쿼리 - 해당 단어를 하이라이트
    var searchQuery: String = ""

    func makeCoordinator() -> Coordinator { Coordinator(onOpenURL: onOpenURL) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.delegate = context.coordinator
        tv.setContentCompressionResistancePriority(.required, for: .vertical)
        tv.setContentHuggingPriority(.required, for: .vertical)
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        context.coordinator.onOpenURL = onOpenURL

        // 마크다운 링크([텍스트](URL)) → NSAttributedString 링크로 변환
        let (processedText, markdownLinks) = Self.processMarkdownLinks(text)

        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        let attr = NSMutableAttributedString(string: processedText, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para,
        ])

        // 마크다운 링크([텍스트](URL)) 처리
        for link in markdownLinks {
            if let url = URL(string: link.urlString) {
                // 범위 검증
                if link.range.location >= 0 && link.range.location + link.range.length <= attr.length {
                    var linkAttrs: [NSAttributedString.Key: Any] = [.link: url]
                    // 링크 텍스트 색상 설정 (accent color)
                    linkAttrs[.foregroundColor] = UIColor(Color.accentColor)
                    attr.addAttributes(linkAttrs, range: link.range)
                    dprint("🔗 [SelectableVerseText] markdown link added: '\(link.text)' → \(link.urlString)")
                } else {
                    dprint("⚠️ [SelectableVerseText] markdown link range invalid: location=\(link.range.location), length=\(link.range.length), attr.length=\(attr.length)")
                }
            }
        }

        // 각주 마커 'N)'를 본문과 다른 색·작은 위첨자로 표시하고, 탭하면 주석이 열리게 한다.
        if let markerColor, let regex = Self.markerRegex {
            let ns = processedText as NSString
            let markerFont = font.withSize(max(font.pointSize * 0.72, 9))
            let matches = regex.matches(in: processedText, range: NSRange(location: 0, length: ns.length))
            dprint("📌 [SelectableVerseText] marker regex: found \(matches.count) matches in text")
            for m in matches {
                // 범위 검증
                if m.range.location >= 0 && m.range.location + m.range.length <= attr.length {
                    let n = ns.substring(with: m.range(at: 1))
                    let urlString = "catholicbible://note?b=\(bookID)&c=\(chapter)&n=\(n)"
                    dprint("   📌 marker match: '\(n)' at range \(m.range) → url: \(urlString)")
                    var attrs: [NSAttributedString.Key: Any] = [
                        .foregroundColor: markerColor,
                        .font: markerFont,
                        .baselineOffset: font.pointSize * 0.28,
                    ]
                    if let url = URL(string: urlString) {
                        attrs[.link] = url
                        dprint("   ✓ link added for marker '\(n)'")
                    } else {
                        dprint("   ✗ failed to create URL for marker '\(n)'")
                    }
                    attr.addAttributes(attrs, range: m.range)
                } else {
                    dprint("   ⚠️ marker range out of bounds: \(m.range) vs attr.length \(attr.length)")
                }
            }
            tv.linkTextAttributes = [.foregroundColor: markerColor]
            dprint("📌 [SelectableVerseText] linkTextAttributes set")
        } else {
            if markerColor == nil {
                dprint("📌 [SelectableVerseText] no markerColor, skipping marker setup")
            } else {
                dprint("📌 [SelectableVerseText] regex is nil, cannot process markers")
            }
        }

        // 본문 내 상호참조(예: "마르 8,11-13") 파싱 및 링크화
        ScriptureRef.addLinks(to: attr, currentBook: bookID, color: UIColor(Color.accentColor), chapter: chapter)

        // 검색 쿼리에 해당하는 단어 하이라이트
        if !searchQuery.isEmpty {
            let ns = processedText as NSString
            let searchLower = searchQuery.lowercased()
            let textLower = processedText.lowercased()
            var searchRange = NSRange(location: 0, length: 0)
            while searchRange.location + searchRange.length < ns.length {
                searchRange = (textLower as NSString).range(
                    of: searchLower,
                    options: [.caseInsensitive],
                    range: NSRange(location: searchRange.location + searchRange.length,
                                 length: ns.length - (searchRange.location + searchRange.length))
                )
                if searchRange.location == NSNotFound { break }
                if searchRange.location >= 0 && searchRange.location + searchRange.length <= attr.length {
                    attr.addAttribute(.backgroundColor, value: UIColor.yellow.withAlphaComponent(0.3), range: searchRange)
                }
            }
        }

        tv.attributedText = attr
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? uiView.bounds.width
        guard width > 0, width.isFinite else { return nil }
        let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fit.height))
    }

    /// 마크다운 링크 [텍스트](URL)를 처리: 텍스트만 남기고 URL 범위 정보 반환
    private static func processMarkdownLinks(_ text: String) -> (String, [MarkdownLink]) {
        let pattern = "\\[([^\\]]+)\\]\\(([^)]+)\\)"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return (text, [])
        }

        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))

        var links: [MarkdownLink] = []
        let processedText = NSMutableString(string: text)

        // 뒤에서부터 처리해야 앞의 인덱스가 영향을 받지 않음
        for match in matches.reversed() {
            let fullRange = match.range  // [텍스트](URL) 전체
            let textRange = match.range(at: 1)  // [텍스트] 부분
            let urlRange = match.range(at: 2)   // (URL) 부분

            let linkText = ns.substring(with: textRange)
            let urlString = ns.substring(with: urlRange)

            // [텍스트](URL)를 텍스트만 남기도록 제거
            processedText.replaceCharacters(in: fullRange, with: linkText)

            // 새로운 위치에서의 텍스트 범위 계산
            let newStart = fullRange.location
            let newLength = linkText.count

            links.append(MarkdownLink(text: linkText, urlString: urlString, range: NSRange(location: newStart, length: newLength)))
        }

        return (processedText as String, links.reversed())
    }

    /// 마크다운 링크 정보
    struct MarkdownLink {
        let text: String
        let urlString: String
        let range: NSRange
    }

    // 인용 참조의 닫는 괄호(예: "1,19-28)")를 각주 마커로 오인하지 않도록
    // 숫자 앞이 하이픈·쉼표·마침표·숫자·'('이면 마커로 보지 않는다.
    private static let markerRegex = try? NSRegularExpression(pattern: "(?<![-,.\\d(])(\\d{1,3})\\)")

    final class Coordinator: NSObject, UITextViewDelegate {
        var onOpenURL: ((URL) -> Void)?
        init(onOpenURL: ((URL) -> Void)?) { self.onOpenURL = onOpenURL }

        /// iOS 17+: 마커 링크 탭 → 앱 내 주석 팝업으로 보낸다.
        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            dprint("🔗 [SelectableVerseText.Coordinator] primaryActionFor called, item content: \(textItem.content)")
            if case .link(let url) = textItem.content {
                dprint("🔗 [SelectableVerseText.Coordinator] link tapped: \(url)")
                return UIAction { [onOpenURL] _ in
                    dprint("🔗 [SelectableVerseText.Coordinator] calling onOpenURL with: \(url)")
                    onOpenURL?(url)
                }
            }
            dprint("🔗 [SelectableVerseText.Coordinator] not a link, returning defaultAction")
            return defaultAction
        }

        /// iOS 15-16: shouldInteractWith를 사용한 링크 처리
        func textView(_ textView: UITextView, shouldInteractWith URL: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            dprint("🔗 [SelectableVerseText.Coordinator] shouldInteractWith called: \(URL)")
            if interaction == .invokeDefaultAction {
                dprint("🔗 [SelectableVerseText.Coordinator] invoking default action for: \(URL)")
                onOpenURL?(URL)
                return false  // 기본 동작(Safari 열기) 방지
            }
            return true
        }
    }
}

// MARK: - 절 한 줄 (판본 공통 책갈피·노트)

struct VerseRowView: View {
    let edition: Edition
    let book: BibleBook
    let chapter: Int
    let verse: Verse
    let highlighted: Bool
    let onOpenNote: (VerseRef, String) -> Void
    /// '사전 열기' 처리를 상위가 직접 하고 싶을 때(예: 전체 화면인 매일미사).
    /// nil이면 공용 navigation.lookUp()을 쓴다.
    var onLookUp: (() -> Void)? = nil
    /// 각주 마커 색상. nil이면 마커를 표시하지 않는다. AnnotatedReader에서 명시적으로 설정 가능.
    var markerColor: UIColor? = nil

    @Environment(ReaderSettings.self) private var settings
    @Environment(AnnotationStore.self) private var annotations
    @Environment(ReaderNavigation.self) private var navigation
    @Environment(\.openURL) private var openURL

    private var ref: VerseRef { VerseRef(bookID: book.id, chapter: chapter, verse: verse.number) }

    /// 주석 성경일 때만 각주 마커('N)')를 강조·링크로 만든다.
    private var isAnnotationEdition: Bool { markerColor != nil || edition.id == "knbnotes" }

    /// 본문 뷰: UIKit 선택 텍스트뷰. 낱말을 선택하면 네이티브 하이라이트가 보이고,
    /// 선택 메뉴의 ‘찾아보기’로 시스템 사전이 열린다. 주석 성경에서는 각주 마커가
    /// 본문과 다른 색·위첨자로 표시되고, 탭하면 해당 주석이 열린다.
    private var verseTextView: some View {
        let formattedText = formatVerseTextWithParenthetical(verse.text)
        let color = markerColor ?? (isAnnotationEdition ? UIColor(Color.accentColor) : nil)
        return SelectableVerseText(text: formattedText,
                            font: uiBodyFont,
                            color: UIColor(settings.theme.text),
                            lineSpacing: settings.lineSpacing,
                            markerColor: color,
                            bookID: book.id,
                            chapter: chapter,
                            onOpenURL: { openURL($0) },
                            searchQuery: navigation.searchQuery)
    }

    private func formatVerseTextWithParenthetical(_ text: String) -> String {
        // Parenthetical 절 마커(예: 1(1), 2(3) 등) 앞에 줄바꿈 추가
        // 패턴: 공백 + 숫자 + 괄호 (예: " 1(", " 12(")
        do {
            let pattern = "\\s+(\\d+\\()"
            let regex = try NSRegularExpression(pattern: pattern, options: [])
            let range = NSRange(text.startIndex..., in: text)
            let matches = regex.matches(in: text, options: [], range: range)

            var result = text
            // 뒤에서 앞으로 순회하여 문자열 인덱스 변화 방지
            for match in matches.reversed() {
                if let range = Range(match.range, in: text) {
                    let startIndex = range.lowerBound
                    let markerStart = text.index(after: startIndex)
                    result.replaceSubrange(startIndex..<markerStart, with: "\n")
                }
            }
            return result
        } catch {
            return text
        }
    }

    private var uiBodyFont: UIFont {
        let size = settings.fontSize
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

    var body: some View {
        let bookmarked = annotations.isBookmarked(ref)
        let hasNote = annotations.hasNote(ref)

        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // 앞의 번호(또는 점) = 동작 메뉴 손잡이. 본문 낱말 선택과 겹치지 않는다.
            actionMenu(bookmarked: bookmarked, hasNote: hasNote)

            verseTextView
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(highlighted ? Color.accentColor.opacity(0.18) : .clear)
        )
        .overlay(alignment: .topTrailing) { indicators(bookmarked: bookmarked, hasNote: hasNote) }
        .animation(.easeInOut(duration: 0.25), value: highlighted)
        .animation(.easeInOut(duration: 0.25), value: bookmarked)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(verse.number)절, \(verse.text)")
    }

    /// 절 번호(또는 점)를 눌러 여는 동작 메뉴
    private func actionMenu(bookmarked: Bool, hasNote: Bool) -> some View {
        Menu {
            Button(action: { annotations.toggleBookmark(ref) }) {
                Label(bookmarked ? "책갈피 지우기" : "책갈피",
                      systemImage: bookmarked ? "bookmark.slash" : "bookmark")
            }
            Button(action: { onOpenNote(ref, verse.text) }) {
                Label(hasNote ? "노트 보기·편집" : "노트 추가", systemImage: "note.text")
            }
            Button(action: { if let onLookUp { onLookUp() } else { navigation.lookUp() } }) {
                Label("사전 열기", systemImage: "character.book.closed")
            }
            Button(action: { UIPasteboard.general.string = "\(verse.text) (\(ref.reference))" }) {
                Label("복사", systemImage: "doc.on.doc")
            }
        } label: {
            handleLabel(bookmarked: bookmarked, hasNote: hasNote)
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel("\(verse.number)절 동작")
    }

    private func handleLabel(bookmarked: Bool, hasNote: Bool) -> some View {
        let textColor = bookmarked || hasNote ? Color.accentColor : settings.theme.secondary
        return Text("\(verse.number)")
            .font(settings.fontChoice.font(size: settings.fontSize * 0.62, bold: bookmarked || hasNote))
            .foregroundStyle(textColor)
            .frame(minWidth: settings.fontSize * 1.1, alignment: .trailing)
            .opacity(bookmarked || hasNote ? 1 : 0.7)
    }

    @ViewBuilder
    private func indicators(bookmarked: Bool, hasNote: Bool) -> some View {
        HStack(spacing: 6) {
            if hasNote {
                Image(systemName: "note.text.badge.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            if bookmarked {
                Image(systemName: "bookmark.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.trailing, 4)
        .padding(.top, 2)
        .accessibilityHidden(true)
    }
}

// MARK: - 본문 미수집 안내

struct MissingTextView: View {
    let edition: Edition
    let book: BibleBook
    @Environment(ReaderSettings.self) private var settings
    @Environment(BibleStore.self) private var store

    var body: some View {
        if store.isLoading(edition) {
            ProgressView("\(edition.name) 불러오는 중…")
        } else {
            missingNotice
        }
    }

    private var missingNotice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("본문 준비 중", systemImage: "tray")
                .font(.headline)
                .foregroundStyle(settings.theme.text)
            Text("\(edition.name)의 \(book.name) 본문이 아직 이 앱에 담기지 않았습니다.")
                .foregroundStyle(settings.theme.text)
            Text("저장소의 scripts/fetch_cbck_bible.py --edition \(edition.id) 로 bible.cbck.or.kr에서 본문을 받은 뒤 다시 빌드하면 이 책을 읽을 수 있습니다. 본문 저작권은 각 판본 저작권자에게 있습니다.")
                .font(.footnote)
                .foregroundStyle(settings.theme.secondary)
        }
        .frame(maxWidth: 520, alignment: .leading)
    }
}

