import XCTest
@testable import UnBienCore

final class ExtensionUiFollowupCodecTests: XCTestCase {
    func testSelectWithMarkdownAndFollowupsDecodes() throws {
        let line = [
            #"{"type":"extension_ui_request","id":"r1","method":"select","#,
            #""title":"Permission Required\ntool : bash","options":["Yes","No","No, provide reason"],"#,
            #""markdown":"**Permission Required**","#,
            #""followups":[null,{"method":"later-kind","title":"?"},{"method":"input","title":"Reason for denying"}]}"#,
        ].joined()
        guard case let .extensionUiRequest(request) = try Codec.decodeServer(line) else {
            return XCTFail("not an extension_ui_request")
        }
        XCTAssertEqual(request.markdown, "**Permission Required**")
        XCTAssertNil(request.followup(at: 0))
        // A follow-up kind this app doesn't know is absent, not a decode failure.
        XCTAssertNil(request.followup(at: 1))
        XCTAssertEqual(request.followup(at: 2), ExtensionUiFollowup(method: .input, title: "Reason for denying"))
        XCTAssertNil(request.followup(at: 9))
    }

    func testResponseEncodesFollowup() throws {
        let data = try JSONEncoder().encode(ClientMessage.extensionUiResponse(
            ExtensionUiResponse(id: "r1", value: "No, provide reason", followup: "not now")))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["value"] as? String, "No, provide reason")
        XCTAssertEqual(obj["followup"] as? String, "not now")
    }
}
