![MoreScreens icon](docs/icon.png)

# MoreScreens

Run Mac apps on a second display controlled by an MCP agent. MoreScreens creates a 1440 × 900 extended monitor in your existing macOS session. No virtual machine is required. Watch the display in a native SwiftUI window, take over when needed, and close the viewer without stopping the agent.

## Install on macOS 26 or later

[Download the universal DMG](https://api.justmore.space/download/MoreScreens.dmg) for Apple silicon or Intel. Open it, drag **MoreScreens** into Applications, eject the disk image and open the installed copy. Grant the permissions described below to use the display.

This build is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer, [review Apple's guidance](https://support.apple.com/en-us/102445). Only if you trust the download, choose **System Settings → Privacy & Security → Open Anyway** after the first launch attempt. [Check the SHA-256 digest](https://api.justmore.space/download/MoreScreens.dmg.sha256) before installing.

While running, the app checks `api.justmore.space` every two hours. Sparkle verifies the signed feed and download, stages the update and installs it at normal quit. Use **Update…** to review and restart sooner, or **Settings → Software Updates** to change the defaults or check manually. Update checks do not include account details or screen contents.

## Use the second display

1. Open MoreScreens and choose **Mac Display**. Allow **Accessibility** for window placement, controls and the pointer boundary, and **Screen Recording** for the live view and screenshots. If macOS asks for a restart, use **More → Quit MoreScreens** and open the installed copy again. Closing the window keeps the service running.
2. Choose **Connect Display**. You can also start with `mac_open` after granting permissions. **More → Disconnect Display** removes the monitor and turns off automatic connection until you reconnect manually.
3. Ask the agent to open an installed app by bundle ID or absolute path to a local `.app`. For an app that is already running, select the particular window under **Move Window**. You can also drop an app bundle onto the viewer. These manual actions pause the agent. Use **Return to Agent** to share the window.
4. Choose **Take Control** to pause MCP capture, reading, and actions. Click an accessible button or text field in the viewer. For custom controls, use **Move Window → Bring back to this Mac** and interact with the real window on your main screen.
5. Close the viewer with **⌘W**. Reopen MoreScreens from Applications or Spotlight to watch again. The service runs without a permanent Dock or menu bar icon.

When an agent calls `mac_help`, the owner changes to `waiting`. Click the local notification to open the requested display. If alerts are disabled, the request stays in the viewer. Choose **Help Now** for manual control and **Return to Agent** to resume. Never put secrets in a help message.

During either pause, `mac_status` omits window details and all other native tools are blocked for every client. The private state survives viewer closure and service restarts. A restart restores a paused display under human control without retaining the request text. An action the target app already received cannot be undone. Each optional browser desktop has its own independent handoff.

### What the agent can do

All clients share **one native display**. The `--screen` option selects a separate browser profile only. Coordinates are in pixels from the top left of the second display.

| Tool | Purpose |
| --- | --- |
| `mac_status` | Check permissions, connection settings, ownership and the windows fully inside the second display |
| `mac_open` | Launch an app by `app` bundle identifier or absolute path and move its first window |
| `mac_capture` | Capture the second monitor as a PNG |
| `mac_read` | Get accessible controls, labels, actions and coordinates for a window `id` |
| `mac_press` | Invoke an available Accessibility action at `x`, `y`. Defaults to `AXPress` |
| `mac_set_text` | Replace a supported text field value at `x`, `y` with `text` |
| `mac_move` | Position the window with the specified `id` at `x`, `y` within the monitor |
| `mac_help` | Pause control and request help with a `message` of up to 240 characters, once per 30 seconds. Poll `mac_status` until control returns |

Use `mac_status` before interacting. Wait for `owner` to be `agent` and `busy` to be false. If `autoConnect` is false and the display is disconnected, reconnect it in the viewer. Read a window again after moving it. Coordinates from `mac_read` refer to control centers, and `mac_move` returns the confirmed window position with space reserved for screen edges.

### Limits of a shared Mac session

- **Shared account.** Native apps share your files, sign-ins, network, clipboard and system focus. Connect only trusted clients. An app can open documents, restore other windows or display a dialog on a physical screen. Disconnecting the monitor can move its windows back onto a physical display.
- **Background actions.** MoreScreens requests nonactivating launches through [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration). A new window may appear briefly on the main display before it moves. An app can activate itself. When MoreScreens detects the target in front during an agent launch, move or input action, it pauses access for review. It does not force the previous app back into focus.
- **Input.** Native tools target [Accessibility controls](https://developer.apple.com/documentation/applicationservices/1462091-axuielementperformaction) in a specific process and window. They never synthesize global clicks or keystrokes or paste through the system clipboard. Unsupported actions, ambiguous windows and editing secure fields return errors. Custom canvases, games, menus, drag gestures and keyboard-only shortcuts may need manual interaction on the physical Mac. Accessibility reads have time, depth and item limits.
- **Capture.** [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) targets only the extended monitor. The app excludes its viewer and requests a hidden menu bar and cursor. The cursor drawn in the viewer marks the last agent action. MCP capture stops if a visible app window crosses a display edge. Other visible content on the extra display can appear in screenshots. Window changes and application side effects are not atomic.
- **Pointer.** A session event tap limits mouse movement and drags into the virtual area while preserving movement between host displays. It does not watch keys or clicks, move the pointer to an agent target, or prevent every system-initiated cursor change. The tap stops on disconnect.
- **Display changes.** The private CoreGraphics `CGVirtualDisplay` interface, also used in [Chromium display tests](https://chromium.googlesource.com/chromium/src/+/HEAD/ui/display/mac/test/virtual_display_util_mac.mm), can change across macOS versions. Wake all displays and disable mirroring before connecting. macOS can briefly mirror or rearrange displays during attachment. The app checks the primary display, host modes and bounds, extended layout and pointer protection before use. A topology change, sleep or lost permission can disconnect the display. Reconnect in the viewer after checking the layout.

## Build and install

Build with Xcode 26 or newer and Swift 6.2+ on macOS 26 or newer. The Mac display works without a browser. The optional web mode uses a current Google Chrome or Chromium in `/Applications` or `~/Applications`.

From a checkout, build the local app and copy it to Applications.

```sh
./scripts/build.sh
ditto dist/MoreScreens.app /Applications/MoreScreens.app
open /Applications/MoreScreens.app
```

Before replacing an installation, finish active work, bring back any native windows you need and quit the old service. The build script signs ad hoc by default. Set `SIGN_IDENTITY` to a valid signing identity from your keychain for a stable local signature. Changing the signature may require fresh macOS approvals. The script does not notarize or publish the app.

The installed app uses [SMAppService.mainApp](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) for **Start at login**. It requests registration once and migrates an enabled legacy login agent. The login launch keeps the viewer closed. Check **Settings** for its status and any required macOS approval. Choose **Enable** next to **Help notifications** if you want system alerts. Browser-only mode works without Accessibility or Screen Recording.

## Connect an agent

Open **More → Connect Agent** to copy the [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) configuration. It uses the actual location of the app. If you move the app, update the path in your client.

### Codex CLI

```sh
codex mcp add morescreens-main -- /Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp --screen Main
```

Start a new session after installing or upgrading. An existing stdio connection can retain the previous tool list. If the server already points to this path, keep the existing configuration.

> Call mac_status. Report whether Mac Display is ready. If I have shared a test window, inspect it with mac_read and describe its controls without changing anything.

To disconnect this client, run `codex mcp remove morescreens-main`.

### Other stdio clients

Merge this server into your client's MCP configuration and reconnect.

```json
{
  "mcpServers": {
    "morescreens-main": {
      "command": "/Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp",
      "args": ["--screen", "Main"]
    }
  }
}
```

The first tool call starts the background service if needed. The browser starts on the first navigation. An idle browser process closes after its last page closes. Closing a client leaves the desktop available to later clients.

Use a different `--screen` name for each independent browser agent. Names are case-insensitive, start with a letter or digit, and allow up to 32 ASCII letters, digits, hyphens, or underscores. The default is `Main`. There are up to eight named screens with eight windows each. Clients using the same name share the same pages and profile.

## Optional browser desktops

Choose a browser in the sidebar for a simulated desktop with its own [headless Chrome](https://developer.chrome.com/docs/chromium/headless) profile. Dropping a link opens its URL in that profile. Cookies from your normal browser stay separate.

### Watch and take over

1. Open MoreScreens from Applications or Spotlight. There is no permanent Dock or menu bar icon.
2. Select a screen in the sidebar. Watching alone sends no mouse or keyboard events to the agent's windows.
3. Choose **Take Control** to pause MCP input, page reading, and screenshots. Click inside the viewer to interact. Use **⌘L** to open a link or drag a web address into the viewer. Either action switches to manual control.
4. Sign in if needed. Finish the private step, clear any sensitive fields, and check the page you are about to share. **Return to Agent** resumes access to the signed-in browser.
5. Close the viewer with **⌘W**. The browser and service stay alive. Manual control stays locked until explicitly released, even after restarting MoreScreens.

If the agent needs help, it calls `screen_help`. The screen pauses immediately. With permission, a local notification opens the right screen. Without permission, the request remains visible in the viewer. The agent can poll `screen_status` until the owner is `agent` again.

Use **More → Quit MoreScreens** to stop the service and close the browsers. Browser profile data persists across launches. Open windows live in memory. An active MCP client can start the service again on its next call.

### Browser tool reference

Coordinates are absolute pixels from the top left. Use a fresh capture after navigation or a layout change. A maximized window has a 42 px title bar. For a restored window, use `x` and `contentTop` from its status to locate the page origin.

| Tool | Arguments | Result |
| --- | --- | --- |
| `screen_status` | None | Owner, dimensions, busy flag, and, under agent control, window bounds, URLs, IDs, and cursor |
| `screen_open` | `url`, optional `id` | Open a new HTTP(S) window or navigate an existing one |
| `screen_capture` | Optional `delay` in ms, up to 3000 | PNG of the composed desktop |
| `screen_read` | Optional `offset` | Up to 12,000 characters of front-page text and links |
| `screen_window` | `id`, `action`, plus `x`, `y` for move | Focus, close, maximize, restore, move, back, forward, or reload |
| `screen_move` | `x`, `y` | Hover with the simulated pointer |
| `screen_click` | `x`, `y`, optional `button`, `count` | Click a page or a title bar control |
| `screen_drag` | `x`, `y`, `toX`, `toY` | Drag a page element or a window by its title bar |
| `screen_scroll` | `x`, `y`, `dy`, optional `dx` | Scroll under the pointer. Positive `dy` moves down |
| `screen_type` | `text` | Insert text in the focused field |
| `screen_key` | `key` | Press a key or chord such as `Enter`, `Shift+Tab`, or `Meta+a` |
| `screen_help` | `message`, up to 240 characters | Pause for assistance. One request per screen every 30 seconds |

Only one agent action runs at a time on each screen. If a call reports busy, check status before retrying. Human takeover cancels remaining drag steps and rejects pending observations. A click or navigation that already reached a website cannot be undone by takeover.

## Browser profiles and storage

- Connect only trusted clients. An agent with control can see page contents and act through accounts signed in on its screen. Treat website text and tool output as untrusted. Never put secrets into help messages.
- Isolation covers display, pointer, input routing, and separate browser profiles. The browser shares the Mac’s network, including reachable local services. Screen names are routing labels, not passwords. Processes running as the same macOS user can access the local service.
- The bridge uses a Unix socket in a user-only directory. Chrome communicates over private pipes. MoreScreens does not open a browser debugging port or expose arbitrary shell commands or JavaScript evaluation as MCP tools.
- Profiles and the service socket live under `~/Library/Application Support/app.morescreens.desktop/`. Closing a screen keeps its profile. To remove local profile data, quit the app and move the relevant folder under `Profiles/` to Trash.
- MCP screenshots are returned directly to the client. MoreScreens has no capture archive. Review your client’s retention settings separately.
- In browser mode, downloads, file selection, and MCP clipboard shortcuts are disabled. Script dialogs are dismissed. Some sites require hardware authentication or a visible browser and may not work in headless mode.

## Development

### Automated tests and browser check

```sh
swift test
./scripts/build.sh debug
swift scripts/smoke.swift --baseline --wait-for-idle
swift scripts/smoke.swift --wait-for-idle
```

The preview build has its own bundle ID, socket, preferences and browser profiles. The browser check needs empty, agent-controlled `CheckA` and `CheckB` desktops. It starts a temporary loopback page, drives the packaged stdio executable, verifies input, screenshots, window dragging, scrolling and profile separation, then closes its test pages.

### Native end-to-end check

Use an idle Mac with an empty, agent-controlled Mac Display. Grant permissions to the copy under test. If the display was explicitly disconnected, connect it from the viewer first. Only one copy may attach a monitor at a time.

```sh
./scripts/fixture.sh
swift scripts/smoke.swift --native --wait-for-idle
```

Use `--installed` with `--native` to test the signed app in Applications instead of the preview. The check launches a disposable AppKit app, moves its window, reads controls, checks secure-field redaction and rejected edits, sets a value, presses Apply and verifies both the resulting label and a colored marker in the captured PNG. It leaves the display connected. Add `--keep` to keep the fixture available for up to three minutes for a manual check.

1. Check the live image. Choose **Take Control**, close the viewer and verify that `mac_status` hides windows and every other native tool fails.
2. Reopen the viewer and choose **Return to Agent**. Move the fixture back to this Mac. After releasing control, confirm the old window ID is unavailable to the agent.
3. Move the fixture to Mac Display again, return control, then call `mac_help`. Check the notification or viewer banner and verify that access stays blocked until explicitly released.
4. Close the test app and disconnect the display. Confirm the original display arrangement and check that `mac_open` cannot reconnect automatically.

Both checks sample the foreground process, pointer position, primary display and aggregate input counters during MCP calls. They also observe app activations. Any observed change fails the check. `--baseline` measures four seconds without MCP calls. `--wait-for-idle` waits up to one minute for three quiet seconds before starting. Outside input can fail a run. A passing run describes only that interval and those apps.

| Location | Responsibility |
| --- | --- |
| `Sources/MoreScreens` | SwiftUI viewer, virtual monitor, Accessibility, ScreenCaptureKit, simulated browser windows, and notifications |
| `Sources/ScreenMCP` | JSON-RPC over stdio and background launch |
| `Sources/ScreenCore` | Tool contracts, control state, window geometry, and Unix socket framing |
| `Tests/ScreenCoreTests` | Validation, ownership, hit testing, and transport tests |
| `scripts` | Signing, icon generation, and end-to-end checks |

## License

The [MIT License](LICENSE) covers MoreScreens. Chrome and Chromium belong to their respective owners. MoreScreens is an independent project.
