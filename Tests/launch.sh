#!/bin/sh
# Builds the iPhone app for the Simulator, launches it with its example tunnels, and fails if it does not stay up.
# Leaves a picture of the screen in launch.png.
set -eu
cd "$(dirname "$0")/.."
xcodebuild -target WireGuardiOS -configuration Debug -sdk iphonesimulator ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
app=build/Debug-iphonesimulator/InnoAccess.app
id=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
phone=$(xcrun simctl list devices available | sed -nE 's/^ *iPhone [^(]*\(([0-9A-F-]{36})\).*/\1/p' | head -1)
xcrun simctl bootstatus "$phone" -b
xcrun simctl install "$phone" "$app"
pid=$(xcrun simctl launch "$phone" "$id" | sed 's/.*: //')
sleep 10
xcrun simctl io "$phone" screenshot launch.png
if ! kill -0 "$pid"; then # the Simulator's apps are processes of the Mac
	xcrun simctl spawn "$phone" log show --last 10m --style compact --predicate 'process == "InnoAccess"' | tail -40
	echo "The app did not stay up." >&2
	exit 1
fi
