![MoreScreens icon](docs/icon.png)

# MoreScreens

MoreScreens lets agents use native Mac apps in up to eight 1440 × 900 workspaces in your existing macOS session. By default, one extended virtual monitor holds all eight workspaces. Each has a stable display number, live preview and control state.

## Install on macOS 26 or later

[Download the universal DMG](https://api.justmore.space/download/MoreScreens.dmg) for Apple silicon or Intel. Open it, drag **MoreScreens** into Applications, eject the disk image and open the installed copy. Grant the permissions described below to use the display.

This build is ad hoc signed and has no Apple notarization. If macOS cannot verify the developer, [review Apple's guidance](https://support.apple.com/en-us/102445). Only if you trust the download, choose **System Settings → Privacy & Security → Open Anyway** after the first launch attempt. [Check the SHA-256 digest](https://api.justmore.space/download/MoreScreens.dmg.sha256) before installing.

While running, the app checks `api.justmore.space` every two hours. Sparkle verifies the signed feed and download, stages the update and installs it at normal quit. Use **Update…** to review and restart sooner, or **Settings → Software Updates** to change the defaults or check manually. Update checks do not include account details or screen contents.

## Use the displays

1. Open MoreScreens. Allow **Accessibility** for window placement, controls and pointer protection, and **Screen Recording** for previews and screenshots. If macOS requests a restart, use **More → Quit MoreScreens** and reopen the installed app.
2. Choose **Copy Agent Prompt** and paste the prompt to your agent. It connects itself and tells you what is left to do. Choose **Connect Display** when you are ready for a display change. macOS can briefly refresh or resize the main screen when connecting or removing a virtual monitor.
3. Choose **+** for each additional workspace. In the default **One shared monitor** layout, adding workspaces leaves the monitor count, resolution and positions unchanged.
4. Choose **All Displays** for a live grid. Select a preview to focus that display in the viewer, or use **Switch Display**. Closing the viewer with **⌘W** keeps the monitor connected.
5. To share an existing window, choose **Move Window** on the target display. You can also choose **Open App** on an empty display or drop a local `.app` onto the viewer. These actions pause the agent on the selected display. Choose **Return to Agent** to resume.
6. **Take Control** pauses access to the selected display. Click an accessible button or text field in the viewer. In Electron apps such as Obsidian, the first click can take a couple of seconds while the app exposes its controls. To use the physical mouse and keyboard directly, choose **Move Window → Bring back to this Mac**.
7. Move windows out of a workspace before choosing **More → Disconnect Display N**. The shared monitor stays connected until you disconnect the last workspace or quit MoreScreens. Use **⌘W** between tasks to avoid reconnecting.

### Display layout

Choose **More → Settings → Display layout** while disconnected.

- **One shared monitor** requires a manual first connection. The app starts the virtual monitor at the main display’s logical dimensions. It checks the original physical display modes, bounds and primary ID and verifies that mirroring is off before expanding the virtual monitor to 5760 × 1800 in the upper-right corner. Each display number maps to a fixed rectangle in a four-by-two grid. Closing one workspace leaves the others in place. macOS treats the grid as one monitor. Avoid full-screen windows and keep dialogs within their workspace.
- **Separate monitors** creates a macOS monitor per display, subject to your Mac’s limits. Each connection can briefly change the physical display. Monitors use the upper-right, upper-left, lower-right and lower-left corners, then extend the same diagonals. In this layout, if automatic connection is enabled and no MoreScreens monitors are attached, `mac_open` can connect Display 1. Disconnecting Display 1 disables automatic connection until you connect it manually.

When an agent calls `mac_help`, the owner changes to `waiting`. Click the local notification to open the requested display. If alerts are disabled, the request stays in the viewer. Choose **Help Now** for manual control and **Return to Agent** to resume. Never put secrets in a help message.

During either pause, `mac_status` omits window details and all other native tools are blocked for every client on that display. The other displays remain independent. The private state survives viewer closure and service restarts. A restart restores a paused display under human control without retaining the request text. An action the target app already received cannot be undone.

### What the agent can do

Every tool accepts an optional integer `display` from 1 to 8. Omitting it targets Display 1, regardless of which preview is selected. Read `connectedDisplays` from `mac_status`, then use the same number throughout a task. For example, call `mac_status` with `{"display":2}`, then `mac_open` with `{"display":2,"app":"com.apple.calculator"}` if Display 2 is connected. The `displayLayout` field is `shared` or `separate`. Coordinates start at the top left of the selected workspace. Each workspace has its own ownership, current action and help request.

| Tool | Purpose |
| --- | --- |
| `mac_status` | Check permissions, connection settings, ownership and the windows fully inside the selected display |
| `mac_open` | Launch an app by `app` bundle identifier or absolute path and move its first window |
| `mac_capture` | Capture the selected workspace as a PNG |
| `mac_read` | Get accessible controls, labels, actions and coordinates for a window `id` |
| `mac_press` | Invoke an available Accessibility action at `x`, `y`. Defaults to `AXPress` |
| `mac_set_text` | Replace a supported text field value at `x`, `y` with `text` |
| `mac_move` | Position the window with the specified `id` at `x`, `y` within the workspace |
| `mac_help` | Pause control and request help with a `message` of up to 240 characters, once per 30 seconds. Poll `mac_status` until control returns |

Use `mac_status` before interacting. Wait for `owner` to be `agent` and both `busy` and `configuring` to be false. If `autoConnect` is false and the display is disconnected, reconnect it in the viewer. Read a window again after moving it. Coordinates from `mac_read` refer to control centers, and `mac_move` returns the confirmed window position with space reserved for screen edges.

### Limits of a shared Mac session

- **Shared account.** Native apps share your files, sign-ins, network, clipboard and system focus. Connect only trusted clients. An app can open documents, restore other windows or display a dialog on a physical screen. Disconnecting the monitor can move its windows back onto a physical display.
- **Background actions.** MoreScreens requests nonactivating launches through [NSWorkspace](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration). A new window may appear briefly on the main display before it moves. An app can activate itself. When MoreScreens detects the target in front during an agent launch, move or input action, it pauses access for review. It does not force the previous app back into focus.
- **Input.** Native tools target [Accessibility controls](https://developer.apple.com/documentation/applicationservices/1462091-axuielementperformaction) in a specific process and window. They never synthesize global clicks or keystrokes or paste through the system clipboard. Unsupported actions, ambiguous windows and editing secure fields return errors. Custom canvases, games, menus, drag gestures and keyboard-only shortcuts may need manual interaction on the physical Mac. Accessibility reads have time, depth and item limits.
- **Capture.** [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) samples the selected workspace’s rectangle on the virtual monitor. The app excludes its viewer and requests a hidden menu bar and cursor. The cursor drawn in the viewer marks the last agent action. MCP capture stops if a visible app window crosses a display edge. Other visible content inside the workspace can appear in screenshots. A shared monitor provides no OS-level isolation between workspaces. Window changes and application side effects are not atomic.
- **Pointer.** A session event tap returns mouse movements and drags from any managed display to the last physical position, inset near screen edges. It discards clicks and scrolling aimed at a virtual display. A separate 60 Hz check handles cursor moves without mouse events. Movement between physical screens is unaffected. The guard stops when the last monitor disconnects. It does not capture keystrokes or record input. System timing can affect how quickly a cursor is returned.
- **Display changes.** The private CoreGraphics `CGVirtualDisplay` interface can change across macOS versions. Wake all displays and disable mirroring before connecting. macOS can briefly mirror or rearrange displays during attachment. The app checks the primary display, host modes and bounds, extended layout and pointer protection before use. A topology change, sleep or lost permission can disconnect the display. Reconnect in the viewer after checking the layout.

## Build and install

Build with Xcode 26 or newer and Swift 6.2+ on macOS 26 or newer.

From a checkout, build the local app and copy it to Applications.

```sh
./scripts/build.sh
ditto dist/MoreScreens.app /Applications/MoreScreens.app
open /Applications/MoreScreens.app
```

Before replacing an installation, finish active work, bring back any native windows you need and quit the old service. The build script signs ad hoc by default. Set `SIGN_IDENTITY` to a valid signing identity from your keychain for a stable local signature. Changing the signature may require fresh macOS approvals. The script does not notarize or publish the app.

The installed app uses [SMAppService.mainApp](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) for **Start at login**. It requests registration once and migrates an enabled legacy login agent. The login launch keeps the viewer closed. Check **Settings** for its status and any required macOS approval. Choose **Enable** next to **Help notifications** if you want system alerts.

## Connect an agent

Choose **Copy Agent Prompt** in the toolbar or the **More** menu and paste it to an agent you trust on this Mac. The prompt contains the exact path of your copy and instructions for Codex, Claude Code, Gemini CLI, Antigravity, VS Code, Cursor, Claude Desktop and other clients. The agent checks MoreScreens, adds the [MCP stdio](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) server to its own user configuration and lists the steps that only you can do. Then start a new session.

The prompt asks for the display you are viewing. If you move the app, copy the prompt again. To set up a client yourself, use the sections below.

### Codex CLI

```sh
codex mcp add morescreens-main -- /Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp
```

Start a new session after installing or upgrading. An existing stdio connection can retain the previous tool list. Existing clients using the old `--screen Main` arguments still work. New configurations need only the helper path.

> Call mac_status. Report whether Mac Display is ready. If I have shared a test window, inspect it with mac_read and describe its controls without changing anything.

To disconnect this client, run `codex mcp remove morescreens-main`.

### Claude Code

```sh
claude mcp add --scope user morescreens-main -- /Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp
```

### Other stdio clients

Merge this server into your client's MCP configuration and reconnect.

```json
{
  "mcpServers": {
    "morescreens-main": {
      "command": "/Applications/MoreScreens.app/Contents/Helpers/morescreens-mcp"
    }
  }
}
```

The first tool call starts the background service if needed. Each display accepts one action at a time. Closing a client leaves the monitors available to later clients.

## Development

### Automated and end-to-end checks

Run `swift test` for display placement, pointer handling, MCP validation and handoff checks without modifying your desktop. The end-to-end steps below can change your Mac’s display configuration.

Use an idle Mac with an empty, agent-controlled display. Grant permissions to the copy under test. Connect the test display in the viewer first. Only one copy may attach a monitor at a time.

```sh
swift test
./scripts/build.sh debug
./scripts/fixture.sh
swift scripts/smoke.swift --baseline --wait-for-idle
swift scripts/smoke.swift --wait-for-idle
```

The preview has its own bundle ID, socket and preferences. Add `--installed` to test the signed app in Applications. The check verifies the eight MCP tools, launches a disposable AppKit app, moves its window, reads controls, checks secure-field redaction and rejected edits, sets a value, presses Apply and verifies both the resulting label and a colored marker in the captured PNG. It leaves the display connected. Add `--keep` to keep the fixture available for up to three minutes for a manual check.

The check samples the foreground process, pointer position, primary display and aggregate input counters during MCP calls. It also observes app activations. Any observed change fails the check. `--baseline` measures four seconds without MCP calls. `--wait-for-idle` waits up to one minute for three quiet seconds before starting. Outside input can fail a run. A passing run describes only that interval and those apps.

### Viewer checks

1. Click **Connect Display** in a foreground viewer. Check that the viewer stays visible above other windows and shows the live monitor. In shared mode, note the monitor count and physical display settings. Add workspaces up to Display 8 and verify that the monitor count, resolution, scaling and positions stay fixed. Check the previews and each window list using its own `display` number. Close an empty workspace, including Display 1, and verify that remaining windows keep their positions.
2. Run the fixture with `--keep`. Choose **Take Control**, close the viewer and verify that `mac_status` hides windows and every other tool fails.
3. Reopen the viewer, move the fixture back to this Mac and choose **Return to Agent**. Confirm that the old window ID is unavailable to the agent.
4. Close the test app and disconnect the display. Confirm the original display arrangement and check that `mac_open` cannot reconnect automatically.

## License

The [MIT License](LICENSE) covers MoreScreens.
