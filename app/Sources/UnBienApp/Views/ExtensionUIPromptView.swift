import SwiftUI
import UnBienCore

/// Renders a pending `extension_ui_request` (ask_user via pi-ask) as a native
/// prompt and returns the `extension_ui_response` (DESIGN §4). Covers
/// select / confirm / input / editor / notify. `notify` is one-way (OK only).
struct ExtensionUIPromptView: View {
    let request: ExtensionUiRequest
    let onRespond: (ExtensionUiResponse) -> Void
    let onCancel: () -> Void

    @State private var textValue = ""
    /// The select option whose follow-up is showing (it needs a second answer).
    @State private var chosen: Int?
    @State private var followupText = ""
    @Environment(\.appTheme) private var theme
    @Environment(\.typography) private var typography

    var body: some View {
        NavigationStack {
            Form {
                if let markdown = request.markdown, !markdown.isEmpty {
                    Section {
                        styledMarkdown(markdown, theme: theme, typography: typography)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else if let title = request.title, !title.isEmpty {
                    Section { Text(title).font(.headline) }
                }
                content
            }
            .formStyle(.grouped)
            .navigationTitle(navTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if request.method != .notify {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            onRespond(ExtensionUiResponse(id: request.id, cancelled: true))
                        }
                    }
                }
            }
            .onAppear { textValue = request.prefill ?? "" }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch request.method {
        case .select:
            let options = request.options ?? []
            Section {
                ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                    Button {
                        if request.followup(at: index) != nil {
                            chosen = index
                            followupText = ""
                        } else {
                            onRespond(ExtensionUiResponse(id: request.id, value: option))
                        }
                    } label: {
                        HStack {
                            Text(option)
                            Spacer()
                            if chosen == index { Image(systemName: "checkmark") }
                            else if request.followup(at: index) != nil {
                                Image(systemName: "chevron.down").foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let index = chosen, index < options.count, let followup = request.followup(at: index) {
                followupSection(followup, option: options[index])
            }
        case .confirm:
            Section {
                if let message = request.message { Text(message) }
                HStack {
                    Button("No", role: .cancel) {
                        onRespond(ExtensionUiResponse(id: request.id, confirmed: false))
                    }
                    Spacer()
                    Button("Yes") {
                        onRespond(ExtensionUiResponse(id: request.id, confirmed: true))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        case .input:
            Section {
                TextField(request.placeholder ?? "Enter a value", text: $textValue, axis: .vertical)
                submit
            }
        case .editor:
            Section {
                TextEditor(text: $textValue).frame(minHeight: 160)
                submit
            }
        case .notify:
            Section {
                if let message = request.message { Text(message) }
                Button("OK") { onCancel() }.buttonStyle(.borderedProminent)
            }
        }
    }

    /// The chosen option's second question, answered in the same sheet; the
    /// response carries the option and this answer together.
    @ViewBuilder
    private func followupSection(_ followup: ExtensionUiFollowup, option: String) -> some View {
        Section(followup.title) {
            switch followup.method {
            case .input:
                TextField(followup.placeholder ?? followup.title, text: $followupText, axis: .vertical)
                Button("Send") {
                    onRespond(ExtensionUiResponse(id: request.id, value: option, followup: followupText))
                }
                .buttonStyle(.borderedProminent)
                .disabled(followupText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            case .select:
                ForEach(followup.options ?? [], id: \.self) { choice in
                    Button(choice) {
                        onRespond(ExtensionUiResponse(id: request.id, value: option, followup: choice))
                    }
                }
            }
        }
    }

    private var submit: some View {
        Button("Submit") {
            onRespond(ExtensionUiResponse(id: request.id, value: textValue))
        }
        .buttonStyle(.borderedProminent)
        .disabled(textValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var navTitle: String {
        switch request.method {
        case .select: return "Choose"
        case .confirm: return "Confirm"
        case .input: return "Input"
        case .editor: return "Edit"
        case .notify: return "Notice"
        }
    }
}
