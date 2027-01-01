# Vendored Test Fonts

All test fonts in this directory are deterministic open-licensed TrueType fonts used for HarfBuzz shaping, OpenType feature/variation tests, color emoji extraction (`COLRv0`, `COLRv1`, `CBDT`/`CBLC`), and Slug atlas verification.

| File | Typeface & Tables | License | SHA-256 |
| :--- | :--- | :--- | :--- |
| `EBGaramond.ttf` | EB Garamond (Variable Serif; `fvar`, `gvar`, `GSUB`, `GPOS`) | SIL Open Font License 1.1 | `EF9512F92F6D579E5DC75AF59A5A4B1B8B47D2EDA89E00B954D44520E5369027` |
| `FiraCode-VariableFont_wght.ttf` | Fira Code (Variable Monospace with coding ligatures and stylistic sets) | SIL Open Font License 1.1 | `9AA64379D603CA27DAB59C3E57813682793035F56CE4682FB9D81328477FD144` |
| `TwemojiMozilla-COLRv0-subset.ttf` | Twemoji Mozilla v0.7.0 subset (`COLRv0` + `CPAL` flat vector layers) | Apache License 2.0 (font) / CC BY 4.0 (Twemoji artwork) | `A3329B67EF2A71B9A12C5EF098A3CE2B0F985375B42F674F0E3331CA574163EC` |
| `NotoColorEmoji-COLRv1-subset.ttf` | Google Noto Color Emoji v2.047 subset (`COLRv1` + `CPAL` gradients and compositing) | SIL Open Font License 1.1 | `21F5334BD407188541ECD143D9B6D53C1DCD44162B86D3E9271F8F58705D420A` |
| `NotoColorEmoji-CBDT-subset.ttf` | Google Noto Color Emoji v2.047 subset (`CBDT`/`CBLC` embedded PNG strikes) | SIL Open Font License 1.1 | `CCEB54E849940AC44B71BAE76A072C9EDF835254817AF0161A3D26232CD3CD3E` |

## Upstream Sources & Licenses

- EB Garamond, Fira Code, and Noto Color Emoji (`googlefonts/noto-emoji` tag `v2.047`): distributed under the SIL Open Font License 1.1 (`https://openfontlicense.org/`).
- Twemoji Mozilla (`mozilla/twemoji-colr` release `v0.7.0`): font build under Apache License 2.0 (`https://www.apache.org/licenses/LICENSE-2.0`), artwork from Twemoji under CC BY 4.0 (`https://creativecommons.org/licenses/by/4.0/`).
- Color emoji test subsets were produced deterministically with `fontTools.subset` (`pyftsubset --layout-features='*'`) retaining only the emoji codepoints needed for unit and parity tests (`🔥`, `🚀`, `😀`, `✨`, `❤️`, `♠️`, `👍🏽`, `👨‍👩‍👧`, `🌈`, `🎨`, `🎫`).
