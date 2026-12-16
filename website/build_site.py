"""Builds the static Montara site into website/montara/ (served at https://ecomswiftllc.github.io/montara/).

  python tools/make_icon.py && python website/make_site_assets.py && python website/build_site.py

Pages: index.html, support/, privacy/, terms/, sitemap.xml, robots.txt. Privacy and terms are generated from
website/legal/*.md (the DRAFT-NOTICE block is stripped). The hero plays the bundled sample clips in the order the
sample project uses them and draws that project's real structure as a timeline (website/montara/assets/timeline.json).
Publishing: copy website/montara/ to /montara/ in the EcomswiftLLC/ecomswiftllc.github.io repo (docs/store/website.md).
"""
import html
import json
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "website" / "montara"
LEGAL = ROOT / "website" / "legal"

BASE = "https://ecomswiftllc.github.io/montara/"
UPDATED = "2026-12-15"
SITE_NAME = "Montara: Video Editor & Tools"
SUPPORT_EMAIL = "support@ecomswiftllc.com"
FONTS = ('<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>'
         '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,400..600&display=swap">')


def head(title, description, path, root="", extra=""):
    t, d = html.escape(title), html.escape(description)
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>{t}</title>
<meta name="description" content="{d}">
<link rel="canonical" href="{BASE + path}">
<meta name="theme-color" content="#0E0F1C">
<link rel="icon" href="{root}assets/favicon.svg" type="image/svg+xml">
<link rel="icon" href="{root}assets/favicon-32.png" type="image/png" sizes="32x32">
<link rel="apple-touch-icon" href="{root}assets/apple-touch-icon.png">
<meta property="og:type" content="website">
<meta property="og:site_name" content="{html.escape(SITE_NAME)}">
<meta property="og:title" content="{t}">
<meta property="og:description" content="{d}">
<meta property="og:url" content="{BASE + path}">
<meta property="og:image" content="{BASE}assets/og-image.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="The Montara app icon and name next to three sample video frames and a gold playhead">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:image" content="{BASE}assets/og-image.png">
{FONTS}
<link rel="stylesheet" href="{root}assets/site.css">
{extra}</head>
<body>
<a class="skip" href="#main">Skip to content</a>
"""


def header(root, current=""):
    home = root or "./"

    def a(href, text, key, opt=False):
        cur = ' aria-current="page"' if key == current else ""
        cls = ' class="opt"' if opt else ""
        return f'<a href="{href}"{cur}{cls}>{text}</a>'
    return f"""<header class="site-header">
  <div class="wrap">
    <a class="brand" href="{home}"><img src="{root}assets/icon-192.png" alt="" width="32" height="32">Montara</a>
    <nav class="nav" aria-label="Main">
      {a(home + '#features', 'Features', 'f', True)}
      {a(home + '#private', 'Privacy', 'p', True)}
      {a(home + '#faq', 'Questions', 'q', True)}
      {a(root + 'support/', 'Support', 'support')}
    </nav>
  </div>
</header>
"""


def footer(root):
    home = root or "./"
    return f"""<footer class="site-footer">
  <div class="wrap">
    <div>
      <h2>Montara: Video Editor &amp; Tools</h2>
      <p>A free video editor for iPhone and iPad with a multi-track timeline, a video compressor and a file converter. Your files stay on your device. Not on the App Store yet.</p>
    </div>
    <nav aria-label="Footer">
      <h2>Pages</h2>
      <ul>
        <li><a href="{home}">Home</a></li>
        <li><a href="{root}support/">Support</a></li>
        <li><a href="{root}privacy/">Privacy policy</a></li>
        <li><a href="{root}terms/">Terms of use</a></li>
        <li><a href="{root}licenses/">Open-source licences</a></li>
      </ul>
    </nav>
    <div>
      <h2>Ecom Swift LLC</h2>
      <p>30 N Gould St #37906<br>Sheridan, WY 82801<br>United States</p>
      <p class="email">{SUPPORT_EMAIL}</p>
    </div>
    <p class="legalline">&copy; 2026 Ecom Swift LLC. Apple, iPhone, iPad and the App Store are trademarks of Apple Inc. Montara is not affiliated with Apple or Google. Sample clips and photos: Pexels creators (Pexels License). Music bed: Ecom Swift LLC.</p>
  </div>
</footer>
</body>
</html>
"""


# ----------------------------------------------------------------------------- home
FAQ = [
    ("Is Montara really free?",
     "<p>Yes. There is no subscription, no in-app purchase and no watermark on your videos. Banner ads only: one banner from Google AdMob on the Home screen pays for the app.</p>"),
    ("Where do ads appear?",
     "<p>Only as one banner on the Home screen, never over your preview or timeline. Compress, Convert, editing, exporting, saving and sharing never show an ad.</p>"),
    ("Can it make a video smaller?",
     "<p>Yes. Compress takes up to 20 videos at once. Set a final size in MB or pick a quality, see an estimate, and compare before and after. Each result is a new MP4 and your original is not changed. A target size is a goal, so check the result.</p>"),
    ("Which formats can it convert?",
     "<p>Convert creates MP4, MOV, M4V, 3GP, MKV, WebM, AVI, FLV, WMV, MPG, MPEG-TS and OGV video, M4A, MP3, WAV, AIFF, CAF, FLAC, OGG, Opus and AC-3 audio, and GIF, animated WebP and APNG. It cannot open copy-protected (DRM) files. It keeps the first sound track and does not copy subtitles.</p>"),
    ("Are my videos uploaded anywhere?",
     "<p>No. Editing, compressing, converting, captions and voiceover recording happen on your iPhone or iPad. Montara has no account and no server that receives your videos, and your media is never shared with the ad network.</p>"),
    ("How do auto captions work?",
     "<p>Montara uses Apple's speech recognition on your device to turn the speech in your project into timed captions you can edit and style. It works for the languages your device can recognise on the device. If yours is not one of them, the app tells you; there is no server fallback.</p>"),
    ("What can I export?",
     "<p>720p and 1080p on every supported device, and 4K on devices that can encode it, at 24, 30 or 60 frames per second, in H.264 or HEVC where available. The app shows an estimated file size first. Exports never carry a watermark.</p>"),
    ("Can I use my own music?",
     "<p>Yes, from the Files app (for example m4a, mp3 or wav). Music you add is your responsibility: use tracks you have the rights to. Montara can also detect a song's beats and show them as markers to cut on.</p>"),
    ("Which devices does it run on?",
     "<p>iPhone and iPad with iOS 16 or iPadOS 16 or later. On iPad and in landscape, the editor shows the preview, an inspector and the full-width timeline side by side.</p>"),
    ("When can I download it?",
     "<p>Montara is not on the App Store yet, so there is no download link. This page will link to the App Store once the app is available.</p>"),
]

GROUPS = [
    ("video", "The timeline", ["Split, trim, duplicate, reorder and delete clips",
                               "A main track plus overlay lanes, and separate music, sound and voiceover lanes",
                               "Undo and redo every step; projects save as you edit",
                               "9:16, 1:1, 4:5, 16:9 and 21:9, with a colour or blurred background"]),
    ("overlay", "Picture in picture", ["Layer videos and photos; move, scale, rotate and fade them",
                                       "Keyframes with easing for any of it",
                                       "Blend modes and a green screen tool",
                                       "Crop, rotate and flip"]),
    ("text", "Titles and captions", ["Open-licence fonts, outlines, shadows, boxes and pills",
                                     "Entrance and exit animations, from rise to word by word",
                                     "Auto captions from speech, made on your device",
                                     "Original shape stickers"]),
    ("sticker", "Colour, transitions, speed", ["Original looks, eleven adjustments and your own .cube LUTs",
                                               "Dissolves, slides, pushes, wipes, zooms, iris, blur and spin",
                                               "0.25x to 4x, or speed curves",
                                               "Reverse a clip or freeze a frame"]),
    ("audio", "Music and voiceover", ["Music and sound from your files, with volume and fades",
                                      "Record a voiceover onto the timeline",
                                      "Beat markers to cut on",
                                      "Detach a clip's audio to edit it on its own"]),
    ("voice", "Export", ["720p, 1080p, or 4K where your device supports it",
                         "24, 30 or 60 fps, H.264 or HEVC",
                         "Estimated file size before you start",
                         "Save to Photos or share, never a watermark"]),
    ("video", "Compress", ["Up to 20 videos at once",
                           "A target size in MB or a quality setting",
                           "Presets for messaging, email and social apps",
                           "Compare before and after on the same frame"]),
    ("audio", "Convert", ["Video, audio, GIF, WebP and APNG",
                          "Opens MKV, AVI, WebM, WMV, FLV and more",
                          "Batch conversion with ready presets",
                          "Re-wraps without quality loss when the codecs fit"]),
]


def jsonld():
    app = {"@context": "https://schema.org", "@type": "SoftwareApplication", "name": SITE_NAME, "alternateName": "Montara",
           "url": BASE, "applicationCategory": "MultimediaApplication", "operatingSystem": "iOS 16.0 or later",
           "description": "A free video editor for iPhone and iPad with a multi-track timeline, keyframes, titles, looks, music, voiceover and on-device captions, plus a video compressor and a file converter. No watermark.",
           "image": BASE + "assets/icon-512.png", "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
           "publisher": {"@type": "Organization", "name": "Ecom Swift LLC"}}
    plain = lambda s: html.unescape(re.sub(r"<[^>]+>", "", s))
    faq = {"@context": "https://schema.org", "@type": "FAQPage",
           "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": plain(a)}} for q, a in FAQ]}
    return "".join(f'<script type="application/ld+json">{json.dumps(x)}</script>\n' for x in (app, faq))


def timeline_html(tl):
    total = tl["total"]
    pct = lambda t: f"{100 * t / total:.3f}%"
    ribs, t = [], 0.0
    for i, s in enumerate(tl["segments"]):
        sel = " sel" if i == 1 else ""
        ribs.append(f'<div class="rib{sel}" style="left:calc({pct(t)} + 1px);width:calc({pct(s["length"])} - 2px);'
                    f'background-image:url(assets/{s["strip"]})"><b>{html.escape(s["title"])}</b></div>')
        t += s["length"]
    ruler = "".join(f'<span style="left:{pct(x)}">0:{x:02d}</span>' for x in range(0, int(total) + 1, 5))
    n = len(tl["peaks"])
    pts = " ".join(f"{i / (n - 1) * 1000:.1f},{20 - p * 17:.1f}" for i, p in enumerate(tl["peaks"]))
    pts_b = " ".join(f"{i / (n - 1) * 1000:.1f},{20 + p * 17:.1f}" for i, p in reversed(list(enumerate(tl["peaks"]))))
    wave = (f'<svg viewBox="0 0 1000 40" preserveAspectRatio="none" aria-hidden="true">'
            f'<polygon points="{pts} {pts_b}" fill="#3FA486" opacity=".85"/></svg>')
    beats = "".join(f'<span class="beat" style="left:{pct(b)}"></span>' for b in tl["beats"] if b < total)
    pip_start = min(3.4, max(0, total - 3))

    def row(label, color, lane, cls=""):
        return (f'<div class="tl-row"><div class="tl-label"><i style="background:var(--lane-{color})"></i>{label}</div>'
                f'<div class="tl-lane {cls}">{lane}</div></div>')
    rows = [
        row("Text", "text", f'<div class="chip" style="left:{pct(0.3)};width:{pct(2.6)};background:var(--lane-text)">Weekend reel</div>'),
        row("Sticker", "sticker", f'<div class="chip" style="left:{pct(0.8)};width:{pct(2.2)};background:var(--lane-sticker)">Sparkle</div>'),
        row("Overlay", "overlay", f'<div class="chip" style="left:{pct(pip_start)};width:{pct(2.6)};background:var(--lane-overlay)">Clay, picture in picture</div>'),
        row("Main", "video", "".join(ribs), "main"),
        row("Music", "audio", f'<div class="wave">{wave}</div>{beats}'),
    ]
    return f"""<div class="timeline" aria-labelledby="tl-note">
    <div class="wrap">
      <div class="tl-scroll"><div class="tl-inner">
        <div class="tl" aria-hidden="true">
          <div class="tl-ruler">{ruler}</div>
          {''.join(rows)}
          <div class="playhead" id="playhead"></div>
        </div>
      </div></div>
      <p class="tl-note" id="tl-note">The layout of the sample project that ships in the app: four clips and a photo on the main track, a title, a sticker, a picture in picture and an original music bed with its beats marked. The preview above plays the same clips in order, without the edits.</p>
    </div>
  </div>"""


HERO_JS = """<script>
(function () {
  var v = document.getElementById('reel'), ph = document.getElementById('playhead'), tc = document.getElementById('tc'),
      btn = document.getElementById('playtoggle'), lane = document.querySelector('.tl-lane.main');
  if (!v || !ph || !lane) return;
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  function fmt(t) { var s = Math.floor(t), f = Math.floor((t - s) * 30); return '0:' + String(s).padStart(2, '0') + '.' + String(f).padStart(2, '0'); }
  function place() {
    var d = v.duration || 15.3, t = v.currentTime || 0;
    ph.style.transform = 'translateX(' + (lane.offsetWidth * t / d) + 'px)';
    if (tc) tc.textContent = fmt(t);
    if (!v.paused) requestAnimationFrame(place);
  }
  function label() { btn.setAttribute('aria-label', v.paused ? 'Play the sample clips' : 'Pause the sample clips'); btn.innerHTML = v.paused ? '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M4 2.5v11l9-5.5z" fill="currentColor"/></svg>' : '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><rect x="3.5" y="2.5" width="3" height="11" rx="1" fill="currentColor"/><rect x="9.5" y="2.5" width="3" height="11" rx="1" fill="currentColor"/></svg>'; }
  btn.addEventListener('click', function () { if (v.paused) { v.play(); } else { v.pause(); } });
  v.addEventListener('play', function () { label(); requestAnimationFrame(place); });
  v.addEventListener('pause', function () { label(); place(); });
  v.addEventListener('seeked', place);
  window.addEventListener('resize', place);
  if (!reduce) { var p = v.play(); if (p && p.catch) p.catch(function () { label(); }); }
  label(); place();
})();
</script>"""


def build_index():
    tl = json.loads((OUT / "assets" / "timeline.json").read_text(encoding="utf-8"))
    title = "Montara: Video Editor & Tools | Edit, compress and convert"
    desc = ("Free video editor for iPhone and iPad with a multi-track timeline, keyframes, titles, looks, music and on-device "
            "captions, plus tools to compress videos and convert video, audio and GIF files. No watermark.")
    groups = "\n".join(
        f'          <div><h3><i style="background:var(--lane-{c})" aria-hidden="true"></i>{html.escape(n)}</h3><ul>'
        + "".join(f"<li>{html.escape(x)}</li>" for x in items) + "</ul></div>" for c, n, items in GROUPS)
    faq = "\n".join(f'        <details><summary>{html.escape(q)}</summary><div class="answer">{a}</div></details>' for q, a in FAQ)
    body = head(title, desc, "", "", jsonld()) + header("", "") + f"""
<main id="main">
  <section class="hero" aria-labelledby="h1">
    <div class="wrap hero-grid">
      <div>
        <h1 id="h1">Edit on a real timeline, right on your phone.</h1>
        <p class="lede">Montara is a video editor for iPhone and iPad. Cut clips, layer picture in picture, titles and stickers, colour every shot, add music and voiceover, and export a clean video. Two more tools make videos smaller and change file formats.</p>
        <ul class="facts">
          <li>Free, with no watermark on your videos</li>
          <li>No account, and your projects stay on your device</li>
          <li>Captions made from your speech, on your device</li>
        </ul>
        <p class="status">Not on the App Store yet</p>
        <p class="small">There is no download link yet. Questions are welcome on the <a href="support/">support page</a>.</p>
      </div>
      <figure class="preview">
        <div class="screen">
          <video id="reel" src="assets/sample-reel.mp4" poster="assets/sample-reel.jpg" muted loop playsinline preload="metadata" aria-label="The bundled sample clips of the Montara sample project, played in order without edits: a city at night, a field at golden hour, desert dunes, ocean waves from above and a cloud-filled mountain valley"></video>
          <span class="tc" id="tc" aria-hidden="true">0:00.00</span>
          <button class="playtoggle" id="playtoggle" type="button" aria-label="Play the sample clips"></button>
        </div>
        <figcaption>The sample clips that ship with the app</figcaption>
      </figure>
    </div>
    {timeline_html(tl)}
  </section>

  <section class="section" id="features" aria-labelledby="h-features">
    <div class="wrap">
      <h2 id="h-features">Edit, compress and convert</h2>
      <div class="section-body">
        <p>The editor works on a multi-track timeline. Compress and Convert sit next to it on the Home screen.</p>
        <div class="groups">
{groups}
        </div>
      </div>
    </div>
  </section>

  <section class="section" id="private" aria-labelledby="h-private">
    <div class="wrap">
      <h2 id="h-private">Your videos stay on your device</h2>
      <div class="section-body">
        <p>Montara has no account and no server that receives your footage, and it runs no analytics of its own.</p>
        <ul class="checks">
          <li>You pick videos and photos with the iOS photo picker or Files, so Montara sees only what you choose</li>
          <li>Captions use Apple's speech recognition on your device; the audio is not uploaded</li>
          <li>The microphone is used only while you record a voiceover</li>
          <li>Saving to Photos uses add-only permission</li>
        </ul>
        <p>The only outside service is the ad network, and it never receives your media. The <a href="privacy/">privacy policy</a> explains what it collects.</p>
      </div>
    </div>
  </section>

  <section class="section" id="free" aria-labelledby="h-free">
    <div class="wrap">
      <h2 id="h-free">Free, and paid for by ads</h2>
      <div class="section-body">
        <p>Montara has no subscription and no in-app purchase. Banner ads from Google AdMob pay for it.</p>
        <div class="split">
          <div>
            <h3>Where you see ads</h3>
            <ul>
              <li>One banner on the Home screen, never over your preview or timeline.</li>
              <li>No other screen shows an ad.</li>
            </ul>
          </div>
          <div>
            <h3>Where you never see ads</h3>
            <ul>
              <li>The editor, Compress, Convert and the Export screen.</li>
              <li>Exporting, saving and sharing your video.</li>
            </ul>
          </div>
        </div>
        <p>Where the law requires it, the app shows Google's consent form, and iOS asks whether the app may track you. You can say no and still use everything.</p>
      </div>
    </div>
  </section>

  <section class="section" id="faq" aria-labelledby="h-faq">
    <div class="wrap">
      <h2 id="h-faq">Questions</h2>
      <div class="section-body">
{faq}
      </div>
    </div>
  </section>
</main>
""" + footer("").replace("</body>", HERO_JS + "\n</body>")
    (OUT / "index.html").write_text(body, encoding="utf-8", newline="\n")


# ----------------------------------------------------------------------------- support
SUPPORT = [
    ("How do I start?",
     "<ol><li>To make a video smaller or change its format, choose Compress or Convert on Home. Each has sample files you can try.</li><li>To edit, on Home, open the sample project to see a finished edit, or start a new project and pick the format, such as 9:16.</li><li>Add videos and photos from Photos or Files.</li><li>Tap a clip on the timeline to select it, then choose a tool below the timeline.</li><li>Tap Export, choose resolution and frame rate, and save or share the video.</li></ol>"),
    ("Auto captions are not offered",
     "<p>Captions need on-device speech recognition for your language, which depends on your device and iOS version. If Montara says it is not available, check Settings > General > Language and Region, and allow Speech Recognition for Montara in Settings > Privacy and Security. There is no server fallback, so captions never leave your device.</p>"),
    ("My export stopped",
     "<p>Keep Montara open until the export finishes. iOS gives apps only a short time in the background, so an export can stop if you switch apps for long. No partial file is kept; start the export again. Long 4K exports take more time and storage, so try 1080p if space is short.</p>"),
    ("Where do ads appear?",
     "<p>Banner ads pay for Montara. The only ad is one banner on the Home screen. Compress, Convert, editing, exporting, saving and sharing never show an ad.</p>"),
    ("The compressed video is bigger than my target",
     "<p>Very small targets are not always possible. Lower the resolution or frame rate under Advanced, or trim the video. The settings screen warns you when a target is very small for the video.</p>"),
    ("A file cannot be converted",
     "<p>Copy-protected (DRM) files, such as rented or streamed films, cannot be converted. Damaged files and some rare codecs may not open either. The app tells you which file failed and why. The Formats guide in Convert lists what it opens.</p>"),
    ("Voiceover does not record",
     "<p>Allow the microphone for Montara in Settings > Privacy and Security > Microphone. Everything else works without it.</p>"),
    ("I want to change my ad or tracking choice",
     "<p>Use Privacy choices in the app's settings where it appears. You can also change tracking in iOS Settings under Privacy and Security, then Tracking.</p>"),
    ("I saw an ad that seems wrong",
     "<p>In the app, open Settings and tap Report an ad. It starts an email to us with the subject filled in, and if your device cannot send email it shows our address with a Copy address button. You can also write to us with roughly when you saw it and what it showed. A screenshot helps. We block ad categories and advertisers through Google AdMob where we can.</p>"),
]


def build_support():
    title = "Support | Montara: Video Editor & Tools"
    desc = "Get help with Montara: contact details and answers about editing, compressing, converting, ads and privacy."
    faq = "\n".join(f'          <details><summary>{html.escape(q)}</summary><div class="answer">{a}</div></details>' for q, a in SUPPORT)
    body = head(title, desc, "support/", "../") + header("../", "support") + f"""
<main id="main">
  <div class="page">
    <div class="wrap">
      <div class="doc">
        <h1>Support</h1>
        <p>Write to us and a person will read it. We reply by email.</p>
        <p class="contact-line">{SUPPORT_EMAIL}</p>
        <p class="small">Select the address to copy it into your mail app.</p>
        <p>A message gets answered faster when it includes your iPhone or iPad model and iOS version, what you were editing, and what happened. Please do not attach private videos unless we ask for one.</p>
        <p>Montara is not on the App Store yet, so support right now covers questions about the app before it is available.</p>
        <h2>Common questions</h2>
        <div>
{faq}
        </div>
        <h2>Company</h2>
        <p>Ecom Swift LLC<br>30 N Gould St #37906<br>Sheridan, WY 82801<br>United States</p>
        <p>Read the <a href="../privacy/">privacy policy</a> and the <a href="../terms/">terms of use</a>.</p>
      </div>
    </div>
  </div>
</main>
""" + footer("../")
    (OUT / "support").mkdir(exist_ok=True)
    (OUT / "support" / "index.html").write_text(body, encoding="utf-8", newline="\n")


# ----------------------------------------------------------------------------- legal (markdown -> html)
URL_RE = re.compile(r"(https?://[^\s<)]+)")
MAIL_RE = re.compile(r"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})")


def inline(text):
    t = html.escape(text, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)

    def url(m):
        u, trail = m.group(1), ""
        while u and u[-1] in ".,;":
            trail, u = u[-1] + trail, u[:-1]
        return f'<a href="{u}" rel="noopener">{u}</a>{trail}'
    t = URL_RE.sub(url, t)
    parts = re.split(r"(<a .*?</a>)", t)
    return "".join(p if p.startswith("<a ") else MAIL_RE.sub(r'<span class="email">\1</span>', p) for p in parts)


def md_to_html(md):
    md = re.sub(r"<!-- DRAFT-NOTICE-START -->.*?<!-- DRAFT-NOTICE-END -->", "", md, flags=re.S)
    out, para, items = [], [], []
    title, meta_open, seen_h2 = "", False, False

    def flush():
        nonlocal para, items
        if para:
            out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>")
            para = []
        if items:
            out.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
            items = []
    for raw in md.splitlines():
        line = raw.rstrip()
        if line.startswith("# "):
            flush()
            title = line[2:].strip()
            out.append(f"<h1>{html.escape(title)}</h1>")
        elif line.startswith("## "):
            flush()
            if meta_open:
                out.append("</div>")
                meta_open = False
            seen_h2 = True
            out.append(f"<h2>{inline(line[3:].strip())}</h2>")
        elif line.startswith("- "):
            if para:
                out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>")
                para = []
            items.append(line[2:].strip())
        elif not line.strip():
            flush()
        elif line.startswith("**") and title and not seen_h2:
            if not meta_open:
                out.append('<div class="meta">')
                meta_open = True
            out.append("<p>" + inline(line) + "</p>")
        else:
            if meta_open:
                out.append("</div>")
                meta_open = False
            para.append(line.strip())
    flush()
    if meta_open:
        out.append("</div>")
    return title, "\n".join(out)


def licence_texts():
    """The licence files bundled in the app, as preformatted blocks."""
    folder = ROOT / "Sources" / "Resources" / "Licenses"
    return "\n".join(f"<h3>{html.escape(p.stem)}</h3><pre>{html.escape(p.read_text(encoding='utf-8', errors='replace'))}</pre>"
                     for p in sorted(folder.glob("*.txt")))


def build_legal(src, folder, page, desc):
    _, content = md_to_html((LEGAL / src).read_text(encoding="utf-8"))
    content = content.replace("<p>[[third-party-licence-texts]]</p>", licence_texts())
    body = head(f"{page} | {SITE_NAME}", desc, folder + "/", "../") + header("../") + f"""
<main id="main">
  <div class="page">
    <div class="wrap">
      <article class="doc">
{content}
      </article>
    </div>
  </div>
</main>
""" + footer("../")
    (OUT / folder).mkdir(exist_ok=True)
    (OUT / folder / "index.html").write_text(body, encoding="utf-8", newline="\n")


def build_misc():
    urls = ["", "support/", "privacy/", "terms/", "licenses/"]
    xml = ['<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">']
    xml += [f"  <url><loc>{BASE}{u}</loc><lastmod>{UPDATED}</lastmod></url>" for u in urls]
    xml.append("</urlset>")
    (OUT / "sitemap.xml").write_text("\n".join(xml) + "\n", encoding="utf-8", newline="\n")
    (OUT / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {BASE}sitemap.xml\n", encoding="utf-8", newline="\n")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "assets").mkdir(exist_ok=True)
    shutil.copy(ROOT / "website" / "site.css", OUT / "assets" / "site.css")
    build_index()
    build_support()
    build_legal("privacy-policy.md", "privacy", "Privacy Policy",
                "How Montara handles information: videos, recordings and captions stay on your device, there is no account, and ads come from Google AdMob with your consent where required.")
    build_legal("terms-of-use.md", "terms", "Terms of Use",
                "The terms for using Montara: Video Editor & Tools, a free video app supported by ads.")
    build_legal("open-source-licenses.md", "licenses", "Open-source licences",
                "FFmpeg and the other open-source software in Montara, how to get the source code, and the licence texts.")
    build_misc()
    print("site built in", OUT)


if __name__ == "__main__":
    main()
