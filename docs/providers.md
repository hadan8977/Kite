# 模型与服务

## 服务商

模型权限、地域和费用取决于个人账号。豆包的听写、朗读、实时对话和百炼的推理用真实密钥跑通过，其余预设未联调。

| 服务 | 听写 | 推理 | 朗读 | 实时对话 |
| --- | --- | --- | --- | --- |
| 本机 | [实时](https://developer.apple.com/documentation/speech/speechtranscriber) | — | — | — |
| 豆包 | [实时](https://docs.volcengine.com/docs/doubao-voice/bidirectional-streaming-automatic-speech-recognition-websocket?lang=zh) | [方舟](https://docs.volcengine.com/docs/ark/image-understanding?lang=zh) | [流式](https://docs.volcengine.com/docs/doubao-voice/seed-tts-3-0-http-streaming?lang=zh) | [Seed-Realtime](https://docs.volcengine.com/docs/doubao-voice/seedrealtime?lang=zh) |
| 阿里云百炼 | [实时](https://help.aliyun.com/zh/model-studio/qwen-asr-realtime-interaction-process) | [千问](https://help.aliyun.com/zh/model-studio/vision) | [流式](https://help.aliyun.com/zh/model-studio/interactive-process-of-qwen-tts-realtime-synthesis) | [Omni](https://help.aliyun.com/zh/model-studio/realtime) |
| DeepSeek | — | [Flash](https://api-docs.deepseek.com/guides/vision/) | — | — |
| Kimi | — | [K3](https://platform.kimi.com/docs/guide/use-kimi-vision-model) | — | — |
| OpenAI | [实时](https://developers.openai.com/api/docs/guides/realtime-transcription) | [Responses](https://developers.openai.com/api/docs/guides/images-vision) | [Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations) | [Realtime](https://developers.openai.com/api/docs/guides/realtime-conversations) |
| Gemini | [实时](https://aistudio.google.com/docs/live-api/live-transcribe) | [Chat](https://aistudio.google.com/docs/openai) | [流式](https://aistudio.google.com/docs/speech-generation) | [Live](https://aistudio.google.com/docs/live-api) |
| Claude | — | [Messages](https://platform.claude.com/docs/en/build-with-claude/vision) | — | — |
| Grok | [实时](https://docs.grok.com/developers/model-capabilities/audio/speech-to-text) | [Responses](https://docs.grok.com/developers/model-capabilities/images/understanding) | [流式](https://docs.grok.com/developers/model-capabilities/audio/text-to-speech) | [Voice](https://docs.grok.com/developers/model-capabilities/audio/speech-to-speech) |
| ElevenLabs | [实时](https://elevenlabs.io/docs/api-reference/speech-to-text/v-1-speech-to-text-realtime) | — | [流式](https://elevenlabs.io/docs/api-reference/text-to-speech/stream) | — |
| OpenRouter | [整句](https://openrouter.ai/docs/guides/overview/multimodal/stt) | [Chat](https://openrouter.ai/docs/guides/overview/multimodal/image-understanding) | [流式](https://openrouter.ai/docs/guides/overview/multimodal/tts) | — |

- 豆包推理用[方舟 API Key](https://console.volcengine.com/ark/region:cn-beijing/apiKey)，可填模型或兼容的推理接入点 ID。选用豆包听写、朗读或实时对话时另填一把新版[语音 API Key](https://console.volcengine.com/speech/app)，三项共用，分别开通流式识别 2.0 小时版、语音合成 3.0、豆包实时音视频 1.0。百炼预设为[北京地域](https://help.aliyun.com/zh/model-studio/base-url)，可填工作空间 ID。改用 `qwen3.8-omni-flash-realtime` 对话时必须填写。
- 自定义服务填写 HTTPS 基址，包含版本前缀，省略[自定义接口](#自定义接口)表中的末尾路径。每路单独填写密钥。模型和音色填写厂商 ID。使用截图需支持图片输入。硅基流动、智谱、阶跃星辰、Groq 等兼容 OpenAI 接口的服务从这里接入。
- OpenAI 的朗读由实时模型完成，[原朗读接口](https://developers.openai.com/api/docs/deprecations)于 2027 年 1 月 6 日停用，个别字句可能与原文不完全一致。
- 失败后不会把语音、截图或密钥转发给其他服务商。

## 自定义接口

| 自定义格式 | 自动追加路径 | 数据约定 |
| --- | --- | --- |
| Audio Transcriptions | `/audio/transcriptions` | Bearer、multipart，单声道 16 kHz WAV 与 model，读取 JSON text |
| OpenAI Chat Completions | `/chat/completions` | Bearer、messages、image_url |
| OpenAI Responses | `/responses` | Bearer、input、input_image、store 关闭 |
| Anthropic Messages | `/messages` | x-api-key、anthropic-version、base64 图片 |
| [Gemini generateContent](https://ai.google.dev/api/generate-content) | `/models/{模型名}:streamGenerateContent` | x-goog-api-key、contents、inlineData |
| Audio Speech | `/audio/speech` | Bearer、model、input、voice，返回 WAV 或 PCM |

## 接口格式

- 推理可选 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages 或 Gemini generateContent。允许看屏幕时请选择支持图片输入的模型。
- 听写可选「本机」、Audio Transcriptions 或相匹配的流式协议。朗读可用 Audio Speech 的 WAV、24 kHz 单声道 PCM 或专用格式。豆包 SAUC 和 SSE 填完整接口地址与资源 ID，豆包 TTS 3.0 填到 `/api/v3`。
- WebSocket 格式填写完整的 `wss://` 路径，不含模型、密钥和查询参数。实时对话支持豆包 Realtime、OpenAI Realtime、Gemini Live、Qwen Omni 和 Grok Voice，各自使用独立事件格式。
- 「选择…」按当前地址和密钥获取模型，不提交录音、画面或对话。普通兼容接口请求同一基址下的 `GET /models`，其他格式按相应的目录路径查询。列表可能包含不适用于当前用途的模型。没有目录、权限不足或列表里找不到时，仍可手填。豆包语音使用资源 ID，Grok TTS 使用固定格式。
