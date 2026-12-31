# 构建与发布

## 系统接口

往后台窗口送点击要用到系统未公开的接口（SkyLight），macOS 大版本更新后可能失效，失效时改为借用光标。

## 打包

源码版本 0.6.6。用 macOS 26 SDK 执行 `swift run KiteChecks` 和 `bash package.sh`，生成 `dist/Kite-0.6.6-arm64.dmg`，用固定的自签名证书签名，未公证，首次打开需在「系统设置 → 隐私与安全性」里允许。

证书和更新密钥由 `Packaging/keys.sh` 在打包的 Mac 上生成一次，存在钥匙串里，公钥写进 `Info.plist`，丢了就要手动重装一次并重新授权。

## 发布

打包时同时生成 `dist/appcast.xml`，和 DMG 一起传到 `Info.plist` 里 `SUFeedURL` 指向的公开发布页，标签为 `v` 加版本号。更新由 [Sparkle](https://sparkle-project.org) 完成。[Sparkle 及其依赖的许可](../Packaging/Sparkle-LICENSE.txt)随应用分发。

## 离线样张

调试构建可将 `KITE_PREVIEW_DIR` 指向已有目录，离线导出界面样张。离屏预览使用模拟玻璃背景。

## 模拟服务

在仓库根目录用带有内置 WebSocket 的 Node.js 运行模拟服务。

```sh
node bench/mock.mjs --selftest
printf '%s\n' '["我来打开访达。\n> open 访达","好了。"]' > replies.json
node bench/mock.mjs replies.json bench/requests.jsonl
```

自检后服务退出。最后一条命令在本机启动 HTTP（127.0.0.1:8791）和 WebSocket（127.0.0.1:8792）。HTTP 按顺序返回数组里的文本，日志保留请求文字，图片只记字节数。WebSocket 使用固定的打开计算器示例。Kite 只接受 HTTPS 和 WSS，连接前需用受信任的本地 TLS 代理转发。
