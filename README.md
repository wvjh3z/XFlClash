<div>

[**简体中文**](README_zh_CN.md)

</div>

## XFlclash

XFlclash is a fork of [FlClash](https://github.com/chen08209/FlClash), with a branded Xboard client in `lib/xboard/`. The current product uses the Form A Home / Nodes / Shop / Mine interface; FlClash continues to provide the core, VPN, proxy, Profile and platform integration. The active upstream version and source revisions are recorded in the [upgrade baseline](docs/maintainers/UPGRADE_BASELINE.md); native release/device acceptance is tracked separately in Docs/STATUS.

### Project documentation

Start at the [maintenance guide](docs/README.md): current state, access, setup, task procedures and acceptance. The SDK and shared Docs are private sibling repositories; obtain authorized access using that guide.

For authorized XFlclash builds, follow the [多平台正式构建 (release packaging) workflow](docs/maintainers/WORKFLOWS.md#github正式构建需单独授权).

[Contributor rules](AGENTS.md) · [Product changelog](CHANGELOG_XBOARD.md) · [Security decisions](SECURITY.md)

## Upstream FlClash reference

The preview and downloads below are for upstream FlClash, not the branded XFlclash client. FlClash's original authorship and [GPL-3.0 license](LICENSE) are retained.

[![Downloads](https://img.shields.io/github/downloads/chen08209/FlClash/total?style=flat-square&logo=github)](https://github.com/chen08209/FlClash/releases/)[![Last Version](https://img.shields.io/github/release/chen08209/FlClash/all.svg?style=flat-square)](https://github.com/chen08209/FlClash/releases/)[![License](https://img.shields.io/github/license/chen08209/FlClash?style=flat-square)](LICENSE)

[![Channel](https://img.shields.io/badge/Telegram-Channel-blue?style=flat-square&logo=telegram)](https://t.me/FlClash)

A multi-platform proxy client based on ClashMeta, simple and easy to use, open-source and ad-free.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="Upstream FlClash on desktop and mobile" src="snapshots/preview.png" width="92%">
  </picture>
</p>

## Features

✈️ Multi-platform: Android, Windows, macOS and Linux

💻 Adaptive multiple screen sizes, Multiple color themes available

💡 Based on Material You Design, [Surfboard](https://github.com/getsurfboard/surfboard)-like UI

☁️ Supports data sync via WebDAV

✨ Support subscription link, Dark mode

## Use

### Linux

⚠️ Make sure to install the following dependencies before using them

   ```bash
    sudo apt-get install libayatana-appindicator3-dev
    sudo apt-get install libkeybinder-3.0-dev
   ```

### Android

Support the following actions

   ```bash
    com.follow.clash.action.START
    
    com.follow.clash.action.STOP
    
    com.follow.clash.action.TOGGLE
   ```

## Download upstream FlClash

<a href="https://chen08209.github.io/FlClash-fdroid-repo/repo?fingerprint=789D6D32668712EF7672F9E58DEEB15FBD6DCEEC5AE7A4371EA72F2AAE8A12FD"><img alt="Get it on F-Droid" src="snapshots/get-it-on-fdroid.svg" width="200px"/></a> <a href="https://github.com/chen08209/FlClash/releases"><img alt="Get it on GitHub" src="snapshots/get-it-on-github.svg" width="200px"/></a>

## Building upstream FlClash

The [FlClash v0.9.5 build instructions](https://github.com/chen08209/FlClash/blob/deba70d80d2af509171f9c6465de9d14719f0399/README.md#build-from-source) apply only to a separate checkout of the upstream repository. For XFlclash, use the [fork's maintenance guide](docs/README.md).

## Star

The easiest way to support developers is to click on the star (⭐) at the top of the page.

<p style="text-align: center;">
    <a href="https://api.star-history.com/svg?repos=chen08209/FlClash&Date">
        <img alt="start" width=50% src="https://api.star-history.com/svg?repos=chen08209/FlClash&Date"/>
    </a>
</p>
