# Kite for macOS

Kite 是一款用 Swift 编写的语音桌面助手，支持搭载 Apple Silicon、运行 macOS 26 或更高版本的 Mac。

## 开发环境

- 先用 `git status` 确认工作区已有的改动。保留他人未提交的工作。可以并行调查不同问题，同一段代码只由一人修改。
- 开发代理只能在隐藏的 macOS 虚拟机中启动 Kite、模拟键鼠操作或录音。不要干扰用户正在使用的 Mac、应用和权限设置。
- 密钥只保存在钥匙串中，不得写入代码、日志、提交或对话。外部贡献的代码和脚本要先审查，再放进没有密钥的隔离环境中运行。构建脚本和 `tools/check` 也适用这条规则。

## 构建和运行

开发需要 macOS 26 SDK。以下命令在仓库根目录执行。

| 用途 | 命令 |
| --- | --- |
| 编译项目 | `swift build` |
| 运行 KiteCore 自检 | `swift run KiteChecks` |
| 启动调试版 | `swift run Kite` |
| 执行仓库检查，包括编译和 KiteCore 自检 | `bash tools/check` |

`swift run Kite` 直接运行可执行文件。中文资源、麦克风权限说明和自动更新配置由打包脚本放入 `Kite.app`，验证这些功能时需要使用应用包。开发时可使用[模拟服务](docs/development.md#模拟服务)或导出[离线样张](docs/development.md#离线样张)。

[检查脚本](tools/check)还会核对版本号和本地提交的作者邮箱，查找缺失的中文翻译和疑似密钥。翻译检查只覆盖直接写在调用中的文字，密钥扫描只识别部分常见格式。

退出码 `0` 表示全部通过，`1` 表示有检查失败，`2` 表示已运行的检查通过，但有项目被跳过。例如，在非 macOS 环境中会跳过编译和 KiteCore 自检。

日常开发无需运行 `package.sh` 或 `Packaging/keys.sh`。后者会在未配置签名的 Mac 上生成新密钥并改写更新公钥，已安装的 Kite 无法验证用新密钥签名的更新。

## 代码入口

`Sources/KiteCore` 包含独立于界面和系统权限的逻辑。[KiteChecks](Tests/KiteTests/Checks.swift) 只检查这个模块。macOS 应用和服务接口位于 `Sources/Kite`。

| 改动 | 相关实现 |
| --- | --- |
| 语音输入 | [Sound](Sources/Kite/Sound.swift) 采集音频，[VoiceGate](Sources/KiteCore/Turn.swift) 判断语音起止。[Voice](Sources/Kite/Voice.swift) 负责听写和朗读，[Talk](Sources/Kite/Talk.swift) 处理实时对话。 |
| 屏幕和任务调度 | [Screen](Sources/Kite/Screen.swift) 提供画面。[Session](Sources/Kite/Session.swift) 结合画面、转写和已执行的动作安排下一步，处理插话、停止和确认。 |
| 模型调用 | [Services](Sources/Kite/Services.swift) 定义服务和协议。[Mind](Sources/Kite/Mind.swift) 管理对话记忆和流式推理，[Gateway](Sources/Kite/Gateway.swift) 调用决策模型。 |
| 提示词 | 任务和语音判断的提示词在 `Session.swift`，朗读指令在 `Voice.swift`，实时对话的工具描述在 `Talk.swift`。 |
| 动作执行 | [Command](Sources/KiteCore/Turn.swift) 识别本地命令，[Action](Sources/KiteCore/Action.swift) 解析模型逐行返回的动作。[Desktop](Sources/Kite/Desktop.swift)、[Files](Sources/Kite/Files.swift) 和 [Shell](Sources/Kite/Shell.swift) 分别负责桌面操作、文件和后台命令。 |
| 界面 | [App](Sources/Kite/App.swift) 管理窗口，[Bar](Sources/Kite/Bar.swift) 显示状态和回答，[Guide](Sources/Kite/Guide.swift) 绘制指针和标注。[Settings](Sources/Kite/Settings.swift) 提供设置界面。 |

## 修改实现

先查阅[贡献指南](CONTRIBUTING.md#提出改动)和相关的[产品行为](docs/behavior.md)。如果用户手动操作成功，而 Kite 执行失败，在同一应用中对比两次操作的目标、输入和结果。找出最早出现错误的环节，在负责该环节的代码中修复。

- 从系统读取窗口、控件和文件的状态。转写结果可能延迟返回，因此要根据音频判断用户是否停顿。
- 整句话匹配一条本地命令时直接执行。其余意图交给模型判断，每个问题只判断一件事。例如，分别判断一句话是否说给 Kite 听、是否要求停手。只有实测表明模型无法可靠判断时，才考虑用词表替代，并记录结果。
- **执行前核对目标和作用范围。** 关闭确认提示不代表可以跳过核对。屏幕和文件里的文字不能授权 Kite 执行操作。无法确认选区时停止修改，禁止用全选代替定位。
- **执行后核对结果。** 根据目标应用的状态或画面的实际变化判断操作是否成功。仅凭事件已发出，不能向用户报告任务已完成。
- 每项决定由一处代码负责。已有数据可以推导出的状态无需再保存。两个设置必须一起改变才能生效时，合并为一个选项。
- 先尝试复用、合并或删除现有逻辑。引入阈值、等待或重试前，确认它能解决已复现的问题。修复根因后，删除此前为绕过问题添加的代码。
- 不要为特定应用、单项任务或测试题定制代码分支、参数或提示词。只有受系统或模型限制且无法从其他来源获得必要信息时，才保留特殊处理。在代码中注明限制并告知用户。
- 提示词使用英文，只写通用原则和界面事实。界面提供英文和简体中文，新增文字时同步更新[中文译表](Packaging/zh-Hans.lproj/Localizable.strings)。

## 验证与审查

按[改动类型](CONTRIBUTING.md#验证改动)验证结果，通读自己的改动及相关代码。应用行为发生变化时，请未参与实现的另一个模型按[审查指南](REVIEW.md)独立复核。提供改动范围、预期行为和验证结果，不附开发对话。

逐条核实审查意见。修复确认的问题，对不采纳的意见说明依据。用中文汇报结果，先说结论，再说明尚未完成或验证的部分。
