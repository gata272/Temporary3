import SwiftUI

/// 単体アプリなのでタブバーは置かず、考古学画面をそのまま出す。
/// ガラスは標準ツールバーと主ボタン（iOS 26でLiquid Glass）に任せる。
struct ContentView: View {
    var body: some View {
        ArchaeologyView()
            .tint(Theme.accent)
    }
}
