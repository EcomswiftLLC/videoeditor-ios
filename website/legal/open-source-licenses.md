# Open-source licenses

<!-- DRAFT-NOTICE-START -->
> **DRAFT FOR LEGAL REVIEW.** The notices below match the FFmpeg build described in https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl (NOTICE.md and scripts/versions.env). Re-check every version number and license against the framework that ships in each release, and have a lawyer review the LGPL wording and the relinking statement. The website build script removes this notice.
<!-- DRAFT-NOTICE-END -->

**App:** Montara: Video Editor & Tools ("Montara")
**Company:** Ecom Swift LLC, 30 N Gould St #37906, Sheridan, WY 82801, United States
**Contact:** support@ecomswiftllc.com
**Last updated:** December 15, 2026

Montara is built with open-source software. This page lists it, explains how to get the source code, and reproduces the license texts of every library in the app's FFmpeg framework at the end. The same texts are in the app under Settings, Open-source and font licenses.

## FFmpeg (GNU Lesser General Public License, version 2.1 or later)

Montara uses FFmpeg libraries (libavformat, libavcodec, libavfilter, libswscale, libswresample and libavutil), version 7.1.1, in its Compress and Convert tools, to read and write formats that iOS cannot handle by itself. FFmpeg is configured without --enable-gpl, --enable-version3 and --enable-nonfree, so it is licensed under the GNU Lesser General Public License (LGPL), version 2.1 or later. The full license text is reproduced below, and the FFmpeg project is at https://ffmpeg.org/. FFmpeg is a trademark of Fabrice Bellard, originator of the FFmpeg project. Montara is not affiliated with or endorsed by the FFmpeg project.

FFmpeg is included as a dynamic framework (FFmpegLGPL.xcframework, release v7.1.1-3), not compiled into the app's own code. It is built, unmodified, by the open scripts at https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl (build script scripts/build.sh and exact versions in scripts/versions.env). No upstream source is modified. Its configure options are: --disable-gpl --disable-nonfree --disable-version3 --enable-zlib --enable-videotoolbox --enable-audiotoolbox --enable-libvpx --enable-libopus --enable-libvorbis --enable-libtheora --enable-libmp3lame --enable-libwebp --enable-libdav1d (zlib is the copy that is part of iOS, not a bundled one).

## Other libraries in the same framework

- libvpx (VP8 and VP9), version 1.14.1, BSD 3-Clause, with Google's additional patent grant
- libopus, version 1.5.2, BSD 3-Clause
- libvorbis, version 1.3.7, BSD 3-Clause
- libtheora (Theora video), version 1.1.1, BSD 3-Clause
- libogg, version 1.3.5, BSD 3-Clause
- LAME (libmp3lame, encoder only), version 3.100, GNU Library General Public License, version 2 or later
- libwebp (with libsharpyuv and libwebpmux), version 1.4.0, BSD 3-Clause, with Google's additional patent grant
- dav1d (AV1 decoder), version 1.5.0, BSD 2-Clause

How the app encodes: the editor uses only Apple's frameworks. Compress and Convert use Apple's frameworks where they can, and FFmpeg for other formats. H.264 and HEVC are encoded by Apple's hardware encoder (VideoToolbox), also when FFmpeg reads the file. The app does not include x264, x265 or fdk-aac.

## Your rights under the LGPL, and a written offer of source code

You may get the complete corresponding source code of the LGPL libraries in the app, you may replace them with your own modified version, and you may reverse engineer the app as far as needed to debug such modifications, as the LGPL provides.

- Source and build: the exact upstream versions are listed above and in scripts/versions.env, and the download addresses and build steps are in scripts/build.sh, at https://github.com/EcomswiftLLC/ffmpeg-ios-lgpl. FFmpeg source is also at https://ffmpeg.org/releases/.
- Written offer: for three years after you received a copy of Montara, write to support@ecomswiftllc.com and we will send you the complete corresponding source code of these libraries on request, at no more than the cost of providing it.
- Replacing the library: the libraries are in a dynamic framework. Build your own version with the scripts above. If you want to use a modified version with the app, write to us and we will tell you how to relink or re-sign it, as the LGPL requires.

Some video and audio formats (such as H.264, HEVC, AAC and MP3) may be covered by patents in some countries. You are responsible for your use of them.

## Fonts

The text styles in the app include fonts licensed under the SIL Open Font License, version 1.1. Each font's license is in the app under Settings, Open-source and font licenses.

## Google Mobile Ads SDK and User Messaging Platform

The app uses the Google Mobile Ads SDK and Google's User Messaging Platform SDK to show ads and to ask for consent. They are provided by Google LLC under Google's own terms (https://developers.google.com/admob/terms) and are not open source. What they collect is described in the Privacy Policy.

## License texts

Below, unchanged, are the license files of each library, copied from the upstream source release that the framework is built from.

[[third-party-license-texts]]
