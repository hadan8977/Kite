<p align="center">
  <img src="docs/media/logo.png" width="88" alt="">
</p>

<h1 align="center">Kite</h1>

<p align="center">能看屏幕、操作应用的 Mac 语音助手。也可以直接打字。</p>

<p align="center">
  <a href="https://github.com/hadan8977/Kite-releases/releases/latest"><strong>下载 Mac 版</strong></a> ·
  <a href="docs/guide.md">使用指南</a> ·
  <a href="docs/providers.md">模型与服务</a> ·
  <a href="docs/privacy.md">数据与权限</a> ·
  <a href="CONTRIBUTING.md">参与开发</a>
</p>

<p align="center">
  <img src="docs/media/kite.gif" width="100%" alt="在 Kite 输入「把这个文件夹换成图标视图」，蓝色指针点击访达工具栏，文件从列表变成图标">
  <br>
  <sub>访达实录 · Kite 0.6.5 · macOS 26 · DeepSeek V4.1 Flash</sub>
</p>

## 在当前窗口里操作

按 <kbd>⌥</kbd> <kbd>空格</kbd> 唤起 Kite，点麦克风说话，或直接输入要求。蓝色指针会标出它正在操作的位置。你在同一个应用里接手时，Kite 会先让开。

| 试着说 | Kite 会做什么 |
| --- | --- |
| 「请按文件大小从大到小排列」 | 在访达里点击「大小」，检查顺序并[列出结果](docs/guide.md#按文件大小排序)。 |
| 「把这些合同按日期改名」 | 读取合同内容，再给文件改名。中途可以补一句「只改 PDF」。 |
| 「导出好了叫我」 | 等画面发生变化，导出完成时提醒你。 |
| 「声音小一点」「再来一点」 | 在 Mac 上连调两次音量，无需调用模型。 |

要停下来，说「停」，或连按两下 <kbd>Esc</kbd>。

## 安装

<img align="right" src="docs/media/general.png" width="330" alt="Kite 0.6.5 通用设置，图中选择了仅在干活时看屏幕">

需要 Apple 芯片和 macOS 26 或更高版本。

1. [下载 Kite](https://github.com/hadan8977/Kite-releases/releases/latest)，把应用拖入「应用程序」。如果 macOS 阻止首次打开，在「系统设置 → 隐私与安全性」里点「仍要打开」。
2. 按引导设置快捷键。可以先跳过服务配置，在引导结束时按回车试试「打开访达」。这条命令无需密钥。
3. 在「设置 → 模型」里[接入推理服务](docs/providers.md)。授予录屏和辅助功能权限后，就可以试试上面的操作。

要用语音，点麦克风。听写默认在 Mac 上完成，你也可以选择云端听写。

<br clear="right">

### 什么时候看屏幕

默认是「一直」。允许录屏后，画面有明显变化时，Kite 会把整屏截图发给你选的推理服务，产生用量。在「设置 → 通用」可以改成「干活时」或「从不」。[查看发送的数据和所需权限](docs/privacy.md)

## 从源码运行

需要 macOS 26 SDK。

```sh
git clone https://github.com/hadan8977/Kite.git
cd Kite
swift run Kite
```

[构建应用包](docs/development.md) · [工作原理](docs/behavior.md) · [界面规则](docs/interface.md) · [提交问题](https://github.com/hadan8977/Kite/issues)

[MIT](LICENSE) · 自动更新使用 [Sparkle](https://sparkle-project.org)，[许可声明](Packaging/Sparkle-LICENSE.txt)随应用分发。
