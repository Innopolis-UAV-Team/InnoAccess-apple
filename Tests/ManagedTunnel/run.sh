#!/bin/sh
# Runs main.swift on a Mac; $1 is the directory with libwg-go.a, e.g. build/Release. Needs sudo for the interface.
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
for f in key x25519; do clang -c -O2 "Sources/WireGuardKitC/$f.c" -o "$out/$f.o"; done
swiftc -swift-version 5 -target "$(uname -m)-apple-macos13.0" -o "$out/test" \
	-import-objc-header Sources/WireGuardNetworkExtension/WireGuardNetworkExtension-Bridging-Header.h \
	-I Sources/Shared/Logging -I Sources/WireGuardKitC \
	Tests/ManagedTunnel/main.swift Sources/WireGuardNetworkExtension/ManagedTunnel.swift Sources/WireGuardKit/*.swift \
	Sources/Shared/Model/TunnelConfiguration+WgQuickConfig.swift Sources/Shared/Model/String+ArrayConversion.swift \
	"$out/key.o" "$out/x25519.o" "$1/libwg-go.a" -lresolv -framework NetworkExtension
sudo "$out/test"
