//
//  DebugLog.swift
//  CatholicBible
//
//  디버그 전용 출력. 릴리스 빌드에서는 완전히 사라져(콘솔 출력도, 문자열 보간 비용도
//  없음) 운영 빌드에 디버그 흔적이 남지 않는다. print(...)와 같은 시그니처라
//  기존 print(...) 호출부를 이름만 dprint(...)로 바꿔 그대로 쓴다.
//

import Foundation

@inline(__always)
func dprint(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    #if DEBUG
    let message = items.map { "\($0)" }.joined(separator: separator)
    Swift.print(message, terminator: terminator)
    #endif
}
