//
//  SectionTitleView.swift
//  CatholicBible
//
//  본문 안 소제목(절 번호를 눌러 그 자리로 이동 가능한 링크형 제목).
//  ReaderView·AnnotatedReader 등 여러 리더가 공유해 쓴다.
//  AnnotatedReader.swift에서 분리됨.
//

import SwiftUI
import UIKit

// MARK: - 소제목

struct SectionTitleView: View {
    let text: String
    let bookID: String
    let chapter: Int
    var linkable: Bool = true
    var searchQuery: String = ""

    @Environment(ReaderSettings.self) private var settings
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if linkable {
                // 링크 활성화 (주석성경, NABRE)
                SelectableNoteText(
                    text: text,
                    currentBook: bookID,
                    chapter: chapter,
                    font: titleFont,
                    color: UIColor(settings.theme.headingText),
                    linkColor: UIColor(Color.accentColor),
                    lineSpacing: settings.lineSpacing,
                    searchQuery: searchQuery,
                    onOpenURL: { openURL($0) }
                )
            } else {
                // 단순 텍스트
                Text(text)
                    .font(.system(size: settings.fontSize * 1.15, weight: .semibold, design: .default))
                    .foregroundStyle(settings.theme.headingText)
                    .textSelection(.enabled)
                    .lineLimit(nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, max(14, settings.lineSpacing * 1.3))
        .padding(.bottom, max(10, settings.lineSpacing * 0.9))
    }

    private var titleFont: UIFont {
        let size = settings.fontSize * 1.15
        switch settings.fontChoice {
        case .myeongjo:
            return UIFont(name: "NanumMyeongjo", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
        case .gothic:
            return .systemFont(ofSize: size, weight: .semibold)
        }
    }
}

