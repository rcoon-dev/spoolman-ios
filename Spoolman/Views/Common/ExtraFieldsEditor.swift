// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import SpoolmanKit

/// Editors for one entity's extra fields, one row per definition in the server's order:
/// text, whole number, decimal, ranges, date and time, yes/no/not set, single and multi choice.
struct ExtraFieldsEditor: View {
    @Binding var draft: ExtraFieldsDraft

    var body: some View {
        ForEach(draft.fields) { field in
            ExtraFieldRow(field: field, input: binding(for: field.key))
        }
    }

    private func binding(for key: String) -> Binding<ExtraFieldInput> {
        Binding(get: { draft[key] }, set: { draft[key] = $0 })
    }
}

/// One extra field's editor, picked by the field's type.
struct ExtraFieldRow: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    var body: some View {
        switch field.fieldType {
        case .text:
            TextField(field.name, text: $input.text)
        case .integer:
            ExtraNumberField(field.name, text: $input.text, unit: field.unit, whole: true)
        case .float:
            ExtraNumberField(field.name, text: $input.text, unit: field.unit, whole: false)
        case .integerRange, .floatRange:
            ExtraRangeField(field: field, input: $input)
        case .datetime:
            ExtraDateField(field: field, input: $input)
        case .boolean:
            ExtraBooleanField(field: field, input: $input)
        case .choice where field.isMultiChoice:
            ExtraMultiChoiceField(field: field, input: $input)
        case .choice:
            ExtraChoiceField(field: field, input: $input)
        default:
            LabeledContent(field.name, value: input.text.isEmpty ? "—" : input.text)
        }
    }
}

/// A number typed for an extra field, with the field's unit.
struct ExtraNumberField: View {
    let title: String
    @Binding var text: String
    var unit: String?
    var whole: Bool

    init(_ title: String, text: Binding<String>, unit: String?, whole: Bool) {
        self.title = title
        self._text = text
        self.unit = unit
        self.whole = whole
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField("", text: $text)
                    .keyboardType(whole ? .numbersAndPunctuation : .decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel(title)
                if let unit, !unit.isEmpty {
                    Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
        }
    }
}

/// Start and end of a range; either end may be left blank.
struct ExtraRangeField: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    var body: some View {
        let whole = field.fieldType == .integerRange
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(field.name)
                Spacer()
                if let unit = field.unit, !unit.isEmpty {
                    Text(unit).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                TextField("From", text: $input.low)
                    .keyboardType(whole ? .numbersAndPunctuation : .decimalPad)
                    .accessibilityLabel("\(field.name) from")
                Text("–").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("To", text: $input.high)
                    .keyboardType(whole ? .numbersAndPunctuation : .decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("\(field.name) to")
            }
        }
    }
}

/// A date and time, with a switch to set or clear it.
struct ExtraDateField: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    var body: some View {
        Toggle(isOn: Binding(
            get: { input.date != nil },
            set: { on in input.date = on ? (input.date ?? Date()) : nil }
        )) {
            Text(field.name)
        }
        if input.date != nil {
            DatePicker(field.name, selection: Binding(
                get: { input.date ?? Date() },
                set: { input.date = $0 }
            ), displayedComponents: [.date, .hourAndMinute])
            .labelsHidden()
            .accessibilityLabel("\(field.name) date and time")
        }
    }
}

/// Yes, No, or Not set.
struct ExtraBooleanField: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    var body: some View {
        Picker(field.name, selection: $input.flag) {
            Text("Not set").tag(Bool?.none)
            Text("Yes").tag(Bool?.some(true))
            Text("No").tag(Bool?.some(false))
        }
    }
}

/// One choice from the field's list, or none.
struct ExtraChoiceField: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    private var options: [String] {
        let choices = field.choices ?? []
        // Keep a stored choice the definition no longer lists, so it stays visible.
        return !input.text.isEmpty && !choices.contains(input.text) ? choices + [input.text] : choices
    }

    var body: some View {
        Picker(field.name, selection: $input.text) {
            Text("None").tag("")
            ForEach(options, id: \.self) { Text($0).tag($0) }
        }
    }
}

/// Any number of choices from the field's list.
struct ExtraMultiChoiceField: View {
    let field: ExtraField
    @Binding var input: ExtraFieldInput

    private var options: [String] {
        let choices = field.choices ?? []
        return choices + input.selection.filter { !choices.contains($0) }.sorted()
    }

    private var summary: String {
        let chosen = options.filter { input.selection.contains($0) }
        return chosen.isEmpty ? "None" : chosen.joined(separator: ", ")
    }

    var body: some View {
        NavigationLink {
            List(options, id: \.self) { option in
                Button {
                    if input.selection.contains(option) {
                        input.selection.remove(option)
                    } else {
                        input.selection.insert(option)
                    }
                } label: {
                    HStack {
                        Text(option).foregroundStyle(.primary)
                        Spacer()
                        if input.selection.contains(option) {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                                .accessibilityLabel("Selected")
                        }
                    }
                }
            }
            .navigationTitle(field.name)
            .navigationBarTitleDisplayMode(.inline)
        } label: {
            LabeledContent(field.name, value: summary)
        }
    }
}

/// Extra values on a detail view, read-only.
struct ExtraValuesRows: View {
    let rows: [ExtraDisplayRow]

    var body: some View {
        ForEach(rows) { row in
            LabeledContent(row.name, value: row.value)
        }
    }
}
