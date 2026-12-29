# Kite 0.4.4

Mac 桌面助手。Apple Silicon，macOS 26 及以上。语音和模型请求直连你选的服务商。

## 开始

首次启动按 ⌥ 空格，接入服务，再选择需要的权限。后两步可以跳过。引导结束时输入框已填好「打开访达」，回车即可试用，无需密钥。

先选推理接口格式，填入服务的 HTTPS 基址和密钥，点模型旁的「选择…」搜索，或直接输入模型 ID。地址包含版本前缀，例如 `https://example.com/v1`。不要附加 `/models`、`/chat/completions` 等调用路径。

「模板」负责填入对应的格式、地址、模型和音色。首次引导中还会搭配语音服务，DeepSeek 和 Kimi 默认搭配豆包，Claude 默认搭配 ElevenLabs。只用文字时可跳过语音密钥。设置中的模板仅改变当前一项。

从旧版升级时，原来选用的硅基流动、智谱、阶跃星辰、Groq 和 MiniMax 推理会转成自定义接口。请在「设置 → 服务」核对地址、模型和密钥，原预设的密钥不会复制到自定义接口。推理或朗读预设被移除时，对应的窗口共享或朗读开关会关闭。阶跃实时对话和 MiniMax 朗读需要重新选择服务。若已在 0.4.2 保存过设置，请核对当前服务和共享开关。

| 想做的事 | 操作 |
| --- | --- |
| 唤起、收起 | ⌥ 空格，或点标志 |
| 说话 | 点麦克风。再点关闭，任务继续 |
| 停止 | Esc，或点方块。麦克风保持原状 |
| 接管 | 执行时直接点击、打字、滚动或移动鼠标 |
| 确认 | 核对应用和内容后点「允许一次」 |
| 移动 | 拖玻璃上的任意位置，下次启动会记住 |
| 菜单 | 右键玻璃，或点菜单栏图标 |

平时只有一个圆点。唤起后展开成一行，长回答和确认在同一块玻璃里向下展开，靠近屏幕下半部时向上展开。标志随声音张开，推理和执行时扇动，失败时收拢。朱色只用于开着的麦克风、屏幕指针和标注笔迹。

## 设置

- **通用**　共享前台窗口、只回答和标注、边说边打开应用、朗读回答，以及三项权限。
- **服务**　听写、推理、朗读、实时对话分别选格式。内置模板共用同一账号的密钥，豆包语音和火山方舟各用一把。改成自定义地址后按用途和地址隔离密钥。
- **记录**　最近 12 条，退出后清除。

改动即时生效，关闭窗口时保存。打开设置会关闭麦克风。

## 两种对话

**边说边操作**　听写、推理、朗读三路配合。Audio Transcriptions 格式说完整句再识别，其他听写格式边说边出字。说话会打断上一轮。连续两次识别到同一个应用，或结果已稳定时，会提前打开名单内的应用，其余动作等说完再执行。

**实时对话**　在「服务 → 实时对话」里配置格式并打开开关，麦克风便直接与它对话，此时不使用听写。它可以被打断，带着上一轮问答的前 2,400 个字符，不会操作桌面。需要操作时点「转为指令」，核对后发送。关闭开关恢复语音操作。键入的内容始终按指令处理。

本机每 20 毫秒处理一帧声音。待机时连续两帧（40 毫秒）达到音量门限即开口，已有任务时需五帧（100 毫秒）。识别到完整的打开或停止指令后，静音等待由 400 毫秒缩短到 300 毫秒。

## 接口格式

- 推理可选 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages 或 Gemini generateContent。需要共享窗口时请选择支持图片输入的模型。
- 听写可用 Audio Transcriptions 或相匹配的流式协议。朗读可用 Audio Speech 的 WAV、24 kHz 单声道 PCM 或专用格式。豆包 SAUC 和 SSE 填完整接口地址与资源 ID。
- WebSocket 格式填写完整的 `wss://` 路径，不含模型、密钥和查询参数。实时对话支持 OpenAI Realtime、Gemini Live、Qwen Omni 和 Grok Voice，各自使用独立事件格式。
- 「选择…」按当前地址和密钥获取模型，不提交录音、画面或对话。普通兼容接口请求同一基址下的 `GET /models`，其他格式按相应的目录路径查询。列表可能包含不适用于当前用途的模型。没有目录、权限不足或列表里找不到时，仍可手填。豆包语音使用资源 ID，Grok TTS 使用固定格式。
- 切换格式或修改推理地址时，窗口共享会关闭。已有 0.4.3 配置和钥匙串账号沿用原值。

## 可选模板

模型权限、地域和费用取决于个人账号。以下预设未用真实密钥联调。

| 服务 | 听写 | 推理 | 朗读 | 实时对话 |
| --- | --- | --- | --- | --- |
| 豆包 | [实时](https://docs.volcengine.com/docs/doubao-voice/bidirectional-streaming-automatic-speech-recognition-websocket?lang=zh) | [方舟](https://docs.volcengine.com/docs/ark/image-understanding?lang=zh) | [流式](https://docs.volcengine.com/docs/doubao-voice/http-chunked-sse-unidirectional-streaming-v3?lang=zh) | — |
| 阿里云百炼 | [实时](https://help.aliyun.com/zh/model-studio/qwen-asr-realtime-interaction-process) | [千问](https://help.aliyun.com/zh/model-studio/vision) | [流式](https://help.aliyun.com/zh/model-studio/interactive-process-of-qwen-tts-realtime-synthesis) | [Omni](https://help.aliyun.com/zh/model-studio/realtime) |
| DeepSeek | — | [Flash](https://api-docs.deepseek.com/guides/vision/) | — | — |
| Kimi | — | [K3](https://platform.kimi.com/docs/guide/use-kimi-vision-model) | — | — |
| OpenAI | [实时](https://developers.openai.com/api/docs/guides/realtime-transcription) | [Responses](https://developers.openai.com/api/docs/guides/images-vision) | [Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations) | [Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations) |
| Gemini | [实时](https://aistudio.google.com/docs/live-api/live-transcribe) | [Chat](https://aistudio.google.com/docs/openai) | [流式](https://aistudio.google.com/docs/speech-generation) | [Live](https://aistudio.google.com/docs/live-api) |
| Claude | — | [Messages](https://platform.claude.com/docs/en/build-with-claude/vision) | — | — |
| Grok | [实时](https://docs.grok.com/developers/model-capabilities/audio/speech-to-text) | [Responses](https://docs.grok.com/developers/model-capabilities/images/understanding) | [流式](https://docs.grok.com/developers/model-capabilities/audio/text-to-speech) | [Voice](https://docs.grok.com/developers/model-capabilities/audio/speech-to-speech) |
| ElevenLabs | [实时](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime) | — | [流式](https://elevenlabs.io/docs/api-reference/text-to-speech/stream) | — |
| OpenRouter | [整句](https://openrouter.ai/docs/guides/overview/multimodal/stt) | [Chat](https://openrouter.ai/docs/guides/overview/multimodal/image-understanding) | [流式](https://openrouter.ai/docs/guides/overview/multimodal/tts) | — |

- 默认豆包用新版[语音 API Key](https://console.volcengine.com/speech/app)和[方舟 API Key](https://console.volcengine.com/ark/region:cn-beijing/apiKey)。语音开通流式识别 2.0 小时版，需要朗读时另开通语音合成 2.0。方舟可填模型或兼容的推理接入点 ID。百炼预设为[北京地域](https://help.aliyun.com/zh/model-studio/base-url)，可填工作空间 ID。改用 `qwen3.8-omni-flash-realtime` 对话时必须填写。
- 自定义服务填写 HTTPS 基址，包含版本前缀，省略下表中的末尾路径。每路单独填写密钥。模型和音色填写厂商 ID。使用截图需支持图片输入。硅基流动、智谱、阶跃星辰、Groq 等兼容 OpenAI 接口的服务从这里接入。
- OpenAI 的朗读由实时模型完成，[原朗读接口](https://developers.openai.com/api/docs/deprecations)于 2027 年 1 月 6 日停用，个别字句可能与原文不完全一致。
- 失败后不会把语音、截图或密钥转发给其他服务商。

| 自定义格式 | 自动追加路径 | 数据约定 |
| --- | --- | --- |
| Audio Transcriptions | `/audio/transcriptions` | Bearer、multipart，单声道 16 kHz WAV 与 model，读取 JSON text |
| OpenAI Chat Completions | `/chat/completions` | Bearer、messages、image_url |
| OpenAI Responses | `/responses` | Bearer、input、input_image、store 关闭 |
| Anthropic Messages | `/messages` | x-api-key、anthropic-version、base64 图片 |
| [Gemini generateContent](https://ai.google.dev/api/generate-content) | `/models/{模型名}:generateContent` | x-goog-api-key、contents、inlineData |
| Audio Speech | `/audio/speech` | Bearer、model、input、voice，返回 WAV 或 PCM |

## 数据、权限与接管

启动时不开麦，不主动截图。麦克风用于语音，录屏用于共享前台窗口，辅助功能用于桌面操作和跨应用按键监听。允许录屏后，还需手动打开「共享前台窗口」才能发送截图。Kite 会记住共享开关，更换推理服务商、地址或工作空间时会关闭共享。授权后若系统要求，请重新打开应用。发言触发时会发送最多约 160 毫秒的前置音频。每段最长约 30 秒。达到上限后等安静再收下一句，环境声也可能触发。整句文件只在内存拼装。

推理服务会收到本次指令、上一条指令或未完成的改口上下文（含部分转写和已执行步骤，最多 600 个字符）、已执行的步骤。开启共享后，每一步都会发送当前前台窗口的截图。可识别的密码框聚焦时会阻止发送，其他敏感内容可能仍在图中。朗读服务会收到回复文本。切换推理或实时对话的服务、模型、地址、密钥后，会清掉上下文。服务商的数据留存和费用由各自条款决定。

密钥写入本机钥匙串，服务配置保存在偏好设置。隐藏、退出或清空记录都会清掉对话上下文。系统日志仅记录阶段及耗时。

每次最多执行八步。打开名单内应用、滚动和指引无需单次确认。其他动作经确认后重新核对窗口和目标。收音、朗读和实时问答时可以照常使用鼠标和键盘。共享窗口并等待结果时，移动鼠标不会取消任务。执行时，点击、打字、滚动或明显移动鼠标会接管。已允许辅助功能时，在其他应用里按 Esc 即可停止。未授权时，Kite 仅在任务或连接期间临时注册 ⌥ Esc。快捷键若被占用，可点停止键。空闲时按 Esc 关闭回答或收起输入框。已提交到系统的动作无法撤回。跨窗口菜单、全屏游戏、受保护内容和缺少可编辑辅助功能接口的控件可能无法操作。

## 工程与复核

从空目录独立实现。交互参考 [Skydive](https://learn.chatgpt.com/docs/features/skydive)、[MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) 与 [Apple Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)。未引入前两个项目的源码或图形资产。

- `KiteCore` 只依赖 Foundation，处理分段、语音帧、指令和动作约束。
- `Services` 声明路由和模型。`Gateway`、`Voice`、`Conversation` 处理网络协议。`Models` 获取和筛选模型列表。`Session` 管理轮次、取消和确认。`Sound` 与 `Desktop` 接系统。`App` 管窗口、菜单和快捷键。`Bar`、`Guide`、`Settings`、`Welcome` 是界面，`Preferences` 存设置与密钥，`KiteMark` 是标志。
- 用 macOS 26 SDK 执行 `swift run KiteChecks` 和 `bash package.sh`。输出 `dist/Kite-0.4.4-arm64.dmg`，使用本机临时签名，未公证。调试构建可通过 `KITE_PREVIEW_DIR` 指向一个已有目录，仅导出自身的界面样张，跳过权限申请、钥匙串和联网。离屏预览使用模拟玻璃背景。
- `log stream --level info --predicate 'subsystem == "app.kite.desktop"'` 可查看本机检测到开口后的首段文字、定稿、窗口捕获、推理、动作和停止耗时。时钟从音量门限触发开始，不包含设备输入延迟。
