# Third-Party Notices

This document records third-party software, fonts, shaders, and brand marks
bundled or adapted within Sabari's Nest.

## Liquid Glass JS

The Flutter navbar's optical controls and fragment shaders (`shaders/liquid_glass.frag`
and `shaders/liquid_glass_bubble.frag`) are adapted from
[dashersw/liquid-glass-js](https://github.com/dashersw/liquid-glass-js), commit
`78cb6ccb0b9987bb60a88b14ccbd13a9e6e8ab2a` (`container.js`, `button.js`, and
`glass.css`). HTML elements become Flutter widgets, JavaScript controls become
`LiquidGlassSettings`, and WebGL refraction becomes a Flutter runtime shader.
Native Gaussian blur replaces the source's 13-by-13 sampling kernel, and
refraction scales to the navbar instead of the whole browser viewport.

The live shader filter requires Flutter's Impeller renderer. Other renderers
use native backdrop blur with the same Dart tint, highlights, and selection
animation. The default blur is reduced to preserve the visible glass rim.

### MIT License

Copyright (c) 2025 Armagan Amcalar

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---

## Roboto Font

- **Bundled file:** `assets/fonts/Roboto-Regular.ttf` (Version 2.137; 2017)
- **Copyright:** Copyright 2011 Google Inc. All Rights Reserved.
- **License:** Apache License, Version 2.0
- **Full license text:** Bundled at [`assets/fonts/LICENSE.txt`](assets/fonts/LICENSE.txt) and available at http://www.apache.org/licenses/LICENSE-2.0

Licensed under the Apache License, Version 2.0 (the "License"); you may not use
this font file except in compliance with the License. Unless required by
applicable law or agreed to in writing, software distributed under the License
is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
KIND, either express or implied.

---

## Noto Sans Fonts

- **Bundled files:** `assets/fonts/NotoSans-Regular.ttf`, `assets/fonts/NotoSans-Bold.ttf` (Version 2.013, weights 400 and 700, used for PDF receipt generation)
- **Copyright:** Copyright 2022 The Noto Project Authors (https://github.com/notofonts/latin-greek-cyrillic). Noto is a trademark of Google LLC.
- **License:** SIL Open Font License, Version 1.1
- **Full license text:** Bundled at [`assets/fonts/NotoSans-OFL.txt`](assets/fonts/NotoSans-OFL.txt) and available at https://openfontlicense.org

These font files are licensed under the SIL Open Font License, Version 1.1. They
may not be sold by themselves and may only be redistributed under the SIL Open
Font License 1.1 with their copyright notice and license text retained.

---

## Payment Brand Icons

The resident Payments screen includes external UPI payment-app handoff buttons
identifying supported mobile payment apps:

- **Google Pay** (`assets/images/gpay.png`): Google Pay and the Google Pay logo are trademarks of Google LLC.
- **PhonePe** (`assets/images/phonepe.png`): PhonePe and the PhonePe logo are trademarks of PhonePe Private Limited.

These marks are included solely to identify the corresponding external UPI
payment applications when handing off payment intents on user devices. Their
inclusion does not imply endorsement, partnership, or sponsorship by Google LLC
or PhonePe Private Limited. All trademark rights remain with their respective
owners.
