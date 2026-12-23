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
            .task {
                // 마지막에 보던 판본만 먼저 읽는다 (완료 후 ZStack이 자동으로 ContentView로 전환)
                store.notesStore = knbNotes
                var initial = [readingState.selectedEdition]
                if readingState.readerLayout == .compare { initial.append(readingState.secondaryEdition) }

                async let liturgyLoad: Void = liturgy.load()
                await store.load(initial: initial)
                await liturgyLoad
                checkAutoBackup()
            }
        }
    }

    private func checkAutoBackup() {
        let backupManager = BackupManager.shared
        if backupManager.shouldBackup() {
            _ = backupManager.backup(annotationStore: annotations)
        }
    }
}
