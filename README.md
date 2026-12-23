![MoreScreens icon](docs/icon.png)

# MoreScreens

Give an MCP agent a browser desktop of its own on macOS. An agent can test a local web app, follow a link, fill in a form, or compare two pages while you keep using your Mac. Open MoreScreens to watch, take control for a private step, then hand the desktop back.

**What runs here** — A native SwiftUI viewer and a local [MCP stdio server](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) control a 1440 × 900 simulated desktop. Each named screen has a dedicated [headless Chrome](https://developer.chrome.com/docs/chromium/headless) or Chromium profile. The user’s normal browser profile is never imported.

**Scope** — Screens host websites and browser-based apps, including localhost. MoreScreens does not create a system display, import native Mac windows, or start a virtual machine. Dropping a link opens its URL in the screen’s profile. The original window, cookies, and unsaved form state stay where they are.

## Build and install

You need macOS 26 or newer, Xcode 26 or newer with Swift 6.2+, and a current Google Chrome or Chromium in `/Applications` or `~/Applications`. No browser extension, API key, or external Swift package is required.

From a checkout, build the local app and copy it to Applications.

```sh
./scripts/build.sh
ditto dist/MoreScreens.app /Applications/MoreScreens.app
open /Applications/MoreScreens.app
```

Quit a previous installation before replacing it. The build script signs locally by default. To use a signing identity from your keychain, set `SIGN_IDENTITY` before building. The script does not notarize or publish the app.

The installed app requests **Start at login** once. Check **Settings** for its status and any required macOS approval. Choose **Enable** next to **Help notifications** if you want system alerts. No Screen Recording, Accessibility, or Input Monitoring permission is needed by MoreScreens.

## Connect an agent

Open **Connect Agent** to copy configuration for the selected screen. It uses the actual location of the app. If you move the app, update the path in your client.

### Codex CLI

```sh
codex mcp add morescreens-main -- /Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp --screen Main
```

Start a new session and try this request.

> Open https://example.com on Main. Take a screenshot, read the page heading, and leave the window open for me.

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

The first tool call starts the background service if needed. The browser starts on the first navigation. Closing a client leaves the desktop available to later clients.

Use a different `--screen` name for each independent agent. Names are case-insensitive, start with a letter or digit, and allow up to 32 ASCII letters, digits, hyphens, or underscores. The default is `Main`. There are up to eight named screens with eight windows each. Clients using the same name share the same pages and profile.

## Watch and take over

1. Open MoreScreens from Applications or Spotlight. There is no permanent Dock or menu bar icon.
2. Select a screen in the sidebar. Watching alone sends no mouse or keyboard events to the agent's windows.
3. Choose **Take Control** to pause MCP input, page reading, and screenshots. Click inside the viewer to interact. Use **⌘L** to open a link or drag a web address into the viewer. Either action switches to manual control.
4. Sign in if needed. Finish the private step, clear any sensitive fields, and check the page you are about to share. **Return to Agent** resumes access to the signed-in browser.
5. Close the viewer with **⌘W**. The browser and service stay alive. Manual control stays locked until explicitly released, even after restarting MoreScreens.

If the agent needs help, it calls `screen_help`. The screen pauses immediately. With permission, a local notification opens the right screen. Without permission, the request remains visible in the viewer. The agent can poll `screen_status` until the owner is `agent` again.

Use **More → Quit MoreScreens** to stop the service and close the browsers. Browser profile data persists across launches. Open windows live in memory. An active MCP client can start the service again on its next call.

## Tool reference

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

## Trust and storage

- Connect only trusted clients. An agent with control can see page contents and act through accounts signed in on its screen. Treat website text and tool output as untrusted. Never put secrets into help messages.
- Isolation covers display, pointer, input routing, and separate browser profiles. The browser shares the Mac’s network, including reachable local services. Screen names are routing labels, not passwords. Processes running as the same macOS user can access the local service.
- The bridge uses a Unix socket in a user-only directory. Chrome communicates over private pipes. MoreScreens does not open a browser debugging port or expose arbitrary shell commands or JavaScript evaluation as MCP tools.
- Profiles and the service socket live under `~/Library/Application Support/app.morescreens.desktop/`. Closing a screen keeps its profile. To remove local profile data, quit the app and move the relevant folder under `Profiles/` to Trash.
- MCP screenshots are returned directly to the client. MoreScreens has no capture archive. Review your client’s retention settings separately.
- Downloads, file selection, and MCP clipboard shortcuts are disabled. Script dialogs are dismissed. Some sites require hardware authentication or a visible browser and may not work in headless mode.

## Development

```sh
swift test
./scripts/build.sh debug
swift scripts/smoke.swift
```

The debug app uses an independent bundle ID, socket, preferences, and browser profiles. The smoke test needs empty, agent-controlled `CheckA` and `CheckB` screens in that build. It starts a temporary loopback web page, talks to the packaged stdio executable, verifies input and screenshots, exercises window dragging and scrolling, checks that storage is shared only within a screen, then closes the test windows. It prints foreground and pointer comparisons for the test interval.

| Location | Responsibility |
| --- | --- |
| `Sources/MoreScreens` | SwiftUI viewer, simulated windows, Chrome pipes, notifications, and background lifecycle |
| `Sources/ScreenMCP` | JSON-RPC over stdio and background launch |
| `Sources/ScreenCore` | Tool contracts, control state, window geometry, and Unix socket framing |
| `Tests/ScreenCoreTests` | Validation, ownership, hit testing, and transport tests |
| `scripts` | Signing, icon generation, and end-to-end checks |
