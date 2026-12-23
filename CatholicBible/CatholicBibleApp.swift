//
//  CatholicBibleApp.swift
//  CatholicBible
//

import SwiftUI

@main
struct CatholicBibleApp: App {
    @State private var store = BibleStore()
    @State private var settings = ReaderSettings()
    @State private var readingState = ReadingState()
    @State private var annotations = AnnotationStore()
    @State private var knbNotes = KnbNotesStore()
    @State private var liturgy = LiturgyStore()
    @State private var appSettings = AppSettings.shared
    /// 시작하면서 알려야 할 문제 (읽지 못한 노트, 자동 백업 실패)
    @State private var launchNotice: String?

    var body: some Scene {
        WindowGroup {
            ZStack {
                if store.isLoaded && liturgy.isLoaded {
                    // 시작에 필요한 데이터 로드 완료 → 실제 앱 표시
                    ContentView()
                        .environment(store)
                        .environment(settings)
                        .environment(readingState)
                        .environment(annotations)
                        .environment(knbNotes)
                        .environment(liturgy)
                        .environment(appSettings)
                        .onOpenURL { url in
                            // Handle custom catholicbible:// URLs at the app level
                            // This allows the system to properly route URLs to the app
                        }
                } else {
                    // 로딩 중 → 로딩 화면 표시
                    LoadingScreen(store: store)
                }
            }
            .alert("확인이 필요합니다", isPresented: Binding(get: { launchNotice != nil },
                                                       set: { if !$0 { launchNotice = nil } })) {
                Button("확인", role: .cancel) { }
            } message: {
                Text(launchNotice ?? "")
            }
            .task {
                // 마지막에 보던 판본만 먼저 읽는다 (완료 후 ZStack이 자동으로 ContentView로 전환)
                store.notesStore = knbNotes
                var initial = [readingState.selectedEdition]
                if readingState.readerLayout == .compare { initial.append(readingState.secondaryEdition) }

                async let liturgyLoad: Void = liturgy.load()
                await store.load(initial: initial)
                await liturgyLoad
                launchNotice = [unreadableNotesNotice(), autoBackupNotice()]
                    .compactMap { $0 }.joined(separator: "\n\n").nonEmpty
            }
        }
    }

    private func unreadableNotesNotice() -> String? {
        annotations.unreadableNotesFile.map {
            "저장된 노트를 읽지 못했습니다. 원본은 지우지 않고 ‘\($0)’ 파일로 보관했으며, 다음에 앱을 켤 때 다시 읽어 봅니다."
        }
    }

    /// 때가 됐으면 자동 백업을 하고, 실패하면 알릴 문구를 돌려준다.
    /// 노트를 읽지 못한 상태는 백업하지 않는다(빈 백업이 정상 백업처럼 남는다).
    private func autoBackupNotice() -> String? {
        let backupManager = BackupManager.shared
        guard annotations.unreadableNotesFile == nil, backupManager.shouldBackup(),
              case .failure(let error) = backupManager.backup(annotationStore: annotations) else { return nil }
        return "자동 백업에 실패했습니다: \(error.localizedDescription)\n설정 > 백업에서 백업 위치를 확인하세요."
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
