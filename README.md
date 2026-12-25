# DSH Computer Use

A local Windows MCP server for [DeepSeek Harness](https://github.com/) (DSH), built as a drop-in, enhanced replacement for DSH's existing `desktop-control` prototype. It only operates ordinary desktop windows and does not modify DSH itself.

**English | [中文](README.zh-CN.md)**

## Capabilities

- List all currently visible top-level windows, returning handle, title, process ID, and bounds.
- Capture a single window and return it as an image; the image keeps its original pixel size and mouse coordinates are relative to its top-left corner.
- Read the Windows UI Automation control tree; click by unique control name or AutomationId, and set values on plain text controls. It does not query `ValuePattern` values, but accessible names may themselves contain visible on-screen text.
- Click, type Unicode text, press keys and key combinations, scroll, and drag.
- Launch a local `.exe` by full path; command-line arguments are not accepted.
- Each call is handled by a separate PowerShell process; MCP input is passed as Base64-encoded JSON, so text is never interpreted as PowerShell syntax.

## Install into this DSH

This DSH registers `mcp-desktop-control` in `E:\DSH\home\profiles\desktop\cordis.patch.yml`, pointing at `E:\DSH\home\mcp\desktop-control.mjs`. The two server files can therefore be replaced in place:

1. Back up `E:\DSH\home\mcp\desktop-control.mjs` and `E:\DSH\home\mcp\desktop-control.ps1`.
2. Copy the two files of the same name from this directory into `E:\DSH\home\mcp\`.
3. Restart DSH so the MCP client re-reads the tool list.

No additional npm packages are required; that DSH's MCP directory already contains `@modelcontextprotocol/sdk` and `zod`. Keep `serverName: desktop-control` as-is in the current configuration.

If you use it in another DSH configuration, see [cordis.patch.example.yml](cordis.patch.example.yml).

## Recommended workflow

1. Call `list_windows` and pick a window handle.
2. Prefer `get_accessibility_tree` to inspect the UI; when the control tree has a suitable and unique name or AutomationId, use `click_element` / `set_value`.
3. Otherwise call `screenshot_window` and perform a single click, scroll, or drag based on the image just returned.
4. Re-read the screenshot or control tree after every UI action before deciding the next step. Never reuse old coordinates or old UI state.

For browser pages, prefer the Playwright MCP already configured in DSH; this server is meant for native Windows applications.

## Tools

| Tool | Purpose |
| --- | --- |
| `list_windows` | List visible windows |
| `screenshot_window` | Capture a specified window |
| `get_accessibility_tree` | Read control names, roles, AutomationIds, and window-relative bounds; accessible names may contain on-screen text |
| `focus_window` | Restore and focus a window |
| `click_element` | Operate a control by unique control name or AutomationId |
| `set_value` | Set a plain text control; password controls are rejected |
| `click` | Click by screenshot coordinates |
| `type_text` | Type Unicode text |
| `press_key` | Press a named key or a Ctrl/Alt/Shift combination |
| `scroll` | Scroll inside a window |
| `drag` | Drag inside a window |
| `launch_app` | Launch a local `.exe` by full path |

## Boundaries and safety

- Tool descriptions ask DSH to observe first and re-observe after every action; confirm with the user before submitting forms, deleting data, changing permissions or security settings, making purchases, or sending sensitive information. Do not type passwords or one-time codes, and do not bypass security prompts.
- Only visible windows in the current Windows user session are supported. Applications running with higher privileges may refuse input; Windows `SendInput` is subject to UIPI and can only inject input into applications of equal or lower integrity level. [Microsoft SendInput docs](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput)
- Screenshots prefer `PrintWindow` and fall back to visible screen pixels when unsupported. Some games, GPU canvases, and protected windows may return a black or stale frame; the fallback frame may also include other windows covering the target. `PrintWindow` is a synchronous window-paint call, and results depend on how the application renders. [Microsoft PrintWindow docs](https://learn.microsoft.com/en-us/windows/desktop/api/winuser/nf-winuser-printwindow)
- How well UI Automation works is decided by the target application. If the control tree is missing or screenshots are unreliable, stop auto-clicking and let the user take over that app.

This delivery contains source code and installation notes. It did not write files into `E:\DSH` and did not start or execute this new service.

## License

GNU Affero General Public License v3.0 (AGPL-3.0) — see [LICENSE](LICENSE).
