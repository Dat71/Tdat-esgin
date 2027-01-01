import SwiftUI

@main
struct TDatSignApp: App {
    @StateObject private var model = SignModel()
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(model) }
    }
}

struct SignError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
