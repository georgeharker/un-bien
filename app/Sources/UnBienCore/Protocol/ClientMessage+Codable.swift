import Foundation

extension ClientMessage: Codable {
    private struct CodingKeys: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
        init(_ key: String) { self.stringValue = key }

        static let type = CodingKeys("type")
        static let id = CodingKeys("id")
        static let token = CodingKeys("token")
        static let deviceName = CodingKeys("device_name")
        static let text = CodingKeys("text")
        static let images = CodingKeys("images")
        static let streamingBehavior = CodingKeys("streaming_behavior")
        static let targetID = CodingKeys("target_id")
        static let toolCallID = CodingKeys("tool_call_id")
        static let decision = CodingKeys("decision")
        static let followup = CodingKeys("followup")
        static let limit = CodingKeys("limit")
        static let provider = CodingKeys("provider")
        static let modelID = CodingKeys("model_id")
        static let level = CodingKeys("level")
        static let mode = CodingKeys("mode")
        static let cwd = CodingKeys("cwd")
        static let name = CodingKeys("name")
        static let resume = CodingKeys("resume")
        static let scope = CodingKeys("scope")
        static let filter = CodingKeys("filter")
        static let value = CodingKeys("value")
        static let confirmed = CodingKeys("confirmed")
        static let cancelled = CodingKeys("cancelled")
        static let ask = CodingKeys("ask")
        static let since = CodingKeys("since")
        static let roomID = CodingKeys("room_id")
        static let entryID = CodingKeys("entry_id")
        static let position = CodingKeys("position")
        static let reason = CodingKeys("reason")
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(typeTag, forKey: .type)
        switch self {
        case let .pairRequest(id, token, deviceName):
            try container.encode(id, forKey: .id)
            try container.encode(token, forKey: .token)
            try container.encode(deviceName, forKey: .deviceName)
        case let .userMessage(id, text, images, streamingBehavior):
            try container.encode(id, forKey: .id)
            try container.encode(text, forKey: .text)
            try container.encodeIfPresent(images, forKey: .images)
            try container.encodeIfPresent(streamingBehavior, forKey: .streamingBehavior)
        case let .approveTool(id, toolCallID, decision):
            try container.encode(id, forKey: .id)
            try container.encode(toolCallID, forKey: .toolCallID)
            try container.encode(decision, forKey: .decision)
        case let .cancel(id, targetID):
            try container.encode(id, forKey: .id)
            try container.encode(targetID, forKey: .targetID)
        case let .ping(id):
            try container.encode(id, forKey: .id)
        case let .sessionSync(id, limit):
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(limit, forKey: .limit)
        case let .getEntries(id, since):
            RenderActivity.getEntriesStarted += 1   // single choke point: counts every send
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(since, forKey: .since)
        case let .sessionNew(id):
            try container.encode(id, forKey: .id)
        case let .sessionCompact(id):
            try container.encode(id, forKey: .id)
        case let .getState(id):
            try container.encode(id, forKey: .id)
        case let .modelSet(id, provider, modelID):
            try container.encode(id, forKey: .id)
            try container.encode(provider, forKey: .provider)
            try container.encode(modelID, forKey: .modelID)
        case let .thinkingSet(id, level):
            try container.encode(id, forKey: .id)
            try container.encode(level, forKey: .level)
        case let .listModels(id):
            try container.encode(id, forKey: .id)
        case let .sessionLaunch(id, mode, cwd, name, resume):
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(mode, forKey: .mode)
            try container.encodeIfPresent(cwd, forKey: .cwd)
            try container.encodeIfPresent(name, forKey: .name)
            try container.encodeIfPresent(resume, forKey: .resume)
        case let .sessionsList(id, scope, cwd, filter):
            try container.encode(id, forKey: .id)
            try container.encode(scope, forKey: .scope)
            try container.encodeIfPresent(cwd, forKey: .cwd)
            try container.encodeIfPresent(filter, forKey: .filter)
        case let .presenceStatus(id):
            try container.encode(id, forKey: .id)
        case let .getSessionInfo(id):
            try container.encode(id, forKey: .id)
        case let .clearQueue(id):
            try container.encode(id, forKey: .id)
        case let .terminate(id, reason):
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(reason, forKey: .reason)
            try container.encode(id, forKey: .id)
        case let .closeChildRoom(id, roomID):
            try container.encode(id, forKey: .id)
            try container.encode(roomID, forKey: .roomID)
        case let .setSessionName(id, name):
            try container.encode(id, forKey: .id)
            try container.encode(name, forKey: .name)
        case let .sessionFork(id, entryID, position):
            try container.encode(id, forKey: .id)
            try container.encode(entryID, forKey: .entryID)
            try container.encodeIfPresent(position, forKey: .position)
        case let .sessionNavigate(id, entryID):
            try container.encode(id, forKey: .id)
            try container.encode(entryID, forKey: .entryID)
        case let .extensionUiResponse(response):
            try container.encode(response.id, forKey: .id)
            try container.encodeIfPresent(response.value, forKey: .value)
            try container.encodeIfPresent(response.confirmed, forKey: .confirmed)
            try container.encodeIfPresent(response.cancelled, forKey: .cancelled)
            try container.encodeIfPresent(response.ask, forKey: .ask)
            try container.encodeIfPresent(response.followup, forKey: .followup)
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        func string(_ key: CodingKeys) throws -> String {
            try container.decode(String.self, forKey: key)
        }
        switch type {
        case "pair_request":
            self = .pairRequest(id: try string(.id), token: try string(.token),
                                deviceName: try string(.deviceName))
        case "user_message":
            self = .userMessage(
                id: try string(.id),
                text: try string(.text),
                images: try container.decodeIfPresent([WireImage].self, forKey: .images),
                streamingBehavior: try container.decodeIfPresent(String.self, forKey: .streamingBehavior)
            )
        case "approve_tool":
            self = .approveTool(
                id: try string(.id),
                toolCallID: try string(.toolCallID),
                decision: try container.decode(ToolDecision.self, forKey: .decision)
            )
        case "cancel":
            self = .cancel(id: try string(.id), targetID: try string(.targetID))
        case "ping":
            self = .ping(id: try string(.id))
        case "session_sync":
            self = .sessionSync(
                id: try string(.id),
                limit: try container.decodeIfPresent(Int.self, forKey: .limit)
            )
        case "get_entries":
            self = .getEntries(
                id: try string(.id),
                since: try container.decodeIfPresent(String.self, forKey: .since)
            )
        case "session_new":
            self = .sessionNew(id: try string(.id))
        case "session_compact":
            self = .sessionCompact(id: try string(.id))
        case "get_state":
            self = .getState(id: try string(.id))
        case "model_set":
            self = .modelSet(id: try string(.id), provider: try string(.provider),
                             modelID: try string(.modelID))
        case "thinking_set":
            self = .thinkingSet(id: try string(.id),
                                level: try container.decode(ThinkingLevel.self, forKey: .level))
        case "list_models":
            self = .listModels(id: try string(.id))
        case "clear_queue":
            self = .clearQueue(id: try string(.id))
        case "terminate":
            self = .terminate(
                id: try string(.id),
                reason: try container.decodeIfPresent(String.self, forKey: .reason)
            )
        case "close_child_room":
            self = .closeChildRoom(id: try string(.id), roomID: try string(.roomID))
        case "set_session_name":
            self = .setSessionName(id: try string(.id), name: try string(.name))
        case "session_fork":
            self = .sessionFork(id: try string(.id), entryID: try string(.entryID),
                                position: try container.decodeIfPresent(String.self, forKey: .position))
        case "session_navigate":
            self = .sessionNavigate(id: try string(.id), entryID: try string(.entryID))
        case "extension_ui_response":
            self = .extensionUiResponse(ExtensionUiResponse(
                id: try string(.id),
                value: try container.decodeIfPresent(String.self, forKey: .value),
                confirmed: try container.decodeIfPresent(Bool.self, forKey: .confirmed),
                cancelled: try container.decodeIfPresent(Bool.self, forKey: .cancelled),
                ask: try container.decodeIfPresent(JSONValue.self, forKey: .ask),
                followup: try container.decodeIfPresent(String.self, forKey: .followup)
            ))
        default:
            throw DecodeError.unsupportedType(type)
        }
    }
}
