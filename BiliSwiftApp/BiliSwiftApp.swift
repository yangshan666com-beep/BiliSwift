import BiliCore
import SwiftUI

@main
struct BiliSwiftApp: App {
    @State private var appStore = AppStore()

    var body: some Scene {
        Window("BiliSwift", id: "main") {
            RootTabView()
                .environment(appStore)
                .tint(BiliTheme.pink)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(appStore.colorScheme)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandMenu("Bilibili") {
                Button("搜索") {
                    if let main = appStore.hero.host?.window {
                        if main.isMiniaturized { main.deminiaturize(nil) }
                        main.makeKeyAndOrderFront(nil)
                    }
                    if appStore.pageActions.activeID == nil || appStore.pageActions.scope == "" ||
                        (appStore.selectedTab == .library && appStore.libraryPath.isEmpty) {
                        appStore.selectedTab = .search
                        return
                    }
                    appStore.endCardHover()
                    withAnimation(BiliMotion.curve(.spring(duration: 0.46, bounce: 0.045))) {
                        appStore.searchPresented = true
                    }
                }
                .keyboardShortcut("k", modifiers: .command)
                Button("刷新当前页面") {
                    appStore.pageActions.toTop(in: appStore.hero.host?.window)
                    appStore.pageActions.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button("扫码登录 / 切换账号") {
                    appStore.showLoginSheet = true
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("刷新账号状态") {
                    Task { await appStore.refreshAccountState() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        Settings {
            ClientSettings()
                .environment(appStore)
                .tint(BiliTheme.pink)
                .preferredColorScheme(appStore.colorScheme)
        }
    }
}
