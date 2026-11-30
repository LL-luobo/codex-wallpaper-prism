---
name: codex-wallpaper-prism
description: 在 Windows 的 Codex 窗口中打开壁纸设置，启用或关闭随 Codex 自动显示壁纸，搜索已下载的 Wallpaper Engine 壁纸、切换玻璃材质，以及暂停、恢复或退出播放。
---

# Codex Wallpaper Prism

通过随技能安装的控制脚本操作本机壁纸后台。设置从 Codex 窗口上的壁纸入口展开。将本次加载的这份 `SKILL.md` 的绝对路径赋给 `$skillFile`，从它的位置解析脚本。打包版和源码版的入口分别在以下两处。

```powershell
$skillDir = [IO.Path]::GetDirectoryName($skillFile)
$entry = Join-Path $skillDir 'runtime/scripts/prism-control.ps1'
if (-not [IO.File]::Exists($entry)) {
    $entry = [IO.Path]::GetFullPath((Join-Path $skillDir '../../scripts/prism-control.ps1'))
}
$psExe = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
& $psExe -NoLogo -NoProfile -STA -ExecutionPolicy Bypass -File $entry Status
```

根据请求把最后一个参数换为下表中的操作和参数。命令会输出 JSON，失败时返回 `ok: false`、错误说明和非零退出码。脚本执行策略仅作用于这次启动的 PowerShell 进程。在 Windows 桌面会话中控制壁纸，沿用宿主对桌面操作的权限设置。

| 用户想做什么 | 操作和参数 |
| --- | --- |
| 看当前壁纸、玻璃效果或播放状态 | `Status` |
| 在 Codex 窗口里打开壁纸设置 | `Open` |
| 让壁纸在打开 Codex 时自动出现 | `AutoStart -Enabled On` |
| 关闭自动启动 | `AutoStart -Enabled Off` |
| 查看所有玻璃效果和参数 | `Presets` |
| 切换玻璃材质 | `SetPreset -Preset '虹彩棱镜'`，也接受 `Presets` 返回的 ID |
| 调强度或模糊，保留当前材质 | `Tune -Strength 18 -Blur 7`，可只传一个参数。强度范围 3–42，模糊范围 0–32 |
| 搜索已下载的壁纸 | `Search -Query '雪' -Limit 20`，按标题或 ID 搜索。用 `-Offset 20` 查看下一页 |
| 应用搜索结果 | `UseWallpaper -WallpaperId $id`，使用匹配项的 `id` 原值并检查 `playable` |
| 使用 Wallpaper Engine 保存的主屏壁纸 | `Current` |
| 暂停或恢复 Codex 壁纸 | `Pause` 或 `Resume` |
| 退出本次壁纸后台 | `Quit` |

按用户给的标题搜索，多个结果含义不同时让用户选定。只需展示候选项的标题、类型和 ID。在窗口内的设置中可以浏览封面、选择本地文件或创意工坊目录。搜索需要本机 Node.js 22 或更新版本。实时场景和网页壁纸需要正在运行的 Steam Wallpaper Engine。

`Status`、`Search` 和 `Presets` 可在后台退出时查询。收起设置或按 Esc 后壁纸继续播放。首次应用壁纸或材质会启动后台。Codex 窗口最小化时，`enabled` 可以为 true 且 `visible` 为 false。`UseWallpaper` 和 `Current` 会等待后台查询完成。以命令返回的 `ok` 和 `source` 确认切换结果。扫描期间连接断开会取消这次切换。

自动启动只对启用它的这台电脑和当前 Windows 用户生效。用户要求设置自动启动时，执行 `AutoStart -Enabled On` 并检查 `autoStart`。这会在本机保存运行所需的文件，登录 Windows 时载入后台，打开 Codex 后自动显示壁纸和设置入口。设置里也可以切换「打开 Codex 时自动显示壁纸」。换电脑后需要在那台电脑上启用一次。`Quit` 只结束当前会话的后台，下次登录仍遵循自动启动设置。
