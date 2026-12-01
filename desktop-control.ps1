param(
    [Parameter(Mandatory=$true)][string]$Payload
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8

$requestJson = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($Payload))
$request = $requestJson | ConvertFrom-Json
$Action = [string]$request.action

Add-Type -TypeDefinition @"
using System;
using System.Text;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;

public class DshWin {
    public delegate bool EnumProc(IntPtr h, IntPtr l);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public class WinInfo {
        public string Handle;
        public uint Pid;
        public string Title;
        public int Left, Top, Width, Height;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct KEYBDINPUT {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct MOUSEINPUT {
        public int dx, dy;
        public uint mouseData, dwFlags, time;
        public UIntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Explicit)]
    public struct INPUTUNION {
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public MOUSEINPUT mi;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct INPUT { public uint type; public INPUTUNION U; }

    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int command);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll", SetLastError=true)] public static extern uint SendInput(uint count, INPUT[] inputs, int size);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll", EntryPoint="SetProcessDpiAwarenessContext", SetLastError=true)]
    static extern bool SetDpiContext(IntPtr context);

    public static void EnablePerMonitorDpi() {
        try { SetDpiContext(new IntPtr(-4)); } catch { /* older Windows */ }
    }

    public static List<WinInfo> All() {
        var result = new List<WinInfo>();
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            if (!IsWindowVisible(h)) return true;
            var sb = new StringBuilder(1024);
            GetWindowText(h, sb, sb.Capacity);
            if (sb.Length == 0) return true;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            RECT r;
            if (!GetWindowRect(h, out r)) return true;
            var width = r.Right - r.Left;
            var height = r.Bottom - r.Top;
            if (width <= 0 || height <= 0) return true;
            result.Add(new WinInfo {
                Handle = h.ToInt64().ToString(), Pid = pid, Title = sb.ToString(),
                Left = r.Left, Top = r.Top, Width = width, Height = height
            });
            return true;
        }, IntPtr.Zero);
        return result;
    }

    public static bool Focus(IntPtr h) {
        if (IsIconic(h)) ShowWindow(h, 9); // SW_RESTORE
        SetForegroundWindow(h);
        Thread.Sleep(100);
        return GetForegroundWindow() == h;
    }

    static void SendMouse(uint flags, int data=0) {
        var input = new INPUT {
            type = 0,
            U = new INPUTUNION { mi = new MOUSEINPUT { mouseData = unchecked((uint)data), dwFlags = flags } }
        };
        var sent = SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT)));
        if (sent != 1) throw new InvalidOperationException("Windows rejected mouse input.");
    }

    public static void ClickAt(int x, int y, string button, int count) {
        if (!SetCursorPos(x, y)) throw new InvalidOperationException("Could not move the pointer.");
        uint down, up;
        switch ((button ?? "left").ToLowerInvariant()) {
            case "left": down = 0x0002; up = 0x0004; break;
            case "right": down = 0x0008; up = 0x0010; break;
            case "middle": down = 0x0020; up = 0x0040; break;
            default: throw new ArgumentException("Button must be left, right or middle.");
        }
        for (int i = 0; i < count; i++) {
            SendMouse(down);
            Thread.Sleep(35);
            SendMouse(up);
            if (i + 1 < count) Thread.Sleep(90);
        }
    }

    public static void WheelAt(int x, int y, int notches) {
        if (!SetCursorPos(x, y)) throw new InvalidOperationException("Could not move the pointer.");
        SendMouse(0x0800, notches * 120);
    }

    public static void DragAt(int x1, int y1, int x2, int y2, int durationMs) {
        if (!SetCursorPos(x1, y1)) throw new InvalidOperationException("Could not move the pointer.");
        SendMouse(0x0002); // left button down
        try {
            int steps = Math.Max(5, Math.Min(40, durationMs / 25));
            for (int i = 1; i <= steps; i++) {
                int x = x1 + (int)Math.Round((x2 - x1) * (i / (double)steps));
                int y = y1 + (int)Math.Round((y2 - y1) * (i / (double)steps));
                SetCursorPos(x, y);
                Thread.Sleep(Math.Max(1, durationMs / steps));
            }
        } finally {
            SendMouse(0x0004); // left button up
        }
    }

    static void SendKeyInput(ushort vk, bool up) {
        var input = new INPUT {
            type = 1,
            U = new INPUTUNION { ki = new KEYBDINPUT { wVk = vk, dwFlags = up ? 0x0002u : 0u } }
        };
        var sent = SendInput(1, new INPUT[] { input }, Marshal.SizeOf(typeof(INPUT)));
        if (sent != 1) throw new InvalidOperationException("Windows rejected keyboard input.");
    }

    public static void PressKey(ushort vk, bool up) { SendKeyInput(vk, up); }

    public static void TypeText(string value) {
        foreach (char ch in value) {
            var down = new INPUT {
                type = 1,
                U = new INPUTUNION { ki = new KEYBDINPUT { wScan = ch, dwFlags = 0x0004u } } // KEYEVENTF_UNICODE
            };
            var up = new INPUT {
                type = 1,
                U = new INPUTUNION { ki = new KEYBDINPUT { wScan = ch, dwFlags = 0x0006u } } // UNICODE | KEYUP
            };
            var sent = SendInput(2, new INPUT[] { down, up }, Marshal.SizeOf(typeof(INPUT)));
            if (sent != 2) throw new InvalidOperationException("Windows rejected Unicode text input.");
        }
    }
}
"@

[DshWin]::EnablePerMonitorDpi()

function Write-Json($value) {
    ConvertTo-Json -InputObject $value -Depth 8 -Compress
}

function Get-TargetWindow {
    $all = [DshWin]::All()
    if ($request.handle) {
        $matches = @($all | Where-Object { $_.Handle -ceq [string]$request.handle })
    } elseif ($request.title) {
        $needle = [string]$request.title
        $matches = @($all | Where-Object { $_.Title.IndexOf($needle, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    } else {
        throw 'Provide exactly one window selector: handle or title.'
    }
    if ($matches.Count -eq 0) { throw 'No visible window matched. Call list_windows and select a current handle.' }
    if ($matches.Count -gt 1) {
        $choices = @($matches | ForEach-Object { "$($_.Handle): $($_.Title)" }) -join "`n"
        throw "The window selector matched multiple windows. Use a handle from list_windows:`n$choices"
    }
    return $matches[0]
}

function Focus-Target($window) {
    $focused = [DshWin]::Focus([IntPtr]([long]$window.Handle))
    if (-not $focused) { throw "Windows did not focus '$($window.Title)'; no input was sent." }
    return $focused
}

function Assert-Point($window, [int]$x, [int]$y) {
    if ($x -lt 0 -or $y -lt 0 -or $x -ge $window.Width -or $y -ge $window.Height) {
        throw "Coordinates ($x,$y) are outside the $($window.Width)x$($window.Height) window image."
    }
}

function Get-WindowRelativeBounds($rect, $window) {
    if ($rect.IsEmpty -or [double]::IsNaN($rect.Left) -or [double]::IsNaN($rect.Top) -or
        [double]::IsInfinity($rect.Left) -or [double]::IsInfinity($rect.Top) -or
        [double]::IsNaN($rect.Width) -or [double]::IsNaN($rect.Height) -or
        [double]::IsInfinity($rect.Width) -or [double]::IsInfinity($rect.Height)) {
        return [PSCustomObject]@{ x = 0; y = 0; width = 0; height = 0 }
    }
    return [PSCustomObject]@{
        x = [int][Math]::Round($rect.Left - $window.Left)
        y = [int][Math]::Round($rect.Top - $window.Top)
        width = [int][Math]::Round([Math]::Max(0, $rect.Width))
        height = [int][Math]::Round([Math]::Max(0, $rect.Height))
    }
}

function Get-AccessibleRoot($window) {
    Add-Type -AssemblyName UIAutomationClient
    Add-Type -AssemblyName UIAutomationTypes
    $root = [System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]([long]$window.Handle))
    if (-not $root) { throw 'Windows UI Automation could not read this window.' }
    return $root
}

function Find-AccessibleElement($window) {
    $name = [string]$request.name
    $automationId = [string]$request.automationId
    if (-not $name -and -not $automationId) { throw 'Provide an exact name and/or automationId from a fresh accessibility tree.' }
    $root = Get-AccessibleRoot $window
    $all = $root.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    $matches = [System.Collections.Generic.List[object]]::new()
    foreach ($element in $all) {
        try { $current = $element.Current } catch { continue }
        if ($name -and -not [string]::Equals([string]$current.Name, $name, [StringComparison]::Ordinal)) { continue }
        if ($automationId -and -not [string]::Equals([string]$current.AutomationId, $automationId, [StringComparison]::Ordinal)) { continue }
        $matches.Add($element)
    }
    if ($matches.Count -eq 0) { throw 'No accessible control matched. Re-read the accessibility tree and use an exact current name or automationId.' }
    if ($matches.Count -gt 1) {
        $choices = @($matches | Select-Object -First 10 | ForEach-Object {
            $c = $_.Current
            "name='$($c.Name)' automationId='$($c.AutomationId)' role='$($c.ControlType.ProgrammaticName)'"
        }) -join "`n"
        throw "The accessible selector matched $($matches.Count) controls. Use an automationId or a more specific name:`n$choices"
    }
    return $matches[0]
}

switch ($Action) {
    'list' {
        $items = @([DshWin]::All() | Sort-Object Title | ForEach-Object {
            [PSCustomObject]@{
                handle = $_.Handle; pid = $_.Pid; title = $_.Title
                left = $_.Left; top = $_.Top; width = $_.Width; height = $_.Height
            }
        })
        Write-Json $items
    }
    'screenshot' {
        $window = Get-TargetWindow
        if ([DshWin]::IsIconic([IntPtr]([long]$window.Handle))) { throw 'Window is minimized. Restore it before taking a screenshot.' }
        Add-Type -AssemblyName System.Drawing
        $bitmap = New-Object System.Drawing.Bitmap($window.Width, $window.Height)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $dc = $graphics.GetHdc()
        $ok = $false
        try { $ok = [DshWin]::PrintWindow([IntPtr]([long]$window.Handle), $dc, 2) } finally { $graphics.ReleaseHdc($dc) }
        $source = 'PrintWindow'
        if (-not $ok) {
            $dc = $graphics.GetHdc()
            try { $ok = [DshWin]::PrintWindow([IntPtr]([long]$window.Handle), $dc, 0) } finally { $graphics.ReleaseHdc($dc) }
        }
        if (-not $ok) {
            $graphics.CopyFromScreen($window.Left, $window.Top, 0, 0, $bitmap.Size)
            $source = 'visible-screen-fallback'
        }
        $graphics.Dispose()
        $stream = New-Object System.IO.MemoryStream
        $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
        $encoderParameters = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $encoderParameters.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]82)
        $bitmap.Save($stream, $codec, $encoderParameters)
        $bitmap.Dispose()
        $capture = [PSCustomObject]@{
            handle = $window.Handle; width = $window.Width; height = $window.Height
            source = $source; image = [Convert]::ToBase64String($stream.ToArray())
        }
        $stream.Dispose()
        Write-Json $capture
    }
    'focus' {
        $window = Get-TargetWindow
        $ok = Focus-Target $window
        Write-Json ([PSCustomObject]@{ handle = $window.Handle; title = $window.Title; focused = [bool]$ok })
    }
    'accessibility' {
        $window = Get-TargetWindow
        $root = Get-AccessibleRoot $window
        $maxDepth = if ($request.maxDepth) { [int]$request.maxDepth } else { 7 }
        $maxNodes = if ($request.maxNodes) { [int]$request.maxNodes } else { 160 }
        $queue = [System.Collections.Queue]::new()
        $queue.Enqueue([PSCustomObject]@{ element = $root; depth = 0 })
        $nodes = [System.Collections.Generic.List[object]]::new()
        while ($queue.Count -gt 0 -and $nodes.Count -lt $maxNodes) {
            $item = $queue.Dequeue()
            try { $current = $item.element.Current } catch { continue }
            $rect = $current.BoundingRectangle
            $bounds = Get-WindowRelativeBounds $rect $window
            $nodes.Add([PSCustomObject]@{
                index = $nodes.Count; depth = $item.depth
                name = [string]$current.Name; automationId = [string]$current.AutomationId
                role = [string]$current.ControlType.ProgrammaticName
                enabled = [bool]$current.IsEnabled; offscreen = [bool]$current.IsOffscreen
                bounds = $bounds
            })
            if ($item.depth -ge $maxDepth) { continue }
            try {
                $children = $item.element.FindAll([System.Windows.Automation.TreeScope]::Children, [System.Windows.Automation.Condition]::TrueCondition)
                foreach ($child in $children) {
                    if ($queue.Count + $nodes.Count -ge $maxNodes) { break }
                    $queue.Enqueue([PSCustomObject]@{ element = $child; depth = $item.depth + 1 })
                }
            } catch { }
        }
        Write-Json ([PSCustomObject]@{ handle = $window.Handle; title = $window.Title; controls = @($nodes.ToArray()) })
    }
    'clickElement' {
        $window = Get-TargetWindow
        Focus-Target $window | Out-Null
        $element = Find-AccessibleElement $window
        if ($element.Current.IsOffscreen) { throw 'The matching control is offscreen. Scroll it into view and re-read the tree first.' }
        $pattern = $null
        if ($element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
            $pattern.Invoke()
            Write-Json ([PSCustomObject]@{ action = 'invoked'; name = $element.Current.Name; automationId = $element.Current.AutomationId })
        } else {
            $rect = $element.Current.BoundingRectangle
            $bounds = Get-WindowRelativeBounds $rect $window
            if ($bounds.width -le 0 -or $bounds.height -le 0) { throw 'The control has no clickable bounds or InvokePattern.' }
            $x = [int]($bounds.x + ($bounds.width / 2))
            $y = [int]($bounds.y + ($bounds.height / 2))
            Assert-Point $window $x $y
            [DshWin]::ClickAt($window.Left + $x, $window.Top + $y, 'left', 1)
            Write-Json ([PSCustomObject]@{ action = 'clicked'; name = $element.Current.Name; automationId = $element.Current.AutomationId; x = $x; y = $y })
        }
    }
    'setValue' {
        $window = Get-TargetWindow
        Focus-Target $window | Out-Null
        $element = Find-AccessibleElement $window
        if ($element.Current.IsPassword) { throw 'Password controls are not supported.' }
        $pattern = $null
        if (-not $element.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern, [ref]$pattern)) {
            throw 'The matching control does not expose a writable ValuePattern.'
        }
        $pattern.SetValue([string]$request.value)
        Write-Json ([PSCustomObject]@{ action = 'set_value'; name = $element.Current.Name; automationId = $element.Current.AutomationId })
    }
    'click' {
        $window = Get-TargetWindow
        $x = [int]$request.x; $y = [int]$request.y
        Assert-Point $window $x $y
        Focus-Target $window | Out-Null
        $count = if ($request.clickCount) { [int]$request.clickCount } else { 1 }
        $button = if ($request.button) { [string]$request.button } else { 'left' }
        [DshWin]::ClickAt($window.Left + $x, $window.Top + $y, $button, $count)
        Write-Json ([PSCustomObject]@{ action = 'clicked'; handle = $window.Handle; x = $x; y = $y; button = $button; count = $count })
    }
    'typeText' {
        $window = Get-TargetWindow
        if (-not $request.text) { throw 'Text is empty.' }
        Focus-Target $window | Out-Null
        [DshWin]::TypeText([string]$request.text)
        Write-Json ([PSCustomObject]@{ action = 'typed'; handle = $window.Handle; characterCount = ([string]$request.text).Length })
    }
    'pressKey' {
        $window = Get-TargetWindow
        Focus-Target $window | Out-Null
        $keyName = ([string]$request.key).Trim().ToUpperInvariant()
        $keyMap = @{
            'ENTER'=0x0D; 'RETURN'=0x0D; 'TAB'=0x09; 'ESC'=0x1B; 'ESCAPE'=0x1B
            'BACKSPACE'=0x08; 'DELETE'=0x2E; 'INSERT'=0x2D; 'SPACE'=0x20
            'HOME'=0x24; 'END'=0x23; 'PAGEUP'=0x21; 'PAGEDOWN'=0x22
            'LEFT'=0x25; 'UP'=0x26; 'RIGHT'=0x27; 'DOWN'=0x28
            'CTRL'=0x11; 'CONTROL'=0x11; 'ALT'=0x12; 'SHIFT'=0x10
            'CAPSLOCK'=0x14; 'PRINTSCREEN'=0x2C
            'COMMA'=0xBC; 'PERIOD'=0xBE; 'SLASH'=0xBF; 'MINUS'=0xBD; 'EQUALS'=0xBB
            'LEFTBRACKET'=0xDB; 'RIGHTBRACKET'=0xDD; 'BACKSLASH'=0xDC; 'SEMICOLON'=0xBA
            'QUOTE'=0xDE; 'BACKTICK'=0xC0
        }
        if ($keyMap.ContainsKey($keyName)) { $vk = [int]$keyMap[$keyName] }
        elseif ($keyName -match '^F([1-9]|1[0-9]|2[0-4])$') { $vk = 0x70 + [int]$Matches[1] - 1 }
        elseif ($keyName -match '^[A-Z0-9]$') { $vk = [int][char]$keyName[0] }
        else { throw "Unsupported key '$keyName'. Use a named key; the Windows key is intentionally unavailable." }

        $modifierMap = @{ 'CTRL'=0x11; 'ALT'=0x12; 'SHIFT'=0x10 }
        $modifiers = @()
        if ($request.modifiers) {
            foreach ($modifier in ([string]$request.modifiers -split ',')) {
                $modifier = $modifier.Trim().ToUpperInvariant()
                if (-not $modifierMap.ContainsKey($modifier)) { throw "Unsupported modifier '$modifier'. Use CTRL, ALT or SHIFT." }
                if (-not ($modifiers -contains $modifier)) { $modifiers += $modifier }
            }
        }
        if ($keyName -eq 'CONTROL') { $keyName = 'CTRL' }
        if ($keyName -in @('CTRL', 'ALT', 'SHIFT')) {
            $modifiers = @($modifiers | Where-Object { $_ -ne $keyName })
        }
        try {
            foreach ($modifier in $modifiers) { [DshWin]::PressKey([ushort]$modifierMap[$modifier], $false) }
            [DshWin]::PressKey([ushort]$vk, $false)
            [DshWin]::PressKey([ushort]$vk, $true)
        } finally {
            for ($i = $modifiers.Count - 1; $i -ge 0; $i--) {
                [DshWin]::PressKey([ushort]$modifierMap[$modifiers[$i]], $true)
            }
        }
        Write-Json ([PSCustomObject]@{ action = 'pressed'; key = $keyName; modifiers = @($modifiers) })
    }
    'scroll' {
        $window = Get-TargetWindow
        if ([int]$request.notches -eq 0) { throw 'notches must not be zero.' }
        $x = if ($null -ne $request.x) { [int]$request.x } else { [int]($window.Width / 2) }
        $y = if ($null -ne $request.y) { [int]$request.y } else { [int]($window.Height / 2) }
        Assert-Point $window $x $y
        Focus-Target $window | Out-Null
        [DshWin]::WheelAt($window.Left + $x, $window.Top + $y, [int]$request.notches)
        Write-Json ([PSCustomObject]@{ action = 'scrolled'; handle = $window.Handle; x = $x; y = $y; notches = [int]$request.notches })
    }
    'drag' {
        $window = Get-TargetWindow
        $x1 = [int]$request.fromX; $y1 = [int]$request.fromY
        $x2 = [int]$request.toX; $y2 = [int]$request.toY
        Assert-Point $window $x1 $y1
        Assert-Point $window $x2 $y2
        Focus-Target $window | Out-Null
        $duration = if ($request.durationMs) { [int]$request.durationMs } else { 400 }
        [DshWin]::DragAt($window.Left + $x1, $window.Top + $y1, $window.Left + $x2, $window.Top + $y2, $duration)
        Write-Json ([PSCustomObject]@{ action = 'dragged'; handle = $window.Handle; from = @($x1, $y1); to = @($x2, $y2) })
    }
    'launch' {
        $appPath = [string]$request.path
        if ([IO.Path]::GetExtension($appPath) -ine '.exe') { throw 'Only an existing .exe path is accepted.' }
        $resolved = Resolve-Path -LiteralPath $appPath -ErrorAction Stop
        $process = Start-Process -FilePath $resolved.Path -PassThru
        Write-Json ([PSCustomObject]@{ action = 'launched'; pid = $process.Id; path = $resolved.Path })
    }
    default { throw "Unknown action '$Action'." }
}
