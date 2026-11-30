# Codex Wallpaper Prism

在 Windows 版 Codex 里播放你已经下载的 Wallpaper Engine 壁纸。点击标题栏的 **壁纸**，就能从本机 Steam 库换一张壁纸、试用玻璃材质，或调低壁纸强度，让对话文字更清楚。壁纸直接从原目录播放。

[下载 Codex 插件 ZIP](https://github.com/LL-luobo/codex-wallpaper-prism/releases/latest/download/codex-wallpaper-prism.zip) · [版本记录](https://github.com/LL-luobo/codex-wallpaper-prism/releases)

## 效果预览

下面三张图取自本机 Wallpaper Engine 已下载作品的播放画面，搭配 Prism 实际渲染的设置面板。点击图片可查看原图。

**初秋，在便利店不期而遇 · 水晶**

枫叶的暖橙色透进浅色面板。壁纸强度 20%，背景模糊 12。[创意工坊作品](https://steamcommunity.com/sharedfiles/filedetails/?id=3031631467)

[![秋日便利店前的枫树，右侧是浅色水晶设置面板](docs/codex-glass-panel-light.png)](docs/codex-glass-panel-light.png)

| 海的眼睛 · 虹彩棱镜 | 夏天森林 · 雾面磨砂 |
| --- | --- |
| [![海底鱼群穿过蓝色光束，右侧面板泛着青紫色反光](docs/codex-glass-panel.png)](docs/codex-glass-panel.png) | [![从树下仰望绿色树冠，枝叶的颜色透过磨砂面板](docs/codex-glass-forest.png)](docs/codex-glass-forest.png) |
| 壁纸强度 28%，背景模糊 4。[创意工坊作品](https://steamcommunity.com/sharedfiles/filedetails/?id=2269991741) | 壁纸强度 24%，背景模糊 20。[创意工坊作品](https://steamcommunity.com/sharedfiles/filedetails/?id=3652831267) |

## 安装与首次使用

适用于 **Windows 上的 Microsoft Store 版 Codex**。读取 Wallpaper Engine 壁纸库需要安装 **Node.js 22 或更高版本**，并确保能在终端运行 `node --version`。

1. 从上方的下载链接获取 **codex-wallpaper-prism.zip**，保留 ZIP 格式。
2. 在 Codex 打开 **自定义 → 插件 → 添加 → 上传插件压缩包**，选择下载的 ZIP 并启用 **Wallpaper Prism**。
3. 在 Codex 对话中选择 **Wallpaper Prism**，输入「打开壁纸设置」。首次连接时，插件会尝试读取 Wallpaper Engine 保存的当前壁纸。之后会恢复你上次在 Prism 里选的壁纸。
4. 想让壁纸随 Codex 一起出现，在面板里勾选 **打开 Codex 时自动显示壁纸**。登录 Windows 后，后台会等待 Codex 打开。平时收起设置或按 `Esc`，壁纸会继续播放。

<details>
<summary>查看「上传插件压缩包」在 Codex 里的位置</summary>

![Codex 的插件页，右上角「添加」菜单中已高亮「上传插件压缩包」](docs/codex-plugin-import.png)

</details>

**更新已有插件。** 在原面板点 **退出后台**（1.0 版直接关闭独立控制台），然后进入 **Wallpaper Prism → … → 上传新版本**，选择新版 ZIP。重新打开壁纸设置即可读取原来的偏好。如果之前启用过自动启动，可在新版插件对话中说「让壁纸随 Codex 自动启动」，更新本机的启动副本。

## 换壁纸与调玻璃

| 想做什么 | 在 Codex 中的操作 |
| --- | --- |
| 使用已经下载的壁纸 | 打开 **Wallpaper Engine 壁纸库**，按标题或创意工坊 ID 搜索。选中一张查看封面，再点 **使用此壁纸**。刷新后会保留仍在列表里的选择。Steam 库位于其他磁盘时，可在库里点 **指定目录…**。 |
| 使用当前桌面壁纸 | 点 **当前壁纸**，重新读取 Wallpaper Engine 保存的显示器项目，优先选择主屏项目。 |
| 使用本地素材 | 点 **本地文件…**，在玻璃文件选择器里浏览磁盘，或在地址栏输入路径，选中图片或视频。也可以直接选 **内置极光**。 |
| 调整对话的可读性 | 先选 **玻璃预设**，再调 **壁纸强度** 和 **背景模糊**。降低强度会让文字更突出，手动调整会保留当前玻璃材质。 |
| 暂时恢复 Codex 原有外观 | 点 **暂停壁纸**。需要时从同一面板点 **启用壁纸** 恢复。 |

<details>
<summary>查看如何在本地壁纸库里选中《夏天森林》</summary>

![本地壁纸库中选中了《夏天森林》，右侧显示封面和「使用此壁纸」按钮](docs/wallpaper-engine-library.png)

</details>

视频壁纸优先由 Windows 静音循环播放。场景、网页以及部分需要额外解码的视频由 Wallpaper Engine 渲染，使用这几类壁纸时请保持 Wallpaper Engine 运行。应用程序类型的项目仅在库中列出。

拖动或缩放 Codex 时，壁纸持续显示并跟随窗口移动。浮动窗口的壁纸沿圆角裁剪，最大化时铺满直角边缘。

标题栏有可用空位时才会显示 **壁纸** 按钮。窗口较窄时，也可以在对话中说「打开壁纸设置」「把玻璃效果切换成虹彩棱镜」或「搜索我下载的风景壁纸」。[Windows 使用说明与测试方法](docs/Codex-Windows.md)

## 从源码安装、测试与发布

在 Windows 上打开 Codex 后，双击仓库根目录的 **Start-Prism.cmd** 可直接运行。开发使用 Node.js 22 或更高版本。在仓库根目录运行以下命令。

| 命令 | 用途 |
| --- | --- |
| `npm run install:local` | 用本机 Codex CLI 将源码版安装到 `wallpaper-prism-local` 插件市场。再次执行可更新源码版。 |
| `npm test` | 运行插件回归测试。在 Windows 上还会验证壁纸库、设置界面、窗口跟随和圆角。 |
| `npm run test:integration` | 在独立的 Windows 桌面会话验证后台控制和界面操作。 |
| `npm run pack:release` | 生成可直接导入 Codex 的 `dist/codex-wallpaper-prism.zip`。 |
| `npm run release` | 由维护者推送与插件版本对应的 `codex-v` 标签。GitHub Actions 在 Windows 上验证后发布 ZIP。 |

## 致谢

感谢 azwosile 和原项目的贡献者。Codex Wallpaper Prism 在他们的工作基础上开发，沿用了发现 Steam 库、扫描创意工坊目录和读取壁纸项目信息的实现。

[azwosile/agy-wallpaper-prism](https://github.com/azwosile/agy-wallpaper-prism)
