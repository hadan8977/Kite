# Kite 0.6.6

Mac 桌面助手。Apple Silicon，macOS 26 及以上。界面支持英语和简体中文，默认跟随系统，可在「设置 → 通用」里选。听写可在本机完成，云端请求直连你选的服务商。

[下载正式版](https://github.com/hadan8977/Kite-releases/releases/latest) · [参与贡献](CONTRIBUTING.md) · [MIT 许可证](LICENSE)

## 开始

首次启动按画面上的快捷键（默认 ⌥ 空格），不可用时可直接改。接入服务、选择权限都可以跳过。引导结束时输入框已填好「打开访达」，回车即可试用，无需密钥。

在「设置 → 通用」点「唤起」旁的快捷键，按含 ⌘、⌥ 或 ⌃ 的组合键，或按功能键。Esc 取消，Delete 恢复 ⌥ 空格。新快捷键不可用时保留原来的。

在「设置 → 模型」选服务商，粘贴密钥。密钥后面的勾是用它真的问过一次的结果，不对时下面写着原因。点模型旁的「选择…」搜索，或直接输入模型 ID。

只有「自定义」要选接口格式，填 HTTPS 基址。地址包含版本前缀，例如 `https://example.com/v1`，不附加 `/models`、`/chat/completions` 等调用路径。

新装默认用本机听写，升级保留原设置。首次引导只需一把密钥，能用同一把密钥流式听写时自动搭配。

| 想做的事 | 操作 |
| --- | --- |
| 唤起、收起 | 唤起快捷键，或点玻璃上的任意位置。它在干活时也能点开打字，字先留在输入框里，它的下一步等你停手 |
| 说话 | 点麦克风。再点关闭，任务继续 |
| 标注屏幕 | 点输入框旁的铅笔、选菜单里的「标注屏幕」，或按 ⌥D（未被占用时）。⌘Z 撤销，Esc 或 ✕ 取消 |
| 停止 | 连按两下 Esc，或点方块。麦克风保持原状 |
| 让位 | 你在它正操作的应用里点击、滚动或打字，它停手，你停下约一秒后接着做 |
| 确认 | 你明说过要发、要删、要提交的，内容亮出三秒后自动继续，期间可以取消，你一开口或打字就停住倒数。付款、清空废纸篓、替你点「允许」，以及你没提过的，要点「允许」 |
| 移动 | 拖玻璃上的任意位置，下次启动会记住。只有你能移动它 |
| 菜单 | 右键玻璃，或点菜单栏图标 |

## Kite 怎样工作

Kite 边看边听，一次只执行一行动作。画面有了新情况或你改口时，它带着已做的步骤再问模型，换掉过时的后续动作。截图之外，系统还给出前台窗口里每段文字和每个控件的准确位置与状态，模型照着读、照着点，不用量图。模型用纯文本逐行回复，每行一个动词，例如 `> open 访达`，要对你说的话写成 `> say …`。写完一行就执行一行，不等整份 JSON。给模型的说明统一用英文。

- **插话**　你说话时手不停。新的话记进正在做的事里，手上这一步做完就读到，可以改口、补充、撤回，也可以顺口问别的，答完接着做原来的。你正说着话时，发送、删除、运行命令这些撤不回的会等你说完。
- **听懂对谁说**　话没说完，Kite 等你说下去，三秒没有下文才按已有的做。卡壳、改口按最后的意思。和旁边的人说话、接电话，它当没听见，手里的事不停。每句听写文字会先发给推理服务判断这一点。
- **指给 Kite 看**　可以边说边画，也可以画完打字。默认用画笔，还能圈选、划线、画框或箭头。麦克风保持原状。允许看屏幕并授权后，下一句听写或打字会带上所画屏幕的截图和标注位置，发出后标注消失。实时对话里画完打字也行。
- **Kite 指给你看**　同一轮的标注最多六处，一笔一笔画出来，标签挨着标注。指针只有一个。滚动、标的东西变了、发起新请求，或你看完接着做事时，一起消失。
- **各用各的光标**　Kite 有自己的蓝色光标，点击、滚动和拖动都直接发给目标窗口，你的光标留在原处。你在别的应用里工作，它照常做它的。你在同一个应用里点击、滚动或打字，它就停手，等你停下约一秒，看过新画面再接着做。要借用你的光标或前台的只有三种：系统亲自搬运的东西（访达里的文件、网页里可拖出的图片和链接）、少数只认真实鼠标的滑块、在后台应用里打字。都等你手停下才做，做完还给你。它打开菜单的那一刻你敲的字会先存着，菜单一关就落到你的文档里。
- **停**　说「停」「先别弄了」这类话，或连按两下 Esc，立刻停手。之后说「继续」，从停下的地方接着做。
- **盯着等**　「好了叫我」这类事会一直看着画面，有新动静才再看一眼，期间鼠标归你用，也能让 Kite 做别的。
- **一直看屏幕**　工作时根据新画面调整动作，空闲时画面有明显变化也会记下一句看到了什么，所以能问「刚才闪过去的那条说什么」。托付它盯的事有了结果，或出了要紧的岔子会开口，此外不动鼠标键盘。看到的内容只留在内存里，最多 60 条，退出就没了。
- **记忆**　说话、打字和实时对话共用一份。近的几轮原样保留，远的折叠成文字经过，只留说过的话、记下的内容和做过的事，不留截图。退出后还在。说「记住…」「以后都…」的内容单独长期保存，在「记录」页可以逐条忘掉。
- **语言**　你说一整句，回答和标注就用那种语言，中途换也跟着换。听不出来时，以及它主动开口时，用系统语言。写进文件、表单和消息的内容，跟着那份文档和读的人走。
- **听写**　本机听写免费，按系统首选语言顺序选第一个支持的语言，首次使用时自动下载所需模型。流式听写边说边出字。打开「没说完就动手」后，空闲和工作时都能分段听，先打开应用、滚动、读文件、标注或在可编辑的输入框中起草。数字输入、发送、删除和付款等整句说完。豆包听写会在分句结束时再识别一遍。Audio Transcriptions 等整句说完再识别。打开「读出回答」会朗读。麦克风默认跟随系统，也可指定一个，拔掉时先用系统的，插回来自动换回。
- **实时对话**　在「设置 → 语音」开启。麦克风打开期间保持一条全双工连接，能边听边说，随时打断。实时模型负责听、说和看，能直接答的马上答。要动手的，把你的原话交给推理模型去做，做完由它说结果。干活时可以继续说话，关掉麦克风活也照做。所以两路服务都要配好。打字的请求直接交给推理模型。
- **文件**　文字、PDF、Word 和图片直接读，不用一个个打开。能写文本、网页和代码文件，能移动、改名、放进废纸篓，也能一次全部还原。只动个人文件夹，不碰隐藏目录和「资源库」，不覆盖同名文件。改写已有文件前先完整读过，旧版进废纸篓。
- **本地指令**　滚动、返回、刷新、切换和开关标签页、撤销、复制粘贴、保存、缩放、全屏、音量、播放和切歌，还有「打开某应用」，中英文都行。整句就是这一件事时不问模型，直接做。做完说「再来一点」「退回一点」接着调。音量和播放在 Kite 干活时也能说，不影响手上的事。
- **决策模型**　可选，在「设置 → 模型」打开，默认关。它不写字，只给出每个答案的概率，所以快。打开后由它判断一句话是不是对 Kite 说的、说完没有、是不是要停，以及一个听起来像发送或删除的按钮是不是真的会发送或删除，少问一次。付款、永久删除和「允许」不交给它。没有回应时照旧问推理模型。
- **用量**　「设置 → 用量统计」按时间、模型和会话列出用掉的 token。数字来自服务商的回报，中途取消、没有回报的按同一模型的比例估算。只存在这台 Mac 上。听写和朗读不按 token 计费，不在内。清空记录时，会话的标题也一起删掉。
- **看得见的先用键鼠**　屏幕上有的东西，Kite 先打开到前面，再用鼠标和键盘做，你能跟着看，也能随时打断。桌面、文稿、下载里的文件不在后台搬动或删除，只在访达里，或用能撤回的方式。
- **后台终端**　屏幕上没有的，或手动要做很久的：录屏、转换、下载、装工具、批量处理，Kite 在后台自己运行命令，不开窗口，也不用你按回车。受限命令在独立临时目录里加工副本，把成品移到新路径。要联网、删除或控制其他 App 时问一次，这件事做完前都算数。喊停会一起停掉。
- **确认**　打开、搜索、切换、播放这些能退回去的，从不问。发送、发布、删除、提交，你明说过就只停三秒，没说过就等你点。付款、永久删除、清空废纸篓、替你点「允许」一定等你点，口头同意不算。「通用 → 动手」选「全部直接做，不问我」后什么都不问，付款、清空废纸篓、点「允许」也直接做，终端命令不受限制。想自己操作，选「只讲解，不动手」。
- **自动更新**　每次启动和每隔一天查一次，有新版就在后台下载，等 Kite 空着十秒再换上重启，不弹窗。可在「通用」关闭或立即检查。更新包要对得上内置的公钥才会安装。

## 界面规则

1. 状态栏只有一行，说手上在做什么，位置和宽度不随内容变。说的话另外放，位置由 Kite 每次决定：讲到哪里就在哪里旁边，不盖住它，没有要讲的地方就挨着刚动过的地方，再没有才在状态栏下面。说的还是同一处就不挪。话不挡鼠标，点得到后面的东西，指针移上去它就变淡。只有要你点的问题和要滚动的长回答接鼠标。文字按整段排好再逐字显现，写到一半不会换行跳动。
2. 听、说、做可以同时进行，各占一处。蓝色麦克风里的波形是你的声音，翅膀是 Kite。干活时你插的话留在字幕里，Kite 读到了才收起。
3. 一次只留一条话，新的替换旧的，边写边出。话自己退下，没有关闭按钮：Kite 接着干活时，留够读完的时间就收起，回答等你读完接着做事时收起，讲的东西不在了也收起，也可以连按两下 Esc。过程里的自言自语不显示，做完说一句结果，盯着等的时候只有状态，没有话。确认时只有要做的那一句加粗，细节用常规字重。
4. 「设置 → 通用 → 外观」可选跟随系统、浅色或深色。收起和展开是同一块液态玻璃，翅膀颜色也相同。开着的麦克风是实心蓝色，关着只有线条。
5. 只有一种颜色，就是标志的蓝：打开的麦克风、Kite 的笔和指针、用量图表。其余黑白。不放说明文字。

## 接口格式

- 推理可选 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages 或 Gemini generateContent。允许看屏幕时请选择支持图片输入的模型。
- 听写可选「本机」、Audio Transcriptions 或相匹配的流式协议。朗读可用 Audio Speech 的 WAV、24 kHz 单声道 PCM 或专用格式。豆包 SAUC 和 SSE 填完整接口地址与资源 ID，豆包 TTS 3.0 填到 `/api/v3`。
- WebSocket 格式填写完整的 `wss://` 路径，不含模型、密钥和查询参数。实时对话支持豆包 Realtime、OpenAI Realtime、Gemini Live、Qwen Omni 和 Grok Voice，各自使用独立事件格式。
- 「选择…」按当前地址和密钥获取模型，不提交录音、画面或对话。普通兼容接口请求同一基址下的 `GET /models`，其他格式按相应的目录路径查询。列表可能包含不适用于当前用途的模型。没有目录、权限不足或列表里找不到时，仍可手填。豆包语音使用资源 ID，Grok TTS 使用固定格式。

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
- 自定义服务填写 HTTPS 基址，包含版本前缀，省略下表中的末尾路径。每路单独填写密钥。模型和音色填写厂商 ID。使用截图需支持图片输入。硅基流动、智谱、阶跃星辰、Groq 等兼容 OpenAI 接口的服务从这里接入。
- OpenAI 的朗读由实时模型完成，[原朗读接口](https://developers.openai.com/api/docs/deprecations)于 2027 年 1 月 6 日停用，个别字句可能与原文不完全一致。
- 失败后不会把语音、截图或密钥转发给其他服务商。

| 自定义格式 | 自动追加路径 | 数据约定 |
| --- | --- | --- |
| Audio Transcriptions | `/audio/transcriptions` | Bearer、multipart，单声道 16 kHz WAV 与 model，读取 JSON text |
| OpenAI Chat Completions | `/chat/completions` | Bearer、messages、image_url |
| OpenAI Responses | `/responses` | Bearer、input、input_image、store 关闭 |
| Anthropic Messages | `/messages` | x-api-key、anthropic-version、base64 图片 |
| [Gemini generateContent](https://ai.google.dev/api/generate-content) | `/models/{模型名}:streamGenerateContent` | x-goog-api-key、contents、inlineData |
| Audio Speech | `/audio/speech` | Bearer、model、input、voice，返回 WAV 或 PCM |

## 数据、权限与接管

「看屏幕」默认是「一直」，升级和新装相同，换服务后保持原设置。允许录屏后，Kite 能实时看到它正在操作的窗口所在显示器的完整画面，空闲时看鼠标所在的那台，包括菜单栏、程序坞和其他窗口。带标注的请求看的是画笔所在的显示器。选「一直」时，没有请求也会在画面明显变化后向推理服务发送截图（每轮最多 3 张新画面）和对话记忆，持续消耗 Token。选「干活时」，从你开始说话或交办任务看到工作结束，合并连续变化。画面可能包含敏感信息，可在「设置 → 通用」改成「从不」，此时不采集、不发送屏幕画面。光标在密码框里时不截图。

请求直连你选的服务商，数据留存和费用由各家决定。

- 本机听写时音频留在 Mac 上，听写文字用于执行请求。云端听写服务收到麦克风音频，朗读服务收到回答文字。
- 推理服务收到请求、相关记忆和操作结果。允许看屏幕并授权后，还会收到整屏截图、前台应用名、前台窗口里的文字和控件（名字、位置和当前值，不含密码框）、前台窗口对应的文件夹、文件或网址、指针位置，以及光标所在文本框里的文字（最多 4000 字，不含终端和密码框）。需要查文件时，Kite 读到的文字和图片也会发过去。
- 实时对话服务直接接收麦克风音频和操作结果。允许看屏幕并授权后，支持图像的服务还会收到更新的画面。Grok Voice 不接收画面。

密钥保存在本机钥匙串。记录、对话经过和让它记住的内容只存在本机，后两样随请求发给当前的推理或实时对话服务。更换这两项配置后，Kite 会清掉对话经过。「清空」同时清掉记录和对话经过。辅助功能权限用于操作桌面和跨应用监听按键。授权后连按两下 Esc 停止，未授权时用 ⌥ Esc。已发出的动作无法撤回。

## 工程与复核

往后台窗口送点击要用到系统未公开的接口（SkyLight），macOS 大版本更新后可能失效，失效时改为借用光标。

交互参考了 Skydive、MiniSkydive 和 Clicky。Kite 独立实现，未使用这三个项目的代码。

用 macOS 26 SDK 执行 `swift run KiteChecks` 和 `bash package.sh`，生成 `dist/Kite-0.6.6-arm64.dmg`，用固定的自签名证书签名，未公证，首次打开需在「系统设置 → 隐私与安全性」里允许。证书和更新密钥由 `Packaging/keys.sh` 在打包的 Mac 上生成一次，存在钥匙串里，公钥写进 `Info.plist`，丢了就要手动重装一次并重新授权。同时生成 `dist/appcast.xml`，和 DMG 一起传到 `Info.plist` 里 `SUFeedURL` 指向的公开发布页，标签为 `v` 加版本号。更新由 [Sparkle](https://sparkle-project.org) 完成。[Sparkle 及其依赖的许可](Packaging/Sparkle-LICENSE.txt)随应用分发。调试构建可将 `KITE_PREVIEW_DIR` 指向已有目录，离线导出界面样张。离屏预览使用模拟玻璃背景。

在仓库根目录用带有内置 WebSocket 的 Node.js 运行模拟服务。

```sh
node bench/mock.mjs --selftest
printf '%s\n' '["我来打开访达。\n> open 访达","好了。"]' > replies.json
node bench/mock.mjs replies.json bench/requests.jsonl
```

自检后服务退出。最后一条命令在本机启动 HTTP（127.0.0.1:8791）和 WebSocket（127.0.0.1:8792）。HTTP 按顺序返回数组里的文本，日志保留请求文字，图片只记字节数。WebSocket 使用固定的打开计算器示例。Kite 只接受 HTTPS 和 WSS，连接前需用受信任的本地 TLS 代理转发。
