# 翻译喵 (Fanyimiao)

基于 [`PiyotaHu/muxiva`](https://github.com/PiyotaHu/muxiva) 的极简双向实时翻译 App（Android + iOS），专为德国交流场景设计。

<p align="center">
  <img src="ios/Fanyimiao/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png" width="128" alt="翻译喵" />
</p>

## 核心功能

- **上框（对方 · `DE / EN → 中`）**：持续实时收音，每句自动换行滚动（最新句大号加粗），右上角配备 **真实音量驱动 7 柱波形 + `Pause ||` 按钮**，支持断线与从开眼模式返回时自动无感重连。
- **下框（我 · `中 → DE / EN`）**：**按住说话（Push-to-Talk）**，双震动反馈 + 3 层液态蓝水波纹扩散 + 左右对称实时音量波形；松开补发 `360ms` 尾静音立即结句，流畅原速播报德语或英语。
- **开眼模式（`👁` 实景 AR 翻译）**：端侧离线 OCR（Android ML Kit Latin / iOS Apple Vision）+ 批处理 `qwen-mt-flash` + 半透明玻璃覆盖框（`63%` 透明度、细白边）+ 空间 `IoU` 与文字相似度去重（无拖影），右上角可一键切换 `中 | EN`，Android 端另附 `qwen3-vl-plus` **「精翻」**。
- **降噪 & 回声消除**：硬件 AEC/NS/AGC + 软件 DSP（80 Hz 二阶巴特沃斯高通滤波 + 柔和自适应噪声门限 + 软限幅），播报期间自动挂起麦克风防自回声。
- **极致低延迟链路**：默认 **`fun-asr-realtime`（原生二进制 PCM）+ 预热 Keep-Alive SSE `qwen-mt-flash`（首字 ~128–148 ms）+ 常驻预热 `qwen3-tts-flash-realtime`**，免填 `Workspace ID`。

## 目录结构

```text
muxiva-de-translator/
├── graphs/de-zh-translator.v1.json   # Muxiva Graph v1 拓扑声明（双端共享）
├── rust-core/                        # 内嵌 muxiva-core 的 Rust JNI 核心（可选编译）
├── android/                          # Kotlin + Jetpack Compose + Haze（v0.5.0，真机已验证）
├── ios/                              # SwiftUI + AVAudioEngine + Apple Vision（1:1 复刻，支持 XcodeGen）
└── scripts/build-android-rust.sh     # cargo-ndk 交叉编译脚本
```

## 快速构建

### Android
在 `android/local.properties`（**已在 `.gitignore` 中忽略，切勿提交**）填写：
```properties
sdk.dir=/path/to/Android/sdk
dashscope.apiKey=your_api_key_here
dashscope.baseUrl=https://dashscope.aliyuncs.com/compatible-mode/v1
```
然后构建：
```bash
cd android
gradle :app:assembleDebug
```
*(若不填 `local.properties`，也可直接构建安装后在 App 右上角设置中录入，存入 `EncryptedSharedPreferences`。)*

### iOS（macOS + Xcode 15+）
```bash
cd ios
brew install xcodegen   # 可选
xcodegen generate
open Fanyimiao.xcodeproj
```
运行到真机后，在 App 右上角设置中填写阿里云百炼 API Key（**仅存 iOS Keychain**）。

## 安全说明

仓库**不包含任何 API Key**。请勿将 `local.properties`、`*.apk` 或任何真实 `sk-...` 密钥提交至 Git。
