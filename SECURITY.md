# 安全说明（XFlClash fork — Xboard 模块）

本文件记录本 fork 的 Xboard 模块（`lib/xboard/`）相关的安全设计与**已知风险接受决策**。
FlClash 上游自身的安全策略见上游仓库。

---

## 已知风险：全部管理流量 TLS 证书全放行（含登录凭据）

**状态**：⚠️ 已接受（用户知情决策；Bootstrap 2026-06-01，扩展到全部管理流量 2026-06-19；2026-10-17再次明确业务请求与教程统一放行，第三方组件和节点协议保持现状）

### 决策记录

**2026-06-01（Bootstrap）**：原设计（θ-1 / 决策 #12）要求 Bootstrap 远端拉取走**严格 TLS 校验**。
负责人在充分知情下决定改为**证书全放行**，与 FlClash 上游全局 `HttpOverrides`（`badCertificateCallback => true`）一致。

**2026-06-19（扩展到全部管理流量）**：负责人决策「相比安全性，优先可用性」，把证书全放行
**扩展到所有 Xboard 出站管理流量**——包括 **SDK API 通道（登录 / 注册 / 账号 / 套餐 / 订单 / 支付 / 版本检查）**。

负责人确认原话：
> "相比于安全性，我优先考虑可用性。API endpoint / config.json 证书也放行。"

**原因**：config.json 下发的 endpoint 可能是**裸 IP**（无匹配证书），标准 TLS 校验必失败 → 连不上；可用性优先于 TLS 身份保护。

**当前实现**：
- **2026-12-24 工作区例外：打开官网**。用户允许传递快捷登录临时码的新增目的地仅限本次经正常 HTTPS 证书校验的面板下发的 HTTPS 官网。SDK `getLoginSites()` 独立匿名读取名单，覆盖宿主可能放行无效证书的回调；名单验证失败时不采用其中任意地址，沿用默认 HTTPS 官网。网站探测也独立校验证书，不携带凭据、不接受重定向。默认官网配置和快捷登录签发仍使用原有 SDK 策略，原有管理通道风险仍在。运营方必须控制全部候选域名、部署目录与其页面脚本；任何一个获准站点都可能接收一次性登录码。详见[打开官网与快捷登录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#打开官网与快捷登录)。
- 宿主 `FlClashHttpOverrides` 通过 `allowBadCertificateForReader` 读取 `appSettingProvider.checkCertificate`，返回 `!checkCertificate`：开启“校验TLS证书”时拒绝无效证书，关闭时放行。品牌出口IP等继承该回调的请求随此开关；下列Xboard独立业务通道另有明确放行策略，不能由宿主开关推断它们恢复严格验证。代理路由是独立策略：业务请求继承全局连接状态，不再强制直连。见[实际实现](lib/common/http.dart)。
- 客户端 `XboardReleaseHttp`（`lib/xboard/services/xboard_release_dio.dart`）集中 UA 与证书策略：
  - **release dio**（config.json / 加密订阅 / 软件更新下载）：`badCertificateCallback => true`。
  - **SDK HttpService**（登录/账号/订单/支付/版本检查等）：生产注入 `HttpConfig.allowBadCertificate=true`；普通 HttpClient 与显式 SOCKS 自行创建的 TLS 共用该证书决策。
  - **教程资源**：Android/macOS 服务端信任回调返回 PROCEED；Windows 独立 WebView2 环境传 `--ignore-certificate-errors`。原生 WebView 不继承 Dart 回调，必须分别接线。
- 客户端未启用 `enableCertificatePinning`；SDK 保留其他调用方显式启用该功能时的既有语义，没有为客户端增加新的验证限制。
- 按本次明确范围，Crisp、Sentry 原生/早期发送、mihomo 节点协议和系统浏览器保持现状；不能把上述放行称为这些组件也全局生效。不修改系统证书库。调用链、平台边界与验收见[当前架构](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#教程正文的渲染与网页兼容边界)。

### 风险说明

- 管理流量可能在 VPN 隧道建立**之前 / 之外**走直连；全放行后恶意 WiFi / 运营商劫持 / DNS 污染可冒充服务端 MITM。
- ⚠️ **登录 / 账号通道现也全放行**（2026-06-19 新增暴露面，原仅 Bootstrap）→ 用户邮箱 / 密码 / token 在明网 MITM 下理论上可被截获或篡改。
- **缓解层不对称**：能 AES-256-GCM 校验的内容（config.json envelope / 加密订阅密文）仍有**完整性保护**（无 AES key 不可伪造）；但**纯 API 请求（登录等）无此加密层**，TLS 关闭后无身份/完整性防线。

### 历史说明订正

上方2026-06-01决定中的“与上游全局放行一致”描述当时依据，不是当前宿主实现；当前宿主开关与Xboard独立业务放行须按“当前实现”分别判断。

旧文档曾将“自建 IOHttpClientAdapter”解释成“不继承 HttpOverrides”，源码不支持此结论：其工厂中的 `HttpClient()` 仍调用宿主 override。当前 SDK 生产配置另外显式传 `allowBadCertificate=true`，不依赖这一隐式继承；SOCKS 库的独立 TLS 则必须另传回调。本节不据旧注释推断历史设备是否实际严格验证。

### 恢复安全的建议路径（优先级递增）

1. 仅对特定主机 / 证书指纹放行（cert pinning 白名单），其余严格；**尤其登录 / 账号凭据通道优先恢复严格**。
2. 后端裸 IP 端点改配有效证书的域名 → 可对 API 通道恢复严格 TLS（订阅/bootstrap 若仍用裸 IP 则保留放行）。

---

## Bootstrap envelope 加密（D58，保留）

- Bootstrap JSON 内容用 **AES-256-GCM** 加密；客户端编译期经 dart-define 注入 flavor 对应 AES key（32 字节 base64）。
- 布局：`base64( nonce(12B) || ciphertext || tag(16B) )`；AAD 固定 `xboard-bootstrap-v1`。
- AES key **绝不进 git**（D58 / conventions §7.1）：仓库内占位空值，build 时经 CI secrets / 本地 `flavor_defines.json`（gitignored）注入。
- nonce 每次加密随机生成、随密文传输（公开，不保密、不写死在客户端）。

## Token 存储

- 移动端：`flutter_secure_storage` + Android `EncryptedSharedPreferences`（θ-10）；`allowBackup=false` 防卸载重装残留。
- Linux 桌面无 D-Bus / gnome-keyring 时降级 AES-256-GCM 加密 SharedPreferences（ζ1）。


## v0.9.2 品牌全新安装默认值（决定日期2026-10-29）

用户要求全新安装默认关闭“校验TLS证书”。在既有启动接缝、网络层初始化前应用，保留已有用户的开关选择；不修改系统证书库、第三方原生组件或节点协议各自的TLS字段。当前实现与验证状态以Docs/ARCHITECTURE的“v0.9.2 品牌首次TLS默认值”和STATUS为准。本节历史管理流量独立放行策略仍保留，不能把用户打开宿主开关理解为Xboard API自动恢复严格验证。
