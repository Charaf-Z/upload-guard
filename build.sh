#!/usr/bin/env bash
# Packs extension/ into deploy/. Run on the dev PC after changing the extension.
set -euo pipefail
cd "$(dirname "$0")"
chrome=$(command -v google-chrome-stable || command -v google-chrome || command -v chromium)
key=private/upload-guard.pem
mkdir -p private && chmod 700 private
if [ ! -f "$key" ]; then
  (umask 077; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$key" 2>/dev/null)
fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
rm -f extension.crx
"$chrome" --headless --user-data-dir="$tmp" --pack-extension="$PWD/extension" --pack-extension-key="$PWD/$key" >/dev/null 2>&1 || true
[ -s extension.crx ] || { echo "packing failed" >&2; exit 1; }
mv extension.crx deploy/upload-guard.crx
id=$(openssl pkey -in "$key" -pubout -outform DER | sha256sum | head -c 32 | tr '0-9a-f' 'a-p')
version=$(python3 -c 'import json; print(json.load(open("extension/manifest.json"))["version"])')
echo "$id" > deploy/extension-id.txt
cat > deploy/update.xml <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">
  <app appid="$id">
    <updatecheck codebase="http://127.0.0.1:47821/upload-guard.crx" version="$version"/>
  </app>
</gupdate>
EOF
echo "built $id v$version"
