# Volume Control (menu bar app)

<img src="docs/menu-dropdown.png" width="352" alt="Volume control menu dropdown">

A menu-bar-only macOS app that reproduces the dashboard from
`server1.net128.com/autohome/dashboards/volume.html` as a native dropdown,
with a volume slider for each receiver.

## Open & run

1. Double-click `VolumeControl.xcodeproj` to open it in Xcode (15+ recommended).
2. Select the **VolumeControl** scheme, choose "My Mac" as the run destination.
3. Press **Run** (⌘R). You'll get a speaker icon in the menu bar — click it to
   see the dropdown.
4. Click **Set Token…** and paste a Home Assistant long-lived access token
   (Home Assistant → Profile → Security → Long-lived access tokens). Until a
   token is set, rows show `—` and controls are disabled.
5. Xcode will ask you to pick a signing team the first time — any free
   Apple ID team works for local/personal use.

## Build & run from the command line (no IDE)

### With full Xcode installed (`xcodebuild`)

```bash
xcodebuild -project VolumeControl.xcodeproj -scheme VolumeControl \
  -configuration Release -derivedDataPath build \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" DEVELOPMENT_TEAM="" build
open build/Build/Products/Release/VolumeControl.app
```

If `xcodebuild` reports that it requires Xcode but the active developer
directory is a Command Line Tools instance, point it at Xcode once:

```bash
sudo xcode-select -s /Applications/Xcode.app
```

### With only Command Line Tools (`swiftc`, no Xcode needed)

```bash
mkdir -p build/VolumeControl.app/Contents/MacOS build/VolumeControl.app/Contents/Resources
swiftc -O -framework Cocoa -framework Security VolumeControl/*.swift \
  -o build/VolumeControl.app/Contents/MacOS/VolumeControl
cp VolumeControl/AppIcon.icns build/VolumeControl.app/Contents/Resources/

# Info.plist uses $(VARIABLE) placeholders normally expanded by Xcode
sed -e 's/$(EXECUTABLE_NAME)/VolumeControl/g' \
    -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/com.example.VolumeControl/g' \
    -e 's/$(PRODUCT_NAME)/VolumeControl/g' \
    -e 's/$(MACOSX_DEPLOYMENT_TARGET)/12.0/g' \
    VolumeControl/Info.plist > build/VolumeControl.app/Contents/Info.plist

codesign --force --sign - build/VolumeControl.app
open build/VolumeControl.app
```

Notes on the CLI builds:

- Running the binary directly
  (`./build/VolumeControl.app/Contents/MacOS/VolumeControl`) keeps it in the
  foreground in Terminal, which is handy for seeing logs; Ctrl-C stops it.
  When launched with `open`, stop it with `kill $(pgrep VolumeControl)`.
- The `swiftc` + ad-hoc `codesign` build skips the sandbox entitlements in
  `VolumeControl.entitlements`, which is desirable without a real signing
  team: unsandboxed, both network and Keychain access work normally.
- `main.swift` sets the `.accessory` activation policy, so the app runs as a
  menu-bar-only app (speaker icon, no Dock icon) even from a bare executable.

## How it talks to Home Assistant

The app speaks the same API the working web dashboard
(`https://server1.net128.com/autohome/dashboards/volume.html`) uses — it
does not scrape or embed the page:

- **WebSocket** — `wss://server1.net128.com/lan/ha-01:8124/api/websocket`,
  authenticated with a Home Assistant long-lived access token (the same
  token the web page keeps in `localStorage`). Paste it with **Set Token…**;
  it's stored in the macOS Keychain.
- **State** — `get_states` after auth, then `subscribe_events` for
  `state_changed` so changes made in Home Assistant or the web page show up
  live. A 30-second refresh also reloads the entity/device/area registries
  (`config/*_registry/list`) so rooms reassigned in Home Assistant and
  renamed entities are picked up automatically.
- **Control** — `call_service` for `media_player.volume_set`
  (`volume_level` 0…0.98), `media_player.turn_on`, and
  `media_player.turn_off`. Volume is 0…98 in 0.5 steps, like the web page's
  slider. The muted state is shown in the row's status text.

What to edit if your setup changes:

- **`Device.swift`** — the `receivers` list defines the two display names
  (`marantz nr-1509`, `denon avr-x1400h`) and fallback entity IDs/rooms. At
  runtime each receiver is matched to its current Home Assistant entity
  (preferring `denonavr` entities whose id/name/model contains the first
  word of the display name), and its room comes from the entity/device area
  in the area registry — so renaming an entity or moving a device to another
  room needs no code change. Update the list only if you add or replace a
  receiver entirely.
- **`APIClient.swift`** — `HomeAssistantClient.websocketURL` if Home
  Assistant is reached on a different host or path.

## How it's built

- `main.swift` — plain AppKit entry point (`NSApplication`), no SwiftUI
  lifecycle, so it's a pure menu-bar app with no Dock icon
  (`LSUIElement = YES` in `Info.plist`, plus `.accessory` activation policy).
- `AppDelegate.swift` — creates the `NSStatusItem`, builds the `NSMenu`,
  wires the Home Assistant client's device/status callbacks, and refreshes
  states when the menu opens.
- `DeviceRowView.swift` — a custom `NSView` (device name + status + volume
  slider) set as the `view` of an `NSMenuItem`, which is how you get
  non-text, interactive rows inside a normal dropdown menu.
- `Device.swift` — the receiver model, the configured receiver list, and
  parsing of Home Assistant state objects.
- `APIClient.swift` — `HomeAssistantClient`: WebSocket auth handshake,
  `get_states`, `state_changed` subscription, `call_service`, and
  reconnect logic.
- `KeychainStore.swift` — tiny wrapper for storing the access token securely.

## Notes

- The app requests the `com.apple.security.network.client` sandbox
  entitlement (see `VolumeControl.entitlements`) so it can make outgoing
  HTTPS/WSS connections while sandboxed.
- If your Home Assistant endpoint uses a self-signed certificate, you'll
  need to add an `NSAppTransportSecurity` exception domain to `Info.plist`,
  or handle the URLSession challenge in `APIClient.swift`.
- "Launch at Login" isn't wired up yet. On macOS 13+ the cleanest way is
  `SMAppService.mainApp.register()` from `ServiceManagement`, called once
  from `applicationDidFinishLaunching` guarded behind a user preference.
