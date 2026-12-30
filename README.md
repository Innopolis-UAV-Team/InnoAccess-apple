# InnoAccess for iPhone and Mac

The managed client of [wg-portal](https://github.com/Innopolis-UAV-Team/ha-wg-portal): node failover, exits, AmneziaWG and
WebSocket over TLS where WireGuard is blocked. A fork of
[amneziawg-apple](https://github.com/amnezia-vpn/amneziawg-apple) (remote `upstream`), itself a fork of
[wireguard-apple](https://git.zx2c4.com/wireguard-apple), with wg-portal's `pkg/wgpclient` inside.

**Work in progress**: it builds, but has not run on a real device yet. Design and decisions: `docs/design/apple.md` in wg-portal.
iOS 15 or later, macOS 13 or later.

## What differs from upstream

- `Sources/WireGuardKitGo/api-managed.go`: the managed tunnel on the Go side; `ManagedTunnel.swift` in the network extension
  is its counterpart. The tunnel itself is in wg-portal, `pkg/wgpclient/apple`.
- `TunnelConfiguration` keeps the `# wgp-` lines of a portal config. A config without them is a plain WireGuard or AmneziaWG
  tunnel, as upstream. Importing such a config asks for the portal's address and makes it managed; an empty address leaves it
  plain. The app itself asks the portal for its key, over HTTPS only.
- No Xray library: no Swift code used it.
- Name, icons and bundle ids.

## Building

Needs Xcode and Go (the version in `Sources/WireGuardKitGo/go.mod`). Without signing, as `.github/workflows/build.yml` does it:

```
xcodebuild -target WireGuardiOS -configuration Release CODE_SIGNING_ALLOWED=NO
xcodebuild -target WireGuardmacOS -configuration Release CODE_SIGNING_ALLOWED=NO
```

To run it on a device, write `DEVELOPMENT_TEAM = <your Team ID>` into `Sources/WireGuardApp/Config/Local.xcconfig` and build in
Xcode. The iOS Simulator cannot run VPN extensions: it shows the app with
example tunnels, and `Tests/launch.sh` checks there that the app launches.

`Tests/ManagedTunnel/run.sh` runs the managed tunnel on a real utun interface of a Mac, without the system's part.

To take another version of the core: `go get` it in `Sources/WireGuardKitGo` (the `replace` line in `go.mod`), then
`go mod tidy`.

## Releases

A tag `vX.Y.Z`, the `VERSION_NAME` of `Sources/WireGuardApp/Config/Version.xcconfig`, builds both apps and attaches them to a
GitHub pre-release. They are **unsigned**, so no iPhone or Mac runs them as they are: whoever has an Apple developer account
signs them, or builds the tag in Xcode with their Team ID.

## License

MIT, see [COPYING](COPYING).
