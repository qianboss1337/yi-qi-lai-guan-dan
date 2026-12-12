import SwiftUI

@main
struct YiQiLaiGuanDanNativeApp: App {
    @StateObject private var vm = GameViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView(vm: vm)
                .onAppear {
                    SoundManager.shared.settings = vm.settings
                    SoundManager.shared.setBGM(vm.settings.bgm)
                }
        }
    }
}
