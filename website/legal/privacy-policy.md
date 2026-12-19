# Privacy Policy

<!-- DRAFT-NOTICE-START -->
> **DRAFT FOR LEGAL REVIEW.** This text was written to match how the app is designed (on-device video editing, on-device captions, voiceover recorded on the device, no account, Google AdMob with consent). It is not legal advice and has not been reviewed by a lawyer. Have a qualified lawyer review it before relying on it. The website build script removes this notice.
<!-- DRAFT-NOTICE-END -->

**App:** Montara: Video Editor & Tools ("Montara")
**Company:** Ecom Swift LLC, 30 N Gould St #37906, Sheridan, WY 82801, United States
**Contact:** support@ecomswiftllc.com
**Last updated:** December 19, 2026

This policy explains what Montara does with information. The short version: your videos, photos, audio, recordings and captions are edited, compressed and converted on your device and are never uploaded, and the only outside party that receives any data is the advertising service that pays for the app.

## 1. The short version

- Montara has no account and no sign-in.
- Your projects, videos, photos, music, voiceovers and captions stay on your device. We do not upload them and we cannot see them.
- Auto captions use Apple's speech recognition on your device only. If your device cannot recognize your language on the device, the feature is not offered; there is no server fallback.
- The microphone is used only while you record a voiceover.
- Compress and Convert work on your device too. Montara does not upload the files you give them, and the open-source FFmpeg library that handles extra formats runs inside the app and sends nothing anywhere.
- Montara shows ads from Google AdMob. AdMob collects some device and ad data to show and measure ads. You are asked for your consent where the law requires it.
- We do not run our own analytics.

## 2. Your media stays on your device

You choose which videos and photos to use. Montara reads them through the iOS photo picker or the Files app, so it does not need access to your photo library. When you add media to a project, Montara copies it into the project folder in the app's storage on your device, so the project keeps working if the original changes. You can also open the sample project, which uses clips and photos built into the app.

All editing happens on your device: cutting, trimming, speed changes, reversing, picture in picture, keyframes, text, stickers, color, looks, imported LUT files, green screen, transitions, audio mixing, beat detection, captions and export. Projects are saved automatically in the app's storage on your device. Your media is not sent to Ecom Swift LLC, to Google, or to any server or AI service, and it is not used to train any model.

When you export, Montara writes the video file on your device. To save it to your photo library, Montara asks for add-only permission, which lets it add new videos and does not let it read the rest of your library. You can also share the file with the iOS share sheet; what happens next is up to the app or person you share it with.

**Compress and Convert.** These tools read only the files you choose, drop onto the app or send to it with "Open in Montara". Montara works on a temporary copy inside the app's storage and writes the result there. Your original file is not changed. Temporary copies and results you have not saved are removed the next time the app starts, and you can remove them at any time in Settings > Storage. Compress keeps a short list of recent results (file name, size before and after, date) on your device so you can see what you saved; you can clear it in Settings. You can ask the tools to remove location and camera details from a result. Formats that iOS cannot read or write are handled by the open-source FFmpeg library inside the app, which sends no data anywhere.

## 3. Microphone and voiceover

Montara asks for microphone access the first time you tap Record to add a voiceover. Recording happens only while you are recording, and the audio is saved as a file inside that project on your device. It is never uploaded. You can deny or withdraw microphone access at any time in Settings > Privacy & Security > Microphone; everything except voiceover recording keeps working.

## 4. Speech recognition and captions

Montara asks for speech recognition access the first time you start Auto captions. It then uses Apple's Speech framework with on-device recognition required, so the audio of your project and the recognized text stay on your device. Captions are saved as text items in your project, where you can edit or delete them. If on-device recognition is not available for your language on your device, Montara tells you and does not offer the feature. You can deny or withdraw access in Settings > Privacy & Security > Speech Recognition.

## 5. Information we receive

**From the app:** none. We do not receive your media, your projects, your identity or your usage of the app.

**From you, if you write to us:** if you email support@ecomswiftllc.com, we receive your email address and whatever you choose to write. We use it only to answer you and to keep a record of the request, and delete it when it is no longer needed. Please do not send videos unless we ask for one to look into a problem.

**From the website:** the Montara website pages (ecomswiftllc.github.io/montara/) are static pages hosted on GitHub Pages. They use no cookies of their own, no analytics and no advertising scripts. The pages load fonts from Google Fonts, which receives your IP address when the fonts are downloaded. GitHub may keep standard server logs for security and operation.

## 6. Advertising (Google AdMob)

Montara is supported by ads shown through Google AdMob, a service of Google LLC. The only ad in the app is a banner on the Home screen. No ad covers your preview, your timeline or your editing tools, the Compress and Convert screens show no ads, and editing, exporting, saving and sharing never show an ad.

To show and measure ads, the Google Mobile Ads SDK in the app may collect and use, according to Google:

- device identifiers, including the advertising identifier (IDFA) if you allow tracking, and other device and app identifiers
- your IP address and approximate location derived from it
- information about ads you see and interact with
- device, operating system and app information and diagnostic information such as crashes and performance

Your videos, photos, recordings and captions are never shared with Google or any advertiser. We do not receive the advertising data and we do not combine it with anything we hold. Google's use of the data is described in the Google Privacy Policy (https://policies.google.com/privacy) and on the page "How Google uses information from sites or apps that use our services" (https://policies.google.com/technologies/partner-sites).

Any third party that we share data with, including Google for advertising, must give that data the same or equal protection as this policy describes and as Apple's App Store Review Guidelines require.

Under Apple's definition, showing personalized ads with the advertising identifier is tracking, so Montara asks for your permission first and uses the identifier only if you allow it. The data types Google lists for its SDK are the ones above: identifiers, advertising data, product interaction, coarse location, performance data and diagnostics.

Some US state privacy laws treat advertising of this kind as "sharing" or "targeted advertising". Montara does not sell your media. You can limit ad personalization as described in the next section.

## 7. Your choices about ads and tracking

- **Ad privacy choices (Settings).** Settings > Privacy lists the Ad privacy choices row for everyone. Where Google requires the choices to be reachable, for example in the EEA and the UK, the row opens Google's consent form (User Messaging Platform), and you can accept, decline or change your answer there at any time. Where the choices are not required, the row says "Not required in your region" and there is nothing to open. If Google cannot say yet, for example before the first check or without a connection, it says "Not available right now". The same form also appears once on first launch where the law requires it.
- **Tracking prompt.** After the consent step, iOS may ask whether Montara may track you across apps and websites owned by other companies (App Tracking Transparency). If you tap "Ask App Not to Track", the advertising identifier is not shared and ads will be less personalized. The app works the same either way.
- **iOS settings.** You can change the tracking choice at any time in Settings > Privacy & Security > Tracking.
- **Ads cannot be switched off inside the app**, because ads are how Montara is paid for. If ads cannot load for you (for example offline, or because of your consent choice), no banner appears. Everything else works the same.
- **Report an ad.** If you see an ad that is offensive or misleading, write to support@ecomswiftllc.com with roughly when you saw it and what it showed. We block ad categories and advertisers through Google AdMob where we can.

## 8. Deleting your data

- Montara has no account. Deleting a project in the app deletes its folder, including the media copies and recordings inside it. Deleting the app removes everything it stores.
- Videos you saved to your library and files you exported or shared are outside the app; you manage them where you saved or sent them.
- Your device backup (for example iCloud Backup) may contain a copy of the app's data according to your Apple settings.
- We hold no personal data about you from your use of the app, so there is nothing on our side to delete. For advertising data held by Google, use Google's controls (https://myadcenter.google.com).

## 9. Children

Montara is a general video tool and is not directed to children under 13 (or under 16 where that is the local age of digital consent). We do not knowingly collect personal information from children. If you believe a child has sent us personal information, write to support@ecomswiftllc.com and we will delete it.

## 10. Your rights

Depending on where you live (for example the EEA, the UK, California and other US states), you may have rights to access, correct, delete, port or restrict the use of personal information, to object to processing and to withdraw consent. Because we hold no personal information from your use of the app, there is usually nothing for us to provide, but you can write to support@ecomswiftllc.com about any request and we will respond within the time the law requires. For data held by Google, exercise your rights with Google. You can also complain to your local data protection authority.

## 11. Security

Your projects are protected by the security of your device and by iOS app storage protections. We recommend a device passcode. You are responsible for the files you export and share.

## 12. International transfers

Google and its partners may process advertising data in the United States and other countries. Where required, they rely on legal transfer mechanisms described in Google's policies.

## 13. Changes to this policy

If we change how the app handles information, we will update this page and the "Last updated" date, and where a change is significant we will say so in the app's release notes.

## 14. Contact

Ecom Swift LLC
30 N Gould St #37906
Sheridan, WY 82801
United States
Email: support@ecomswiftllc.com
