#!/bin/bash
# Builds the app signed for App Store Connect. With "upload" it also sends it to TestFlight.
# Run from the Mac: ios/release.sh [upload]
# It needs the Apple account signed in to Xcode, the team in App/Local.xcconfig, and an app
# record on App Store Connect. Every upload needs a new CURRENT_PROJECT_VERSION in project.yml.
set -euo pipefail
cd "$(dirname "$0")/App"
team=$(sed -n 's/^DEVELOPMENT_TEAM *= *\([A-Z0-9]*\).*/\1/p' Local.xcconfig)
[ -n "$team" ] || { echo "no DEVELOPMENT_TEAM in Local.xcconfig" >&2; exit 1; }
out=build/release
archive=$out/Porchlight.xcarchive
rm -rf "$out"
mkdir -p "$out"

run() {
	log=$1
	shift
	"$@" >"$log" 2>&1 || { grep -E "error:" "$log" | sort -u >&2; echo "failed, see ios/App/$log" >&2; exit 1; }
}

xcodegen generate --quiet
# Not signed yet: a development signature would need a phone registered on the account.
run $out/archive.log xcodebuild archive -packageAuthorizationProvider netrc -project Porchlight.xcodeproj -scheme Porchlight -configuration Release \
	-destination 'generic/platform=iOS' -derivedDataPath build -archivePath "$archive" CODE_SIGNING_ALLOWED=NO

# The export signs again with the entitlements it finds here.
cat >"$out/archive.entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>application-identifier</key><string>$team.app.porchlightmap.mobile</string>
<key>com.apple.developer.team-identifier</key><string>$team</string>
<key>keychain-access-groups</key><array><string>$team.app.porchlightmap.shared</string></array>
<key>aps-environment</key><string>production</string>
</dict></plist>
PLIST
codesign --force --sign - --entitlements "$out/archive.entitlements" "$archive/Products/Applications/Porchlight.app"
plutil -replace ApplicationProperties.Team -string "$team" "$archive/Info.plist"

export_as() {
	cat >"$out/$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>$1</string>
<key>signingStyle</key><string>automatic</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>teamID</key><string>$team</string>
</dict></plist>
PLIST
	run "$out/$1.log" xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$out/$1.plist" \
		-exportPath "$out/$1" -allowProvisioningUpdates
}

export_as export
# Without this permission the app installs and works, but no request ever reaches it.
unzip -q "$out/export/Porchlight.ipa" -d "$out/check"
codesign -d --entitlements - --xml "$out/check/Payload/Porchlight.app" 2>/dev/null >"$out/signed.plist"
[ "$(plutil -extract aps-environment raw "$out/signed.plist" 2>/dev/null)" = production ] ||
	{ echo "the signed app cannot receive notifications: is Push Notifications on for the App ID?" >&2; exit 1; }
echo "ready: ios/App/$out/export/Porchlight.ipa"
if [ "${1:-}" = upload ]; then
	export_as upload
	echo "uploaded: Apple needs a few minutes to process it"
fi
