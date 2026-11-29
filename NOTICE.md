# Third-Party Notices

`capybara-lightpanda` adapts patterns and conventions from the following
MIT-licensed projects. Their copyright notices and license terms are reproduced
below in accordance with the MIT License.

No verbatim source files from these projects are included; the work referenced
here covers API shape, error-handling conventions, and architectural patterns
re-implemented for Lightpanda's CDP surface (notably in `Cookies`, `Node`,
`Driver`, `Client`, and `Utils::Event`). Comments in the relevant files point at
the Ferrum and Cuprite patterns they follow; lightpanda-ruby informed the
overall design, without file-level pointers.

A few public API names (`with_lightpanda_browser`, `with_lightpanda_node`, the
case-insensitive `Headers`) follow
[capybara-playwright-driver](https://github.com/YusukeIwaki/capybara-playwright-driver)'s;
no code is adapted from it, so it is credited here rather than listed below.

---

## Ferrum

<https://github.com/rubycdp/ferrum>

```
MIT License

Copyright (c) 2019-2026 Dmitry Vorotilin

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
```

---

## Cuprite

<https://github.com/rubycdp/cuprite>

```
MIT License

Copyright (c) 2018-2022 Dmitry Vorotilin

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
```

---

## lightpanda-ruby

<https://github.com/marcoroth/lightpanda-ruby>

```
The MIT License (MIT)

Copyright (c) 2025 Marco Roth

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in
all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
THE SOFTWARE.
```

## Selenium Get Element Text

The gem includes the generated `GET_TEXT` atom distributed by ChromeDriver
from Selenium revision `c0b8ff6451419542dcecc53c922e1a79e4dc3940`.
The JavaScript is the concatenated C++ string array in
[Chromium's atoms.cc](https://chromium.googlesource.com/chromium/src/+/ae0f56c4bcb1561737be769584b9d2f5e5fcaf46/third_party/selenium-atoms/atoms.cc).
Our copy supplies a fallback at the two computed `white-space` reads for browsers that return an empty value.
Its license notices accompany the atom in `lib/capybara/lightpanda/vendor/selenium-atoms/`.
