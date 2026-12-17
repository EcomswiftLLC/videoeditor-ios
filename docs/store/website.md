# Montara website

Published at https://ecomswiftllc.github.io/montara/ (home, support/, privacy/, terms/, licenses/, sitemap.xml, robots.txt). `website/montara/` is the built copy of the current sources; the published copy is replaced only by an explicit publish step (below).

- Sources: `website/build_site.py` (pages), `website/make_site_assets.py` (icons, favicon, og image, the sample reel,
  filmstrips and `timeline.json` from the bundled samples), `website/site.css`, `website/legal/*.md` (privacy policy,
  terms and open-source licenses; DRAFT notice stripped on build; lawyer review open, not legal advice).
- Build: `python tools/make_icon.py && python website/make_site_assets.py && python website/build_site.py` -> `website/montara/`.
- Publish: clone `EcomswiftLLC/ecomswiftllc.github.io` to a temp folder OUTSIDE this repo, replace its `/montara/`
  folder with `website/montara/`, commit, push. GitHub Pages serves it within a minute or two. Touch nothing else there
  (`app-ads.txt` at the root is shared by all apps).
- The hero video is the bundled sample clips in the sample project's order with plain cuts (labelled as such), not an
  app export. The timeline under it is the sample project's real structure drawn in HTML. Replace the video with a real
  Montara export of the sample project once one exists from CI, and keep the label truthful.
- App Store URLs: support https://ecomswiftllc.github.io/montara/support/, privacy https://ecomswiftllc.github.io/montara/privacy/,
  marketing https://ecomswiftllc.github.io/montara/
- When the App Store id exists, add the store link to the hero and the FAQ.
