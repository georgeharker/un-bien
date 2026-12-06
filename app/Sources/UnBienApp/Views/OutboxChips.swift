import SwiftUI

/// Messages this app sent that the machine hasn't confirmed yet: "Sending…"
/// while one is on its way, and "Not sent" with Retry and Delete once it
/// failed. They go again automatically when the session reconnects.
struct OutboxChips: View {
    let items: [OutboxItem]
    let onRetry: () -> Void
    let onDiscard: (OutboxItem) -> Void

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items) { item in
                    let failed = item.state == .notSent
                    let tint: Color = failed ? .orange : .gray
                    HStack(spacing: 6) {
                        if failed {
                            Image(systemName: "exclamationmark.circle")
                        } else {
                            ProgressView().controlSize(.mini)
                        }
                        Text(item.text).lineLimit(2)
                        Text(failed ? "Not sent" : "Sending…").foregroundStyle(tint)
                        if failed {
                            Button("Retry", action: onRetry)
                                .buttonStyle(.plain).bold()
                        }
                        Button {
                            onDiscard(item)
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete unsent message")
                    }
                    .font(.caption)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(tint.opacity(0.12), in: Capsule())
                    .foregroundStyle(failed ? Color.orange : Color.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 4)
        }
    }
}
