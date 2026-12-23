//
//  EditionLoadingOverlay.swift
//  CatholicBible
//
//  처음 고른 판본을 읽는 동안(BibleStore.whenLoaded) 화면을 덮는 안내.
//

import SwiftUI

extension View {
    func editionLoadingOverlay(_ store: BibleStore) -> some View {
        overlay {
            if let name = store.preparingEditionName {
                ZStack {
                    Color.black.opacity(0.15).ignoresSafeArea()
                    ProgressView("\(name) 불러오는 중…")
                        .padding(24)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }
}
