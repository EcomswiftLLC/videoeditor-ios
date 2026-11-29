# Montara: App Store listing (en-US)

Source of truth: `docs/store/listing/*.txt`. Edit those files, then refresh this summary. Counts below were checked by script
(keywords repeat no word from the name or subtitle, no spaces after commas, no competitor or platform brand names, no "AI").

| Field | Value | Characters |
|---|---|---|
| Name | Video Editor & Maker: Montara | 29 of 30 |
| Subtitle | Timeline, Captions & Effects | 28 of 30 |
| Home screen name | Montara | |
| Promotional text | see below | 153 of 170 |
| Keywords | reel,clip,cut,trim,montage,transition,keyframe,pip,green screen,chroma,lut,voiceover,music,4k,speed | 99 of 100 |
| Description | see below | 3086 of 4000 |
| What's New (1.0) | see below | 227 of 4000 |
| Primary category | Photo & Video | |
| Secondary category | Entertainment (or none) | |
| Age rating | 4+ (advertising: yes; every content descriptor: none) | |
| Price | Free with ads (AdMob banner on Home + one rewarded ad before each export, export free when no ad is available), no IAP | |
| Bundle id | com.ecomswift.montara | |
| Copyright | 2026 Ecom Swift LLC | |
| Support URL | https://ecomswiftllc.github.io/montara/support/ | |
| Marketing URL | https://ecomswiftllc.github.io/montara/ | |
| Privacy Policy URL | https://ecomswiftllc.github.io/montara/privacy/ | |
| Terms of Use | https://ecomswiftllc.github.io/montara/terms/ (linked at the end of the description; Apple's standard EULA applies) | |
| Platforms | iPhone and iPad (universal), iOS 17.0 or later | |
| Content rights | Uses third-party content: Pexels sample clips and photos (Pexels License), SIL OFL fonts; music bed is our own | |

Fallback names if Apple says the name is taken (keywords first, brand last, one colon): "Video Maker & Editor: Montara" (29)
or "Video Editor Timeline: Montara" (30).

Keyword coverage: Apple combines name, subtitle and keyword words, so searches such as "video editor", "video maker",
"reel maker", "clip editor", "cut video", "trim video", "video transitions", "keyframe animation", "pip video",
"green screen video", "lut video", "voiceover video", "music video maker", "4k video editor" and "speed video" are covered.

Truth checks (owner rule: only features that ship): every feature line is backed by `docs/ENGINE-API.md` and `Sources/Model`
(29 Nov 2026). Captions are on-device only and offered only where the device supports the language. 4K and HEVC are offered
only where `ExportCapabilities` allows. Before submission, confirm with the UI build that each tool is reachable from the
editor (tool bar or inspector) and that Home has the sample project button named in the review notes.

## Promotional text (153 of 170)

```
Edit on a multi-track timeline with picture in picture, keyframes, titles, looks and transitions. Captions made on your device. Export with no watermark.
```

## Description (3086 of 4000)

```
Montara is a video editor for iPhone and iPad with a real multi-track timeline. Cut your clips, layer picture in picture, titles and stickers, add music and voiceover, and export a clean video with no watermark. It is free, there is no account, and your projects stay on your device.

A REAL TIMELINE
- Split, trim, duplicate, reorder and delete clips, then step through frame by frame
- A main track plus overlay lanes for video, photos, text and stickers, and separate lanes for music, sound and voiceover
- Undo and redo every step, and your project saves itself as you edit
- Formats for every screen: 9:16, 1:1, 4:5, 16:9 and 21:9, with a colour or blurred background

PICTURE IN PICTURE AND KEYFRAMES
- Place videos and photos on top of each other, then move, scale, rotate and fade them
- Animate any of it with keyframes and easing
- Blend modes and a green screen (chroma key) tool to remove a background colour
- Crop, rotate and flip any clip

TITLES, STICKERS AND CAPTIONS
- Text with bundled open-licence fonts, outlines, shadows, boxes and pills
- Entrance and exit animations such as rise, pop, typewriter and word by word
- Original shape stickers: arrows, bubbles, hearts, sparkles and more
- Auto captions turn the speech in your video into timed text on your device, when your device supports on-device recognition for your language. Edit the words, then style every caption at once

COLOUR AND LOOKS
- Original looks made for Montara, with an intensity slider
- Exposure, contrast, saturation, temperature, tint, highlights, shadows, vignette, sharpness, fade and grain
- Import your own .cube LUTs

TRANSITIONS AND SPEED
- Dissolves, fades, slides, pushes, wipes, zooms, iris, blur and spin
- Constant speed from 0.25x to 4x, or speed curves for montage and slow-motion moments
- Reverse a clip, or freeze the frame at the playhead

MUSIC, VOICEOVER AND BEATS
- Add music and sound from your files, with volume, fades and volume keyframes
- Record a voiceover straight onto the timeline
- Detect the beats of a song and see them as markers to cut on
- Detach a clip's audio to edit it on its own

EXPORT
- 720p, 1080p, or 4K on devices that support it, at 24, 30 or 60 fps, in H.264 or HEVC
- See the estimated file size before you export
- Save to Photos or share. No watermark, ever

START IN SECONDS
- Open the sample project to see every tool at work, or start from your own videos and photos

FREE, WITH ADS
Montara is free. A banner appears on the Home screen, and a short ad plays before each export. If no ad is available, the export still goes ahead. There are no in-app purchases and no sign-up.

YOUR VIDEOS STAY YOURS
Editing, captions and voiceover recording all happen on your device. Montara does not upload your videos, photos or recordings. The microphone is used only when you record a voiceover, and Photos access only to save your exports.

Questions or ideas: support@ecomswiftllc.com
Privacy policy: https://ecomswiftllc.github.io/montara/privacy/
Terms of use: https://ecomswiftllc.github.io/montara/terms/

Montara is made by Ecom Swift LLC.
```

## What's New (227)

```
Welcome to Montara. Edit on a multi-track timeline with picture in picture, keyframes, titles, looks, transitions, music, voiceover and captions made on your device, then export with no watermark, up to 4K on supported devices.
```

## Review notes

```
Montara is a free multi-track video editor. There is no account, no login and no demo credentials. Everything works on first launch and offline, except ads.

How to test:
1. Launch the app and answer the privacy (consent) and tracking prompts either way.
2. On Home, tap "Try the sample project". It opens a ready-made edit built from bundled clips: several clips with transitions and looks, a photo with a keyframed zoom, a title, a sticker, a picture in picture and a music track with beat markers. You can also start a new project and pick videos and photos from your library.
3. In the editor, tap a clip on the timeline to select it, then use the tool bar: split, trim, speed, colour and looks, text, stickers, transitions, audio, captions.
4. Tap Export, choose the resolution and frame rate, and tap Export video. A short rewarded video ad (Google AdMob) plays first; then the video renders and can be saved to Photos or shared. If no ad is available, the export still goes ahead for free.

Ads: one AdMob banner on the Home screen only, and one rewarded ad before each export. There are no in-app purchases. The Google UMP consent form and the App Tracking Transparency prompt appear on first launch; ads still work (non-personalised) if tracking is declined.

Captions: Auto captions use Apple's on-device speech recognition (requiresOnDeviceRecognition). They are offered only when the device supports on-device recognition for the current language; otherwise the app says so. Nothing is sent to a server. The bundled sample clips have no speech, so to try captions record a short voiceover first or import a video with speech.

Permissions: microphone only when you tap Record for a voiceover; speech recognition only when you start Auto captions; "add to photo library" only when you save an export. Videos and photos are picked with the system photo picker, which needs no library permission.

Sample media: the clips and photos are from Pexels (Pexels License, credits in the app's licences screen); the music bed is our own composition. The text fonts are SIL Open Font License fonts.

Contact: support@ecomswiftllc.com
```
