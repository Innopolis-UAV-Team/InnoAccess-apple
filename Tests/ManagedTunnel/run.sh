#!/bin/sh
# Builds the Go library for this Mac and runs main.swift with it. Needs sudo for the interface.
set -eu
cd "$(dirname "$0")/../.."
out=$(mktemp -d)
export MACOSX_DEPLOYMENT_TARGET=13.0
make -C Sources/WireGuardKitGo ARCHS="$(uname -m)" DESTDIR="$out" BUILDDIR="$out/go"
for f in key x25519; do clang -c -O2 "Sources/WireGuardKitC/$f.c" -o "$out/$f.o"; done
swiftc -g -swift-version 5 -target "$(uname -m)-apple-macos13.0" -o "$out/test" \
	-import-objc-header Sources/WireGuardNetworkExtension/WireGuardNetworkExtension-Bridging-Header.h \
	-I Sources/Shared/Logging -I Sources/WireGuardKitC -I Sources/WireGuardKitGo \
	Tests/ManagedTunnel/main.swift Sources/WireGuardNetworkExtension/ManagedTunnel.swift Sources/WireGuardKit/*.swift \
	Sources/Shared/Model/TunnelConfiguration+WgQuickConfig.swift Sources/Shared/Model/String+ArrayConversion.swift \
	Sources/Shared/Model/ManagedMessage.swift Sources/WireGuardApp/Tunnel/ManagedStatus.swift \
	Sources/WireGuardApp/LocalizationHelper.swift \
	"$out/key.o" "$out/x25519.o" -L "$out" -lwg-go -lresolv -framework NetworkExtension
sudo "$out/test" && exit
code=$?
if [ $code -gt 128 ]; then # a crash: where?
	sudo lldb --batch -o 'process handle SIGURG -s false -n false -p true' -o run -k 'thread backtrace all' -k quit "$out/test"
fi
exit $code
