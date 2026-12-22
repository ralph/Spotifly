#!/bin/bash
# Builds Spotifly for release: release/build.sh <version> <build number> [--unsigned]
#
# Leaves build/release/Spotifly-<version>.zip, signed with Developer ID, notarized and stapled.
# .github/workflows/release.yml runs it; RELEASE.md says how to run it on a Mac instead.
#
# Notarizing needs NOTARY_KEY_FILE (the .p8), NOTARY_KEY_ID and NOTARY_ISSUER_ID. SIGN_IDENTITY
# names the certificate by its SHA-1 when the keychain holds more than one of the name.
# --unsigned leaves out the signature and Apple, to check a build without the secrets.
set -euo pipefail
cd "$(dirname "$0")/.."

version="$1"
build="$2"
signed=true
if [ "${3:-}" = "--unsigned" ]; then signed=false; fi

identity="${SIGN_IDENTITY:-Developer ID Application}"
out="$PWD/build/release"
app="$out/Spotifly.xcarchive/Products/Applications/Spotifly.app"
zip="$out/Spotifly-$version.zip"

fail() {
    echo "error: $*" >&2
    exit 1
}

pack() {
    rm -f "$zip"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
}

if $signed; then
    : "${NOTARY_KEY_FILE:?}" "${NOTARY_KEY_ID:?}" "${NOTARY_ISSUER_ID:?}"
fi

rm -rf "$out"
mkdir -p "$out"

# Xcode's own signing is off. It would want a profile made by hand in the developer portal, or
# the right to make one; the profile Xcode made is here and good until 2044.
xcodebuild archive -quiet \
    -project Spotifly.xcodeproj -scheme Spotifly -configuration Release \
    -destination 'generic/platform=macOS' \
    -archivePath "$out/Spotifly.xcarchive" -derivedDataPath "$out/DerivedData" \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" CODE_SIGNING_ALLOWED=NO

if ! $signed; then
    pack
    echo "Unsigned: $zip"
    exit 0
fi

# What Xcode adds when it signs: the profile, and the two entitlements the profile is matched by.
profile="release/Spotifly.provisionprofile"
security cms -D -i "$profile" > "$out/profile.plist"
team="$(plutil -extract TeamIdentifier.0 raw "$out/profile.plist")"
bundle_id="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
entitlements="$out/Spotifly.entitlements"
sed "s/\$(AppIdentifierPrefix)/$team./" Spotifly/Spotifly.entitlements > "$entitlements"
/usr/libexec/PlistBuddy \
    -c "Add :com.apple.application-identifier string $team.$bundle_id" \
    -c "Add :com.apple.developer.team-identifier string $team" "$entitlements"

cp "$profile" "$app/Contents/embedded.provisionprofile"
codesign --force --options runtime --timestamp \
    --entitlements "$entitlements" --sign "$identity" "$app"
codesign --verify --strict "$app"

# macOS does not start an app whose certificate is missing from its profile, and neither codesign
# nor the notary service says so.
codesign -d --extract-certificates="$out/certificate" "$app" 2> /dev/null
certificate="$(base64 -i "$out/certificate0" | tr -d '\n')"
allowed="$(plutil -extract DeveloperCertificates xml1 -o - "$out/profile.plist" | tr -d ' \t\n')"
[[ "$allowed" == *"<data>$certificate</data>"* ]] || fail "$profile does not name the certificate this was signed with."

pack
notary=(--key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID")
# notarytool also succeeds when Apple's answer is Invalid, so the answer is what counts.
xcrun notarytool submit "$zip" "${notary[@]}" --wait --timeout 30m \
    --output-format json > "$out/notary.json"
status="$(plutil -extract status raw "$out/notary.json")"
if [ "$status" != "Accepted" ]; then
    xcrun notarytool log "$(plutil -extract id raw "$out/notary.json")" "${notary[@]}" || true
    fail "Apple's answer was $status."
fi

# The ticket goes into the app, so the zip is made again around it.
xcrun stapler staple "$app"
pack
spctl --assess --type execute -vv "$app"
echo "Notarized: $zip"
