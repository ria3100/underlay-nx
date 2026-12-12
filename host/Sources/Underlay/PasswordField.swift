// A password field. SwiftUI's SecureField types a character twice, now
// and then, when keys come fast while an input method such as Japanese is
// selected (macOS 26); AppKit's NSSecureTextField, which this is, does not.
import AppKit
import SwiftUI

struct PasswordField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = ""
    /// Drawn without a border or background, as `.textFieldStyle(.plain)`.
    var plain = false
    var fontSize: CGFloat? = nil
    /// Takes the keyboard when it appears.
    var focused = false

    func makeNSView(context: Context) -> NSSecureTextField {
        let f = NSSecureTextField()
        f.delegate = context.coordinator
        f.placeholderString = placeholder
        f.stringValue = text
        if let fontSize { f.font = .systemFont(ofSize: fontSize) }
        if plain {
            f.isBordered = false
            f.drawsBackground = false
            f.focusRingType = .none
        }
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if focused {
            DispatchQueue.main.async { f.window?.makeFirstResponder(f) }
        }
        return f
    }

    func updateNSView(_ f: NSSecureTextField, context: Context) {
        context.coordinator.text = $text
        // Only a change from outside, such as clearing it.
        if f.stringValue != text { f.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            text.wrappedValue = f.stringValue
        }
    }
}
