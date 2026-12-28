# Kite

Apple Silicon 上的极简桌面助手，支持 macOS 26 及以上。菜单栏常驻，打开时不自动录音。识别、视觉决策和朗读走火山引擎，应用内没有本地语音模型。无需 Python、后台服务或本地模型下载。

## 在 Mac 上使用

打开安装镜像，将 Kite 拖入「应用程序」再启动。当前为本机临时签名的个人构建，未公证。

- 按 ⌥ 空格打开输入栏，或从菜单栏的纸飞机唤起。拖动左侧纸飞机移动悬浮窗。点击对角箭头可以收起或展开。
- 试着输入「打开访达」并回车。内置应用切换直接调用系统，不需要密钥。输入「停止」或点红色停止键可以取消本轮。
- 点「… → 设置」分别填写新版[语音 API Key](https://console.volcengine.com/speech/app) 和[方舟 API Key](https://console.volcengine.com/ark/region:cn-beijing/apiKey)。密钥写入登录钥匙串，清空输入再完成即可移除。开通流式识别 2.0 小时版、可选的语音合成 2.0 和支持图片输入的 Seed 模型。模型栏也可填相容的方舟推理接入点 ID。
- 麦克风用于语音，录屏用于查看前台窗口，辅助功能用于输入、点击和跨应用接管。macOS 更改权限后如提示重新启动，请退出再打开。若快捷键已被占用，从菜单栏唤起。
- 点麦克风开始，说「打开日历」。再次点波形关闭语音。麦克风和停止键分开，停止任务后仍可继续说话。开启「朗读回答」后可以插话。
- 开启「按需共享前台窗口」后，切到目标应用，说「指给我看搜索框在哪里」。出现蓝色指针时可直接手动接管。需要点击、双击、按键或输入时，请核对目标和文字，再点「允许一次」。拒绝用红色停止键。
- 操作时按 Esc 或在其他应用点击、打字即可接管。全局键盘监听取决于 macOS 权限，悬浮窗上的停止键始终可用。隐藏会断开麦克风并清除上一条上下文。已经提交到系统的动作不会被撤回。

## 数据和费用

语音开启时本机按音量分段，触发后会发送片段及最多 160 毫秒的前置音频，噪声也可能触发。每段最长约 30 秒。模型会收到本轮指令、上一条指令和本轮操作，开启窗口共享后还会收到每一步的前台窗口截图，包括其中可能存在的敏感信息。朗读会发送回复文本。不持久保存录音、字幕或截图。普通 API 按平台定价计费，未使用 Agent Plan。系统日志只记录阶段和耗时。

## 设计和边界

顶部单行控制，读写分开，回复或确认出现在下方。系统玻璃、深浅色、减少动态效果和降低透明度由 macOS 驱动。语音先暂停旧任务，再解释新指令。两次识别出同一完整分句或已定稿，才允许提前切换名单内应用，可在设置中关闭。其余指令等最终结果。键盘输入只支持提供可编辑辅助功能接口的控件。视觉动作每轮最多八步，按新画面决策。仅使用前台普通窗口，跨窗口弹出菜单、全屏游戏和受保护的控件可能无法操作。

- `Sources/KiteCore` 仅用 Foundation。维护语音分段、帧编解码和动作约束。
- `Sources/Kite` 的 Session 协调取消、插话、确认和动作。Doubao 负责网络，Sound 与 Desktop 负责音频和桌面。Bar、App 及 Preferences 提供原生界面和偏好设置。Windows 与 Linux 还需适配平台层。
- 设计调研参考 [Skydive 交互说明](https://learn.chatgpt.com/docs/features/skydive)、[MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 和 [Apple Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)。从空目录独立实现，未引入前两个项目的源码或图形资产。
- 服务依据为火山引擎的[双向语音流](https://docs.volcengine.com/docs/doubao-voice/bidirectional-streaming-automatic-speech-recognition-websocket?lang=zh)、[接入须知](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh)、[视觉理解](https://docs.volcengine.com/docs/ark/image-understanding?lang=zh)和[流式朗读](https://docs.volcengine.com/docs/doubao-voice/http-chunked-sse-unidirectional-streaming-v3?lang=zh)。

## 构建

使用带 macOS 26 SDK 的 Swift 工具链，在工程根目录执行以下命令。安装多个 SDK 时，可先把 SDKROOT 指向对应的 SDK。

```sh
swift run KiteChecks
bash package.sh
```

输出在 `dist/Kite-0.1.0-arm64.dmg`。使用 `log stream --level info --predicate 'subsystem == "app.kite.desktop"'` 查看语音触发后的首段文字、定稿、窗口捕获、动作、停止耗时。语音起点为本机检测触发时刻，不包含麦克风输入延迟。
