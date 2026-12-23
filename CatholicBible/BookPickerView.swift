//
//  BookPickerView.swift
//  CatholicBible
//
//  열마다 책을 고르는 사이드 선택기. ReaderView.swift에서 분리됨.
//

import SwiftUI

// MARK: - 책 선택 (열마다)

struct BookPickerView: View {
    let edition: Edition
    let current: String
    let onPick: (String) -> Void

    @Environment(BibleStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var selectedBook: BibleBook?
    @State private var searchText = ""
    @State private var selectedCategory: BookCategory?

    var body: some View {
        NavigationStack {
            if let book = selectedBook {
                chapterView(book)
            } else {
                bookList
            }
        }
    }

    private var filteredBooks: [BibleBook] {
        let books = edition.scope.books
        if searchText.isEmpty {
            return books
        }
        return books.filter { book in
            let name = store.bookName(edition: edition, book: book)
            let shortName = store.bookShortName(edition: edition, book: book)
            return name.localizedCaseInsensitiveContains(searchText) ||
                   shortName.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var availableCategories: [BookCategory] {
        let books = filteredBooks
        return BookCategory.allCases.filter { category in
            books.contains { $0.category == category }
        }
    }

    private var bookList: some View {
        VStack(spacing: 0) {
            if searchText.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(availableCategories) { category in
                            Button(action: { selectedCategory = category }) {
                                Text(category.title)
                                    .font(.body.weight(selectedCategory == category ? .semibold : .regular))
                                    .foregroundStyle(selectedCategory == category ? .white : .primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(selectedCategory == category ? Color.blue : Color(.systemGray6))
                                    .cornerRadius(8)
                            }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                Divider()
            }

            List {
                if filteredBooks.isEmpty && !searchText.isEmpty {
                    Section {
                        Text("검색 결과 없음")
                            .foregroundStyle(.secondary)
                    }
                } else if !searchText.isEmpty {
                    ForEach(availableCategories) { category in
                        let books = filteredBooks.filter { $0.category == category }
                        if !books.isEmpty {
                            Section(category.title) {
                                ForEach(books) { book in row(book) }
                            }
                        }
                    }
                } else if let selected = selectedCategory {
                    let books = filteredBooks.filter { $0.category == selected }
                    ForEach(books) { book in row(book) }
                }
            }
            .listStyle(.insetGrouped)
        }
        .searchable(text: $searchText, prompt: "책 이름으로 검색")
        .navigationTitle("\(edition.shortName) · 책 선택")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { Button("닫기") { dismiss() } }
        }
        .onAppear {
            if selectedCategory == nil, let first = availableCategories.first {
                selectedCategory = first
            }
        }
    }

    @ViewBuilder
    private func chapterView(_ book: BibleBook) -> some View {
        if book.id == "ps" {
            psalmsView(book)
        } else {
            chaptersView(book)
        }
    }

    private func psalmsView(_ book: BibleBook) -> some View {
        let sections: [(num: Int, range: String)] = [
            (1, "1-41"), (2, "42-72"), (3, "73-89"), (4, "90-106"), (5, "107-150")
        ]
        return ScrollView {
            VStack(spacing: 12) {
                ForEach(sections, id: \.num) { section in
                    Button {
                        onPick("ps-\(section.num)")
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(section.num)편").font(.headline.weight(.semibold))
                                Text("시편 \(section.range)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(Color(.systemGray6))
                        .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .navigationTitle("시편 선택")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: { selectedBook = nil }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        Text("책 선택")
                    }
                }
            }
        }
    }

    private func chaptersView(_ book: BibleBook) -> some View {
        let columns = [GridItem(.adaptive(minimum: 56), spacing: 10)]
        return ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(1...book.chapterCount, id: \.self) { number in
                    Button {
                        onPick("\(book.id)-\(number)")
                        dismiss()
                    } label: {
                        Text("\(number)")
                            .font(.body.monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.secondary.opacity(0.1))
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(book.chapterLabel(number))
                }
            }
            .padding(20)
        }
        .navigationTitle(store.bookShortName(edition: edition, book: book))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button(action: { selectedBook = nil }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                        Text("책 선택")
                    }
                }
            }
        }
    }

    private func row(_ book: BibleBook) -> some View {
        let available = store.hasText(edition: edition, book: book)
        return Button {
            // Select book → go to chapter 1 directly
            onPick("\(book.id)-1")
            dismiss()
        } label: {
            HStack {
                Text(store.bookShortName(edition: edition, book: book))
                    .foregroundStyle(available ? .primary : .secondary)
                Spacer()
                if book.id == current {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                } else if !available {
                    Text("준비 중").font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .disabled(!available)
    }
}

