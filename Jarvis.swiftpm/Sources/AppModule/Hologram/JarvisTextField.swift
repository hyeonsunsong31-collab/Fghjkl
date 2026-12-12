import KyoraCore
import SwiftUI
import UIKit
import os

/// The chat's text field: a plain UIKit `UITextField`, so typing does not depend on SwiftUI's
/// focus system. Return (software or hardware keyboard) sends the field's own text directly to
/// `onSubmit`; a tap anywhere on the field's box focuses it.
struct JarvisTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    var placeholder: String
    var onSubmit: (String) -> Void

    func makeUIView(context: Context) -> UITextField {
        let field = InputTextField()
        field.delegate = context.coordinator
        field.font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        field.textColor = .white
        field.tintColor = UIColor(red: 0, green: 0.9, blue: 1, alpha: 1)
        field.backgroundColor = .clear
        field.borderStyle = .none
        field.returnKeyType = .send
        field.enablesReturnKeyAutomatically = false
        field.autocapitalizationType = .sentences
        field.autocorrectionType = .default
        field.spellCheckingType = .default
        field.clearButtonMode = .never
        field.keyboardAppearance = .dark
        field.accessibilityIdentifier = "jarvis-input"
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // One line high, always: with UIKit's default (low) vertical hugging SwiftUI treated the field
        // as stretchable and it grew to fill the screen (CI measured 437×965 pt).
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.addTarget(context.coordinator, action: #selector(Coordinator.edited(_:)), for: .editingChanged)
        field.onLayout = { size in InputDiagnostics.shared.fieldLaidOut(size) }
        Self.applyPlaceholder(placeholder, to: field)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        if field.attributedPlaceholder?.string != placeholder { Self.applyPlaceholder(placeholder, to: field) }
        if focused && !field.isFirstResponder && field.window != nil {
            DispatchQueue.main.async { _ = field.becomeFirstResponder() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// As wide as offered, exactly one line high.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        let height: CGFloat = Self.lineHeight
        guard let width = proposal.width, width.isFinite else { return CGSize(width: 240, height: height) }
        return CGSize(width: max(0, width), height: height)
    }

    /// The field's height: one line of the 14 pt monospaced font, with a little room.
    static let lineHeight: CGFloat = 26

    private static func applyPlaceholder(_ text: String, to field: UITextField) {
        field.attributedPlaceholder = NSAttributedString(string: text, attributes: [
            .foregroundColor: UIColor(white: 0.85, alpha: 0.42),
            .font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        ])
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: JarvisTextField
        init(_ parent: JarvisTextField) { self.parent = parent }

        @objc func edited(_ field: UITextField) {
            let value = field.text ?? ""
            if parent.text != value { parent.text = value }
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            let value = field.text ?? ""
            Log.agent.info("Input: Return pressed (\(value.count, privacy: .public) characters)")
            InputDiagnostics.shared.note("Return pressed (\(value.count) characters)")
            parent.onSubmit(value)
            return false
        }

        func textFieldDidBeginEditing(_ field: UITextField) {
            Log.agent.info("Input: text field focused")
            InputDiagnostics.shared.note("Text field focused (keyboard requested)")
            if !parent.focused { parent.focused = true }
        }

        func textFieldDidEndEditing(_ field: UITextField) {
            InputDiagnostics.shared.note("Text field lost focus")
            if parent.focused { parent.focused = false }
        }
    }
}

/// A text field whose whole box takes the tap (the SwiftUI frame around it may be taller), and
/// which reports its size (a field squeezed to nothing cannot be tapped).
private final class InputTextField: UITextField {
    var onLayout: ((CGSize) -> Void)?
    private var reported = CGSize.zero

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -12).contains(point)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = bounds.size
        guard window != nil, abs(size.width - reported.width) > 4 || abs(size.height - reported.height) > 4 else { return }
        reported = size
        onLayout?(size)
    }
}
