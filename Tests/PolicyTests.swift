import XCTest
@testable import Montara

/// Files of this repository, read from the checkout the tests were built from.
private enum PolicyRepo {
    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    static func text(_ relative: String) throws -> String {
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("project.yml").path) else {
            throw XCTSkip("The repository files are not next to the tests (\(root.path))")
        }
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }
}

/// What the app says about ads, privacy and open-source code must stay the same in the screens, the privacy manifest,
/// the policy, the website and the build scripts. These tests read those files and fail when one of them drifts.
final class PolicyTests: XCTestCase {
    /// The Ad privacy choices row is listed in every region: a button where Google requires the choices to be
    /// reachable, a plain line saying so everywhere else. Nothing about it depends on the region, the date or the device.
    func testAdPrivacyChoicesIsListedInEveryRegion() throws {
        let settings = try PolicyRepo.text("Sources/Features/Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("ads.privacyOptions"))
        XCTAssertFalse(settings.contains("if ads.privacyOptionsRequired"), "the row is hidden where the choices are not required")
        XCTAssertEqual(settings.components(separatedBy: "\"Ad privacy choices\"").count - 1, 3, "one row per state")
        for line in ["case .required:", "case .notRequired:", "case .unknown:", "Not required in your region", "Not available right now"] {
            XCTAssertTrue(settings.contains(line), "the Settings row has no \(line)")
        }
        for branch in ["Locale", "regionCode", "countryCode", "targetEnvironment", "Date()", "UIDevice"] {
            XCTAssertFalse(settings.contains(branch), "the Settings screen branches on \(branch)")
        }
    }

    func testPolicySupportAndSiteDescribeTheAlwaysListedRow() throws {
        let policy = try PolicyRepo.text("website/legal/privacy-policy.md")
        let site = try PolicyRepo.text("website/build_site.py")
        let privacy = try PolicyRepo.text("docs/store/app-privacy.md")
        for (name, text) in [("privacy policy", policy), ("site", site), ("app-privacy.md", privacy)] {
            XCTAssertTrue(text.contains("Ad privacy choices"), "\(name) does not name the row")
            XCTAssertTrue(text.contains("Not required in your region"), "\(name) does not say what the row shows where it is not required")
            XCTAssertFalse(text.lowercased().contains("(where required)"), "\(name) still says the row is shown only where required")
            XCTAssertFalse(text.contains("appears only where"), "\(name) still says the row appears only in some regions")
        }
        XCTAssertTrue(policy.contains("Not available right now"))
        XCTAssertTrue(privacy.contains("Not available right now"))
        XCTAssertFalse(policy.contains("regions where required"))
    }

    /// The tracking answer: the app's own manifest says no tracking and lists no domains, the Google SDK declares the
    /// device ID, the ATT purpose string is set, and the App Store label says the same (docs/store/app-privacy.md).
    func testPrivacyManifestDeclaresTheFileDatesTheAppReads() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        XCTAssertTrue((manifest["NSPrivacyTrackingDomains"] as? [String] ?? []).isEmpty)
        XCTAssertTrue((manifest["NSPrivacyCollectedDataTypes"] as? [Any] ?? []).isEmpty)
        let apis = manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]] ?? []
        func reasons(_ category: String) -> Set<String> {
            let entry = apis.first { $0["NSPrivacyAccessedAPIType"] as? String == category }
            return Set(entry?["NSPrivacyAccessedAPITypeReasons"] as? [String] ?? [])
        }
        // C617.1: files inside the app's own container. 3B52.1: size and dates of files the user picked.
        XCTAssertEqual(reasons("NSPrivacyAccessedAPICategoryFileTimestamp"), ["C617.1", "3B52.1"])
        XCTAssertEqual(reasons("NSPrivacyAccessedAPICategoryUserDefaults"), ["CA92.1"])
        XCTAssertEqual(reasons("NSPrivacyAccessedAPICategoryDiskSpace"), ["E174.1"])
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        XCTAssertNotNil(info["NSUserTrackingUsageDescription"], "the ATT purpose string is missing")
        let privacy = try PolicyRepo.text("docs/store/app-privacy.md")
        XCTAssertTrue(privacy.contains("`3B52.1`"))
        XCTAssertTrue(privacy.contains("App Functionality"))
        for type in ["Coarse Location", "Performance Data", "Product Interaction"] {
            let row = try XCTUnwrap(privacy.components(separatedBy: "\n").first { $0.hasPrefix("|") && $0.contains(type) && $0.contains("Yes") },
                                    "no label row for \(type)")
            XCTAssertTrue(row.contains("App Functionality"), "the label row for \(type) lacks App Functionality")
        }
    }

    /// The two Google SDKs are pinned to the versions the privacy answers were checked against, so a new release cannot
    /// change what the app collects without this test and docs/store/app-privacy.md being looked at.
    func testGoogleSDKsArePinnedToTheCheckedVersions() throws {
        let project = try PolicyRepo.text("project.yml")
        XCTAssertTrue(project.contains("exactVersion: 12.14.0"), "Google Mobile Ads is not pinned to 12.14.0")
        XCTAssertTrue(project.contains("exactVersion: 3.1.0"), "User Messaging Platform is not pinned to 3.1.0")
        for loose in ["from: ", "minVersion", "upToNextMajor", "upToNextMinor", "branch:", "revision:"] {
            XCTAssertFalse(project.contains(loose), "a package in project.yml is allowed to move (\(loose))")
        }
        XCTAssertEqual(project.components(separatedBy: "exactVersion:").count - 1, 2, "every package must be pinned")
    }

    /// The FFmpeg download is checked against SHA-256 values written in this repository, not against a file that comes
    /// from the same release.
    func testFFmpegDownloadIsPinnedInTheRepository() throws {
        let script = try PolicyRepo.text("tools/fetch_ffmpeg.sh")
        let tag = try PolicyRepo.text("tools/ffmpeg-release.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(tag, "v7.1.1-3")
        XCTAssertTrue(script.contains("\(tag):FFmpegLGPL.xcframework.zip"))
        XCTAssertTrue(script.contains("\(tag):FFmpegLGPL-headers.zip"))
        let hashes = script.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count == 64 && $0.allSatisfy { $0.isHexDigit } }
        XCTAssertEqual(hashes.count, 2, "both archives need a pinned SHA-256")
        XCTAssertFalse(script.contains("checksums.txt\""), "the checksums must not be downloaded from the release")
        XCTAssertFalse(script.contains("-o checksums.txt"), "the checksums must not be downloaded from the release")
    }

    /// The banner is the only ad unit; the build checks say so generically and name no other ad type or unit.
    func testWorkflowsKeepOnlyAGenericBannerOnlyCheck() throws {
        for name in ["release.yml", "ios.yml"] {
            let text = try PolicyRepo.text(".github/workflows/\(name)")
            XCTAssertFalse(text.contains("Rewarded"), "\(name) still names a rewarded ad")
            XCTAssertTrue(text.contains("MTBannerAdUnitID"), "\(name) does not check the banner unit")
            XCTAssertTrue(text.contains("An ad unit other than the banner"), "\(name) lost the check for other ad units")
        }
    }

    /// The written relink steps are in the app and on the website, and they point at the release the app ships.
    @MainActor
    func testRelinkStepsAreInTheLicensesPageAndOnTheWebsite() throws {
        let tag = try PolicyRepo.text("tools/ffmpeg-release.txt").trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(LicensesView.relinkSteps.count, 5)
        let inApp = LicensesView.relinkSteps.map { $0.text + "\n" + ($0.command ?? "") }.joined(separator: "\n")
        let web = try PolicyRepo.text("website/legal/open-source-licenses.md")
        for text in [inApp, web] {
            XCTAssertTrue(text.contains("https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl"))
            XCTAssertTrue(text.contains("https://github.com/EcomswiftLLC/videoeditor-ios"))
            XCTAssertTrue(text.contains(tag), "the steps do not name the release \(tag)")
            XCTAssertTrue(text.contains("scripts/build.sh iphoneos"))
            XCTAssertTrue(text.contains("scripts/build.sh iphonesimulator"))
            XCTAssertTrue(text.contains("xcodebuild -create-xcframework"))
            XCTAssertTrue(text.contains("Vendor"))
            XCTAssertTrue(text.contains("xcodegen generate"))
        }
        XCTAssertTrue(web.contains("## How to rebuild the framework and relink the app"))
        XCTAssertFalse(web.contains("write to us and we will tell you how to relink"), "the vague relink offer is back")
    }

    /// The samples sit directly under the actions (and the chosen files), above the common conversions, so the sample
    /// button is on the first screen of the smallest iPhone.
    func testConvertSamplesComeBeforeTheCommonConversions() throws {
        let view = try PolicyRepo.text("Sources/Convert/ConvertStartView.swift")
        XCTAssertTrue(view.contains("if !queue.items.isEmpty { chosen }"))
        let chosen = try XCTUnwrap(view.range(of: "if !queue.items.isEmpty { chosen }"))
        let samples = try XCTUnwrap(view.range(of: "                samples\n"))
        let conversions = try XCTUnwrap(view.range(of: "                conversions\n"))
        XCTAssertLessThan(chosen.lowerBound, samples.lowerBound)
        XCTAssertLessThan(samples.lowerBound, conversions.lowerBound)
    }
}
