import XCTest
@testable import Montara

/// Settings, Report an ad (Guideline 2.5.18) writes an email to support with the subject and a prompt filled in.
final class AdReportTests: XCTestCase {
    func testReportAnAdEmailsSupport() throws {
        XCTAssertEqual(AdReport.title, "Report an ad")
        let url = AdReport.mailURL
        XCTAssertEqual(url.scheme, "mailto")
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.path, "support@ecomswiftllc.com")
        XCTAssertEqual(parts.queryItems?.first { $0.name == "subject" }?.value, "Report an ad (Montara)")
        let body = try XCTUnwrap(parts.queryItems?.first { $0.name == "body" }?.value)
        XCTAssertTrue(body.contains("What did the ad show?"))
        XCTAssertEqual(AdReport.address, "support@ecomswiftllc.com")
    }
}
