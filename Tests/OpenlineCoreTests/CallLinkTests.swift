import XCTest
@testable import OpenlineCore

final class CallLinkTests: XCTestCase {
    private func target(_ link: String) -> String? { CallLink.dialTarget(for: link) }

    // MARK: tel

    func testGlobalNumber() { XCTAssertEqual(target("tel:+15551234"), "+15551234") }
    func testVisualSeparatorsAreRemoved() { XCTAssertEqual(target("tel:+1-201-555-0123"), "+12015550123") }
    func testDotsAndParentheses() { XCTAssertEqual(target("tel:+1.(201).555.0123"), "+12015550123") }
    func testEncodedSpaces() { XCTAssertEqual(target("tel:+380%2050%20123%2045%2067"), "+380501234567") }
    func testLocalNumberWithPhoneContext() { XCTAssertEqual(target("tel:7042;phone-context=example.com"), "7042") }
    func testExtensionParameterIsNotAppended() { XCTAssertEqual(target("tel:+1-201-555-0123;ext=1234"), "+12015550123") }
    func testSchemeIsCaseInsensitive() { XCTAssertEqual(target("TEL:+15551234"), "+15551234") }
    func testDoubleSlashForm() { XCTAssertEqual(target("tel://+15551234"), "+15551234") }
    func testEncodedHashFeatureCode() { XCTAssertEqual(target("tel:*21%23"), "*21#") }
    func testURLValue() { XCTAssertEqual(CallLink.dialTarget(for: URL(string: "tel:+1-555-1234")!), "+15551234") }

    func testTelRejectsLetters() {
        XCTAssertNil(target("tel:1-800-FLOWERS"))
        XCTAssertNil(target("tel:abc"))
    }

    func testTelRejectsGarbage() {
        XCTAssertNil(target("tel:"))
        XCTAssertNil(target("tel:+"))
        XCTAssertNil(target("tel:---"))
        XCTAssertNil(target("tel:1+2"), "+ only leads a global number")
        XCTAssertNil(target("tel:+1%0A2"), "Encoded control characters")
        XCTAssertNil(target("tel:%ZZ"), "Broken percent-encoding")
        XCTAssertNil(target("tel:12%3B34"), "Encoded semicolon")
        XCTAssertNil(target("tel:+1@example.com"))
    }

    func testTelRejectsNonASCIIDigits() {
        XCTAssertNil(target("tel:\u{0661}\u{0662}\u{0663}"), "Arabic-Indic digits")
        XCTAssertNil(target("tel:+1555\u{202E}1234"), "Bidi override")
    }

    func testTelRejectsOverlongNumber() {
        XCTAssertNotNil(target("tel:" + String(repeating: "1", count: CallLink.maxNumberLength)))
        XCTAssertNil(target("tel:" + String(repeating: "1", count: CallLink.maxNumberLength + 1)))
    }

    func testRejectsOverlongLink() {
        let padded = "tel:+1" + String(repeating: "-", count: CallLink.maxLinkLength) + "5"
        XCTAssertNil(target(padded))
    }

    // MARK: sip and sips

    func testSIPAddress() { XCTAssertEqual(target("sip:alice@example.com"), "sip:alice@example.com") }
    func testSIPSKeepsScheme() { XCTAssertEqual(target("sips:101@pbx.example.com"), "sips:101@pbx.example.com") }
    func testSIPPortIsKept() { XCTAssertEqual(target("sip:101@pbx.example.com:5070"), "sip:101@pbx.example.com:5070") }
    func testSIPHostIsLowercased() { XCTAssertEqual(target("SIP:Alice@PBX.Example.COM"), "sip:Alice@pbx.example.com") }
    func testSIPIPv6Host() { XCTAssertEqual(target("sip:101@[2001:db8::1]:5060"), "sip:101@[2001:db8::1]:5060") }

    func testSIPParametersAndHeadersAreDropped() {
        XCTAssertEqual(target("sip:alice@example.com;transport=tcp;maddr=evil.example"), "sip:alice@example.com")
        XCTAssertEqual(target("sip:alice@example.com?Route=%3Csip:evil.example%3E&body=x"), "sip:alice@example.com")
    }

    func testSIPPasswordIsDropped() { XCTAssertEqual(target("sip:alice:secret@example.com"), "sip:alice@example.com") }

    func testSIPPercentEncodedUser() {
        XCTAssertEqual(target("sip:%2B15551234@example.com"), "sip:+15551234@example.com")
        XCTAssertEqual(target("sip:*21%23@example.com"), "sip:*21%23@example.com", "# stays escaped on the wire")
    }

    func testSIPRejectsMalformed() {
        XCTAssertNil(target("sip:"))
        XCTAssertNil(target("sip:example.com"), "A user is required")
        XCTAssertNil(target("sip:@example.com"))
        XCTAssertNil(target("sip:alice@"))
        XCTAssertNil(target("sip:alice@exa mple.com"))
        XCTAssertNil(target("sip:alice@-example.com"))
        XCTAssertNil(target("sip:alice@example..com"))
        XCTAssertNil(target("sip:alice@example.com:0"))
        XCTAssertNil(target("sip:alice@example.com:65536"))
        XCTAssertNil(target("sip:alice@example.com:50x"))
        XCTAssertNil(target("sip:alice@[2001:db8::1"))
        XCTAssertNil(target("sip:alice@[not-v6]"))
        XCTAssertNil(target("sip:a%20b@example.com"), "Encoded space in the user")
        XCTAssertNil(target("sip:a%0D%0AVia:x@example.com"), "Encoded CRLF")
        XCTAssertNil(target("sip:a%3Bb@example.com"), "Encoded semicolon")
        XCTAssertNil(target("sip:a%25b@example.com"), "Encoded percent")
        XCTAssertNil(target("sip:a@b@example.com"))
        XCTAssertNil(target("sip:%ZZ@example.com"))
        XCTAssertNil(target("sip:" + String(repeating: "a", count: CallLink.maxUserLength + 1) + "@example.com"))
    }

    // MARK: Other schemes

    func testOtherSchemesAreRejected() {
        XCTAssertNil(target("callto:+15551234"))
        XCTAssertNil(target("https://example.com"))
        XCTAssertNil(target("+15551234"))
        XCTAssertNil(target(""))
    }

    func testResultIsAcceptedByTheDialer() throws {
        let account = SIPAccount(server: "pbx.example.com", username: "101")
        for link in ["tel:+1-555-1234", "tel:*21%23", "sip:alice@example.com;transport=tcp", "sips:101@[2001:db8::1]:5061"] {
            let filled = try XCTUnwrap(target(link), link)
            XCTAssertTrue(DialTarget.isDialable(filled), link)
            XCTAssertNotNil(DialTarget.requestURI(for: filled, account: account), link)
        }
    }
}
