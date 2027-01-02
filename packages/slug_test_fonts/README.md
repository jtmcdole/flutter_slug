# slug_test_fonts

Internal workspace-only pure-Dart package holding the single canonical copy of the five open-licensed TrueType fonts (`lib/fonts/`) and full verbatim license texts (`lib/licenses/`) shared across `slug_font`, `flutter_slug`, and `apps/gallery_bench`.

This package has `publish_to: none` and zero dependency on Flutter or `dart:ui`.

## Font Inventory

| File | Typeface & Tables | License | SHA-256 |
| :--- | :--- | :--- | :--- |
| `lib/fonts/EBGaramond.ttf` | EB Garamond v1.003 (Variable Serif; `fvar`, `gvar`, `GSUB`, `GPOS`) | SIL Open Font License 1.1 (`lib/licenses/OFL-1.1.txt`) | `EF9512F92F6D579E5DC75AF59A5A4B1B8B47D2EDA89E00B954D44520E5369027` |
| `lib/fonts/FiraCode-VariableFont_wght.ttf` | Fira Code v5.002 (Variable Monospace with coding ligatures and stylistic sets) | SIL Open Font License 1.1 (`lib/licenses/OFL-1.1.txt`) | `9AA64379D603CA27DAB59C3E57813682793035F56CE4682FB9D81328477FD144` |
| `lib/fonts/TwemojiMozilla-COLRv0-subset.ttf` | Twemoji Mozilla v0.7.0 subset (`COLRv0` + `CPAL` flat vector layers) | Apache License 2.0 (`lib/licenses/Apache-2.0.txt`) / CC BY 4.0 (`lib/licenses/CC-BY-4.0.txt`) | `AB8A35B9025C56FBD666056C676005DAA04608F7068F51634C9A35DC27FBFFFE` |
| `lib/fonts/NotoColorEmoji-COLRv1-subset.ttf` | Google Noto Color Emoji v2.047 subset (`COLRv1` + `CPAL` gradients and compositing) | SIL Open Font License 1.1 (`lib/licenses/OFL-1.1.txt`) | `12DB3EA3BEC03E68CF01314A741D46263AFF34FB35FC9532B597F7033EDA1910` |
| `lib/fonts/NotoColorEmoji-CBDT-subset.ttf` | Google Noto Color Emoji v2.047 subset (`CBDT`/`CBLC` embedded PNG strikes) | SIL Open Font License 1.1 (`lib/licenses/OFL-1.1.txt`) | `CCEB54E849940AC44B71BAE76A072C9EDF835254817AF0161A3D26232CD3CD3E` |

## Additional Bundled Verbatim Licenses

- `lib/licenses/MIT-HarfBuzz.txt`: Full verbatim `harfbuzzjs` MIT License and HarfBuzz "Old MIT" license (`COPYING`) covering the `harfbuzz.wasm` (v15.0.0) runtime bundled by `slug_font`.

## Upstream Sources & Subset Notes

- EB Garamond (`octaviopardo/EBGaramond12`), Fira Code (`tonsky/FiraCode`), and Google Noto Color Emoji (`googlefonts/noto-emoji` tag `v2.047`): distributed under the SIL Open Font License 1.1 (`https://openfontlicense.org/`).
- Twemoji Mozilla (`mozilla/twemoji-colr` release `v0.7.0`): font build under Apache License 2.0 (`https://www.apache.org/licenses/LICENSE-2.0`), artwork from Twemoji (`https://github.com/twitter/twemoji`) under CC BY 4.0 (`https://creativecommons.org/licenses/by/4.0/`).
- Color emoji subsets were produced deterministically with `fontTools.subset` (`pyftsubset --layout-features='*'`) retaining only the emoji codepoints and `GSUB` ligature closures needed for unit, parity, and showcase tests (`🔥`, `🚀`, `😀`, `✨`, `❤️`, `♠️`, `👍🏽`, `👨‍👩‍👧`, `🌈`, `🎨`, `🎫`, plus `🧑🏾`, `👩🏽‍💻`, `🤝🏿` in `NotoColorEmoji-COLRv1-subset.ttf` and `♥️` in `TwemojiMozilla-COLRv0-subset.ttf`).
