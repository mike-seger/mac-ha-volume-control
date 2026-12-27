# Volume Control (menu bar app)

<img src="docs/menu-dropdown.png" width="352" alt="Volume control menu dropdown">

A menu-bar-only macOS app for controlling Home Assistant media players
(receivers) from a native dropdown: per-receiver volume sliders with speaker
step buttons, a power toggle, and live state updates over Home Assistant's
WebSocket API.

### Menu layout

- **Header** — one line: `volume control` followed by the update time (e.g.
  `· 10:33:19`), or `disconnected` when offline.
- **Receiver rows** — device name, dimmed room/status text, a right-aligned
  power button (`media_player.turn_on` / `turn_off`), and a custom volume
  slider:
  - thin rounded gray track with an accent-blue filled portion from the left
    edge to a white circular thumb (drawn by a custom `VolumeSlider`, since
    `NSSlider` renders untinted inside menu item views)
  - a small speaker icon button (`speaker.fill`) on the left and a
    speaker-with-waves button (`speaker.wave.3.fill`) on the right, which
    step the volume by ∓1
  - snaps to 0.5 steps and sends `media_player.volume_set` on release
  - when a receiver is off, the name, room/status text, speaker buttons,
    power button, and slider thumb are all dimmed to the same disabled gray
    (slider at 40% opacity)
- **Menu items** — `Refresh` (⌘R), `Configuration…` (⌘,),
  and `Quit Volume Control` (⌘Q).

## Open & run

1. Double-click `VolumeControl.xcodeproj` to open it in Xcode (15+ recommended).
2. Select the **VolumeControl** scheme, choose "My Mac" as the run destination.
3. Press **Run** (⌘R). You'll get a speaker icon in the menu bar — click it to
   see the dropdown.
4. Click **Configuration…** and fill in the Home Assistant WebSocket URL,
   a long-lived access token (Home Assistant → Profile → Security →
   Long-lived access tokens), volume max, and the receivers (display name,
   entity ID, room). The dialog opens pre-filled with the current/default
   configuration. Until a token is set, rows show `—` and controls are
   disabled.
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

A menubar widget to control the audio volume of devices through HomeAssistant. 

E.g. a receiver connected through TOSLink whose volume cannot be controlled via the system volume control:

- **WebSocket** — configured in **Configuration…** (defaults to
  `wss://server1.net128.com/lan/ha-01:8124/api/websocket`), authenticated
  with a Home Assistant long-lived access token. The token is stored in the
  macOS Keychain; the URL, volume max, and receiver list are stored in
  `UserDefaults`.
- **State** — `get_states` after auth, then `subscribe_events` for
  `state_changed` so changes made in Home Assistant or any other client show
  up live. A 30-second refresh also reloads the entity/device/area registries
  (`config/*_registry/list`) so rooms reassigned in Home Assistant and
  renamed entities are picked up automatically.
- **Control** — `call_service` for `media_player.volume_set`
  (`volume_level` = UI volume / 100), `media_player.turn_on`, and
  `media_player.turn_off`. The UI volume scale is 0…volume max (default 98,
  configurable) in 0.5 steps. The muted state is shown in the row's status
  text.

## Configuration

Choose **Configuration…** (⌘,) in the menu to open the configuration window:

<img src="docs/configuration-dialog.png" width="560" alt="Volume Control configuration dialog">

It can change:

- **Home Assistant WebSocket URL** — e.g.
  `wss://<your-ha-host>/api/websocket` (must be `ws://` or `wss://`).
- **Long-lived access token** — stored in the macOS Keychain. An admin token
  is needed for automatic room/name discovery via the entity/device/area
  registries; clearing the field removes the stored token.
- **Volume max** — UI slider maximum (`1…100`, default `98`); HA's
  `volume_level` is `0…1` and is mapped as `volume / 100`.
- **Receivers** — add, remove, or edit rows with display name, entity ID
  (`media_player.…`), and fallback room.

At runtime each configured receiver is matched to its current Home Assistant
entity: exact entity ID first, then a `denonavr` entity whose id/name/model
contains the first word of the display name (HEOS entities are ignored), and
finally state/friendly-name matching. The room shown comes from the entity's
or device's area in the area registry, falling back to the configured room.
Saving the dialog reconnects immediately.

Example defaults live in `AppConfig.default` in `Configuration.swift`; the
saved configuration lives in `UserDefaults` under `appConfig`.

## How it's built

- `main.swift` — plain AppKit entry point (`NSApplication`), no SwiftUI
  lifecycle, so it's a pure menu-bar app with no Dock icon
  (`LSUIElement = YES` in `Info.plist`, plus `.accessory` activation policy).
- `AppDelegate.swift` — creates the `NSStatusItem`, builds the `NSMenu`,
  wires the Home Assistant client's device/status callbacks, and refreshes
  states when the menu opens.
- `DeviceRowView.swift` — a custom `NSView` (device name + status + volume
  slider) set as the `view` of an `NSMenuItem`, which is how you get
  non-text, interactive rows inside a normal dropdown menu. Includes the
  custom `VolumeSlider` (accent-blue filled track, white thumb), speaker
  step buttons, and the power button, plus the off/unavailable dimming.
- `Configuration.swift` — `AppConfig`/`ConfigStore` (UserDefaults defaults and
  persistence) and the Configuration window with URL, token, volume max, and
  receiver rows.
- `Device.swift` — the receiver model and parsing of Home Assistant state
  objects.
- `APIClient.swift` — `HomeAssistantClient`: WebSocket auth handshake,
  `get_states`, `state_changed` subscription, entity/device/area registry
  resolution, `call_service`, and reconnect logic.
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
