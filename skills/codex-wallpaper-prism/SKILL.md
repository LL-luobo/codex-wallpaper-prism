---
name: codex-wallpaper-prism
description: 在 Windows 的 Codex 桌面窗口里使用 Steam Wallpaper Engine 已下载的壁纸、切换玻璃材质、调节壁纸强度和模糊，或暂停、恢复及查看 Prism 状态。
---

# Codex Wallpaper Prism

通过随技能安装的控制脚本操作本机壁纸面板。将本次加载的这份 `SKILL.md` 的绝对路径赋给 `$skillFile`，从它的位置解析脚本。打包版和源码版的入口分别在以下两处。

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
| 打开有封面预览的原生壁纸面板 | `Open` |
| 查看所有玻璃效果和参数 | `Presets` |
| 切换玻璃材质 | `SetPreset -Preset '虹彩棱镜'`，也接受 `Presets` 返回的 ID |
| 调强度或模糊，保留当前材质 | `Tune -Strength 18 -Blur 7`，可只传一个参数。强度范围 3–42，模糊范围 0–32 |
| 搜索已下载的壁纸 | `Search -Query '雪' -Limit 20`，按标题或 ID 搜索。用 `-Offset 20` 查看下一页 |
| 应用搜索结果 | `UseWallpaper -WallpaperId $id`，使用匹配项的 `id` 原值并检查 `playable` |
| 使用 Wallpaper Engine 保存的主屏壁纸 | `Current` |
| 暂停或恢复 Codex 壁纸 | `Pause` 或 `Resume` |

按用户给的标题搜索，多个结果含义不同时让用户选定。只需展示候选项的标题、类型和 ID。打开面板才能手动选择预览图、文件或创意工坊目录。搜索需要本机 Node.js 22 或更新版本。实时场景和网页壁纸需要正在运行的 Steam Wallpaper Engine。

`Status`、`Search` 和 `Presets` 可在面板关闭时查询。首次应用壁纸或材质会启动面板。Codex 窗口最小化时可能已启用但暂时不可见。遇到控制接口超时，先查询状态确认设置是否生效。若检测到旧版控制面板，提示关闭旧面板后重试。
