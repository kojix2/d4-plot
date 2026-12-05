#!/usr/bin/env bash
set -euo pipefail

[[ $# == 1 ]] || { echo "Usage: bash scripts/check-macos-tls.sh PATH.dmg" >&2; exit 2; }
image=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/d4-plot-tls.XXXXXX")
volume=$work/volume
mounted=false
cleanup() {
  if $mounted; then
    hdiutil detach "$volume" >/dev/null || return 1
  fi
  rm -rf "$work"
}
trap cleanup EXIT

mkdir "$volume"
hdiutil attach -readonly -nobrowse -mountpoint "$volume" "$image" >/dev/null
mounted=true
app=$volume/d4-plot.app
codesign --verify --deep --strict "$app"
cmp "$(brew --prefix ca-certificates)/share/ca-certificates/cacert.pem" "$app/Contents/Resources/cacert.pem"

# Run the production trust setup against a local test CA in a separate bundle.
# Keep the signed app unchanged and use the actual packaged OpenSSL libraries.
contents="$work/Relocated D4 Plot.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$work/empty-ca-dir"
ditto "$app/Contents/Frameworks" "$contents/Frameworks"
crystal build scripts/check-macos-tls.cr --release --no-debug -o "$work/probe"
probe=$contents/MacOS/tls-probe
install -m 755 "$work/probe" "$probe"
otool -L "$probe" | awk '$1 ~ /\/lib(ssl|crypto)\.[0-9.]+\.dylib$/ {print $1}' > "$work/libraries"
[[ $(wc -l < "$work/libraries") -eq 2 ]]
while IFS= read -r path; do
  library=${path##*/}
  test -f "$contents/Frameworks/$library"
  install_name_tool -change "$path" "@executable_path/../Frameworks/$library" "$probe"
done < "$work/libraries"
codesign --force --sign - "$probe"

# The generated CA cannot already be trusted by the CI runner.
if ! (
  /usr/bin/openssl req -new -x509 -newkey rsa:2048 -nodes -days 1 \
    -subj '/CN=D4 Plot TLS Test CA' -addext 'basicConstraints=critical,CA:TRUE' \
    -keyout "$work/ca.key" -out "$work/ca.pem" &&
  /usr/bin/openssl req -new -newkey rsa:2048 -nodes -subj '/CN=localhost' \
    -keyout "$work/server.key" -out "$work/server.csr" &&
  printf 'subjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\n' > "$work/server.ext" &&
  /usr/bin/openssl x509 -req -in "$work/server.csr" -CA "$work/ca.pem" -CAkey "$work/ca.key" \
    -set_serial 1 -days 1 -extfile "$work/server.ext" -out "$work/server.pem"
) > "$work/openssl.log" 2>&1; then
  cat "$work/openssl.log" >&2
  exit 1
fi

"$work/probe" "$work"
