# Codex Wallpaper Prism

直接在 Windows 版 Codex 桌面窗口里播放已下载的 Wallpaper Engine 壁纸。首次启动会读取 Wallpaper Engine 为主屏保存的本地项目。之后可以从创意工坊库里选择其他壁纸，壁纸文件留在原来的 Steam 目录。

## 使用

**首次使用。** 在 Codex 的「自定义 → 插件 → 添加 → 上传插件压缩包」选择 `codex-wallpaper-prism.zip`，安装并启用。在 Windows 桌面会话里选 **Wallpaper Prism**，说「打开壁纸设置」。把 Codex 切到前台，标题栏有空位时会出现 **壁纸** 按钮。也可以双击源码根目录的 **Start-Prism.cmd**。[下载 Codex 插件包](https://github.com/LL-luobo/codex-wallpaper-prism/releases/latest)

**从 1.0 升级。** 先关闭旧版的独立控制台，然后在已安装的 **Wallpaper Prism → … → 上传新版本** 选择新版 ZIP。原来选择的壁纸、强度和模糊设置会自动读取。

**在 Codex 窗口里使用。**

1. 点标题栏的 **壁纸** 展开设置。按钮的图标和文字适应标题栏的深浅色，边框与悬停色随玻璃材质变化。它仅在标题栏有可用空位时显示。窗口缩窄或全屏隐藏标题栏时，可以在 Codex 里说「打开壁纸设置」。再次点击按钮、按 **Esc** 或关闭设置，都能收起浮层并继续播放。
2. 勾选 **打开 Codex 时自动显示壁纸**。Prism 会在当前用户登录 Windows 时静默运行，等 Codex 打开后恢复壁纸。关闭再打开 Codex 也会重新连接。取消勾选即可移除该启动项。
3. 点 **Wallpaper Engine 壁纸库**，按标题或创意工坊 ID 搜索，选中壁纸并确认。库中也会列出 Wallpaper Engine 自带的项目。Steam 库在自定义位置时，可以手动选择 `steamapps\workshop\content\431960`。**使用当前壁纸**会重新读取 Wallpaper Engine 为 Monitor0 保存的项目。有多个屏幕时，也可以在库里单独选另一张。
4. 在 **玻璃预设** 中选择材质。**壁纸强度**控制画面与 Codex 的混合比例，**背景模糊**调节背景的柔和程度。设置面板会把它下方的动态壁纸单独磨砂，文字和控件保持清晰。手动调整会保留当前材质。
5. 暂停壁纸后，仍可通过 **壁纸** 按钮恢复播放。要结束本次后台运行，请在设置中选择退出。也可以在 Codex 里说「搜索我下载的风景壁纸」或「把玻璃效果切换成虹彩棱镜」。

适用于 Windows Microsoft Store 版 Codex。窗口层使用系统自带的 Windows PowerShell 5.1 和 .NET Framework/WPF。扫描 Steam 库需要 Node.js 22 或更高版本。播放场景和网页壁纸时，请同时运行 Wallpaper Engine。

![《海的眼睛》播放画面上的虹彩棱镜设置面板](codex-glass-panel.png)

## 实现与范围

七种预设包括清透、水晶、专注、雾面磨砂、虹彩棱镜、烟色玻璃和长虹竖纹。下图使用同一幅内置壁纸与相同的示例界面，展示四种新增材质的默认参数。

![四种玻璃材质对比](glass-materials.png)

此仓库直接在 [原版 Wallpaper Prism](https://github.com/azwosile/agy-wallpaper-prism) 的代码和 Git 历史上开发。Codex 与 Antigravity 共用 `src/engine/scanner.mjs` 中的 Steam 库发现与项目读取逻辑。Codex 的 Windows 显示层根据应用包标识找到窗口，叠加可穿透点击的玻璃图层。输入、滚动和文本选择仍由 Codex 接收。

| 壁纸类型 | 播放方式 |
| --- | --- |
| 视频 | 优先由 Windows 直接播放原视频，静音循环。其他容器或系统无法解码的创意工坊视频交给正在运行的 Wallpaper Engine 播放。 |
| 场景（含 `scene.pkg`）、网页 | 由 Wallpaper Engine 独立播放窗口实时渲染，Codex 端以 1280 × 720、最高约 24 帧/秒混合显示。切换项目或退出时，适配器会关闭自己创建的播放器。[官方命令说明](https://help.wallpaperengine.io/en/functionality/cli.html) |
| 应用程序 | 在库内标记为不可播放。 |

设置面板、壁纸库、本地文件与目录选择器共用当前的玻璃材质。比如在壁纸库点 **指定目录…**，选完目录或取消后会回到原来的壁纸库。开启 Windows 高对比度时，这些窗口使用系统配色。壁纸强度决定画面与 Codex 的混合比例，文字对比度也随之变化。

控制面板也支持单独选本地图片、视频或内置极光。玻璃反光、边缘高光和壁纸模糊作用于整窗。本版没有逐气泡磨砂或网页壁纸鼠标交互。

快速移动或缩放时，Prism 会暂时收起壁纸、标题栏按钮和设置浮层。等 Codex 停稳，Prism 先按新位置、尺寸和屏幕缩放比例对齐，再一起显示。如果在壁纸库里选到一半，回来时仍能继续选择。

浮动窗口会沿宿主的圆角裁剪壁纸和玻璃边框，最大化时恢复直角。其他应用遮住 Codex 时，图层跟随 Codex 的窗口顺序。最小化 Codex 或切换到没有 Codex 窗口的虚拟桌面时，图层隐藏并暂停播放。「始终置顶」模式需要先关闭。

壁纸和玻璃偏好保存在 `%LOCALAPPDATA%\CodexWallpaperPrism\settings.json`。启用自动启动时，Prism 会把运行所需的文件复制到同一数据目录，并在当前用户的 Windows 启动文件夹建立快捷方式。设置浮层和壁纸由这个后台组件绘制。退出 Prism 后立即恢复 Codex 原有外观。

## 检查与测试

在仓库根目录运行 `node scripts/pack-codex-plugin.mjs` 可以重新生成 `dist/codex-wallpaper-prism.zip`。使用 `node --test tests/codex-plugin-package.test.mjs` 校验 ZIP 目录、资源和技能脚本。

在项目目录打开 PowerShell，运行以下命令。第一条只报告检测到的 Codex 窗口。功能测试请在设置中退出 Prism 后运行。

```powershell
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\Start-Prism.ps1 -Check
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Prism.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Controls.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Library.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-LibraryPicker.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-PathPicker.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-Autostart.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-PanelGlass.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-WindowMotion.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-FastDrag.ps1
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File .\tests\Test-WindowShape.ps1
```

`Test-Prism.ps1 -VideoSample 'C:\media\sample.mp4'` 可验证系统解码、静音和循环。`Test-Controls.ps1 -Workshop` 会用真实控制面板查找、选中并记住一张已下载的视频壁纸。`Test-Engine.ps1 -ProjectPath '…\project.json'` 会验证 Wallpaper Engine 输出了不同的实时帧、独立播放器关闭且桌面分配得到保留。

要检查连续切换，可给 `Test-Engine.ps1` 传入 `-FirstVideoId`、`-SceneId` 和 `-SecondVideoId`，分别填写本机已下载的两张不同视频壁纸和中间那张场景壁纸的创意工坊 ID。测试按视频、场景、视频的顺序验证画面持续更新，并核对桌面壁纸分配。

让 Codex 处于前台时运行 `tests\Test-Dock.ps1 -Live`，可验证「壁纸」按钮接收点击、设置与壁纸库位于窗口内，以及收起后焦点回到 Codex。若要测试实际桌面合成，请让 Codex 窗口至少部分可见，从后台运行 `tests\Test-LiveWindow.ps1 -RequireVisibleSamples`。测试会短暂显示两种色调，检查窗口焦点、点击穿透及关闭后的外观。
