# Montara design

## Subject, audience, job
A creator's editing suite in the pocket: people who post Reels/Shorts/Stories and short films, editing on iPhone on
the go and on iPad at a desk. Primary job: get footage onto a timeline, shape it, export a clean file (no watermark).
Feel: a premium SaaS studio tool, calm and exact, not a toy.

## Tokens (Sources/Theme/Theme.swift)
- **ink #0E0F1C** background (an indigo night, so footage reads true and colour panels look rich, not grey).
- **deep #171929** panels/timeline bed, **raised #22253A** chips/track headers, hairlines white 8 % / 16 %.
- **pearl #F2F1FA** primary text, **mist #A9ABC6** secondary, **faint #6F7292** large/icon only.
- **iris #B4A6FF** the one accent: primary buttons, selection outline, progress. Text on iris: **onIris #15102E**.
- **champagne #F4D9A8** reserved for time: the playhead, keyframe diamonds, snap guides, beat markers.
- Lane colours: video #6F5FE0, overlay #3E8FD0, text #C9A867, sticker #C06AA8, audio #3FA486, voiceover #D0607E.

Why not the defaults: no acid accent on black, no cream/terracotta; the iris + champagne pair is specific to "night
edit suite" and keeps the time-related UI instantly recognisable.

## Type
- UI: SF Pro (system) with Dynamic Type, sentence case everywhere, no all-caps labels.
- Display (Home title, onboarding, store slides): **Bricolage Grotesque** (SIL OFL), semibold, tight tracking.
- Timecodes: SF Mono digits (`MT.Font.readout`).
- Text tool fonts: bundled OFL families (see FontCatalog and the licenses screen).

## Layout
- iPhone portrait: preview (top, ~45 %) → transport row (timecode, play, undo/redo, keyframe) → timeline (filmstrips,
  waveform, lanes) → tool bar (horizontal scroll of tools) → contextual panel as a sheet/drawer.
- iPhone landscape and iPad: preview centre-left, inspector column (340 pt) on the right with the selected item's
  controls, timeline across the bottom full width. Keyboard: Space play/pause, ⌘Z / ⇧⌘Z, ⌘B split, ⌫ delete,
  ←/→ one frame, ⌘D duplicate, ⌘E export.
- Home: New project and the sample first, then the two tools as cards with small timeline-ribbon drawings, then projects.
  Each tool opens full screen with its own Close button and follows the same tokens: one primary action per screen.
- The memorable element: the timeline. Clips are soft rounded "ribbons" with filmstrip thumbnails, the selected clip
  gets an iris outline with handle grips, and the champagne playhead runs through all lanes with a small diamond
  cap. Everything around it stays quiet.

## Principles
1. Footage first: chrome is dark and recedes; colour is only on what you can act on.
2. One accent per screen; champagne only for time.
3. Every control ≥ 44 pt, every icon button has a VoiceOver label, sliders announce real values.
4. Copy is plain and true: say what a button does ("Export video", "Split at playhead").
5. Motion answers actions (selection, snapping, panel open); no ambient animation.
