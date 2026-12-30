#!/bin/bash
# Once per Mac: makes the certificate that keeps Kite the same app to macOS from version to version, so permissions last,
# and the key that proves an update is Kite's. Both stay in this Mac's keychains, and only the public key goes into Info.plist.
set -euo pipefail
cd "$(dirname "$0")"
chain="$HOME/Library/Keychains/kite-signing.keychain-db"
if [ -e "$chain" ]; then echo "Already there: $chain"; exit 0; fi
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT; chmod 700 "$work"
export pass=$(openssl rand -hex 24)
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$work/key" -out "$work/cert" -days 7300 -subj "/CN=Kite" \
  -addext "basicConstraints=critical,CA:false" -addext "keyUsage=critical,digitalSignature" -addext "extendedKeyUsage=critical,codeSigning" 2>/dev/null
openssl pkcs12 -export -inkey "$work/key" -in "$work/cert" -name Kite -out "$work/id.p12" -passout env:pass
# Read from standard input, the secrets show in no list of processes.
security -i > /dev/null <<END
create-keychain -p "$pass" "$chain"
set-keychain-settings "$chain"
import "$work/id.p12" -k "$chain" -P "$pass" -T /usr/bin/codesign
set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$chain"
add-generic-password -s "Kite signing" -a kite -w "$pass" -T /usr/bin/security
add-generic-password -s "Kite updates" -a kite -w "$(openssl rand -base64 32)" -T /usr/bin/security
END
/usr/libexec/PlistBuddy -c "Set SUPublicEDKey $(security find-generic-password -s "Kite updates" -w | swift PublicKey.swift)" Info.plist
