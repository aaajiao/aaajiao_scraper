# Fonts

The review column uses the website's two typefaces (aaajiao.md `src/index.css`):

- **DM Mono** Regular and Medium (`DMMono-Regular.ttf`, `DMMono-Medium.ttf`), from
  [google/fonts `ofl/dmmono`](https://github.com/google/fonts/tree/main/ofl/dmmono), version 1.000.
- **IBM Plex Sans** Regular and Medium (`IBMPlexSans-Regular.ttf`, `IBMPlexSans-Medium.ttf`), from
  [IBM/plex `packages/plex-sans/fonts/complete/ttf`](https://github.com/IBM/plex/tree/master/packages/plex-sans), version 3.006.

Both are licensed under the SIL Open Font License 1.1 (`OFL-DMMono.txt`, `OFL-IBMPlexSans.txt`).

The build scripts copy this folder to `Contents/Resources/Fonts`, and `ATSApplicationFontsPath`
in `Info.plist` registers it when the app starts. `App/SiteStyle.swift` names the fonts by their
PostScript names: `DMMono-Regular`, `DMMono-Medium`, `IBMPlexSans`, `IBMPlexSans-Medm`.
Neither font has Chinese characters; macOS draws those in its system font, as browsers do on the site.
