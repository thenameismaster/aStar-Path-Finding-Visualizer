import SwiftUI
import SwiftData

@main
struct ProPrompterApp: App {
    var body: some Scene {
        WindowGroup {
            ScriptLibraryView()
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: Script.self)
    }
}
