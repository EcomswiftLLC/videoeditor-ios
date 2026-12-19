# Montara: privacy declarations

This file says what the app does with data and how the privacy manifest, the App Tracking Transparency (ATT) prompt, the privacy policy and the App Store Connect "App Privacy" answers fit together. They must all say the same thing. The policy is at https://ecomswiftllc.github.io/montara/privacy/ (source: `website/legal/privacy-policy.md`).

What the app does: no analytics of our own, no account, videos, photos and audio are edited, compressed and converted on the device and never uploaded, voiceover is recorded into the project on the device, Auto captions use on-device speech recognition only, and one banner ad per Home screen comes from Google AdMob (Google Mobile Ads SDK and User Messaging Platform, UMP). Start order: UMP consent form (shown when Google says it is required), then the ATT prompt (only if consent allows ads), then the SDK starts. See `Sources/Ads/AdsManager.swift`.

## The declaration, in one place

| Where | Declaration |
|---|---|
| App manifest `Sources/Resources/PrivacyInfo.xcprivacy` | `NSPrivacyTracking` = false, no `NSPrivacyTrackingDomains`, no collected data types. Only the required-reason APIs the app's own code (and its bundled FFmpeg framework) uses: UserDefaults `CA92.1`, file timestamps `C617.1` (files inside the app's own container) and `3B52.1` (size and dates of files the user picked in Photos or Files), disk space `E174.1`. |
| Google Mobile Ads SDK manifest (inside the built app, `Frameworks/GoogleMobileAds.framework/PrivacyInfo.xcprivacy`) | Declares its collected data types. Device ID is marked "used for tracking". It sets no `NSPrivacyTracking` key and lists no tracking domains. |
| UMP SDK manifest (`Frameworks/UserMessagingPlatform.framework`) | Coarse Location, Performance Data and Product Interaction, each for App Functionality only, not linked, no tracking. |
| Info.plist | `NSUserTrackingUsageDescription` is set. |
| Code | ATT is requested after the consent step and before `MobileAds.start`. |
| App Store Connect "App Privacy" | "Do you or your third-party partners use data for tracking?" **Yes**, Device ID only, plus the data types below. |

### Why the app manifest says `NSPrivacyTracking` = false while App Store Connect says tracking = Yes

- Apple: an app's privacy manifest "doesn't need to cover data collected by third-party SDKs that your app links to"; each SDK ships its own manifest and Xcode merges them into one privacy report that is the basis of the App Store Connect answers (https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests).
- Apple defines `NSPrivacyTracking` through tracking domains: set it to true when the app or SDK connects to domains that engage in tracking, and then list them (TN3182, https://developer.apple.com/documentation/technotes/tn3182-adding-privacy-tracking-keys-to-your-privacy-manifest). With true and no domains, or false and some domains, the manifest is invalid (TN3181, ITMS-91064, https://developer.apple.com/documentation/technotes/tn3181-debugging-invalid-privacy-manifest). Montara's own code connects to no tracking domain.
- Apple blocks every listed tracking domain until the user allows tracking (https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacytrackingdomains). Google's SDK manifest lists no tracking domains, and Google's Mobile Ads team only restates Apple's rule for developers (https://groups.google.com/g/google-admob-ads-sdk/c/bXq0Ex-o06w). Listing Google's ad hosts in the app manifest would therefore make ad requests to those hosts fail for everyone who declines the prompt, and Montara's ads must keep loading for them (non-personalized).
- The tracking happens through the SDK, so it is declared the way Apple describes it: Google's manifest marks Device ID as used for tracking, the ATT prompt asks permission for it (Apple's rule that tracking or reading the advertising identifier needs ATT consent, https://developer.apple.com/app-store/user-privacy-and-data-use/), and the App Store Connect label says tracking: Yes.
- If the Xcode privacy report of a future archive differs (for example a newer Google SDK adds `NSPrivacyTracking` or domains), the report wins: change the App Store Connect answers to match it and revisit this file. `release.yml` prints every bundled manifest and fails if a manifest is internally inconsistent or if Info.plist lacks the ATT purpose string while an SDK declares tracking.

## App Store Connect answers

"Do you or your third-party partners collect data from this app?" **Yes.**

Taken from the manifest Google's SDK ships (checked in the CI build of this repo) and Google's data disclosure page (https://developers.google.com/admob/ios/privacy/data-disclosure). Where Google's page and its manifest differ on "linked", the stricter answer (linked) is used.

| Data type | Linked to the user | Used to track | Purposes |
|---|---|---|---|
| Identifiers: Device ID | Yes | **Yes** | Third-Party Advertising, Developer's Advertising or Marketing, Analytics |
| Usage Data: Advertising Data | Yes | No | Third-Party Advertising, Developer's Advertising or Marketing, Analytics |
| Usage Data: Product Interaction | Yes | No | Third-Party Advertising, Developer's Advertising or Marketing, Analytics, App Functionality |
| Diagnostics: Performance Data | Yes | No | Third-Party Advertising, Developer's Advertising or Marketing, Analytics, App Functionality |
| Diagnostics: Other Diagnostic Data | No | No | Third-Party Advertising, Developer's Advertising or Marketing, Analytics |
| Diagnostics: Crash Data | No | No | Analytics |
| Location: Coarse Location | Yes | No | Third-Party Advertising, Developer's Advertising or Marketing, Analytics, App Functionality |

"Developer's Advertising or Marketing" is ticked because Google's own manifest declares it for the SDK; leaving it out would make the label narrower than the SDK's declaration. "App Functionality" is ticked for Coarse Location, Performance Data and Product Interaction because the UMP manifest declares it for those three types (the consent form and its settings).

Everything else: **No**. In particular:
- **Photos or Videos: No.** Media is picked with the system photo picker or Files, copied into the project folder or a temporary folder on the device, and saved to Photos only when the user asks. Nothing is uploaded.
- **Audio Data: No.** Voiceover recordings are written into the project folder and never leave the device unless the user exports or shares a video.
- **User Content and speech: No.** Auto captions use Apple's Speech framework with on-device recognition required; the audio and the recognized text stay on the device. If on-device recognition is not available for a language, the feature is not offered (no server fallback).
- Contacts, Name, Email, Purchases, Search History, Browsing History, Precise Location, Health and Fitness, Financial Info, Sensitive Info: No.

## Permissions shown to the user (Info.plist)

- Microphone (`NSMicrophoneUsageDescription`): only when the user taps Record for a voiceover.
- Speech recognition (`NSSpeechRecognitionUsageDescription`): only when the user starts Auto captions.
- Photo library add-only (`NSPhotoLibraryAddUsageDescription`): only when saving an export, a compressed video or a converted file.
- Tracking (`NSUserTrackingUsageDescription`): after the consent form on first launch.

The Settings row that reopens Google's consent choices is called **Ad privacy choices**. It is listed in every region, with no hidden control: where Google says the choices are required it is a button that opens Google's form; where they are not required it is a plain line that says "Not required in your region"; if Google cannot say yet it says "Not available right now". The website, the policy and the store text use the same name and describe it the same way.

## Keep in step

If analytics, a crash reporter, sign-in, cloud processing, server captions or any upload is ever added, or the Google SDKs are updated, update this file, `PrivacyInfo.xcprivacy`, the policy page and the App Store Connect answers together before submitting.
