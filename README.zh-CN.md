<p align="center">
  <img src="Cyanide/Assets.xcassets/AppIcon.appiconset/icon-ios-1024x1024.png" alt="Penumbra 图标：带发光弧线的深色圆盘" width="128">
</p>

<h1 align="center">Penumbra</h1>

<p align="center">面向 iOS 27.0 至 27.2.1 的半越狱工具。</p>

<p align="center"><a href="README.md">English</a> | 简体中文</p>

Penumbra 把 [Terminus](https://github.com/Revealer-team/Terminus) 的内核读写原语与
[Cyanide](https://github.com/kolbicz/Cyanide-terminus) 的插件层结合起来，在原生
SwiftUI 应用中提供 SpringBoard 插件、文件工具和系统工具。

> [!WARNING]
> 运行时可能导致设备崩溃或重启，部分工具修改的系统文件在重启后仍然有效。
> 请先备份，并且只在自己的设备上使用。

## 功能范围

| iOS 27 上可用 | 不提供 |
| --- | --- |
| 当前启动期间的内核读写 | 绕过 SPTM/PPL |
| 一次性 SpringBoard 插件，例如 App Switcher Grid | 运行未签名代码 |
| Process Viewer、System Info、File Browser | bootstrap 或包管理器 |
| 屏蔽 OTA 更新 | 写入系统分区 |

注销（respring）或重启后会话结束，需要重新激活。

以下功能在 iOS 27 上可见但已禁用，应用内会显示原因：

- **实时插件：** StatBar、NSBar、NiceBar Lite、Axon Lite、Gravity Lite、Themer、
  SnowBoard Lite、LiveWP、Dynamic Stage Lite、FastLockX Lite、QuickLoader、RepoTweaks
- **需要其他系统进程的功能：** Force Quit、Location Simulator、Powercuff、
  CarPlay without Siri、JIT Enabler、App Decrypt
- **尚未适配：** iPad Dock、SpringBoard Tools

## 兼容性

机型和 iOS build 都必须与内置 profile 完全匹配。可在“设置 → 通用 → 关于本机”中点按
iOS 版本查看 build。

| 设备 | iOS | 状态 |
| --- | --- | --- |
| iPhone 16（`iPhone17,3`） | 27.0.1（`24A446`） | 已用 Penumbra 测试 |
| 其他 iPhone 13 至 18 机型、iPhone Duo | 27.0 至 27.2.1，因机型而异 | 以上游为准，见 [Beta 4 机型列表](docs/releases/RELEASE_NOTES_BETA_4.md#supported-iphones-on-ios-27) |
| iPhone 11 系列、iPhone SE（第 2 代） | 27.2、27.2.1 | 插件暂不可用，部分文件工具可能可用 |
| iPhone 12 系列 | 所有版本 | 内核访问失败，已关闭 |
| iPad | 所有版本 | 不支持 |
| 所有设备 | 27.3 及以上 | 不支持，Apple 已修复漏洞 |

## 安装

1. 从[最新版本](https://github.com/TararaDotJoshua/penumbra/releases/latest)下载 IPA。
2. IPA 未签名。请用 AltStore 或 Sideloadly 安装，或使用自己的证书签名。
3. 打开 Penumbra 并激活。

也可以在 AltStore 中添加此源：

```text
https://raw.githubusercontent.com/TararaDotJoshua/penumbra/main/source.json
```

## 构建

需要 Mac 和带 iOS 27 SDK 的 Xcode。

```sh
git clone https://github.com/TararaDotJoshua/penumbra.git
cd penumbra
./build.sh
```

未签名的 arm64e IPA 会写入 `build/Penumbra-<version>.ipa`。也可以在 Xcode 中打开
`Cyanide.xcodeproj`，使用 **Cyanide** scheme 构建。

运行测试：`./scripts/run-tests.sh`，不需要设备。

## 参与贡献

欢迎提交问题和设备测试结果。请参阅 [CONTRIBUTING.md](CONTRIBUTING.md)；
私密报告请参阅 [SECURITY.md](SECURITY.md)。

## 致谢

- [Terminus](https://github.com/Revealer-team/Terminus)（Revealer 团队）：内核读写
- [Cyanide-terminus](https://github.com/kolbicz/Cyanide-terminus)（Kolbicz）：插件层与 iOS 27 支持
- [Cyanide](https://github.com/zeroxjf/cyanide)（zeroxjf）：原始应用
- [SemiJB27](https://github.com/mingzi88066/SemiJB27)（mingzi88066）：Penumbra 的起点
- [Mariaax/penumbra](https://github.com/Mariaax/penumbra)：上游 Penumbra 仓库，包含 soci-art 等人的工作

各插件和工具的作者见[上游 README](docs/upstream/README.md) 和
[Beta 4 说明](docs/releases/RELEASE_NOTES_BETA_4.md#credits)。

## 许可证

Penumbra 采用 [AGPL-3.0](LICENSE)。源自 Terminus 的部分采用
[GPL-3.0](Cyanide/terminus/LICENSE-Terminus-GPL-3.0.txt)，详见
[Terminus 声明](Cyanide/terminus/NOTICE-Terminus.txt)。其他第三方组件保留各自的许可证。
