//
//  LoadingScreen.swift
//  CatholicBible
//
//  앱 시작에 필요한 데이터를 로드하는 동안 표시되는 로딩 화면.
//

import SwiftUI

struct LoadingScreen: View {
    let store: BibleStore

    private var appVersionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "v\(version) (build \(build))"
    }

    private var displayMessage: String {
        store.isLoaded ? "전례 독서 로드 중..." : store.loadingMessage
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            // 앱 로고 또는 제목
            VStack(spacing: 8) {
                Text("가톨릭 성경")
                    .font(.system(size: 32, weight: .bold, design: .default))
                    .foregroundStyle(.primary)

                Text("데이터 로딩 중...")
                    .font(.system(size: 14, weight: .regular, design: .default))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            VStack(spacing: 16) {
                ProgressView()
                Text(displayMessage)
                    .font(.system(size: 13, weight: .regular, design: .default))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // Credit 정보 (LibraryView와 동일)
            VStack(spacing: 6) {
                VStack(spacing: 3) {
                    Text("Developed by JaiSung NOH MD.")
                        .font(.system(size: 12, weight: .semibold, design: .default))
                    Text("as a birthday gift for\nEunkyung (Teresa) Kim\n— July 30, 2026")
                        .font(.system(size: 11, weight: .regular, design: .default))
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.accentColor)

                Text(appVersionText)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

#Preview {
    LoadingScreen(
        store: {
            let s = BibleStore()
            s.loadingMessage = "성경 로드 중..."
            return s
        }()
    )
}
