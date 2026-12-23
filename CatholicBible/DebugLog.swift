//
//  DebugLog.swift
//  CatholicBible
//
//  디버그 전용 출력. @autoclosure라 릴리스 빌드에서는 문자열 보간도 일어나지 않는다.
//  nonisolated: 백그라운드 디코딩·검색 작업에서도 호출된다.
//

import Foundation

nonisolated func dprint(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}
