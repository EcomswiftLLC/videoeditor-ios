# Montara: AdMob ids

Created 2026-11-29 in the Ecom Swift LLC AdMob account (publisher `pub-8621573128492952`), through the owner's logged-in Chrome. No payment, tax or account setting was touched and no terms were accepted. (The separate Android app "Video Editor & M..." `~1432313286` is a different product and is not used here.)

| Item | Name in AdMob | Id |
|---|---|---|
| iOS app (not yet in the App Store, answered "No" to listed) | Video Editor & Maker: Montara | `ca-app-pub-8621573128492952~6072500935` |
| Banner ad unit | Home Banner | `ca-app-pub-8621573128492952/5868099764` |

- `Config/Release.xcconfig` holds these two ids (`ADMOB_APP_ID`, `ADMOB_BANNER_UNIT_ID`). The banner is the only ad unit the app uses. `Config/Debug.xcconfig` keeps Google's public test ids. `.github/workflows/release.yml` refuses test ids in a release.
- Status in AdMob: "Requires review" (limited ad serving) until the App Store listing is linked. New units may take up to an hour to serve ads. After the app is live: AdMob > Apps > Video Editor & Maker: Montara > App settings > Add store.
- `app-ads.txt` already lists this publisher id at https://ecomswiftllc.github.io/app-ads.txt (shared by every app of the account; checked 2026-11-29). Set the App Store "Marketing URL" to https://ecomswiftllc.github.io/montara/ so the developer-website match works.
- Recommended in AdMob: maximum ad content rating General or Parental Guidance and block sensitive categories, to match a 4+ age rating.
- Policy reminders (HARD): banner on Home only, never over the preview, timeline or editing controls; never an ad mid-edit. Exporting, saving and sharing never show an ad. The release workflow fails if any other ad unit is in the build.
