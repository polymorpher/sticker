import SwiftUI

@main
struct StickerizeApp: App {
    @State private var library = LibraryModel()

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            if DebugLaunch.screen == "keyboard" {
                KeyboardTestHost()
            } else {
                libraryContent
            }
            #else
            libraryContent
            #endif
        }
    }

    private var libraryContent: some View {
        LibraryView()
            .environment(library)
            .onOpenURL { library.handle($0) }
    }
}
