"""Fetches the bundled text-tool fonts for Montara from the official google/fonts repository (SIL OFL 1.1 only).

Run: python tools/fetch_fonts.py
Writes Sources/Resources/Fonts/*.ttf, Sources/Resources/Fonts/fonts.json (the FontCatalog manifest),
Sources/Resources/Fonts/licences/<Family>-OFL.txt, Sources/Resources/Fonts/OFL.txt (all
copyright notices + the licence once, shown by the licences screen), and the UIAppFonts array of Sources/Resources/Info.plist.

Families that google/fonts only ships as variable fonts are instanced to static weights with fontTools
(a Modified Version under OFL 1.1 section 2). A family that declares a Reserved Font Name for its own name is never
instanced: its files are copied byte for byte (the script refuses otherwise). Non-instanced files are never modified. PostScript names are read back from each file's name table, never typed by hand.
Needs fontTools.
"""
import json
import plistlib
import re
import sys
import urllib.request
from io import BytesIO
from pathlib import Path

from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

ROOT = Path(__file__).resolve().parent.parent
FONTS = ROOT / "Sources/Resources/Fonts"
LIC = FONTS / "licences"
PLIST = ROOT / "Sources/Resources/Info.plist"
RAW = "https://raw.githubusercontent.com/google/fonts/main/ofl/"

# (id, family, display name, repo dir, source file, static instance axes or None, output file)
# Order matters: the sample project uses the first bundled font for its title.
SPEC = [
    ("bricolage-semibold", "Bricolage Grotesque", "Bricolage", "bricolagegrotesque",
     "BricolageGrotesque[opsz,wdth,wght].ttf", {"opsz": 48, "wdth": 100, "wght": 600}, "BricolageGrotesque-SemiBold.ttf"),
    ("bricolage-extrabold", "Bricolage Grotesque", "Bricolage Heavy", "bricolagegrotesque",
     "BricolageGrotesque[opsz,wdth,wght].ttf", {"opsz": 96, "wdth": 75, "wght": 800}, "BricolageGrotesqueCondensed-ExtraBold.ttf"),
    # Playfair Display declares the Reserved Font Name "Playfair Display", so its files ship unmodified (variable;
    # iOS uses the default Regular instance) instead of being instanced under the same name.
    ("playfair", "Playfair Display", "Playfair", "playfairdisplay", "PlayfairDisplay[wght].ttf", None, "PlayfairDisplay-VF.ttf"),
    ("playfair-italic", "Playfair Display", "Playfair Italic", "playfairdisplay",
     "PlayfairDisplay-Italic[wght].ttf", None, "PlayfairDisplay-Italic-VF.ttf"),
    ("dmserif", "DM Serif Display", "DM Serif", "dmserifdisplay", "DMSerifDisplay-Regular.ttf", None, None),
    ("bebas", "Bebas Neue", "Bebas Neue", "bebasneue", "BebasNeue-Regular.ttf", None, None),
    ("anton", "Anton", "Anton", "anton", "Anton-Regular.ttf", None, None),
    ("archivo-black", "Archivo Black", "Archivo Black", "archivoblack", "ArchivoBlack-Regular.ttf", None, None),
    ("syne-bold", "Syne", "Syne", "syne", "Syne[wght].ttf", {"wght": 700}, "Syne-Bold.ttf"),
    ("unbounded-semibold", "Unbounded", "Unbounded", "unbounded", "Unbounded[wght].ttf", {"wght": 600}, "Unbounded-SemiBold.ttf"),
    ("righteous", "Righteous", "Righteous", "righteous", "Righteous-Regular.ttf", None, None),
    ("space-mono", "Space Mono", "Space Mono", "spacemono", "SpaceMono-Bold.ttf", None, None),
    ("caveat-bold", "Caveat", "Caveat", "caveat", "Caveat[wght].ttf", {"wght": 700}, "Caveat-Bold.ttf"),
    ("pacifico", "Pacifico", "Pacifico", "pacifico", "Pacifico-Regular.ttf", None, None),
]

LICENCE = "SIL Open Font License 1.1"


def fetch(url):
    req = urllib.request.Request(url, headers={"User-Agent": "font-fetch/1.0"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def quote(name):
    return urllib.request.quote(name)


def check_ofl(repo_dir):
    meta = fetch(RAW + repo_dir + "/METADATA.pb").decode("utf-8")
    m = re.search(r'license:\s*"([^"]+)"', meta)
    if not m or m.group(1) != "OFL":
        sys.exit(f"{repo_dir}: licence is {m.group(1) if m else 'unknown'}, not OFL; refusing")
    ofl = fetch(RAW + repo_dir + "/OFL.txt").decode("utf-8")
    if "SIL OPEN FONT LICENSE" not in ofl.upper():
        sys.exit(f"{repo_dir}: OFL.txt does not contain the SIL OFL text")
    return ofl


def reserved_names(ofl):
    head = ofl.split("This Font Software is licensed")[0]
    return re.findall(r"Reserved Font Names?\s*[\"'“]([^\"'”]+)", head)


def ps_name(font):
    n = font["name"].getName(6, 3, 1, 0x409) or font["name"].getName(6, 1, 0, 0)
    return str(n)


def main():
    FONTS.mkdir(parents=True, exist_ok=True)
    LIC.mkdir(parents=True, exist_ok=True)
    cache, licences, manifest, files = {}, {}, [], []
    for fid, family, display, repo, src, axes, out in SPEC:
        if repo not in licences:
            licences[repo] = check_ofl(repo)
            (LIC / f"{family.replace(' ', '')}-OFL.txt").write_text(licences[repo], encoding="utf-8", newline="\n")
        key = repo + "/" + src
        if key not in cache:
            cache[key] = fetch(RAW + repo + "/" + quote(src))
        fname = out or src
        path = FONTS / fname
        if axes:
            rfn = [n for n in reserved_names(licences[repo]) if n.lower() in family.lower() or family.lower() in n.lower()]
            if rfn:
                sys.exit(f"{family}: Reserved Font Name {rfn}; it may not be instanced under its own name")
            font = instancer.instantiateVariableFont(TTFont(BytesIO(cache[key])), axes, updateFontNames=True)
            # Clean PostScript name from the output file stem (e.g. "Caveat-Bold" rather than "CaveatRoman-Bold").
            for rec in font["name"].names:
                if rec.nameID == 6:
                    rec.string = Path(out).stem
            font.save(path)
        else:
            path.write_bytes(cache[key])  # unmodified original
        check = TTFont(path)
        ps = ps_name(check)
        if axes and "fvar" in check:
            sys.exit(f"{fname} is still variable")
        manifest.append(dict(id=fid, family=family, postScriptName=ps, displayName=display, file=fname, licence=LICENCE))
        files.append(fname)
        print(f"{fname:48s} {ps:40s} {path.stat().st_size // 1024} KB")
    # OFL.txt: every family's copyright notice, then the licence text once (the licences screen shows this file).
    notices, body = [], ""
    for repo, text in licences.items():
        head, _, rest = text.partition("This Font Software is licensed")
        notices.append(head.strip())
        body = body or "This Font Software is licensed" + rest
    nl = chr(10)
    (FONTS / "OFL.txt").write_text("Fonts bundled with Montara, each under the SIL Open Font License, Version 1.1." + nl * 2
                                   + (nl * 2).join(notices) + nl * 2 + body.strip() + nl, encoding="utf-8", newline="\n")
    (FONTS / "fonts.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")
    # UIAppFonts: XcodeGen copies resources flat into the bundle root, so plain file names are correct.
    raw = PLIST.read_text(encoding="utf-8")
    block = "\t<key>UIAppFonts</key>\n\t<array>\n" + "".join(f"\t\t<string>{f}</string>\n" for f in files) + "\t</array>\n"
    raw2 = re.sub(r"\t<key>UIAppFonts</key>\n\t<array>.*?</array>\n", lambda _: block, raw, count=1, flags=re.S)
    if raw2 == raw and block not in raw:
        sys.exit("UIAppFonts block not found in Info.plist")
    PLIST.write_text(raw2, encoding="utf-8", newline="\n")
    plistlib.loads(raw2.encode("utf-8"))  # still valid
    total = sum((FONTS / f).stat().st_size for f in files)
    print(f"{len(files)} fonts, {total / 1e6:.2f} MB, manifest + UIAppFonts written")


if __name__ == "__main__":
    main()
