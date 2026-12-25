# DSH Computer Use

[English](README.md) | **中文**

给 DeepSeek Harness 使用的本机 Windows MCP 服务，作为 DSH 现有 `desktop-control` 原型的可替换增强版。它只操作普通桌面窗口，不修改 DSH 程序本身。

## 能力

- 列出当前可见窗口，返回窗口句柄、标题、进程号和大小。
- 截取单个窗口并返回图片；图像尺寸保持原样，鼠标坐标以图片左上角为原点。
- 读取 Windows UI Automation 控件树；按唯一的控件名称或 AutomationId 点击，也可给普通文本控件设置值。它不查询 `ValuePattern` 文本值，但控件的可访问名称本身可能包含界面上显示的文字。
- 点击、输入 Unicode 文本、按键与组合键、滚动、拖动。
- 按完整路径启动一个本机 `.exe`，不接受命令行参数。
- 每次调用由独立 PowerShell 进程处理；MCP 输入通过 Base64 JSON 传入，避免文本被当成 PowerShell 语法。

## 安装到这台 DSH

当前 DSH 已在 `E:\DSH\home\profiles\desktop\cordis.patch.yml` 注册 `mcp-desktop-control`，指向 `E:\DSH\home\mcp\desktop-control.mjs`。因此可以原位替换两个服务文件：

1. 先备份 `E:\DSH\home\mcp\desktop-control.mjs` 和 `E:\DSH\home\mcp\desktop-control.ps1`。
2. 把本目录里的同名两个文件复制到 `E:\DSH\home\mcp\`。
3. 重启 DSH，让 MCP 客户端重新读取工具清单。

不需要额外安装 npm 包；该 DSH 的 MCP 目录已有 `@modelcontextprotocol/sdk` 和 `zod`。当前配置中的 `serverName: desktop-control` 保持不变。

如果在另一份 DSH 配置中使用，可参考 [cordis.patch.example.yml](cordis.patch.example.yml)。

## 推荐操作顺序

1. 调用 `list_windows`，选一个窗口句柄。
2. 优先调用 `get_accessibility_tree` 查看界面；控件树有合适且唯一的名称或 AutomationId 时用 `click_element` / `set_value`。
3. 否则调用 `screenshot_window`，根据刚返回的图片执行一次点击、滚动或拖动。
4. 每次界面动作后重新读取截图或控件树，再决定下一步。不要复用旧坐标或旧界面状态。

浏览器页面优先使用 DSH 已配置的 Playwright MCP；本服务用于原生 Windows 应用。

## 工具清单

| 工具 | 用途 |
| --- | --- |
| `list_windows` | 列出可见窗口 |
| `screenshot_window` | 截取指定窗口 |
| `get_accessibility_tree` | 读取控件名称、角色、AutomationId 和窗口相对位置；可访问名称可能含有显示文字 |
| `focus_window` | 还原并聚焦窗口 |
| `click_element` | 按唯一控件名称或 AutomationId 操作控件 |
| `set_value` | 设置普通文本控件；密码控件会被拒绝 |
| `click` | 按截图坐标点击 |
| `type_text` | 输入 Unicode 文本 |
| `press_key` | 按下命名键或 Ctrl/Alt/Shift 组合键 |
| `scroll` | 在窗口内滚动 |
| `drag` | 在窗口内拖动 |
| `launch_app` | 按完整路径启动本地 `.exe` |

## 边界与安全

- 工具描述要求 DSH 先观察、每次动作后重新观察；提交表单、删除数据、改权限或安全设置、购买、发送敏感信息前先向用户确认。不要输入密码或一次性验证码，也不要绕过安全提示。
- 仅支持当前 Windows 用户会话里的可见窗口。以更高权限运行的应用可能拒绝输入；Windows 的 `SendInput` 受 UIPI 限制，只能向相同或更低完整性级别的应用注入输入。[Microsoft SendInput 文档](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput)
- 截图优先使用 `PrintWindow`；如果系统不支持则回退到屏幕可见像素。某些游戏、GPU 画布、受保护窗口可能返回黑屏或旧画面；回退画面也可能包含覆盖在目标窗口上的其他窗口。`PrintWindow` 是同步窗口绘制调用，应用的渲染方式会影响结果。[Microsoft PrintWindow 文档](https://learn.microsoft.com/en-us/windows/desktop/api/winuser/nf-winuser-printwindow)
- UI Automation 的可用程度由目标应用决定。若控件树缺失或截图不可靠，应停止自动点击，让用户接管该应用。

此交付包含源码和安装说明。没有将文件写入 `E:\DSH`，也没有启动或执行这份新服务。

## 许可

GNU Affero General Public License v3.0（AGPL-3.0），见 [LICENSE](LICENSE)。

作者：LUNAYS
