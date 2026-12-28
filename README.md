# Kite 0.3

Apple Silicon 与 macOS 26 及以上。Kite 是菜单栏里的桌面助手，启动时不开麦、不共享窗口。语音和模型请求直连你选的服务商，无需另跑后台或下载本地模型。

## 快速开始

1. 按 ⌥ 空格唤起，输入「打开访达」并回车。内置应用的打开和切换无需 API Key。快捷键被占用时可从菜单栏唤起。
2. 点悬浮标志展开或收起输入框。拖到桌面任意位置，下次启动会记住。移入时左侧出现「…」，可以移回顶部、标注屏幕、查看本次记录、打开设置或隐藏并断开。
3. 打开「设置 → 服务」，分别选听写、决策、朗读。每栏显示目标主机、密钥和模型。只填需要的服务。切换服务时已有密钥按服务商、地址和用途区分。清空对应密钥并完成可移除该项。
4. 点右侧麦克风开口，再点关麦。新一轮语音会先打断旧任务。点左侧停止键可停止当前轮并保持麦克风状态。Kite 输入框里按 Esc 也能停止。关麦时会停止正在播放的语音。关掉设置后需要手动重新开麦。
5. 要用画面，打开「权限 → 共享前台窗口」。试试「圈出搜索框」。需要点击、双击、按键或输入时，先核对目标再点「允许一次」。打开「仅指引」后只会回答或标注。

## 形态与操作

菜单栏、悬浮入口和应用图标共用一个黑白标志。开麦后悬浮标志变为一根随声音起伏的线。屏幕指针单独用黑白箭头对准目标。麦克风状态和标注笔触用朱色提示。系统开启降低透明度、增强对比度或减少动态效果时，控件会相应调整。

「服务」顶部的节点可点击。实心表示本机已有配置，空心表示还需填写。连线表示启用的语音路径。实时对话单独列出。填好参数不代表已经验证云端配额或模型权限。

## 选择模式

**边说边操作**　保留默认三路，听写选豆包或百炼。可在交互页开启「边说边打开应用」和「朗读回答」。本地音量门限在开口时中断上一轮。分句获得两次一致识别或稳定结果后，可以提前打开名单内的应用。其余动作等待定稿。整句听写需要说完后上传 WAV，仍支持插话停止。麦克风打开时，本机每 20 毫秒处理一帧。待机时连续两帧（40 毫秒）达到门限即可开口。已有任务时连续五帧（100 毫秒）才触发打断，减少短促响声误触。实时转写已匹配完整的打开应用或停止指令时，本地静音等待缩短至 300 毫秒，其他情况为 400 毫秒。提前收到文字取决于服务端何时返回部分结果。语音与文字指令共用桌面动作规则。

**直接语音问答**　打开「服务 → 实时对话」，选择阶跃、Gemini Live 或 OpenAI Realtime，填该服务的 key，开启「用麦克风直接对话」。只做语音问答时仅需这一把密钥。此模式由模型直接生成语音。每次开口新建一个 WebSocket，带上本模式上一轮问答的前 2,400 字符，结束或打断即关闭。它支持抢话，未实现持续全双工或屏幕视频流。普通滚动和打字不会挂断对话。

实时模型无桌面工具。收到用户转写后，可点「将语音填入指令栏」，核对后再发送。缺少转写时可直接输入。键入内容仍按桌面模式处理，可能发往另一家决策服务。要恢复语音操控，关掉「用麦克风直接对话」。

## 接入清单

下表列出实现的预设。模型权限、地域和费用取决于个人账号。未使用真实密钥做付费联调。实时模式使用流式音频，整段模式需等完整音频返回。

| 服务 | 听写 | 决策 | 朗读 | 实时问答 |
| --- | --- | --- | --- | --- |
| 豆包 | [实时](https://docs.volcengine.com/docs/doubao-voice/bidirectional-streaming-automatic-speech-recognition-websocket?lang=zh) | [方舟](https://docs.volcengine.com/docs/ark/image-understanding?lang=zh) | [流式](https://docs.volcengine.com/docs/doubao-voice/http-chunked-sse-unidirectional-streaming-v3?lang=zh) | — |
| 阿里云百炼 | [实时](https://help.aliyun.com/zh/model-studio/qwen-asr-realtime-interaction-process) | [千问](https://help.aliyun.com/zh/model-studio/qwen-vl-compatible-with-openai) | [流式](https://help.aliyun.com/zh/model-studio/interactive-process-of-qwen-tts-realtime-synthesis) | — |
| 硅基流动 | [整句](https://docs.siliconflow.cn/docs/api/audio-transcriptions-post) | [Kimi](https://docs.siliconflow.cn/docs/userguide/capabilities/vision) | [整段](https://docs.siliconflow.cn/docs/api/audio-speech-post) | — |
| 智谱 | [整句](https://docs.bigmodel.cn/api-reference/模型-api/语音转文本) | [GLM](https://docs.bigmodel.cn/cn/guide/models/vlm/glm-4.6v) | [整段](https://docs.bigmodel.cn/api-reference/模型-api/文本转语音) | — |
| 阶跃星辰 | [整句](https://platform.stepfun.com/docs/zh/api-reference/audio/transcriptions) | [Step](https://platform.stepfun.com/docs/zh/guides/models/vision) | [整段](https://platform.stepfun.com/docs/zh/api-reference/audio/create-audio.md) | [StepAudio](https://platform.stepfun.com/docs/zh/guides/developer/realtime) |
| MiniMax | — | [Messages](https://platform.minimax.cn/docs/guides/text-models-matrix) | [整段](https://platform.minimax.cn/docs/api-reference/speech-t2a-http) | — |
| DeepSeek | — | [Flash](https://api-docs.deepseek.com/guides/vision/) | — | — |
| Gemini | — | [Chat](https://ai.google.dev/gemini-api/docs/openai) | — | [Live](https://ai.google.dev/gemini-api/docs/live-api/capabilities) |
| OpenAI | [整句](https://developers.openai.com/api/docs/guides/speech-to-text) | [Responses](https://developers.openai.com/api/docs/guides/images-vision) | — | [Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations) |
| Anthropic | — | [Messages](https://platform.claude.com/docs/en/build-with-claude/vision) | — | — |
| Groq | [整句](https://console.groq.com/docs/speech-to-text) | — | — | — |
| OpenRouter | — | [Chat](https://openrouter.ai/docs/guides/overview/multimodal/image-understanding) | — | — |

- 默认豆包用新版[语音 API Key](https://console.volcengine.com/speech/app)和[方舟 API Key](https://console.volcengine.com/ark/region:cn-beijing/apiKey)。语音开通流式识别 2.0 小时版，需要朗读时另开通语音合成 2.0。方舟可填模型或兼容的推理接入点 ID。百炼预设为[北京地域](https://help.aliyun.com/zh/model-studio/base-url)，可填工作空间 ID。语音两栏选同一家预设且工作空间一致时，朗读密钥留空会复用听写密钥。
- 自定义服务填写受信 HTTPS 基址，包含版本前缀，省略下表中的末尾路径。每路单独填写密钥。模型和音色填写厂商 ID。使用截图需支持图片输入。硅基流动听写接口未明确列出 WAV 支持，需用账号验证。
- 每次失败只会提示错误。Kite 不会为重试而把语音、截图、密钥转发到候选厂商。

| 自定义格式 | 自动追加路径 | 数据约定 |
| --- | --- | --- |
| 听写 | `/audio/transcriptions` | Bearer、multipart，单声道 16 kHz WAV 与 model，读取 JSON text |
| OpenAI Chat Completions | `/chat/completions` | Bearer、messages、image_url |
| OpenAI Responses | `/responses` | Bearer、input、input_image、store 关闭 |
| Anthropic Messages | `/messages` | x-api-key、anthropic-version、base64 图片 |
| [Gemini generateContent](https://ai.google.dev/api/generate-content) | `/models/{模型名}:generateContent` | x-goog-api-key、contents、inlineData |
| 朗读 | `/audio/speech` | Bearer、model、input、voice，返回 WAV 音频 |

## 数据、权限与接管

麦克风用于语音，录屏用于共享前台窗口，辅助功能用于桌面操作和跨应用按键监听。授权后若系统要求，请重新打开应用。发言触发时会发送最多约 160 毫秒的前置音频。每段最长约 30 秒。达到上限后等安静再收下一句，环境声也可能触发。整句文件只在内存拼装。

决策服务会收到本次指令、上一条指令或未完成的改口上下文（含部分转写和已执行步骤，最多 600 个字符）、已执行的步骤。开启共享后，每一步都会发送当前前台窗口的截图。可识别的密码框聚焦时会阻止发送，其他敏感内容可能仍在图中。朗读服务会收到回复文本。切换决策或实时的模型、地址、密钥后清掉后续请求上下文。服务商的数据留存和费用由各自条款决定。

密钥写入本机钥匙串，服务配置保存在偏好设置。最近 12 条记录仅保存在进程内。隐藏并断开、退出或手动清空记录都会清掉对话上下文。系统日志仅记录阶段及耗时。

每次最多执行八步。打开名单内应用、滚动和指引无需单次确认。其他动作经确认后重新核对窗口和目标。收音、朗读和实时问答时可以照常使用鼠标和键盘。共享窗口并等待决策时，移鼠标不会取消任务。执行时，点击、打字、滚动或明显移动鼠标会接管。已允许辅助功能时，在其他应用里按 Esc 即可停止。未授权时，Kite 仅在任务或连接期间临时注册 ⌥ Esc。快捷键若被占用，可点左侧停止键。空闲时在输入框里按 Esc 可关闭结果或收起输入。已提交到系统的动作无法撤回。跨窗口菜单、全屏游戏、受保护内容和缺少可编辑辅助功能接口的控件可能无法操作。

## 工程与复核

从空目录独立实现。交互参考 [Skydive](https://learn.chatgpt.com/docs/features/skydive)、[MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 与 [Apple Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)。未引入前两个项目的源码或图形资产。

- `KiteCore` 只依赖 Foundation，处理分段、语音帧、指令和动作约束。
- `Services` 声明路由和模型。`Gateway`、`Voice`、`Conversation` 处理网络协议。`Session` 管理轮次、取消和确认。`Sound` 与 `Desktop` 接系统。`App`、`Bar`、`Guide`、`Preferences` 实现窗口、标注和设置。
- 用 macOS 26 SDK 执行 `swift run KiteChecks` 和 `bash package.sh`。输出 `dist/Kite-0.3.0-arm64.dmg`，使用本机临时签名，未公证。调试构建可通过 `KITE_PREVIEW_DIR` 指向一个已有目录，仅导出自身的界面样张，跳过权限申请、钥匙串和联网。
- `log stream --level info --predicate 'subsystem == "app.kite.desktop"'` 可查看本机检测到开口后的首段文字、定稿、窗口捕获、决策、动作和停止耗时。时钟从音量门限触发开始，不包含设备输入延迟。
