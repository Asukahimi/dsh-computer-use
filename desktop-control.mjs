import { McpServer } from '@modelcontextprotocol/sdk/server/mcp.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { z } from 'zod';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { Buffer } from 'node:buffer';

const execFileAsync = promisify(execFile);
const PS = process.env.DSH_POWERSHELL || 'C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe';
const SCRIPT = path.join(path.dirname(fileURLToPath(import.meta.url)), 'desktop-control.ps1');
const MAX_TEXT_CHARS = 4000;

async function run(action, args = {}) {
  // Send one base64 JSON argument to PowerShell so text, punctuation and Unicode
  // never become PowerShell syntax or command-line options.
  const payload = Buffer.from(JSON.stringify({ action, ...args }), 'utf8').toString('base64');
  const { stdout } = await execFileAsync(
    PS,
    ['-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT, '-Payload', payload],
    { windowsHide: true, maxBuffer: 64 * 1024 * 1024 },
  );
  return stdout.trim();
}

function textResult(text) {
  return { content: [{ type: 'text', text: String(text) }] };
}

function errorResult(error) {
  const message = error instanceof Error ? error.message : String(error);
  return { isError: true, content: [{ type: 'text', text: message }] };
}

async function callText(action, args = {}) {
  try {
    return textResult(await run(action, args));
  } catch (error) {
    return errorResult(error);
  }
}

async function callJson(action, args = {}) {
  try {
    const raw = await run(action, args);
    return textResult(JSON.stringify(JSON.parse(raw), null, 2));
  } catch (error) {
    return errorResult(error);
  }
}

function requireSelector({ handle, title }) {
  if (Boolean(handle) === Boolean(title)) {
    throw new Error('Provide exactly one window selector: handle or title. Use list_windows first.');
  }
  return handle ? { handle } : { title };
}

function selectorSchema() {
  return {
    handle: z.string().regex(/^\d+$/).optional().describe('Window handle returned by list_windows.'),
    title: z.string().min(1).optional().describe('Unique, case-insensitive window-title substring.'),
  };
}

const server = new McpServer({ name: 'desktop-control', version: '0.2.0' });
const observeBeforeAction = 'Use only for the user’s requested task. Re-read the screenshot or accessibility tree after each UI change; coordinates and UI state can become stale. Ask before submitting, deleting, changing access/security, making a purchase, or sending sensitive information. Never enter passwords or one-time codes.';

server.tool(
  'list_windows',
  'List visible top-level Windows windows with handles, process IDs, titles and pixel bounds. Use a current returned handle for the next call; title matching fails if ambiguous.',
  {},
  async () => callJson('list'),
);

server.tool(
  'screenshot_window',
  `Capture one window as a JPEG. The image uses the window rectangle at its original pixel size; click coordinates are relative to its top-left corner. ${observeBeforeAction}`,
  selectorSchema(),
  async (input) => {
    try {
      const capture = JSON.parse(await run('screenshot', requireSelector(input)));
      return {
        content: [
          { type: 'text', text: `Window ${capture.handle}: ${capture.width}×${capture.height}px; capture=${capture.source}; coordinates start at the image top-left.` },
          { type: 'image', data: capture.image, mimeType: 'image/jpeg' },
        ],
      };
    } catch (error) {
      return errorResult(error);
    }
  },
);

server.tool(
  'get_accessibility_tree',
  'Read the native Windows UI Automation control tree. Returns control names, roles, automation IDs, enabled state and window-relative bounds; it does not query ValuePattern text, though accessible names can contain visible text. Re-read before acting.',
  {
    ...selectorSchema(),
    maxDepth: z.number().int().min(1).max(12).optional().describe('Maximum tree depth; default 7.'),
    maxNodes: z.number().int().min(1).max(400).optional().describe('Maximum controls; default 160.'),
  },
  async ({ handle, title, maxDepth, maxNodes }) => {
    try {
      return textResult(JSON.stringify(JSON.parse(await run('accessibility', {
        ...requireSelector({ handle, title }), maxDepth, maxNodes,
      })), null, 2));
    } catch (error) {
      return errorResult(error);
    }
  },
);

server.tool(
  'focus_window',
  `Restore and focus one window. ${observeBeforeAction}`,
  selectorSchema(),
  async (input) => callText('focus', requireSelector(input)),
);

server.tool(
  'click_element',
  `Click one native accessibility control by exact name and/or automation ID. Ambiguous matches fail instead of guessing. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    name: z.string().min(1).optional().describe('Exact accessible name.'),
    automationId: z.string().min(1).optional().describe('Exact AutomationId.'),
  },
  async ({ handle, title, name, automationId }) => {
    if (!name && !automationId) return errorResult(new Error('Provide name and/or automationId from a fresh accessibility tree.'));
    return callText('clickElement', { ...requireSelector({ handle, title }), name, automationId });
  },
);

server.tool(
  'set_value',
  `Set a native text control through Windows UI Automation. Password fields are rejected. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    name: z.string().min(1).optional().describe('Exact accessible name.'),
    automationId: z.string().min(1).optional().describe('Exact AutomationId.'),
    value: z.string().max(MAX_TEXT_CHARS).describe(`Text to set (up to ${MAX_TEXT_CHARS} characters).`),
  },
  async ({ handle, title, name, automationId, value }) => {
    if (!name && !automationId) return errorResult(new Error('Provide name and/or automationId from a fresh accessibility tree.'));
    return callText('setValue', { ...requireSelector({ handle, title }), name, automationId, value });
  },
);

server.tool(
  'click',
  `Click at image-relative pixel coordinates in the latest screenshot_window capture. Buttons: left, right, middle. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    x: z.number().int().min(0).max(30000),
    y: z.number().int().min(0).max(30000),
    button: z.enum(['left', 'right', 'middle']).optional().describe('Default: left.'),
    clickCount: z.number().int().min(1).max(2).optional().describe('Default: 1; maximum: 2.'),
  },
  async ({ handle, title, x, y, button, clickCount }) => callText('click', {
    ...requireSelector({ handle, title }), x, y, button, clickCount,
  }),
);

server.tool(
  'type_text',
  `Type literal Unicode text into the focused window (up to ${MAX_TEXT_CHARS} characters). Focus the intended field first and inspect the UI after typing. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    text: z.string().max(MAX_TEXT_CHARS),
  },
  async ({ handle, title, text }) => callText('typeText', { ...requireSelector({ handle, title }), text }),
);

server.tool(
  'press_key',
  `Press a named key, optionally with CTRL, ALT or SHIFT. Examples: key=ENTER; key=A with modifiers=[CTRL]; key=S with modifiers=[CTRL,SHIFT]; LEFT; F5. The Windows key is not supported. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    key: z.string().min(1).max(24).describe('Key name such as ENTER, A, F5, LEFT, DELETE or SPACE.'),
    modifiers: z.array(z.enum(['CTRL', 'ALT', 'SHIFT'])).max(3).optional(),
  },
  async ({ handle, title, key, modifiers }) => callText('pressKey', {
    ...requireSelector({ handle, title }), key, modifiers: (modifiers || []).join(','),
  }),
);

server.tool(
  'scroll',
  `Scroll over a window. Positive notches scroll up; negative notches scroll down. Coordinates are relative to the latest screenshot; omitted coordinates use the window center. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    notches: z.number().int().min(-20).max(20),
    x: z.number().int().min(0).max(30000).optional(),
    y: z.number().int().min(0).max(30000).optional(),
  },
  async ({ handle, title, notches, x, y }) => callText('scroll', {
    ...requireSelector({ handle, title }), notches, x, y,
  }),
);

server.tool(
  'drag',
  `Drag within one window using image-relative coordinates from the latest screenshot. ${observeBeforeAction}`,
  {
    ...selectorSchema(),
    fromX: z.number().int().min(0).max(30000),
    fromY: z.number().int().min(0).max(30000),
    toX: z.number().int().min(0).max(30000),
    toY: z.number().int().min(0).max(30000),
    durationMs: z.number().int().min(100).max(5000).optional().describe('Default: 400.'),
  },
  async ({ handle, title, fromX, fromY, toX, toY, durationMs }) => callText('drag', {
    ...requireSelector({ handle, title }), fromX, fromY, toX, toY, durationMs,
  }),
);

server.tool(
  'launch_app',
  'Launch an existing local .exe by full path, without command-line arguments. Use only an app the user asked to open or a known installed app; do not run downloaded or untrusted files.',
  { path: z.string().min(1).describe('Full path to an existing local .exe.') },
  async ({ path: appPath }) => callText('launch', { path: appPath }),
);

await server.connect(new StdioServerTransport());
