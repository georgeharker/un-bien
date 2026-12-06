import Foundation
import UnBienCore

/// A message typed in this app that the machine hasn't confirmed yet.
public struct OutboxItem: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// On its way, or waiting for its turn behind an earlier message.
        case sending
        /// Not confirmed: no connection, or no reply. Sent again when the
        /// session next syncs, or on Retry.
        case notSent
    }
    /// Also the prompt's rpc id, so the machine's response confirms it.
    public let id: String
    public let text: String
    /// pi's streamingBehavior: "steer" (send) or "followUp" (queue).
    public let kind: String
    public var state: State
}

// The outbox (split from AppModel.swift, its 1000-line cap). A send or queue
// becomes an item here first, then goes out as a prompt whose rpc response
// confirms the machine took it. Until then it stays visible, so text never
// vanishes when the connection is down: a send with no connection or no reply
// becomes "not sent" and goes again, in order, once the session syncs (or on
// Retry). Items go one at a time per session, so the machine sees them in the
// order they were typed. The extension ignores a prompt id it has already
// taken, so a resend after a lost response doesn't run twice.
extension AppModel {
    /// How long to wait for the machine to confirm a prompt.
    static let outboxConfirmTimeout: TimeInterval = 10

    func enqueueOutbound(_ text: String, kind: String, session: LiveSession) {
        outbox[session.id, default: []].append(
            OutboxItem(id: UUID().uuidString, text: text, kind: kind, state: .sending))
        Task { await sendOutbox(session) }
    }

    /// Send every unconfirmed item, oldest first, stopping at the first that
    /// isn't confirmed so later ones never overtake it.
    func sendOutbox(_ session: LiveSession) async {
        let key = session.id
        guard !outboxSending.contains(key) else { return }
        outboxSending.insert(key)
        defer { outboxSending.remove(key) }
        while let item = outbox[key]?.first {
            setOutboxState(.sending, id: item.id, key: key)
            guard let connection = connections[session.relayID] else {
                markOutboxNotSent(key: key)
                return
            }
            // Busy at the moment it lands: pi holds it in its queue, so the
            // pending chip keeps the text visible until the model takes it.
            let busy = activeTurnID(for: session) != nil
            let reply = await sendAwaitingReply(
                .userMessage(id: item.id, text: item.text, images: nil, streamingBehavior: item.kind),
                reqID: item.id, to: session, over: connection, timeout: Self.outboxConfirmTimeout)
            guard outbox[key]?.contains(where: { $0.id == item.id }) == true else { continue }  // deleted meanwhile
            guard reply?["success"]?.boolValue == true else {
                markOutboxNotSent(key: key)
                return
            }
            outbox[key]?.removeAll { $0.id == item.id }
            if busy { insertPendingChip(item.text, session: session, kind: item.kind) }
        }
    }

    /// Send the session's unsent messages again (Retry, or the session synced).
    func resendOutbox(_ session: LiveSession) {
        guard outbox[session.id]?.isEmpty == false else { return }
        Task { await sendOutbox(session) }
    }

    /// Drop an unsent message without sending it.
    public func discardOutbound(_ item: OutboxItem, from session: LiveSession) {
        outbox[session.id]?.removeAll { $0.id == item.id }
    }

    public func retryOutbox(_ session: LiveSession) { resendOutbox(session) }

    private func setOutboxState(_ state: OutboxItem.State, id: String, key: String) {
        guard let i = outbox[key]?.firstIndex(where: { $0.id == id }),
              outbox[key]?[i].state != state else { return }
        outbox[key]?[i].state = state
    }

    /// Everything still waiting is unsent: the first failed, the rest queue behind it.
    private func markOutboxNotSent(key: String) {
        guard var items = outbox[key] else { return }
        for i in items.indices { items[i].state = .notSent }
        outbox[key] = items
    }
}
