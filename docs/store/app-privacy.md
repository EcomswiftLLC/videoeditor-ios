# Montara: App Privacy answers (App Store Connect, "App Privacy")

These answers describe the shipped build: no analytics of our own, no account, videos, photos and audio edited, compressed and converted on the device and never uploaded, voiceover recorded into the project on the device, Auto captions made with on-device speech recognition only, ads from Google AdMob (Google Mobile Ads SDK + UMP) with the App Tracking Transparency prompt. They must match the privacy policy at https://ecomswiftllc.github.io/montara/privacy/.

`Sources/Resources/PrivacyInfo.xcprivacy` covers only the app's own code, which collects nothing and tracks nobody: `NSPrivacyTracking` is false, there are no tracking domains and no collected data types, only the required-reason APIs. Apple's documentation says an app's manifest need not cover data collected by linked third-party SDKs (https://developer.apple.com/documentation/bundleresources/describing-data-use-in-privacy-manifests); the Google Mobile Ads SDK ships its own manifest (https://developers.google.com/admob/ios/privacy/data-disclosure). The App Store Connect answers below cover the whole app, including the SDKs.

## Data collection

"Do you or your third-party partners collect data from this app?" Yes.

| Data type | Collected | Linked to the user | Used to track | Purposes |
|---|---|---|---|---|
| Identifiers: Device ID | Yes | Yes | **Yes** | Third-Party Advertising (and Analytics, as Google reports it) |
| Usage Data: Advertising Data | Yes | Yes | **Yes** | Third-Party Advertising |
| Usage Data: Product Interaction | Yes | Yes | No | Third-Party Advertising, Analytics |
| Diagnostics: Performance Data | Yes | Yes | No | Third-Party Advertising, Analytics (ad SDK diagnostics) |
| Location: Coarse Location | Yes | **No** | No | Third-Party Advertising |
| Diagnostics: Crash Data | Yes | **No** | No | Analytics |

Everything else: **No**. In particular:
- **Photos or Videos: No.** Media is picked with the system photo picker or Files, copied into the project folder or a temporary folder on the device, and saved to Photos only when the user asks. Nothing is uploaded.
- **Audio Data: No.** Voiceover recordings are written into the project folder on the device and never leave it unless the user exports or shares a video.
- **User Content / speech: No.** Auto captions use Apple's Speech framework with on-device recognition required; the audio and the recognised text stay on the device. If on-device recognition is not available for the language, the feature is not offered (there is no server fallback).
- Contacts, Name, Email, Purchases, Search History, Browsing History, Precise Location, Health and Fitness, Financial Info, Sensitive Info: No.

## Tracking

"Does this app use data for tracking?" **Yes**: Device ID and Advertising Data (the IDFA, only if the user allows tracking in the ATT prompt) are used by Google's advertising SDK for third-party advertising. The app shows the ATT prompt after the UMP consent step. `NSUserTrackingUsageDescription` is in Info.plist.

## Permissions shown to the user (Info.plist)

- Microphone (`NSMicrophoneUsageDescription`): only when the user taps Record for a voiceover.
- Speech recognition (`NSSpeechRecognitionUsageDescription`): only when the user starts Auto captions.
- Photo library add-only (`NSPhotoLibraryAddUsageDescription`): only when saving an export, a compressed video or a converted file.
- Tracking (`NSUserTrackingUsageDescription`): after the consent form on first launch.

## Notes for the person filling the form

- Answer per Apple's definitions: data a third-party SDK (Google Mobile Ads) collects counts as collected by the app.
- Privacy Policy URL: https://ecomswiftllc.github.io/montara/privacy/
- If analytics, a crash reporter, sign-in, cloud processing, server captions or any upload is ever added, update this file, `PrivacyInfo.xcprivacy`, the policy page and the ASC answers together before submitting.
