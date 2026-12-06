# Third-party notices

## Conversion and GUI dependencies

D4 creation uses [mopdepth](https://github.com/kojix2/mopdepth) (MIT),
[hts.cr](https://github.com/bio-cr/hts.cr) (MIT) and native
[HTSlib](https://github.com/samtools/htslib) (MIT/Expat and Modified BSD).
[d4.cr](https://github.com/bio-cr/d4.cr) supplies the D4 writer and reader, and
[UIng](https://github.com/kojix2/uing) supplies native GUI bindings (both MIT).
Exact Crystal dependency revisions are recorded in `shard.lock`.

BigWig export uses [bigwig.cr](https://github.com/kojix2/bigwig.cr), translations
use [i18n](https://github.com/crystal-i18n/i18n), and HTTP proxy support uses
[http_proxy](https://github.com/mamantoha/http_proxy) (all MIT).

Packaging scripts copy the dependency license texts into a `licenses` directory.
macOS packages also include license texts from the Homebrew kegs supplying the
bundled dynamic libraries, including transitive dependencies.
The macOS bundle's `Contents/Resources/cacert.pem` comes from the
[Homebrew ca-certificates formula](https://formulae.brew.sh/formula/ca-certificates).
The [Mozilla CA bundle](https://curl.se/docs/caextract.html) it uses is licensed
under the [Mozilla Public License 2.0](https://www.mozilla.org/MPL/2.0/).
Windows packages also include licenses for HTSlib/htscodecs and
[LibYAML](https://github.com/yaml/libyaml), the installed MSYS2 license collection,
and a package-version inventory.
Native dependencies retain their own licenses; d4-plot's MIT license does not
replace them. MSYS2 package sources are available from
<https://packages.msys2.org/>; the static Windows builds of HTSlib and LibYAML
are pinned in `scripts/build-windows.sh`.

Windows packages include `cacert.pem` from the MSYS2
[UCRT64 ca-certificates package](https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-ca-certificates),
which derives its public roots from the Mozilla CA list. The package-version
inventory identifies the version used for each release.

## IGV.js

The local browser viewer uses [IGV.js](https://github.com/igvteam/igv.js),
distributed under the MIT License. Its exact npm package version, tarball
provenance, and bundle hash are recorded in `vendor/igv/manifest.json`; its
license text is in `vendor/igv/LICENSE`. The viewer never uses a CDN fallback.

## Documentation theme

The Blox documentation theme in `guide/themes/blox` is derived from Hugo Blox
by Lore Labs and was ported to Nicolino. It is distributed under the MIT
License; the license text is included in `guide/themes/blox/LICENSE`.

## Test fixtures

`spec/fixtures/rust-input-10nt.d4` and `spec/fixtures/rust-multitrack.d4` come from [d4-format](https://github.com/38/d4-format). The upstream license is reproduced below.

The MIT License (MIT)

Copyright (c) 2020-2022 Hao Hou<haohou302@gmail.com>

Permission is hereby granted, free of charge, to any person obtaining a copy of
this software and associated documentation files (the "Software"), to deal in
the Software without restriction, including without limitation the rights to
use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies
of the Software, and to permit persons to whom the Software is furnished to do
so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
