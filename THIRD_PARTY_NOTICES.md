# Liquid Glass JS

The Flutter navbar's optical controls and fragment shader are adapted from
[dashersw/liquid-glass-js](https://github.com/dashersw/liquid-glass-js), commit
`78cb6ccb0b9987bb60a88b14ccbd13a9e6e8ab2a` (`container.js`, `button.js`, and
`glass.css`). HTML elements become Flutter widgets, JavaScript controls become
`LiquidGlassSettings`, and WebGL refraction becomes a Flutter runtime shader.
Native Gaussian blur replaces the source's 13-by-13 sampling kernel, and
refraction scales to the navbar instead of the whole browser viewport.

The live shader filter requires Flutter's Impeller renderer. Other renderers
use native backdrop blur with the same Dart tint, highlights, and selection
animation. The default blur is reduced to preserve the visible glass rim.

## MIT License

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
