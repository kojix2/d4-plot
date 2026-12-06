#!/usr/bin/env bash
set -euo pipefail

build_flags=(--no-debug --static)
if [[ $# == 1 && ${1:-} == --release ]]; then
  build_flags+=(--release)
elif (( $# != 0 )); then
  printf 'Usage: %s [--release]\n' "$0" >&2
  exit 2
fi

[[ ${MSYSTEM:-} == UCRT64 ]] || { echo 'Run this script in MSYS2 UCRT64.' >&2; exit 1; }
mingw_prefix=${MINGW_PREFIX:?MSYS2 must set MINGW_PREFIX}
# Pin the native libraries as well as the Crystal shards. Local inputs only: no
# libcurl and no remote-reference fetching in the Windows distribution.
htslib_version=1.25
htslib_dir="$PWD/build/htslib-$htslib_version"
libyaml_version=0.2.7
libyaml_dir="$PWD/build/libyaml-$libyaml_version"
libyaml_build_dir="$libyaml_dir/build-autotools"
libyaml_archive_dir="$libyaml_build_dir/src/.libs"
mkdir -p build bin

# MSYS2 ships a DLL import library, not libyaml.a. Build the static archive
# with the same Autotools toolchain as HTSlib.
if [[ ! -d $libyaml_dir ]]; then
  git clone --depth 1 --branch "$libyaml_version" \
    https://github.com/yaml/libyaml.git "$libyaml_dir"
fi
(
  cd "$libyaml_dir"
  ./bootstrap
)
mkdir -p "$libyaml_build_dir"
(
  cd "$libyaml_build_dir"
  CC=gcc "$libyaml_dir/configure" --disable-shared --enable-static
  make -j2 -C src libyaml.la
)
if [[ ! -f $libyaml_archive_dir/libyaml.a ]]; then
  printf 'Missing static libyaml archive: %s\n' "$libyaml_archive_dir/libyaml.a" >&2
  exit 1
fi

if [[ ! -d $htslib_dir ]]; then
  git clone --depth 1 --branch "$htslib_version" --recurse-submodules \
    https://github.com/samtools/htslib.git "$htslib_dir"
fi
(
  cd "$htslib_dir"
  autoreconf -i
  ./configure --disable-libcurl
  make -j2 libhts.a
)
htslib_native=$(cygpath -m "$htslib_dir")
libyaml_native=$(cygpath -m "$libyaml_archive_dir")
mingw_native=$(cygpath -m "$mingw_prefix/lib")
pkgconfig_dir="$PWD/build/native-pkgconfig"
mkdir -p "$pkgconfig_dir"
cat > "$pkgconfig_dir/htslib.pc" <<EOF
Name: htslib
Description: Local-only static HTSlib for d4-plot
Version: $htslib_version
Cflags: -I"$htslib_native"
Libs: -L"$htslib_native" -lhts
EOF
cat > "$pkgconfig_dir/yaml-0.1.pc" <<EOF
Name: LibYAML
Description: Static LibYAML for d4-plot
Version: $libyaml_version
Libs: -L"$libyaml_native" -l:libyaml.a
EOF
# Crystal's Windows bindings look up ssl and crypto, while MSYS2 calls
# those pkg-config modules libssl and libcrypto. Use the package metadata so
# the static archives are followed by their system libraries (e.g. bcrypt).
for component in ssl crypto; do
  openssl_version=$(pkg-config --modversion "lib$component")
  cat > "$pkgconfig_dir/$component.pc" <<EOF
Name: OpenSSL $component
Description: Alias for Crystal's Windows OpenSSL bindings
Version: $openssl_version
Requires: lib$component
EOF
done
export PKG_CONFIG_PATH="$pkgconfig_dir:${PKG_CONFIG_PATH:-}"
export PKG_CONFIG_DISABLE_UNINSTALLED=1
static_libs=("-L$htslib_native" "-L$mingw_native" -Wl,--start-group -l:libhts.a)
for library in bz2 lzma z deflate regex tre intl; do
  test -f "$mingw_prefix/lib/lib$library.a"
  static_libs+=("-l:lib$library.a")
done
static_libs+=(-Wl,--end-group -lws2_32)

# Stage the UCRT64 CA bundle beside the executable for both release packages.
ca_bundle="$mingw_prefix/etc/ssl/cert.pem"
if ! grep -q '^-----BEGIN CERTIFICATE-----' "$ca_bundle"; then
  echo 'Missing UCRT64 CA bundle. Install mingw-w64-ucrt-x86_64-ca-certificates.' >&2
  exit 1
fi
install -m 644 "$ca_bundle" bin/cacert.pem

# Embed the application icon so portable builds and installer shortcuts share it.
windres -I assets -i assets/d4-plot.rc -o build/d4-plot-icon.o
icon_resource=$(cygpath -m "$PWD/build/d4-plot-icon.o")

# `crystal spec` has no `--static` option, so define the same compiler flag
# explicitly. Besides selecting the archives below, this prevents Windows
# foreign data symbols from being emitted as DLL imports.
crystal spec spec -D static --link-flags="${static_libs[*]}"
crystal build src/d4-plot.cr "${build_flags[@]}" \
  --link-flags="${static_libs[*]} $icon_resource -mwindows" -o bin/d4-plot.exe
crystal build src/d4-plot-server.cr "${build_flags[@]}" \
  --link-flags="${static_libs[*]}" -o bin/d4-plot-server.exe

# Include upstream license texts in both portable ZIP and installer.
license_work=$(mktemp -d "$PWD/build/package-licenses.XXXXXX")
trap 'rm -rf "$license_work"' EXIT
licenses=$license_work/licenses
bash scripts/collect-licenses.sh "$licenses"
mkdir -p "$licenses/htslib"
cp "$htslib_dir/LICENSE" "$licenses/htslib/"
cp "$htslib_dir/htscodecs/LICENSE.md" "$licenses/htslib/htscodecs-LICENSE.md"
mkdir -p "$licenses/libyaml"
cp "$libyaml_dir/License" "$licenses/libyaml/LICENSE"
mkdir -p "$licenses/msys2"
cp -R "$mingw_prefix/share/licenses/." "$licenses/msys2/"
pacman -Q > "$licenses/msys2-packages.txt"
rm -rf build/licenses
mv "$licenses" build/licenses
