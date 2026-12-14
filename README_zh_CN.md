<div>

[**English**](README.md)

</div>

## XFlclash

XFlclash 是 [FlClash](https://github.com/chen08209/FlClash) 的二次开发，品牌 Xboard 客户端业务在 `lib/xboard/` 中维护。当前产品采用形态 A「首页 / 节点 / 商店 / 我的」界面，FlClash 底座继续负责内核、VPN、代理、Profile 和平台集成。当前底座版本及源码固定点见[升级基线](docs/maintainers/UPGRADE_BASELINE.md)；原生发行/设备验收状态另见 Docs/STATUS。

### 项目文档与开发入口

从[客户端维护入口](docs/README.md)查看当前状态、访问条件、工作区准备、任务流程和验收。SDK与共享Docs是私有平级仓库，访问与准备方法统一见该入口。

获授权后，按 [Release Package 流程](docs/maintainers/WORKFLOWS.md#github正式构建需单独授权)构建 XFlclash 品牌客户端。

[协作规则](AGENTS.md) · [产品变更](CHANGELOG_XBOARD.md) · [安全决定](SECURITY.md)

## FlClash 上游参考

下方预览和下载链接均属于上游 FlClash，不适用于 XFlclash 品牌客户端。保留 FlClash 原作者归属及 [GPL-3.0 许可证](LICENSE)。

[![Downloads](https://img.shields.io/github/downloads/chen08209/FlClash/total?style=flat-square&logo=github)](https://github.com/chen08209/FlClash/releases/)[![Last Version](https://img.shields.io/github/release/chen08209/FlClash/all.svg?style=flat-square)](https://github.com/chen08209/FlClash/releases/)[![License](https://img.shields.io/github/license/chen08209/FlClash?style=flat-square)](LICENSE)

[![Channel](https://img.shields.io/badge/Telegram-Channel-blue?style=flat-square&logo=telegram)](https://t.me/FlClash)

基于ClashMeta的多平台代理客户端，简单易用，开源无广告。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="上游 FlClash 桌面端与移动端预览" src="snapshots/preview.png" width="92%">
  </picture>
</p>

## Features

✈️ 多平台: Android, Windows, macOS and Linux

💻 自适应多个屏幕尺寸,多种颜色主题可供选择

💡 基本 Material You 设计, 类[Surfboard](https://github.com/getsurfboard/surfboard)用户界面

☁️ 支持通过WebDAV同步数据

✨ 支持一键导入订阅, 深色模式

## Use

### Linux

⚠️ 使用前请确保安装以下依赖

   ```bash
    sudo apt-get install libayatana-appindicator3-dev
    sudo apt-get install libkeybinder-3.0-dev
   ```

### Android

支持下列操作

   ```bash
    com.follow.clash.action.START
    
    com.follow.clash.action.STOP
    
    com.follow.clash.action.TOGGLE
   ```

## 下载上游 FlClash

<a href="https://chen08209.github.io/FlClash-fdroid-repo/repo?fingerprint=789D6D32668712EF7672F9E58DEEB15FBD6DCEEC5AE7A4371EA72F2AAE8A12FD"><img alt="Get it on F-Droid" src="snapshots/get-it-on-fdroid.svg" width="200px"/></a> <a href="https://github.com/chen08209/FlClash/releases"><img alt="Get it on GitHub" src="snapshots/get-it-on-github.svg" width="200px"/></a>

## 构建上游 FlClash

[FlClash v0.9.5 构建说明](https://github.com/chen08209/FlClash/blob/deba70d80d2af509171f9c6465de9d14719f0399/README_zh_CN.md#从源码构建)仅适用于单独检出的上游仓库。构建 XFlclash 请从[客户端维护入口](docs/README.md)开始。

## Star

支持开发者的最简单方式是点击页面顶部的星标（⭐）。

<p style="text-align: center;">
    <a href="https://api.star-history.com/svg?repos=chen08209/FlClash&Date">
        <img alt="start" width=50% src="https://api.star-history.com/svg?repos=chen08209/FlClash&Date"/>
    </a>
</p>
