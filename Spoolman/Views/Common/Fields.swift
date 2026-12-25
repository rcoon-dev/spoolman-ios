// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import UIKit
import SpoolmanKit

/// A labelled number field with a unit suffix, decimal keypad.
struct DecimalField: View {
    let title: String
    @Binding var text: String
    var suffix: String?
    var placeholder: String?

    init(_ title: String, text: Binding<String>, suffix: String? = nil, placeholder: String? = nil) {
        self.title = title
        self._text = text
        self.suffix = suffix
        self.placeholder = placeholder
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(placeholder ?? "", text: $text)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                if let suffix {
                    Text(suffix).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
        }
    }
}

/// A weight in grams.
struct GramsField: View {
    let title: String
    @Binding var text: String
    var placeholder: String?

    init(_ title: String, text: Binding<String>, placeholder: String? = nil) {
        self.title = title
        self._text = text
        self.placeholder = placeholder
    }

    var body: some View {
        DecimalField(title, text: $text, suffix: "g", placeholder: placeholder)
    }
}

/// A text field with a menu of values already used on the server (locations, lots, materials).
struct SuggestingField: View {
    let title: String
    @Binding var text: String
    let suggestions: [String]

    init(_ title: String, text: Binding<String>, suggestions: [String]) {
        self.title = title
        self._text = text
        self.suggestions = suggestions
    }

    var body: some View {
        HStack {
            TextField(title, text: $text)
            if !suggestions.isEmpty {
                Menu {
                    ForEach(suggestions, id: \.self) { value in
                        Button(value) { text = value }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                }
                .accessibilityLabel("Choose \(title.lowercased())")
            }
        }
    }
}

/// A hex colour with a system colour picker beside it.
struct HexColorField: View {
    @Binding var hex: String

    var body: some View {
        HStack {
            TextField("Colour hex (FF8800)", text: $hex)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .font(.body.monospaced())
            ColorPicker("Colour", selection: color, supportsOpacity: false)
                .labelsHidden()
        }
    }

    private var color: Binding<Color> {
        Binding(
            get: { Color(spoolmanHex: hex) ?? .gray },
            set: { hex = $0.spoolmanHex ?? hex })
    }
}

extension Color {
    /// `RRGGBB` in sRGB.
    var spoolmanHex: String? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}
