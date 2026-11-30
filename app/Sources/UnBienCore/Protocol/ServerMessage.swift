import Foundation

/// Pi → App render + status surface (DESIGN §4). Carried base64-encoded inside
/// a ``RoutedEnvelope`` `ct` field. Discriminated by `type`.
public enum ServerMessage: Equatable, Sendable {
    case pairOk(inReplyTo: String, sessionName: String, sessionStartedAt: Int,
                roomID: String, harness: Harness?, hostname: String?)
    case pairError(inReplyTo: String, code: PairErrorCode, message: String)
    case modelsList(inReplyTo: String, models: [WireModel], current: WireModel?)
    case extensionUiRequest(ExtensionUiRequest)
    /// un-bien fork extension: a named side-panel's state snapshot (plan,
    /// subagents, …), forwarded from a cooperating event source. Rendered as
    /// a top-bar item that badges on change. `icon` is an optional SF Symbol.
    case panelUpdate(key: String, title: String, icon: String?, data: JSONValue)

    /// Short `type`-tag for logging/diagnostics.
    public var debugTag: String {
        switch self {
        case .pairOk: return "pair_ok"
        case .pairError: return "pair_error"
        case .modelsList: return "models_list"
        case .extensionUiRequest: return "extension_ui_request"
        case .panelUpdate: return "panel_update"
        }
    }
}

public struct QueuedMessageItem: Codable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let editable: Bool
    public let createdAt: Int
    /// App-local OPTIMISTIC flag: a not-yet-confirmed queued entry shown
    /// instantly on Queue submit, cleared when pi's next `queue_update` wholesale-
    /// replaces the list (design 01M15S77E). NOT on the wire (absent from
    /// CodingKeys); defaults false so decoded/authoritative items are non-pending.
    public var pending: Bool = false
    /// App-local chip KIND driving color: "steer" (interrupt-now, grey) vs
    /// "followUp" (queue-after, blue) — mirrors pi's TUI tracking. NOT on the wire.
    public var kind: String = "followUp"

    public init(id: String, text: String, editable: Bool, createdAt: Int,
                pending: Bool = false, kind: String = "followUp") {
        self.id = id
        self.text = text
        self.editable = editable
        self.createdAt = createdAt
        self.pending = pending
        self.kind = kind
    }

    enum CodingKeys: String, CodingKey {
        case id, text, editable
        case createdAt = "created_at"
    }
}

/// Interactive extension prompt (ask_user via pi-ask). The `ask` enrichment is
/// preserved as an opaque passthrough for now (DESIGN §4).
/// A second question asked once a select's option is chosen: a reason to
/// type (`input`) or a choice to make (`select`). Its answer goes back as the
/// response's `followup`.
public struct ExtensionUiFollowup: Equatable, Sendable, Codable {
    public enum Method: String, Codable, Sendable { case input, select }
    public let method: Method
    public let title: String
    public let placeholder: String?
    public let options: [String]?

    public init(method: Method, title: String, placeholder: String? = nil, options: [String]? = nil) {
        self.method = method
        self.title = title
        self.placeholder = placeholder
        self.options = options
    }
}

public struct ExtensionUiRequest: Equatable, Sendable {
    public let id: String
    public let method: Method
    public let title: String?
    public let message: String?
    public let options: [String]?
    public let placeholder: String?
    public let prefill: String?
    public let notifyType: String?
    public let ask: JSONValue?
    /// A select's question as markdown; `title` stays the plain-text version.
    public let markdown: String?
    /// Per option (same order as `options`), its follow-up question or nil.
    public let followups: [ExtensionUiFollowup?]?

    public enum Method: String, Codable, Sendable {
        case select, confirm, input, editor, notify
    }

    /// The follow-up that goes with option `index`, if any.
    public func followup(at index: Int) -> ExtensionUiFollowup? {
        guard let followups, index < followups.count else { return nil }
        return followups[index]
    }

    /// The pi-ask rich flow, when this prompt carries one (else nil → render
    /// the degraded base method).
    public var askFlow: AskEnrichment? { AskEnrichment.from(ask) }
}
