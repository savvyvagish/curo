#!/bin/bash
#
# Creates a stable self-signed code-signing identity for local development.
#
#   ./Scripts/setup-signing.sh
#
# ## Why this exists
#
# Curo previously signed ad-hoc (`CODE_SIGN_IDENTITY = "-"`). macOS identifies an
# app to TCC — the privacy system behind Screen Recording — by its code
# signature, and an ad-hoc signed build gets a **new cdhash on every rebuild**.
# Every build was therefore a different app to macOS, so a Screen Recording grant
# survived exactly one build and had to be re-approved after each compile.
#
# Signing with a fixed certificate keeps the app's designated requirement
# constant across rebuilds, so the grant persists.
#
# ## What it creates
#
# A dedicated keychain rather than touching your login keychain, because
# authorising `codesign` to use a key non-interactively requires the keychain's
# password — and this way the script owns that password instead of needing
# yours. The keychain holds one self-signed certificate that is worthless
# anywhere else: it is not trusted by anyone, cannot notarize, and cannot
# distribute software.
#
# ## Undo
#
#   security delete-keychain ~/Library/Keychains/curo-release-signing.keychain-db
#   # then set CODE_SIGN_IDENTITY back to "-" in project.pbxproj

set -euo pipefail

IDENTITY="Curo Local Release"
KEYCHAIN="curo-release-signing.keychain"
KEYCHAIN_PATH="$HOME/Library/Keychains/${KEYCHAIN}-db"
# Dev-only, guards a throwaway self-signed cert. Never reuse a real password here.
KEYCHAIN_PASSWORD="curo-local-signing"

echo "==> Setting up '$IDENTITY'"

if security find-certificate -c "$IDENTITY" "$KEYCHAIN_PATH" >/dev/null 2>&1; then
    echo "    Certificate already exists — nothing to do."
    security find-identity -v -p codesigning "$KEYCHAIN_PATH"
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Generating a 10-year self-signed code-signing certificate"
# codeSigning EKU is what makes `security find-identity -p codesigning` list it.
openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" \
    -subj "/CN=$IDENTITY/O=Curo/C=US" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    2>/dev/null

# macOS's Security framework cannot verify the PKCS#12 MAC that OpenSSL 3
# produces by default (it fails with "MAC verification failed"), so the bundle is
# written with the older SHA-1/3DES algorithms Security still understands. This
# only affects the transport format of a throwaway local certificate.
openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -out "$WORK/identity.p12" -passout pass:"$KEYCHAIN_PASSWORD" \
    -name "$IDENTITY" \
    -macalg sha1 -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -legacy \
    2>/dev/null

echo "==> Creating keychain $KEYCHAIN"
security delete-keychain "$KEYCHAIN" 2>/dev/null || true
security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
# No auto-lock: a locked keychain mid-build fails the signature with a confusing error.
security set-keychain-settings "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"

echo "==> Importing the identity"
# -T pre-authorises codesign; the partition list makes that stick without a
# GUI prompt on every build.
security import "$WORK/identity.p12" -k "$KEYCHAIN" \
    -P "$KEYCHAIN_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null

security set-key-partition-list -S apple-tool:,apple:,codesign: \
    -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null 2>&1

echo "==> Adding to the keychain search list"
# Preserve the existing list; replacing it outright would hide the login keychain.
EXISTING=$(security list-keychains -d user | tr -d '"' | tr -d ' ')
# shellcheck disable=SC2086
security list-keychains -d user -s $EXISTING "$KEYCHAIN_PATH"

echo
echo "==> Result"
# Note: no -v. A self-signed certificate is reported as CSSMERR_TP_NOT_TRUSTED
# because it chains to no trusted root, so `-v` ("valid identities only") hides
# it. That status does not prevent signing, and signing is all this is for —
# the certificate is never asked to vouch for anything to anyone else.
security find-identity -p codesigning "$KEYCHAIN_PATH" | sed -n '/Matching identities/,/identities found/p'

echo
echo "The project already sets CODE_SIGN_IDENTITY = \"$IDENTITY\"."
echo "Rebuild, then grant Screen Recording once — it will now survive rebuilds."
