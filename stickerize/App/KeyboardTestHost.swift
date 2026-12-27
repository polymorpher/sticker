#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// A real text host for exercising the keyboard extension without exposing a personal conversation.
struct KeyboardTestHost: View {
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keyboard test").font(.title.bold())
            TextEditor(text: $text)
                .font(.title3).focused($focused)
                .accessibilityIdentifier("qa.field")
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.quaternary))
        }
        .padding()
        .onAppear { focused = true }
    }
}
#endif
