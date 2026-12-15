# 当前升级对照基线与功能归属

用途：记录品牌 A/B 实际维护的功能、复用的底座行为和对应接缝。当前底座是 **FlClash v0.9.5**；下文标为“原版0.9.2”的链接是首次审计的历史对照。流程见 [UPGRADING](UPGRADING.md)，接缝登记见 [PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md)，机器定位见 [FLCLASH_ANCHORS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/FLCLASH_ANCHORS.md)，设备及发布证据见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)。

## 基线身份

**当前主线**：FlClash v0.9.5 上游 `deba70d80d2af509171f9c6465de9d14719f0399`，升级对照见[行为差异](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md)。用 `git ls-tree HEAD core/Clash.Meta plugins/prism_ui` 核对当前 gitlink；工具链、发行 SDK 和模块 CI 输入分别读 [native_toolchain.json](../../tool/native_toolchain.json)、[release-config.json](../../tool/release-config.json) 和 [xboard-ci.yml](../../.github/workflows/xboard-ci.yml)。各安装包所含改动按构建快照判断。

**升级前维护快照（2026-12-09，非成品版本）：**客户端业务源码 `3bdb8f483d239430c9fdb5642f5a026c76860a7d`，配套 SDK `2cb06d2569fffc6370a44ac4427cafabaf6b41df`，接缝资料 `8205cf7f7233db3213b53ed56b90541c003ce695`。核对接缝的原版是 `be84736605527034689c95bf27828ff27d912c5e`，不是品牌提交。品牌源码与此上游的 Core/Prism gitlink 相同，分别为 `024245dc72bc92f48237f865119afe0cd53ac9e6`、`63450c0ac0e8e1b2c0f3ed4ad7926dc94e083185`；Flutter 固定 `3.47.6`。本地 Core CA 文件不是额外源码版本。

**重现区别：**上述客户端提交原有的发行配置仍指向旧 SDK `3eb13230`，模块 CI 的 Docs 默认值为 `75995a33`。本次维护对齐 [发行 SDK](../../tool/release-config.json) 和 [模块 CI 默认输入](../../.github/workflows/xboard-ci.yml)；单独检出旧客户端提交不会得到这两项修订。运行历史成品用各自构建记录，不以三仓 `main` 倒推。

上轮主线底座为v0.9.3（固定上游`be84736605527034689c95bf27828ff27d912c5e`）。下表及下文原版v0.9.2链接保留为冻结对照，不能将其当作当前底座；v0.9.3逐功能变化、已接受差异和实际证据见[本轮核查表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/behavior-differences.md)，当前缺口见STATUS。当前行为应结合该表后续变化及真实源码读取。

**历史比较轴**：上轮升级是旧品牌 `5ad809b2` 所用原版 v0.9.2 `7fd417fb` → v0.9.3 `be847366`，见[冻结输入](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/baseline.json)。之后的 B42/A54 `1279feb0` → B44/A57 `c91b4834` 是同底座上的品牌演进，不是再次升级 FlClash：两端 Core gitlink 均为 `024245dc`、Prism 均为 `63450c0a`，SDK 固定输入从 `a25c33b` 到 `54254a4`。两品牌、草稿、8081 测试渠道及未验范围见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)。核对冻结身份用 `git ls-tree <品牌提交> core/Clash.Meta plugins/prism_ui` 和 `git show <品牌提交>:tool/release-config.json`，不读取工作区脏子模块作为发布输入。

下表保留2026-10-30首次审计输入；当前行为结合后续提交及对应功能段核对，实际HEAD和未提交差异读取Git。Core CA临时差异不作为底座行为依据。

| 对象 | 冻结对照／真源 | 边界 |
| --- | --- | --- |
| 当前维护分支 | 三仓main | 升级分支保留历史，不作为默认操作入口 |
| 冻结审计时品牌客户端 | `dd61c4e9884b8bbd4d5b5d06b67ff1797523f429` | 仅该冻结点的运行时源码与#144/#146构建源码2959e792一致，非完整Git树一致（文档/CI引用/编号等有差异）；冻结点后还包括F19资源变化、1968175a的F11/F16更新选源和8ecc8c6e的F06订阅保存/恢复、ef8c2866的错误分类与恢复目录归属清理；本表结合对应功能段维护，不代表当前全部实现 |
| 原版FlClash | v0.9.2，`7fd417fb9a9a277c6a9339a8ac87f907df7c25f7` | 下文原版链接固定该commit；不能用品牌HEAD或移动的upstream/main替代 |
| 审计时SDK | `aef9d33525054e09fccaa71ad9cdb480f1f88f39` | 冻结审计输入；当前发行引用读取[release-config.json](../../tool/release-config.json)，不能凭Docs版本猜SDK版本 |
| 审计起点Docs | `2653d9853a1dbab3ffa88cb057b58ec58a6e360d` | 细化前的冻结文档起点；本文随后随main交付，当前CI引用以[xboard-ci.yml](../../.github/workflows/xboard-ci.yml)为准 |
| 冻结原版内核gitlink | `c5062921054902b25215a6a933e72ccd714c9bfa` | 旧v0.9.2对照；当前gitlink读取Git。active的CA脏修改独立保留，不提交、不用它反推官方源码 |
| 追溯基线 | 原版v0.9.1 `8d4f9744948751f1273fe871e1d05276fac09b0e`；旧品牌v0.8.93 `ae148e64694ab276c35796f95d77f6bbbe25f0d2` | 只追溯历史，不恢复旧工具链，不把旧品牌代码称为原版 |
| 工具和物理路径 | [native_toolchain.json](../../tool/native_toolchain.json)、锁文件、[WORKSPACE](WORKSPACE.md) | active为唯一开发入口；本机upstream/FlClash-v0.9.2是只读便利副本，Git对象是依据，CI不依赖该副本 |

## 分类与证据用法

分类标签采用[UPGRADING的三个原则](UPGRADING.md#先按本项目实际使用方式分类再决定适配)；本表只记录具体功能归类，不重复维护规则。
- “用户要求”只引用已确认产品决定；“维护约束”来自安全重入、数据归属及统一验收，不冒充用户逐字决定；“当前实现”是源码事实；“限制”不应固化成升级后必须保留的行为。
- **F01—F28稳定不改号**，a/b子项用于拆同一功能的层次；S01—S09只是本文的接缝索引组，**不是新接缝、锚点或数量**；P为平台入口，U为未接入，UB-GAP为本表局部缺口，不占用项目已有D/G编号；缺口对应关系与当前状态见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引)。测试链接仅证明入口存在，本轮不运行Flutter/Dart或构建。
- 关系字段区分**输入/直接调用**与**下游/联查**：后者表示升级影响范围，不宣称页面直接调用彼此；同一个宿主事件的并列消费者也不是串行处理链。
- 下文F项默认适用于**品牌A和品牌B × Android/Windows/macOS/Linux**；平台专属差异必须叠加P表，不以共用代码代替各品牌成品或原生验收。iOS 只做共享影响分析；Windows ARM64 已进入正式矩阵，制包与设备支持面仍分开验收。

旧v0.9.2基线的包/相对导入、导出候选及配置/入口清单见[只读依赖报告](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.2/DEPENDENCY_CONFIG_REACHABILITY.md)；v0.9.3后续依赖审查见[升级入口](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/README.md)。这是报告模式，不能替代符号解析、运行证明或现有禁止规则。

## 主链路逐项对照

| ID | 行为 | 三原则归类 |
| --- | --- | --- |
| [F01](#f01) | 启动、就绪与入口分流 | 自有+复用 |
| [F02](#f02) | Bootstrap、缓存与fallback | 自有 |
| [F03](#f03) | API竞速、换址与异常恢复 | 自有 |
| [F04](#f04) | 物理网络、VPN有效状态与前后台 | 自有接线+复用事件 |
| [F05](#f05) | 登录、登出与会话持久化 | 自有+平台存储依赖 |
| [F06](#f06) | 加密订阅到Profile及内核应用 | 自有下载/文件写入+复用校验与Profile应用 |
| [F07](#f07) | 套餐、订单和支付 | 自有业务、外部收银台与支付应用 |
| [F08](#f08) | 连接、断开、暂停和恢复 | 自有展示+复用执行 |
| [F09](#f09) | 智能／全局模式及入口一致性 | 自有规则+复用模式执行 |
| [F10](#f10) | 节点列表与当前选择 | 自有页面+复用分组/选择 |
| [F11](#f11) | 出口IP探测、调度与显示 | 自有探测+复用网络/路由通知 |
| [F12](#f12) | 节点测速与首页延迟 | 自有调度+复用Core探测 |
| [F13](#f13) | 系统代理、TUN、DNS、IPv6与Geo更新 | 复用执行+自有首次默认/Geo调度 |
| [F14](#f14) | TLS及HTTP代理政策 | 自有业务政策+复用宿主 |
| [F15](#f15) | 更新检查与24小时时窗 | 自有调度/面板版本协议 |
| [F16](#f16) | 下载、安装交接与退出 | 自有更新能力+复用退出/安装器 |
| [F17](#f17) | Crisp客服 | 自有接入+第三方SDK |
| [F18](#f18) | 教程与链接导航 | 自有阅读器+平台WebView |
| [F19](#f19) | 品牌身份、目录、图标及并存 | 自有隔离+复用平台集成 |
| [F20](#f20) | 数据库、旧数据迁移及恢复 | 复用主库+自有归属/有限重试 |
| [F21](#f21) | 主题、字体、设置与界面外壳 | 自有外壳+部分复用主题；字体衔接见UB-GAP-19 |
| [F22](#f22) | 异常分类、Sentry与符号链 | 自有上报/构建治理+复用错误入口 |
| [F23](#f23) | 底座原生子页及设置恢复 | 复用页面/执行+自有导航 |
| [F24](#f24) | 账号资料刷新与订阅触发 | 自有调度+复用生命周期 |
| [F25](#f25) | 公告、未读与弹窗生命周期 | 自有 |
| [F26](#f26) | 邀请、佣金、提现与分享链接 | 自有 |
| [F27](#f27) | 首页实时流量与速度单位 | 自有展示+复用流量provider |
| [F28](#f28) | 品牌浏览器UA与底座globalUa | 自有HTTP政策+复用底座通用UA |

<a id="f01"></a>
### F01 启动、就绪与入口分流

B+ 保留 [lib/main.dart](../../lib/main.dart) 的 `main()` 为唯一正式入口。`startClient` 编排数据、容器和正式应用；每次启动创建一个 [XbLaunchSession](../../lib/xboard/startup/xb_launch_session.dart)，持有 Rust 结果、窗口监听、绑定、显窗重试、退出和首帧信号。仅形态 A 先挂[只读等待页](../../lib/xboard/widgets/xb_startup_screen.dart)，页面负责提示和回调，不依赖偏好和账号容器。正常替换等待页时，销毁回调交出窗口；订阅另等 `launch.handoff` 包装的正式 `Application` 完成框架帧且引擎已光栅化首帧。偏好损坏或拒绝免责声明导致退出后，`bootstrap.attach()` 返回 false，不继续初始化。

形态 A 三桌面升级时分开对照：

- **等待与失败**：慢启动 5 秒后可继续等待或退出。Rust 就绪不等于已绑定；未绑定时仅等待页自动请求等绑定，显式激活和错误页可立即用 [XboardDesktop.showStartupWindow](../../plugins/xboard_desktop/lib/xboard_desktop.dart)。错误页即使早于 Rust 也沿用等待页的会话监听，绑定后只准备一次关闭保护和标题栏。关闭或系统终止只退出一次。等待页重试间隔封顶 8 秒、不限次数，错误页每个请求最多调度 1、2、4、8 秒四次重试，不重启 Rust。
- **静默与激活**：`Bootstrap._initData` 按已存布尔值、迁移值先后通知会话，容器就绪后改读实时设置。设置未知时无法保证静默；已知静默时两页都不自动显示，显式激活仍可唤起。激活取代旧自动请求和重试，转入错误页保留显式意图。等待期激活还经 `requestWindowOnAttach` 交给正式 `Bootstrap._initApp`，`takeWindowRequest` 仅覆盖本次静默显隐决定，不改偏好。插件先成功时，后台复核迟到绑定，不阻塞新激活；仍可见不再聚焦，若首次绑定隐藏窗口则按当前意图恢复。
- **超时与交接**：[Window.showWhile](../../lib/common/window.dart) 在出队、显示后、聚焦后复核等待页请求。单次条件显窗 2 秒超时须同时结束调用方等待、释放本操作占用的队列位置，后续显隐仍可执行。交接、退出、转入错误页或请求过期后，旧请求不再追加动作，迟到失败不回滚新状态；已发出的原生动作不可撤销。

五个 Linux 受控入口分别覆盖[双形态锁等待](../../test/xboard/widgets/xb_startup_window_entry_test.dart)、[无 Rust 显窗](../../test/xboard/widgets/xb_startup_runner_fallback_test.dart)、[迟到绑定](../../test/xboard/widgets/xb_startup_late_window_binding_test.dart)、[双形态静默回调](../../test/xboard/widgets/xb_startup_silent_entry_test.dart)及[取得锁后仅 Rust 失败](../../test/xboard/startup/xb_launch_entry_failure_test.dart)。临时版本和 `Bootstrap` 仅从标注 `@visibleForTesting` 的 `startClient` 注入；[入口条件反转负控](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#按改动选测试和验收)不代替真实迁移验收。另验[窗口恢复与队列交接](../../test/xboard/startup/xb_launch_recovery_test.dart)及[首帧信号先后、失败和退出](../../test/xboard/startup/xb_launch_frame_test.dart)，不能用替身推断三桌面实窗结果。

**缺口关联**：UB-GAP-01/14/16，当前进度和关闭条件见本文缺口索引所指STATUS。

- **归类／要求**：自有+复用。维护约束：单实例占有先于共享数据写入；首屏就绪、SDK可用与内核可用不能混为同一状态；保留品牌欢迎与上报选择。
- **原版0.9.2**：[lib/main.dart · main](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/main.dart)依次准备Rust、system、bootstrap、HttpOverrides；[lib/bootstrap.dart · Bootstrap._initData](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/bootstrap.dart)处理迁移、容器和启动恢复。原版没有Xboard同步/异步阶段。
- **当前品牌实现**：两种形态共用数据、运行时、容器和 HTTP 初始化链。入口与 [lib/bootstrap.dart](../../lib/bootstrap.dart) 在桌面共用 [DataDirectoryLock](../../lib/xboard/storage/data_directory_lock.dart)，保护偏好、监测与迁移。`_rustReady` 首读才启动 Rust：形态 A 桌面占位帧可早于锁取得，非形态 A 由迁移后的 `waitForRust()` 触发。`xbMigrateBrandDefaults` 协调 TLS 默认与 F21 一次性浅色迁移；两种形态均等待 [XboardModule.bootstrap](../../lib/xboard/xboard_module.dart)，正式 `runApp` 后立即调 `bootstrapAsync`；[lib/xboard/providers/xboard_providers.dart](../../lib/xboard/providers/xboard_providers.dart)表示品牌门禁。
- **依赖／平台／接缝**：F01a=桌面单实例，F01b=品牌同步/异步，F01c=原版BootGuard/错误页。启动直接接入F02/F05/F19/F20/F22；就绪变化影响F08/F15。接缝S01/S02。Android另有Service/Activity，桌面已无客服标题栏引擎分流；按P矩阵验。
- **回归入口与必测分支**：启动异常、等待中退出、正式首帧交接、无合法fallback、内核未就绪、第二实例、重开恢复分别验证。[启动会话](../../test/xboard/startup/xb_launch_session_test.dart)、[test/xboard/bootstrap_sync_phase_test.dart](../../test/xboard/bootstrap_sync_phase_test.dart)、[test/xboard/bootstrap_async_phase_test.dart](../../test/xboard/bootstrap_async_phase_test.dart)、[test/xboard/storage/single_instance_lock_test.dart](../../test/xboard/storage/single_instance_lock_test.dart)。
- **限制／状态**：源码已定位；上述测试存在不等于本轮执行；启动、显窗与多实例交接需设备验收，见UB-GAP-01。

<a id="f02"></a>
### F02 Bootstrap、缓存与fallback

**失败后的再入**：正常异步初始化仍 single-flight。`_retryBoot` 仅在失败、非在途且预算允许时由恢复前台或网络观察器发起探测轮的回调触发；同模块最多三次，重试之间至少十秒。不是定时拉配置，更不要求网络探测先成功。

- **归类／要求**：自有。用户要求：保留两品牌独立配置/出厂fallback及全局代理继承；维护约束：密文验证失败不得当成有效配置。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：原版没有品牌Bootstrap或AES配置自举；其通用HTTP在[lib/common/http.dart · FlClashHttpOverrides](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)。不能把原版Profile下载当作相同功能。
- **当前品牌实现**：[loadLocal](../../lib/xboard/services/bootstrap_local_loader.dart)依次读缓存密文、品牌fallback；[lib/xboard/services/bootstrap_decryptor.dart](../../lib/xboard/services/bootstrap_decryptor.dart)验证；[_bootstrapAsyncPhase](../../lib/xboard/xboard_module.dart)后台拉取远端，合并缓存next_bootstrap_urls与品牌bootstrapUrls；失败沿用本地候选。
- **依赖／平台／接缝**：输入为F14网络政策和F19品牌资源；本地阶段供F01启动，候选变化供F03竞速。S01/S06只负责启动/入包，加载解密本身是自有代码。Android assets、桌面data/flutter_assets必须分别读取成品，A包不得含B的fallback。
- **回归入口与必测分支**：缓存坏/缺失、远端坏/超时、fallback缺失/串品牌、异步迟到。[test/xboard/services/bootstrap_local_loader_test.dart](../../test/xboard/services/bootstrap_local_loader_test.dart)、[test/xboard/services/bootstrap_fetcher_test.dart](../../test/xboard/services/bootstrap_fetcher_test.dart)、[tool/check_fallback_assets.py](../../tool/check_fallback_assets.py)。
- **限制／状态**：品牌私密值不写入基线；实际出包与配置顺序证据查STATUS，不能仅凭源码assets声明验收。

<a id="f03"></a>
### F03 API竞速、换址与异常恢复

**后续接线**：确认当前节点变更后，在 VPN 有效且有候选的条件下合并 300ms 仅重竞速 API，不清健康记录或重取 Bootstrap；成功验证的网络世代为可见页的只读失败补读提供信号，不重放支付等写操作。

- **归类／要求**：自有。用户要求：可恢复请求可遍历候选地址，不只换一次；保留业务拒绝语义，HTML不直接显示给用户。维护约束：写操作不能套用读取重放。 决定出处：REQ-API（见文末）。
- **原版0.9.2**：原版不含Xboard API/认证端点池；只依赖[lib/common/http.dart · createHttpClient](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)宿主网络政策。原版节点测速不是API可用性探测。
- **当前品牌实现**：[EndpointRaceController](../../lib/xboard/services/endpoint_race_controller.dart)选择候选，[lib/xboard/sdk/xboard_service_impl.dart](../../lib/xboard/sdk/xboard_service_impl.dart)接SDK；[SDK ApiRecovery.run](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/api_recovery.dart)按操作策略及错误分类恢复，[HttpService](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/http_service.dart)维护请求与有效性。
- **依赖／平台／接缝**：F03a=竞速，F03b=真实请求恢复，两者独立；输入为F02候选、F14网络及F05会话有效性，F04提供重竞速触发。下游联查F05/F07/F15/F18等API消费者。底座仅S01网络注入；完整操作白名单见Docs/CONTRACTS，不复制状态码清单。
- **回归入口与必测分支**：403/405网关响应与业务JSON拒绝、候选耗尽、并发切址、换号和取消、写响应不明。[test/xboard/services/endpoint_race_controller_test.dart](../../test/xboard/services/endpoint_race_controller_test.dart)、[test/xboard/services/endpoint_probe_tls_test.dart](../../test/xboard/services/endpoint_probe_tls_test.dart)、[SDK恢复测试](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/http/api_recovery_test.dart)。
- **限制／状态**：探测成功不保证某个业务API成功；不能据竞速胜出自动清除所有业务路由故障记录。预算与重新选回故障地址的现状不在文档任务中改写。

<a id="f04"></a>
### F04 物理网络、VPN有效状态与前后台

明确无接口时阻止相应网络请求，不把连接变化本身当作面板已恢复；已验证的恢复可补发同会话延迟的登录后刷新。计费网络对更新传输的限制见 F16，Android 原生拒绝回调见 UB-GAP-26。

- **归类／要求**：自有接线+复用事件。用户要求：连接/断开、恢复前台及物理网络变化重新评估API；维护约束：未知网络不能当作已断网，暂停不等于有效VPN。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/application.dart · _handleConnectivityChanged](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/application.dart)处理宿主网络事件；[lib/providers/route_state.dart · RouteTracker](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/route_state.dart)维护路由世代；[lib/providers/actions/setup.dart · syncSuspend](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)执行按需暂停。
- **当前品牌实现**：[XboardNetworkObserver](../../lib/xboard/services/xboard_network_observer.dart)以isStart&&!suspend和物理网络集合变化通知竞速；[lib/xboard/providers/xboard_connectivity_provider.dart](../../lib/xboard/providers/xboard_connectivity_provider.dart)提供事件；XboardModule保持跨Tab订阅。
- **依赖／平台／接缝**：输入为F08有效VPN状态和connectivity事件，直接调用F03竞速；VPN有效跃迁还回调F15节流更新及F13b Geo调度。F11是另一条宿主路由事件消费者，不经过本观察器。S01启动接线；物理网络变化不自动刷新全部订阅/API业务。
- **回归入口与必测分支**：重复/乱序网络事件、vpn标签变化、Wi-Fi到移动网、未知/错误事件、暂停恢复、退后台。[test/xboard/services/xboard_network_observer_test.dart](../../test/xboard/services/xboard_network_observer_test.dart)、[test/xboard/services/subscription_triggers_test.dart](../../test/xboard/services/subscription_triggers_test.dart)。
- **限制／状态**：真实Android网络回调和Linux网络服务可用性另验；Widget替身不能证明系统实际发出了事件。

<a id="f05"></a>
### F05 登录、登出与会话持久化

登录时无可用接口先提示；先等待前次会话清理并复核路由；15 秒超时作用于随后已发出的登录请求，不是从点击起计算的整个表单时限。提交期间仅保留原按钮忙态，不提供「停止等待」。关闭弹窗不自动取消已发出的认证；迟到结果仍受 attempt/会话保护，不能用旧窗口关闭新路由。

登录连接失败的手动线路重检复用[LoginSheet](../../lib/xboard/shell/sheets/login_sheet.dart)与[EndpointRaceController.recheckApi](../../lib/xboard/services/endpoint_race_controller.dart)，只调用游客配置GET，保留输入，成功后仍由用户提交登录；F02提供候选来源，F03负责竞速及SDK分层冷却，F04的网络/生命周期变化使旧轮失效。回归见[手动探测](../../test/xboard/services/manual_api_recheck_test.dart)、[登录页](../../test/xboard/shell/sheets/login_recheck_test.dart)及[失效轮次接管](../../test/xboard/shell/sheets/login_recheck_round_test.dart)，范围和状态见Docs契约及STATUS。品牌自有入口，不新增底座接缝。

- **归类／要求**：自有+平台存储依赖。用户要求：修复登录保存失败和退出转圈；维护约束：落盘失败不得伪装登录成功，旧会话迟到结果不能写入新会话。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：原版没有Xboard登录；[lib/common/preferences_store.dart · AtomicFilePreferencesStore](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/preferences_store.dart)及[lib/common/path.dart · AppPath](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/path.dart)仍影响宿主偏好目录。
- **当前品牌实现**：[AuthStateNotifier._endSession](../../lib/xboard/providers/auth_state_provider.dart)协调清理；[lib/xboard/sdk/secure_storage_token_storage.dart](../../lib/xboard/sdk/secure_storage_token_storage.dart)负责持久读写/恢复；[AuthSessionSnapshot](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/auth/auth_session.dart)提供会话revision快照供调用方隔离旧结果。
- **Windows/Linux 偏好**：[CommittedPreferencesStore](../../lib/xboard/storage/committed_preferences_store.dart) 只复用底座初读，原子写成功后才发布快照。升级分别验证[失败候选隔离](../../test/xboard/storage/preferences_store_recovery_test.dart)、[门面旧回填](../../test/xboard/storage/preferences_facade_reload_race_test.dart)与 [Windows 原生文件故障](../../test/xboard/storage/preferences_store_windows_native_test.dart)。
- **依赖／平台／接缝**：输入为F19/F20的存储路径与SDK会话；结束会话清理F06，使F07及F26邀请/佣金/提现provider失效并重置F24恢复前台节流；F17客服重置由XboardModule认证状态监听另行触发，不是_endSession直接调用；不保证清除AppImage外部浏览器会话。S02目录/早锁影响桌面，macOS Keychain、Windows/Linux安全存储及fallback不同，Android安装签名/系统存储另验。
- **回归入口与必测分支**：写入返回失败、读回不符、旧fallback、退出未连接/已连接、换号期间旧请求/清理迟到。[test/xboard/sdk/token_storage_recovery_test.dart](../../test/xboard/sdk/token_storage_recovery_test.dart)、[test/xboard/providers/logout_test.dart](../../test/xboard/providers/logout_test.dart)、[SDK会话HTTP回归](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/auth/auth_http_session_test.dart)。
- **限制／状态**：本轮只核对代码依赖；macOS实机存储仍属原G05及UB-GAP-01，不能因测试能读写内存替身关闭。

<a id="f06"></a>
### F06 加密订阅到Profile及内核应用

当前品牌先用当前账号有效的本地线路；无有效缓存时可在正式首帧后下载，不为下载等待 Core，但校验和应用须等 Core 就绪。刷新失败保留旧配置；历史重复 Profile 在新配置写入、选中并确认归属后清理。同账号遇到未完清理显示排队，不强制释放锁。[订阅回归](../../test/xboard/services/xboard_subscription_service_test.dart)与[账号写入队列](../../lib/xboard/storage/profile_mutation_queue.dart)分别定位。

同一会话的传输失败在新验证世代可重开一次有界重试；与本地 SQLite/文件重试分开。孤儿 Profile 文件清理不递归删除归属尚待核实的暂存目录。

**缺口关联**：UB-GAP-05/16/17，当前进度和关闭条件见本文缺口索引所指STATUS。

**已核对升级差异**：v0.9.1默认600ms的applyProfileDebounce在v0.9.2改为按上次下发耗时限制于2–10秒；品牌订阅端口会申请此路径，但Profile ID变化还会由CoreManager下一帧调用fullSetup；它在initProvider=false时直接返回而不应用，就绪后才强制申请应用、不经该去抖。同ID刷新、初始化和强制应用等分支不同，不将调度下限差直接等同用户端至少多等1.4秒。语义唯一见[运行边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。

- **归类／要求**：自有下载/文件写入+复用校验与Profile应用。用户要求：保留加密订阅、代理继承及证书政策；维护约束：下载/解密/保存/选中/内核生效必须分清，写入须隔离当前会话；现有持久owner键实际为Token派生哈希，不是稳定账号ID。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/providers/actions/profiles.dart · ProfilesAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/profiles.dart)处理Profile源、校验和文件；[lib/providers/actions/setup.dart · applyProfile](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)应用到内核。原版没有Xboard密文和账号归属索引。
- **当前品牌实现**：[lib/xboard/services/encrypted_subscription_service.dart](../../lib/xboard/services/encrypted_subscription_service.dart)下载解密，[lib/xboard/services/xboard_subscription_service.dart](../../lib/xboard/services/xboard_subscription_service.dart)调度；[lib/xboard/services/riverpod_profile_sync_port.dart](../../lib/xboard/services/riverpod_profile_sync_port.dart)复用底座validateProfile并通过[品牌文件写入器](../../lib/xboard/services/xb_profile_file_write.dart)暂存/替换/恢复，检查会话后保存Profile并在Core就绪后申请应用；[lib/xboard/storage/profile_mutation_queue.dart](../../lib/xboard/storage/profile_mutation_queue.dart)协调品牌写入。
- **依赖／平台／接缝**：F06a=取密文，F06b=解密校验，F06c=文件/主库/外挂索引，F06d=请求应用，F06e=内核结果；输入为F01就绪、F05归属、F14网络、F20存储，应用结果影响F08/F10。S03 Profile边界；四平台路径/锁语义不同。无法识别恢复材料的保留警告接F22，按固定类别进程级去重，不携带标记正文。 直接依赖[CoreController.validateProfile](../../lib/core/controller.dart)对age密文/分享链接原地改写候选、[CoreMethodException](../../lib/core/method.dart)的错误分类和[appPath.getProfilePath](../../lib/common/path.dart)路径；校验后读取候选字节，不能提前缓存校验前内容。原版Profile.saveFile的后续变更不再自动作用到品牌文件订阅，但URL导入仍复用它。[底座孤儿清理](../../lib/common/task.dart)不扫描profiles子目录，品牌归属恢复清理由自有写入器承担。边界登记见[PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌订阅保存边界调整2026-11-01)。
- **回归入口与必测分支**：损坏密文、取消、账号切换、DB忙、校验失败、半写回滚、内核尚未ready。补充[文件恢复测试](../../test/xboard/services/xb_profile_file_write_test.dart)、[真实port校验测试](../../test/xboard/services/profile_write_validation_test.dart)和[Windows原生脚本](../../tool/test/windows_profile_file_write_test.ps1)，覆盖临时Core错误与耗尽、只读/目录、外部改写、回滚失败留存、归属隔离及成功/退出清理、本次暂存部分删除失败保留标记；真实非root权限与不存在/链接对照见[Linux原生夹具](../../tool/test/linux_profile_permissions_test.py)，已有Dart工具参数与权限见BUSINESS_REGRESSION；主要归属回归另见[恢复清理测试](../../test/xboard/services/profile_recovery_cleanup_test.dart)与[退出接线](../../test/xboard/providers/logout_test.dart)。服务级恢复会重新取URL、下载解密，和网络失败共用预算；Windows写入占用恢复只重试本次本地操作，是另一层预算。具体次数与分类唯一见[ARCHITECTURE同步阶段](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#同步阶段副作用与结果边界)。Windows脚本需已有Dart，可传-DartExecutable或设置有效的FLUTTER_ROOT，目前不是CI自动执行项。[test/xboard/services/encrypted_subscription_service_test.dart](../../test/xboard/services/encrypted_subscription_service_test.dart)、[test/xboard/services/xboard_subscription_service_test.dart](../../test/xboard/services/xboard_subscription_service_test.dart)、[test/xboard/services/riverpod_profile_sync_port_cleanup_test.dart](../../test/xboard/services/riverpod_profile_sync_port_cleanup_test.dart)。
- **限制／状态**：putFileProfile或sync失败可能发生在提交之后；调用applyProfileDebounce不等于内核已生效。owner.json格式升级须审计旧读取器：当前未知schema保留告警，但ef8c2866旧实现会抛错，不能倒推所有旧版本均兼容。统一备份恢复与写入协调仍按U04暂缓，不把该缺口写成已解决。

<a id="f07"></a>
### F07 套餐、订单和支付

商店与下单页复用[套餐节点弹窗](../../lib/xboard/widgets/xb_plan_nodes_dialog.dart)。打开后按该套餐真实 ID 调用 `XboardService.getPlanNodes`，是购买前展示，不依赖已选代理组，也不写 Profile。客户端编译所用的 sibling SDK 必须包含 `PlanApi.getPlanNodes`；不能以 SDK `main` 有该方法推断发行固定引用也有。

商店默认展示最短可售周期，结算才优先年付，手选优先。待支付旧单必须明确确认替换，重新核价、确认旧单已取消才创建新单；未知状态/周期不能当待付/月付。展示快照不作为报价或交易资格。零元无渠道限制见 UB-GAP-24。

**首页提醒与续费入口（2026-11-04 接入，2026-11-22 下调入口阈值）**：品牌自有[流量提醒](../../lib/xboard/shell/tabs/home/xb_traffic_notice.dart)、[共享卡片](../../lib/xboard/widgets/xb_plan_notice_card.dart)及[套餐导航](../../lib/xboard/navigation/plan_navigation.dart)复用F24账号资料；首页按原始用量区分 90/95/100 档（2026-12-14 起）。加载中或可恢复错误时可显示同归属的上次资料，但重置按钮禁用；展示提醒不等于允许下单。“我的”旧提醒移除，首页续费改为定位商店中的当前套餐，不直接下单；重置点击时重读当前账号与 90% 门槛，并核对当前会话的套餐拒绝状态，打开确认弹窗而非直接下单；弹窗绑定原会话/服务和订阅，过滤迟到加载及下单结果，源码预检见[重置页记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/reset-traffic-session-20261104/README.md)，回归见[reset_traffic_session_test](../../test/xboard/pages/reset_traffic_session_test.dart)。契约见[首页套餐与流量提醒](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#首页套餐与流量提醒)。回归见[提醒与周期](../../test/xboard/shell/tabs/xb_traffic_notice_test.dart)、[真实Shell导航](../../test/xboard/shell/home_plan_navigation_test.dart)，无底座接缝；实际预检和待出包边界统一见STATUS。

**历史关联**：UB-GAP-06 用于追溯旧辅助入口，不是当前待接线项。零元单无支付渠道的现行边界见 UB-GAP-24。

- **归类／要求**：品牌业务只交给系统外部支付页面或应用，不生成付款二维码。操作绑定原会话和订单，不重复写入；打开收银台和返回客户端都不等于已到账。兼容当前 Xboard 金额字段，保留真实异常上报。
- **原版0.9.2**：原版没有面板商业业务。邀请、佣金、分享另见 F26。
- **当前品牌实现**：[XBoardOrderApi](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/panels/xboard/apis/xboard_order_api.dart) 保留面板协议；[服务适配](../../lib/xboard/sdk/xboard_service_impl.dart) 将两种通道的地址归一到外跳结果。[支付页](../../lib/xboard/pages/order_payment_page.dart) 只打开允许的支付链接，不能跳转时引导改选渠道，回来按本单详情核对。
- **依赖／平台／接缝**：直接依赖F03请求恢复、F05会话、F14网络及共享UI；联查F21主题/F22异常分类。无订单专用底座接缝。两品牌业务页面共用，服务端配置/实际订单独立；所有平台的外部支付打开后都需查订单终态。
- **回归入口与必测分支**：确认期间换号/换服务、旧结果迟到、非法优惠券、支付打开失败、订单写响应不明。[test/xboard/pages/plan_confirmation_lifecycle_test.dart](../../test/xboard/pages/plan_confirmation_lifecycle_test.dart)、[test/xboard/pages/async_reload_error_test.dart](../../test/xboard/pages/async_reload_error_test.dart)、[SDK订单并发](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/adapters/xboard/order_cache_concurrency_test.dart)。
- **限制／状态**：旧版 `retryableCheckout` 已移除。当前结算经 `confirmOrder` 核实、确认和替换旧单，不按同套餐自动复用；不能用源码核对替代真实支付验收。

<a id="f08"></a>
### F08 连接、断开、暂停和恢复

设备验证须区分正常 stop、完整退出/代理与 TUN 清理（UB-GAP-25），以及 Android 通知权限拒绝的真实回调与测试替身（UB-GAP-26）。

**返回边界**：品牌adapter在需要初始化时传initialize；setRunning的true仍不能独立证明监听启动或新配置生效，取代、暂停及补排应用分支必须分别验收；SAFE_MODE当前正式入口未设置，Android启动守卫降级需单独核对。见[配置应用边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。

- **归类／要求**：自有展示+复用执行。用户要求：跟随上游按需连接/自动恢复；连接失败正确处理。维护约束：点击门禁和实际操作使用同一个最新目标，不依据旧帧认证。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：[lib/providers/actions/setup.dart · setRunning/syncSuspend](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)管理请求世代、运行意图、监听器和失败回滚；[lib/providers/state/proxies.dart · isStart](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/state/proxies.dart)并不是系统VPN已确认的证明。
- **当前品牌实现**：[nextStartTarget/setStatus](../../lib/xboard/shell/adapters/xb_connect_adapter.dart)固定目标；[_checkConnectBlock](../../lib/xboard/shell/tabs/home/home_tab.dart)点击时读认证；[lib/xboard/shell/tabs/home/xb_connect_orb.dart](../../lib/xboard/shell/tabs/home/xb_connect_orb.dart)区分准备/连接/未连接/已连接/暂停。
- **依赖／平台／接缝**：输入为F01就绪、F05认证门禁和F06已选Profile；执行使用底座SetupAction，结果通知F04/F11，联查F09/F13配置。S01/S03是既有接入及复用定位。Android Service/VPN、桌面Core/Helper/代理路径见P矩阵。
- **回归入口与必测分支**：未重绘的登录/退出、连续点击、真实stop失败/无响应、暂停后点停止、自动恢复。[test/xboard/shell/tabs/xb_connection_target_test.dart](../../test/xboard/shell/tabs/xb_connection_target_test.dart)、[test/xboard/shell/tabs/xb_connection_failure_test.dart](../../test/xboard/shell/tabs/xb_connection_failure_test.dart)、[test/xboard/shell/tabs/xb_paused_connection_test.dart](../../test/xboard/shell/tabs/xb_paused_connection_test.dart)、[test/providers/setup_action_test.dart](../../test/providers/setup_action_test.dart)。
- **限制／状态**：启动守卫与品牌订阅同步的协调见UB-GAP-16，非首页入口见UB-GAP-14；运行意图为false不能等同原生停止完成；保留上游无响应时的安全语义，不强行回显暂停。设备结果仍按UB-GAP-01。

<a id="f09"></a>
### F09 智能／全局模式及入口一致性

品牌首页问号在手机和桌面都打开[居中模式说明](../../lib/xboard/shell/tabs/home/mode_info_dialog.dart)。智能使用豆绿分流图标和「日常推荐」，全局使用雾蓝汇流图标；「知道了」保留品牌渐变，只关闭弹窗，不切换模式。

- **归类／要求**：自有规则+复用模式执行。用户要求：品牌仅智能(rule)/全局(global)，隐藏直连，旧direct归一rule；保留底座三态枚举，不新增第三个品牌模式。 决定出处：REQ-MODE（见文末）。
- **原版0.9.2**：[lib/providers/actions/setup.dart · changeMode](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)修改PatchClashConfig并切GLOBAL组；[lib/common/tray.dart · mode menu](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/tray.dart)及hotkey入口原版支持三态。
- **当前品牌实现**：[lib/xboard/config/xb_mode_policy.dart](../../lib/xboard/config/xb_mode_policy.dart)用于默认/读取/写入、托盘菜单；[lib/xboard/shell/adapters/xb_mode_adapter.dart](../../lib/xboard/shell/adapters/xb_mode_adapter.dart)展示和纠偏。
- **依赖／平台／接缝**：直接写入底座PatchClashConfig/SetupAction；旧值由F20配置恢复进入，变化影响F10分组、F11检测及F13配置应用，联查F08展示。S04是已登记模式接缝。桌面托盘/快捷键与四平台配置恢复/首页都需一致；Android磁贴不是模式切换入口。
- **回归入口与必测分支**：旧direct、托盘菜单切换、品牌桌面不挂载热键管理器、快速切换与GLOBAL联动、非品牌保持三态。[test/xboard/config/xb_mode_policy_test.dart](../../test/xboard/config/xb_mode_policy_test.dart)、[test/xboard/config/xb_mode_hotkeys_test.dart](../../test/xboard/config/xb_mode_hotkeys_test.dart)、[test/xboard/shell/adapters/xb_mode_adapter_test.dart](../../test/xboard/shell/adapters/xb_mode_adapter_test.dart)。
- **限制／状态**：模式provider先变、Core后应用；F11／UB-GAP-02记录严格配置完成关联未实现，不把模式高亮当生效确认。

<a id="f10"></a>
### F10 节点列表与当前选择

确认网络世代后，`nodeDelay` 从按目标和测试 URL 隔离的 `_verifiedNodeDelays` 取值，旧路由已完成结果在后续工作区修订中仅作参考显示，不代表新出口；只有用户再次测速才逐项替换手动记录，首页自动测速不覆盖。换号／换 Profile 清除展示记录。分组目标/重试与在途显示联查 F12、UB-GAP-22/27。

**补充边界**：撤回“选中超时节点会被过滤”的旧推断。computeHideTimeout保留当前选中项、子分组及不可测类型，过滤为空时恢复原列表；通常只隐藏非选中超时节点。首页无法取得有效真实选中项而回退首个真实节点时，该回退项可能不在过滤结果中，仍需真实provider验证。v0.8.93没有该字段；品牌默认false，当前品牌界面未找到直接写入口；完整恢复含true的配置（包括原版0.9.1及以后备份）、手工修改或随后保存的配置都可能保留它，不限定备份必须由原版直接生成，不能归因于0.8.93普通迁移。过滤依据为delaysAtLastTestBatchProvider快照：初始化/重建、sortNum变化（批量测速完成）或延迟表清空会更新，不是每个单节点结果即时重滤。见UB-GAP-04。

- **归类／要求**：自有页面+复用分组/选择。用户要求：全局节点按原版处理，不能因GLOBAL.hidden导致空列表。维护约束：乐观选择失败回滚，首页/节点页对当前分组与叶子节点一致。 决定出处：REQ-OTHER（原版全局分组行为复用；具体决定日期待确认）。
- **原版0.9.2**：[lib/providers/state/proxies.dart · currentGroupsState/proxiesTabState](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/state/proxies.dart)对rule/global/direct采用不同分组过滤；[lib/providers/actions/proxies.dart · changeProxyDebounce](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/proxies.dart)处理选择及回滚。
- **当前品牌实现**：[xb_nodes_adapter.dart](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart)中nodesView消费过滤后的proxiesTabState；currentSelection另读原始groupsProvider和selectedMap下钻叶子。两者的数据来源不能合称同一个provider；首页还有无有效真实选中项时的回退逻辑。
- **依赖／平台／接缝**：输入为F06生成的Profile/底座groups、F09模式和选择状态；结果被首页及F12测速使用，选择变化也触发F11。S03的FA-proxiestabstate等仅为复用锚点，不是新增接缝。四平台同provider链，桌面/手机交互另验。
- **回归入口与必测分支**：rule→global→rule、hidden组、未手选GLOBAL、选择失败、旧分组残留。[test/xboard/shell/tabs/nodes_mode_transition_test.dart](../../test/xboard/shell/tabs/nodes_mode_transition_test.dart)、[test/xboard/shell/adapters/xb_nodes_selection_test.dart](../../test/xboard/shell/adapters/xb_nodes_selection_test.dart)。
- **限制／状态**：U03：共享filterGroupsState仍读取hideTimeoutProxies；明确列为已知间接影响，不把当前实现当用户希望保留的行为。

<a id="f11"></a>
### F11 出口IP探测、调度与显示

- **归类／要求**：自有探测+复用网络/路由通知。用户要求：旧品牌七源机制和网址，跟随全局证书政策；手动刷新可见检测状态。维护约束：迟到结果不覆盖新轮，保留旧值时必须标注不是新成功。 决定出处：REQ-IP（见文末）。
- **原版0.9.2**：[lib/providers/outbound_ip.dart · OutboundIpProbe](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/outbound_ip.dart)通过Core查询，[lib/providers/routed_probe.dart · RoutedProbe](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/routed_probe.dart)以路由stamp/hits验证缓存；不是品牌Dio七源机制。
- **当前品牌实现**：[lib/xboard/services/exit_ip_probe.dart](../../lib/xboard/services/exit_ip_probe.dart)并发七源首个有效结果胜出；[lib/xboard/providers/exit_ip_provider.dart](../../lib/xboard/providers/exit_ip_provider.dart)集中触发、取消及generation隔离；[lib/xboard/shell/tabs/home/xb_ip_card.dart](../../lib/xboard/shell/tabs/home/xb_ip_card.dart)区别首测/手动、上次结果复核及复核失败；确认路由世代变化可保留旧显示并复核；提供给客服的地址先清空，仅当前轮合格结果可写入（见 F17）。
- **依赖／平台／接缝**：F11a=七源HTTP，也被F16独立更新地区探测复用；更新显式3秒且要求国家码，首页保持原默认参数，不共享状态。修改源/解析/取消策略须联查F16。UA直接依赖[lib/common/constant.dart · browserUa](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/constant.dart)，联查F28；F11b=全局路由，F11c=事件调度，F11d=状态展示。直接监听F08运行/暂停、F09模式、F10选择、mixedPort和代理认证，以及底座RouteTracker/appVisible，HTTP使用F14；与F04品牌竞速观察器是并列消费者，不调用其race。S01 HttpOverrides是既有依赖，IP本身没有新增底座接缝。
- **回归入口与必测分支**：首测快于RouteTracker首次同步、迟到版本通知、真实世代变化、同快照、取消/失败/恢复。[test/xboard/services/exit_ip_probe_test.dart](../../test/xboard/services/exit_ip_probe_test.dart)、[test/xboard/shell/tabs/exit_ip_lifecycle_test.dart](../../test/xboard/shell/tabs/exit_ip_lifecycle_test.dart)、[test/xboard/shell/tabs/xb_ip_card_test.dart](../../test/xboard/shell/tabs/xb_ip_card_test.dart)。
- **限制／状态**：UB-GAP-02：没有配置操作编号关联；底座600ms与IP300ms调度独立，第一轮可能先于配置生效，后续复核仍必要。#144/#146含显示修复，真机复验未关闭；不把副作用固化为需求。

<a id="f12"></a>
### F12 节点测速与首页延迟

**单节点在途与失效**：节点行经 `nodeTesting` 同时查看底座 pending 集合与目标 phase；不能用旧延迟是否为 0 代替在途标记。确认路由世代变化后，节点与首页重新判断有效延迟；单节点无有效结果的有限重试与整组测速的 60 秒冷却是不同边界。UB-GAP-21 的受控接线与真实网络验收分开。

**源码补充**：首页测速在有效世代完成时把多轮最小有效值（无有效值为-1）写回共享延迟表，再更新首页状态，因此也可能影响节点页延迟；异常分支与世代失效不等同正常完成写回。

- **归类／要求**：自有调度+复用Core探测。维护约束：不同组/节点及批次结果不串用；无结果、检测中、超时分开显示。保留品牌并发与首页当前叶子测量，不自动照搬原版整组策略。
- **原版0.9.2**：[lib/providers/actions/proxies.dart · ProxiesAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/proxies.dart)和[lib/core/controller.dart · getDelay](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/core/controller.dart)提供代理测试入口；上游UI状态不是品牌延迟缓存。
- **当前品牌实现**：[measureCurrentNodeBest](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart)与[providers/home_latency_provider.dart](../../lib/xboard/providers/home_latency_provider.dart)处理首页独立测量状态/generation，监听运行、暂停、认证、Profile和模式重置；同名home目录文件仅为兼容export。底座执行请求，首页延迟不直接复用节点页历史表。
- **依赖／平台／接缝**：输入为F10组/叶子及底座getDelay、测试URL，F06/F09改变测试目标；不依赖IP探测结果。S03复用锚点。Android/桌面访问同Core接口，跨网络实际延迟另测；不能用UI主题测试当网络测试。
- **回归入口与必测分支**：切组/节点后的迟到值、超时重试、退出页面、测量期间配置变化。[test/xboard/shell/adapters/xb_nodes_latency_lifecycle_test.dart](../../test/xboard/shell/adapters/xb_nodes_latency_lifecycle_test.dart)、[test/xboard/shell/tabs/measuring_nodes_test.dart](../../test/xboard/shell/tabs/measuring_nodes_test.dart)。
- **限制／状态**：网络抖动不是代码回归自动通过的证明；显示单位/空值以Docs/CONTRACTS为准。

<a id="f13"></a>
### F13 系统代理、TUN、DNS、IPv6与Geo更新

**源码补充**：首页系统代理/TUN开关位于双栏布局，条件是内容宽度达到840逻辑像素，不以OS判断；Android宽屏也可能显示。属于既有布局行为，不认定0.9.2新增回归；Android上的实际效果与是否保留待验证/决定。Geo事件归属见UB-GAP-10。

**资源更新入口**：ResourcesAction.autoUpdate先检查geoAutoUpdate且防并发，再按geoUpdateInterval更新远程图标/脚本/规则提供者，不包含Geo；内核自动Geo沿自身配置执行。ResourcesView手动“全部更新”调用updateAll，包含GeoResource各项，不以自动开关为前提；请求应答不等于Geo下载完成，联查UB-GAP-10。

**新装/升级差异**：仅当反序列化的旧配置缺general-override-keys时补回unifiedDelay、tcpConcurrent、ipv6、geodataLoader；新默认集合为空，品牌首次设置补IPv6。已有该键的配置不会无条件补回四项。实际下发还受Profile YAML与内核默认影响；生产模板内容待核实。详见[配置应用边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。


- **归类／要求**：复用执行+自有首次默认/Geo调度。用户要求：使用新版原有配置与执行入口，保留品牌首次IPv6默认策略（不表示品牌设置页布局等同原版）；维护约束：用户后续选择不被启动覆盖，开关显示不能替代系统状态。 决定出处：REQ-SETTINGS / REQ-IPV6（见文末）。
- **原版0.9.2**：[lib/models/clash_config.dart · PatchClashConfig/toUpdateParams](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/clash_config.dart)的ipv6默认false，覆盖键决定传给内核哪些值；[lib/providers/actions/setup.dart · updateConfig](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)与系统/Helper应用设置。
- **当前品牌实现**：[_wireDefaultIpv6](../../lib/xboard/xboard_module.dart)首次设置true并加入GeneralOverrideKey.ipv6，后续尊重保存值；桌面首页通过[xb_takeover_adapter.dart](../../lib/xboard/shell/adapters/xb_takeover_adapter.dart)写networkSettingProvider.systemProxy和patchClashConfigProvider.tun.enable；系统代理、TUN、DNS执行沿用底座，配置值不是原生生效证明。F13b另由[品牌Geo服务](../../lib/xboard/services/xb_geo_update_service.dart)在有效VPN连上后延迟检查七天成功间隔（连接后45秒、会话尝试节流30分钟），依次请求 GEOIP、GEOSITE、MMDB、ASN；每项最多等三分钟，以同类型结束且无错误为准（没有独立请求 ID）。四项均成功才尝试持久化时间戳；断开仅取消尚未触发的延迟计时器，不能据日志推断偏好值已落盘；这是当前自有调度，不等于原版geo-auto-update定时器。原版[lib/models/core.dart](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/core.dart)默认geoAutoUpdate=false、geoUpdateInterval=24小时；F23资源页可以打开。Geo自动更新由Core读取配置执行；[lib/providers/actions/resources.dart](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/resources.dart)的autoUpdate只处理图标、脚本和规则提供者，不额外自动下载Geo。需联查品牌七天调度、Core自动Geo和手动Geo三条来源。
- **依赖／平台／接缝**：F13a=设置/系统执行，F13b=品牌Geo调度；输入为F01初始化、F08有效VPN事件和F19身份，联查F14网络/证书。S01/S05是既有身份/初始化边界，Geo自有层没有专用新接缝。Android系统VPN授权与桌面代理/Helper权限不同，各OS系统状态另验。
- **回归入口与必测分支**：新安装/旧配置/覆盖键缺失、手动关闭后重开、权限拒绝、设置失败、断开清理。[test/xboard/config/xb_v092_config_migration_test.dart](../../test/xboard/config/xb_v092_config_migration_test.dart)、[test/providers/setup_action_test.dart](../../test/providers/setup_action_test.dart)、[Geo完成事件](../../test/xboard/services/geo_update_completion_test.dart)；后者验证应答/完成事件分离、3分钟超时和Core中途停止；还应覆盖45秒延迟取消、30分钟节流、七天边界和F23手动更新并发，不能称整个调度已验；系统状态按P矩阵实测。
- **限制／状态**：这里的“默认”是品牌首次配置和原版字段默认分别记录，不声称所有实际订阅或所有设备IPv6均已生效。

<a id="f14"></a>
### F14 TLS及HTTP代理政策

- **归类／要求**：自有业务政策+复用宿主。用户要求：品牌首次默认关闭校验TLS；Xboard业务通道忽略证书并继承代理；IP按全局；第三方组件维持现状。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/models/config.dart · AppSettingProps.checkCertificate](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/config.dart)默认true；[lib/common/http.dart · FlClashHttpOverrides](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)决定Dart宿主网络；内核节点协议不是同一通道。
- **当前品牌实现**：[xbMigrateWithInitialTlsDefault](../../lib/xboard/config/xb_tls_defaults.dart)以持久标记/读回完成首次false，已有用户选择不改；[XboardReleaseHttp](../../lib/xboard/services/xboard_release_dio.dart)集中业务独立放行并关闭持久连接；IP仅继承宿主。
- **依赖／平台／接缝**：F14a=首次全局默认，F14b=Xboard业务，F14c=IP，F14d=第三方/节点。初始化接入F01；下游为F02/F03/F06/F11/F16/F18等HTTP消费者。S01既有bootstrap/HttpOverrides接缝；各平台原生浏览器/客服不保证跟随Dart。
- **回归入口与必测分支**：首次写失败重入、已有配置/损坏配置、连接/断开后同HTTPS不复用旧代理隧道、探针TLS。[test/xboard/config/xb_tls_defaults_test.dart](../../test/xboard/config/xb_tls_defaults_test.dart)、[test/xboard/services/xb_update_https_routing_test.dart](../../test/xboard/services/xb_update_https_routing_test.dart)、[test/xboard/services/endpoint_probe_tls_test.dart](../../test/xboard/services/endpoint_probe_tls_test.dart)。
- **限制／状态**：证书放行是用户接受的产品政策，不是本轮建议修改的缺陷；范围和风险唯一见SECURITY，不能泛化为所有协议全局放行。

<a id="f15"></a>
### F15 更新检查与24小时时窗

- **归类／要求**：自有调度/面板版本协议。用户要求：保留应用内检查更新，其他平台恢复前台也按24小时规则；维护约束：失败/取消不冒充成功检查，不在API未ready时误报。 决定出处：REQ-UPDATE（见文末）。
- **原版0.9.2**：[lib/common/request.dart · checkForUpdate](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/request.dart)查原版release；[lib/providers/actions/common.dart · autoCheckUpdate/checkUpdateResultHandle](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/common.dart)处理原版版本提示。
- **当前品牌实现**：[XbUpdateService](../../lib/xboard/services/xb_update_service.dart)等待有效API、区分冷启动/手动/成功后24小时，XboardModule通过[xboard_lifecycle_observer.dart](../../lib/xboard/services/xboard_lifecycle_observer.dart)接恢复前台；冷启动检查来自XboardModule的bootstrap异步阶段；F24账号刷新是另一回调/时窗；品牌 bootstrap 门禁阻止上游自动更新混入。每轮成功检查仍有新版会再次提醒；「以后再说」只关闭本次。路由遮挡时推迟，同版同强制状态不叠弹，普通重建、下载前复核不新发提醒；见 [Shell 回归](../../test/xboard/shell/xboard_app_shell_test.dart)。
- **依赖／平台／接缝**：输入为F03有效API、F14网络和版本响应，由F01启动、生命周期与F04有效VPN回调触发；更新信息交给F16。S01的SEAM-bootstrap-update为既有门禁。四平台生命周期不同，手动检查与自动时窗不得错误共用成功时间戳。
- **回归入口与必测分支**：早期resumed、有效API迟到、失败重试、24小时边界、手动检查、跨品牌版本来源。[test/xboard/services/xb_update_service_test.dart](../../test/xboard/services/xb_update_service_test.dart)。
- **限制／状态**：API重新竞速不等于执行版本检查；源码/测试存在不能证明设备每次恢复都会收到相同生命周期事件。

<a id="f16"></a>
### F16 下载、安装交接与退出

**点击选源**：“选择线路中…”还包含应用内清单重查及等待有效API的时间；地区探测和其后的镜像 GET 各有独立的 3 秒预算，不是整个界面共用的上限。更新与浏览器下载入口新建独立地区探测（最多3秒，不改变首页IP）；CN/海外优先，地区组内随机，URL去重并冻结本轮顺序。检测失败回退接口region，仍未知保留后台顺序；之后对候选做有界 Range GET，确认可读的排前，未探通仍作更新备选；探测不证明整个包完整。应用内传输在蜂窝或无法确认非计费网络时先征求同意；传输中断网或转为未获准的计费网络会中断，本次手动重试从头下载，不与单次尝试的有限续传混淆。浏览器交接不等于应用内传输。浏览器只能确认打开请求；其出口由浏览器自身、代理扩展和系统网络配置决定，可能与探测不同；智能分流下探测与应用内下载域名也可能不同出口。具体实现与回归见xb_update_region.dart、xb_update_sources.dart和xb_update_region_test/xb_update_selection_test，实际验收归STATUS。

**补充边界**：AppImage目标归属缺口见UB-GAP-20。非AppImage的Linux路径在下载完成后才检查APPIMAGE，缺失时返回installFailed，界面提示手动安装；未实现下载前格式阻断，不能由源码注释推断自动浏览器回退。是否提前提示待产品决定。

- **归类／要求**：自有更新能力+复用退出/安装器。用户要求：保留应用内下载/安装和AppImage自替换；取消安装包SHA256校验；Windows常规关闭遵循原版，不恢复额外服务路径/最终进程检查。 决定出处：REQ-UPDATE（见文末）。
- **原版0.9.2**：[lib/providers/actions/common.dart · checkUpdateResultHandle](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/common.dart)可打开原版发布页；[lib/providers/actions/system.dart · handleExit](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/system.dart)执行正常退出；[windows/packaging/exe/inno_setup.iss · PrepareToInstall/InitializeUninstall](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/windows/packaging/exe/inno_setup.iss)负责安装事件。
- **当前品牌实现**：[lib/xboard/services/xb_apk_downloader.dart](../../lib/xboard/services/xb_apk_downloader.dart)与[lib/xboard/widgets/xb_update_dialog.dart](../../lib/xboard/widgets/xb_update_dialog.dart)分平台交接；[lib/xboard/services/xb_appimage_install.dart](../../lib/xboard/services/xb_appimage_install.dart)/[lib/xboard/services/xb_appimage_restart.dart](../../lib/xboard/services/xb_appimage_restart.dart)恢复旧包；Win安装器加入品牌身份/VC门禁/安全可选数据删除；PrepareToInstall停核前记录本品牌监听，卸载Helper、停止进程后由安装器清理已释放的同一代理，不运行旧客户端；文件和图标安装后检测/补装VC，完成页区分就绪、待重启和失败。
- **依赖／平台／接缝**：输入为F15更新信息、F11复用的七源地区探测、F14下载网络、F19身份/临时目录；退出调用底座SystemAction，Windows可选数据删除联查F20，成品符号联查F22。S06/S07；严格按P01—P06区分，不能将Win/AppImage退出策略套到Android/macOS。
- **回归入口与必测分支**：取消下载/UAC/安装向导、启动失败/恢复失败、保留备份、旧实例退出、地区优先、组内随机与本轮冻结顺序。[test/xboard/services/xb_apk_downloader_routing_test.dart](../../test/xboard/services/xb_apk_downloader_routing_test.dart)、[tool/test/appimage_restart_test.py](../../tool/test/appimage_restart_test.py)、[tool/test/windows_upstream_installation_test.py](../../tool/test/windows_upstream_installation_test.py)。
- **限制／状态**：启动安装器不等于覆盖完成；不校验SHA的决定不等于忽略HTTP失败、无效文件或平台安装失败。严格全局退出握手按U05不实施。

<a id="f17"></a>
### F17 Crisp客服

- **归类／要求**：自有接入+第三方SDK。用户要求：两个品牌保留客服，桌面升级desktop_webview_window 0.4.0，AppImage走浏览器；Android保留原生SDK并修复资源崩溃。 决定出处：REQ-CRISP（见文末）。
- **原版0.9.2**：原版没有Crisp业务；复用[plugins/window/lib/window.dart · window plugin](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/plugins/window/lib/window.dart)的窗口/平台环境及正常退出机制。不能称Crisp行为属于原版责任。
- **当前品牌实现**：[mine_tab.dart · _openSupport](../../lib/xboard/shell/tabs/mine/mine_tab.dart)先按usesExternalBrowser分流；AppImage走[crisp_appimage_browser.dart](../../lib/xboard/services/crisp_appimage_browser.dart)，[crispVisitorUri](../../lib/xboard/services/crisp_navigation.dart)生成的visitor URL仅带website_id，不注入账户资料。嵌入式分支才由[crisp_support_service.dart](../../lib/xboard/services/crisp_support_service.dart)隔离会话/打开任务：进入「我的」仅在内存预备资料；点击内嵌客服时，`driver.open` 的配置可携带 `User`（含邮箱），并非等到会话 ID 就绪才把它交给驱动。取得非空会话 ID 且操作仍有效后，才逐项写 `Email`、`Plan` 等会话字段；桌面随后显示聊天。仅已登录且打开成功的会话可补写经确认的公网 IPv4/IPv6，不按国家或地区筛选。传参时点不等于已证实的服务端接收时间。外部浏览器不附带这些资料。驱动使用[crisp_chat_driver.dart](../../lib/xboard/services/crisp_chat_driver.dart)的移动原生或桌面驱动。兼容副本与Android SDK资源在正式链检查。
- **依赖／平台／接缝**：输入为F05当前会话、F19品牌配置及第三方插件；生命周期/崩溃联查F22。S08窗口聚焦/Win退出，S06 Android兼容与资源检查。Android原生，Win/Mac/DEB/RPM内嵌，AppImage浏览器；按实际格式检测与平台驱动选择，不仅看文件名。
- **回归入口与必测分支**：打开中换号/关闭、旧回调、退出释放、AppRun污染环境、APK关键资源/引用链。[test/xboard/services/crisp_session_lifecycle_test.dart](../../test/xboard/services/crisp_session_lifecycle_test.dart)、[tool/test/crisp_appimage_browser_test.dart](../../tool/test/crisp_appimage_browser_test.dart)、[tool/check_android_release_contract.py](../../tool/check_android_release_contract.py)、[tool/test/windows_webview_shutdown_test.py](../../tool/test/windows_webview_shutdown_test.py)。
- **限制／状态**：真实客服打开及崩溃是否捕获另验，符号成功不证明第三方进程已接入Sentry；外部浏览器自行保管Cookie/会话，客户端登出/reset不能保证清除它，不把嵌入式账号隔离结论外推到AppImage。

<a id="f18"></a>
### F18 教程与链接导航

- **归类／要求**：自有阅读器+平台WebView。用户要求：教程保留阅读器及回退；不能跟随AppImage客服一律改浏览器。维护约束：内部教程与普通外链分开，旧页面回调无效。 决定出处：REQ-SETTINGS（见文末）。
- **原版0.9.2**：原版没有Xboard知识库阅读器；宿主退出、窗口和平台依赖来自底座，共享网络政策见F14。
- **当前品牌实现**：[lib/xboard/pages/tutorial_detail_page.dart](../../lib/xboard/pages/tutorial_detail_page.dart)加载正文；[lib/xboard/widgets/tutorial_webview.dart](../../lib/xboard/widgets/tutorial_webview.dart)承接平台阅读，[lib/xboard/widgets/tutorial_html_fallback.dart](../../lib/xboard/widgets/tutorial_html_fallback.dart)提供回退；TutorialWebView内部_generation和_open处理世代、内部教程及外链，回退阅读器复用_open；TutorialDetailPage 另有会话检查。目录/已读正文优先恢复展示快照，24 小时不因读取续期；改 IP 教程始终按当前有效套餐 6/29/30/36 判断。四平台 11 个官方安装包锚在原位置按平台及槽位接管，普通外链不变：点击以 current=0 查 AppVersion（Linux DEB/RPM 传 format），探测成功交浏览器，未探通转手选，无匹配则不回落旧下载地址。见[下载弹窗回归](../../test/xboard/widgets/tutorial_download_test.dart)。
- **依赖／平台／接缝**：输入为F03知识库API、F05当前会话、F14正文网络政策及品牌资源基址；S08为Windows WebView兼容/退出。Linux回退正文/外链与AppImage客服是独立功能，macOS/Android/Windows各自WebView权限另验。
- **回归入口与必测分支**：跳转按钮、相对URL、内部教程、普通外链、失败回退、换页后回调。[test/xboard/widgets/tutorial_linux_navigation_test.dart](../../test/xboard/widgets/tutorial_linux_navigation_test.dart)、[test/xboard/pages/tutorial_pages_test.dart](../../test/xboard/pages/tutorial_pages_test.dart)。
- **限制／状态**：阅读器源码可用不等于任意后台HTML都兼容；Linux回退不证明Mac/Windows原生WebView行为。

<a id="f19"></a>
### F19 品牌身份、目录、图标及并存

**补充边界**：编号/验签缺口见UB-GAP-07/08，资源修复与设备状态见UB-GAP-15；配置品牌的客户端已停用外部协议注册/导入，不主动清理旧注册；上游无品牌路径保留。不要把 Android FilesProvider 文档授权与 scheme 激活混为一谈；分别见 UB-GAP-17/18。

**启动屏后续调整（2026-11-02，源码）**：品牌B启动屏亮色保留原图，暗色通过drawable-night只显示透明背景原始红图；独立于启动器和通知图标。五密度及小尺寸几何回归通过，APK/真机待验，见[记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/android-brand-b-splash-20261102/README.md)。

**冻结点后的变化**：6055a4be修改品牌B Android三份adaptive资源及回归；VDS build36同号包和设备待验见[批次记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/brand-b-build36-vds-icon-replacement/README.md)。几何测试只覆盖B，不能用作A或所有最终包的图标证明。

**资源缺口入口**：`39d8c95b`/`a32c7397` 已在 Android 准备阶段复制所选 PNG，并核对最终 APK 内 Flutter logo 字节。宽布局侧栏也读取 assets/images/icon.png，不能按桌面组件排除Android；8081旧包资源相等证据、新发布A/B待验及TV资源边界统一见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)的UB-GAP-12/13。


- **归类／要求**：自有隔离+复用平台集成。用户要求：原版、A、B可并存，名字/目录/服务不冲突；中文不可用处B使用daishu；升级保持原签名和可识别包身份。 决定出处：REQ-IDENTITY（见文末）。
- **原版0.9.2**：[lib/common/constant.dart · packageName](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/constant.dart)、[lib/common/path.dart · AppPath](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/path.dart)、原生Runner和Helper使用原版身份。显示名、applicationId、服务名不是同一个字段。
- **当前品牌实现**：[tool/identity/brands.json](../../tool/identity/brands.json)维护公开内部身份，[tool/brand_identity.dart](../../tool/brand_identity.dart)构建注入，[lib/xboard/storage/brand_paths.dart](../../lib/xboard/storage/brand_paths.dart)选择目录；品牌flavor提供显示/资源及受限配置，不在本文复制值。
- **依赖／平台／接缝**：身份源供F01/F05/F13/F16/F17/F20/F22使用；S02/S05/S06。A/B各自包名、目录、端口、服务、scheme、签名、fallback、Sentry项目须查实际生成物；共享代码不替代B成品验收。
- **回归入口与必测分支**：A/B/原版三者共存、中文/Unicode/单引号、重复注入、不同启动目录、原生通道与最近任务名。[tool/test/brand_identity_cli_test.py](../../tool/test/brand_identity_cli_test.py)、[tool/test/brand_data_runtime_test.py](../../tool/test/brand_data_runtime_test.py)、[tool/test/android_brand_identity_test.dart](../../tool/test/android_brand_identity_test.dart)、[tool/test/windows_title_encoding_test.py](../../tool/test/windows_title_encoding_test.py)。
- **限制／状态**：UB-GAP-01包括旧包升级/真实注册表/桌面快捷方式；身份表为内部标识真源，不能以营销显示名推断包ID。

<a id="f20"></a>
### F20 数据库、旧数据迁移及恢复

v0.9.2 主库 schema 21 是历史输入；v0.9.3 主库 schema 23，当前 v0.9.5 主库 schema 26，品牌外挂库仍为 schema 2。上游备份格式含 MITM 模块及本地附件，不包含 CA 私钥；格式可读不是已验证旧品牌数据恢复。

**缺口关联**：UB-GAP-05/18，当前进度和关闭条件见本文缺口索引所指STATUS。

- **归类／要求**：复用主库+自有归属/有限重试。用户要求：主库跟随新版；修复数据库锁和迁移中断恢复。维护约束：不能整体搬运原版共享目录或借重试重复副作用。统一备份协调暂缓。 决定出处：REQ-IDENTITY（见文末）。
- **原版0.9.2**：[lib/database/database.dart · Database](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/database/database.dart)主库schema21；[lib/common/migration.dart · Migration.run](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/migration.dart)迁移配置；[lib/providers/actions/backup.dart · BackupAction.restore](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/backup.dart)是底座恢复入口。
- **当前品牌实现**：[lib/xboard/storage/legacy_brand_migration.dart](../../lib/xboard/storage/legacy_brand_migration.dart)只选可确认品牌归属凭据，新数据优先；[lib/xboard/storage/profile_database_access.dart](../../lib/xboard/storage/profile_database_access.dart)有限busy等待/安全写重试；[lib/xboard/data/xboard_database.dart](../../lib/xboard/data/xboard_database.dart)外挂schema2以事务/可重入触发器守住归属。
- **依赖／平台／接缝**：输入为F19隔离目录及上游schema/配置；F01启动调用迁移，F05/F06读写归属记录，底座BackupAction另有恢复路径。S02早锁及SEAM-profile-db-open；Android与桌面锁语义不同，外挂库与主库迁移不是同一事务。
- **回归入口与必测分支**：中断重开、旧重复数据、事务失败、只读/占用、换号旧清理、目录隔离。[test/xboard/data/xboard_database_migration_test.dart](../../test/xboard/data/xboard_database_migration_test.dart)、[test/xboard/storage/profile_database_access_test.dart](../../test/xboard/storage/profile_database_access_test.dart)、[test/xboard/storage/brand_paths_test.dart](../../test/xboard/storage/brand_paths_test.dart)。
- **限制／状态**：U04明确未统一BackupAction与品牌订阅写入协调；已有profile_mutation_queue不能证明所有恢复入口参与。

<a id="f21"></a>
### F21 主题、字体、设置与界面外壳

「我的 → 打开官网」是品牌入口：游客打开配置的 HTTPS 官网；已登录时验证快捷链接同源且 fragment 为 `/login`、`verify` 非空、`redirect=dashboard`。页面失活、服务或会话变化不打开迟到链接。属于品牌外壳/F05 认证协作，不是外部协议唤起，见[官网回归](../../test/xboard/sdk/official_site_test.dart)。

**作用域入口**：窗口模糊/色调、液态玻璃和原生子页见[架构主题作用域](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#主题选项的作用域核对)。按实际宽度布局、最近Navigator及Theme祖先追踪，不直接按Android/桌面OS分类；Android宽屏也可能进入内层导航。应用内logo另见UB-GAP-12。

**资源核对**：共用侧栏与Android资源范围见[F19](#f19)，不另维护一份缺口说明。


- **归类／要求**：自有外壳+部分复用主题；字体选择衔接有待处理缺口。用户要求：系统亮暗自适应，字体跟随原版方案；设置使用新版入口。后续品牌决定：每个品牌首次应用此迁移时统一浅色（含旧 system/dark），成功保存、回读并打标后，尊重用户再次选择。见 [xb_brand_defaults.dart](../../lib/xboard/config/xb_brand_defaults.dart)。 决定出处：REQ-THEME / REQ-FONT（见文末）。
- **原版0.9.2**：[lib/models/config.dart · ThemeProps](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/config.dart)默认ThemeMode.system；[lib/common/system_fonts.dart · system fonts](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/system_fonts.dart)、[lib/providers/actions/theme.dart · ThemeAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/theme.dart)负责亮暗/视图等状态；字体选择与回退由lib/manager/theme_manager.dart的watchAppTheme及lib/ui/font.dart处理，ThemeAction不承担字体应用。
- **当前品牌实现**：[lib/xboard/widgets/xb_theme.dart](../../lib/xboard/widgets/xb_theme.dart)及品牌Home/Nodes/Shop/Mine展示；[lib/xboard/shell/tabs/mine/xb_settings_page.dart](../../lib/xboard/shell/tabs/mine/xb_settings_page.dart)连接设置；[xb_layout_adapter.dart](../../lib/xboard/shell/adapters/xb_layout_adapter.dart)转发isMobileViewProvider（按宽度，不按OS），[xb_emoji_text.dart](../../lib/xboard/widgets/xb_emoji_text.dart)保留文字字体继承并单独处理emoji。窗口尺寸/标题栏配色、中文语言策略仍有品牌差异；底座原生子页见F23。
- **依赖／平台／接缝**：亮暗/缩放复用上游状态，但XbBrandTheme仅传亮暗和品牌色，新建ThemeData未继承用户fontFamily及上游汉字fallback；经ThemeManager/ThemeAction更新viewSize等上游状态间接依赖；品牌样式为自有，未发现lib/xboard直接调用ThemeAction，供Home/Nodes/Shop/Mine和各业务页面消费；联查F08/F09展示、F19标题/资源。S09外壳/标题/窗口尺寸；Android缩放、Win字体替换、Mac/Linux fallback分别验。一次性迁移后仍可选 system。Windows 品牌普通文字优先 Microsoft YaHei UI，非 Windows 仍用平台默认。
- **回归入口与必测分支**：亮暗切换、旧偏好重开、中文字体、字体缺字、桌面最小尺寸/缩放。[test/xboard/widgets/xb_font_inheritance_test.dart](../../test/xboard/widgets/xb_font_inheritance_test.dart)、[test/xboard/shell/tabs/dark_mode_test.dart](../../test/xboard/shell/tabs/dark_mode_test.dart)、[test/xboard/shell/tabs/xb_settings_page_test.dart](../../test/xboard/shell/tabs/xb_settings_page_test.dart)。
- **限制／状态**：UB-GAP-19登记字体衔接缺口；现有xb_font_inheritance_test对照Material默认ThemeData，不能证明用户选字体被继承。具体验证范围见[字体选择验收计划](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/DEVICE_ACCEPTANCE.md#字体选择与品牌主题验收计划)。像素golden和真实系统字体为不同证据，不能把截图变化直接归因为系统字体；语言/品牌布局是有意差异。

<a id="f22"></a>
### F22 异常分类、Sentry与符号链

当前进程标签按 ABI 写 `xb.platform/xb.arch`；桌面内核启动失败按原因与时间窗限额上报。受控预算测试证明发送尝试门控，不代表 B42 每个故障已归因或新版本已收到生产事件。

**发布身份关联**：UB-GAP-07记录编号重复及Sentry release碰撞边界，不能只按release名确认唯一包。

- **归类／要求**：自有上报/构建治理+复用错误入口。用户要求：邮箱密码/优惠券等预期业务拒绝不生成独立Issue，真实异常继续上报；匹配符号自动上传，尊重上报选择。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：[lib/main.dart · FlutterError.onError/runZonedGuarded](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/main.dart)记录错误；原版构建原生资产的Go/Rust/Helper流程不是本项目Sentry验收链。
- **当前品牌实现**：`startClient` 先设置 `FlutterError.onError`，再按偏好经 [SentryBootstrap](../../lib/xboard/services/sentry_bootstrap.dart) 安装主进程监测；不保证早于桌面等待页触发的 Rust 初始化。`bootstrap.attach` 不覆盖 handler，`initProvider=true` 时只作幂等兜底。SDK分类业务错误；[tool/postbuild_sentry_symbols.py](../../tool/postbuild_sentry_symbols.py)及[tool/release_pipeline.py](../../tool/release_pipeline.py)关联本轮成品、符号和服务端处理。
- **依赖／平台／接缝**：F01安装监控、F19提供发布身份，消费SDK业务错误分类；联查F03/F05/F16/F17异常与退出。S01/S06/S08为既有原生hook/退出边界。A/B项目与release独立，Android双ABI/Win PDB/Linux debug/Mac dSYM按P矩阵检查。
- **回归入口与必测分支**：预期业务错误/真实异常、偏好开关、缓存失效、上传失败/取消及恢复、符号匹配。[test/xboard/services/sentry_bootstrap_test.dart](../../test/xboard/services/sentry_bootstrap_test.dart)、[SDK预期拒绝日志](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/http/business_rejection_logging_test.dart)、[tool/test/sentry_macos_receipt_validation_test.py](../../tool/test/sentry_macos_receipt_validation_test.py)。
- **限制／状态**：有符号附件/上传命令成功不等于逐ID完成或真实崩溃可解析；独立原生进程覆盖和预编译库限制继续列原G19及UB-GAP-01，不改Sentry设置。

<a id="f23"></a>
### F23 底座原生子页及设置恢复

**源码补充**：原版ToolsView还含语言、桌面快捷键、自定义资源、免责声明、开发者和关于；原版导航另有DNS查询/日志。品牌当前未找到HotKeyView、CustomResourcesView、DnsQueriesView、LogsView、DeveloperView生产入口，语言/关于/免责声明按既有决定隐藏。品牌桌面运行时不注册全局热键；剪贴编辑与托盘点击保留。升级时核对品牌 manager 栈、原生子页、编辑器和 macOS 菜单注入，非品牌保留上游行为。

**缺口关联**：UB-GAP-11/17，当前进度和关闭条件见本文缺口索引所指STATUS。

- **归类／要求**：复用页面/执行+自有导航。既有决定：保留新版设置能力，品牌只组织入口；来源REQ-SETTINGS。ToolsView方法存在不等于品牌页面实际进入整张工具页。
- **原版0.9.2**：原版`lib/views/tools.dart`导航到theme、backup_and_restore、access、config/general、config/advanced、connection/requests、connection/connections、resources和about；对应动作可能改写整份Config或更新Core资源。
- **当前品牌实现**：[xb_settings_page.dart](../../lib/xboard/shell/tabs/mine/xb_settings_page.dart)经[xb_native_page_adapter.dart](../../lib/xboard/shell/adapters/xb_native_page_adapter.dart)提供上述适配方法，但当前语言和“其他”组隐藏，原版About/免责声明不是当前可见入口；原生一级push页面当前Android可见8个、桌面7个，访问控制仅Android；还须沿通用设置的按需连接/UA/映射和进阶配置的网络/DNS/脚本/附加规则继续核对，一级数量不是全部可达页面数。完整条件及动作见[配置与可达性清单](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.2/DEPENDENCY_CONFIG_REACHABILITY.md#f23实际可达性)。桌面设置Tab也嵌入XbSettingsPage，不再嵌入ToolsView；openNativeTools/toolsView仅保留适配方法，本轮lib/xboard搜索未找到生产调用。
- **依赖／平台／接缝**：直接依赖底座视图/动作，输入受F19路径与配置影响。BackupAction完整恢复（非onlyProfiles）调用writeConfig，会重引入U03 hideTimeoutProxies；ResourcesView手动Geo更新与F13b共用Core/完成事件，需并发核对。S09/FA-toolsview是参照，不应误标为已使用Widget。
- **回归入口与必测分支**：[导航测试](../../test/xboard/shell/adapters/xb_native_page_adapter_test.dart)只证明openNativeTools可push，不能证明所有生产子页与副作用；[设置页测试](../../test/xboard/shell/tabs/xb_settings_page_test.dart)、上游备份/资源测试及真实Config恢复按入口补验。
- **限制／状态**：备份统一协调仍按U04暂缓；手动Geo、Core自动Geo与品牌自动Geo的同类型完成事件是否会互相满足，其机制已核对，UB-GAP-10 未复现设备故障，不能据此推定独立请求 ID 隔离。

<a id="f24"></a>
### F24 账号资料刷新与订阅触发

- **归类／要求**：自有调度+复用生命周期。既有24小时刷新与登录门控来源REQ-REFRESH；维护约束：账号资料API与加密订阅下载是两个动作，不能以其中成功推断另一完成。
- **原版0.9.2**：原版没有Xboard账号资料；Flutter生命周期只提供事件，不能自动推导品牌刷新窗口。
- **当前品牌实现**：[xboard_lifecycle_observer.dart](../../lib/xboard/services/xboard_lifecycle_observer.dart)在resumed对移动分支及Windows调用onForegroundRefresh；24小时前台资料/订阅刷新分支在当前发行目标中仅接Android/Windows；所有平台resumed还调用onRecoverPending，已登录时尝试recoverPending，并执行各自更新检查/竞速，不把这个刷新范围误写成发行平台范围。XboardModule接到[SubscriptionTriggers.onResume](../../lib/xboard/services/subscription_triggers.dart)，通过门控后并行申请订阅同步、刷新账号；只有同一世代账号资料成功完成才启动 Stopwatch，见 [userProfileProvider](../../lib/xboard/providers/user_profile_provider.dart)。
- **依赖／平台／接缝**：输入F01/F05及生命周期；调用F06和账号API（F03/F14），与F15独立。24 小时按本进程成功刷新计时，失败不占窗口，退出重置。
- **回归入口与必测分支**：[subscription_triggers_test.dart](../../test/xboard/services/subscription_triggers_test.dart)验证门控、事件/计时替身和API调用计数；实际OS恢复事件、旧账号失效与失败后再进入须设备/真实provider验证。
- **限制／状态**：D07 原失败耗窗是旧基线；独立 `staleAccountDisplayProvider` 可读同归属旧资料供展示，不是权威账号恢复或写操作依据。

<a id="f25"></a>
### F25 公告、未读与弹窗生命周期

同一份公告有两条读取路径：符合登录及 bootstrap 条件时，`noticeDiskSnapshotProvider` 可先按展示分区读取缓存；`noticeStateProvider` 还要求至少一个可见读者才发起在线请求。在线请求失败与“已成功取到空列表”不同；后者会清除该分区的正文快照。只看缓存徽标出现不能证明本轮联网成功。

公告保留后端 HTML，并支持 Markdown 转换后复用 HTML 展示。B44/A57 后工作区修订：前台可见时定期查新，后台停查；自动提醒直接展示发布时间最新的一条未读正文，手动「查看公告」打开全部列表（有公告才显示，更新优先），只在一条详情实际显示后合并该版本已读，不为标记重取列表；退出后迟到公告的暂缓项不能由渲染测试关闭。

- **归类／要求**：自有。保留当前公告和已读能力；历史只授权修销毁后Ref与重复弹窗，退出后的迟到公告明确暂缓（REQ-NOTICE）。
- **原版0.9.2**：原版没有面板公告/按账号已读表，不与原版更新通知混同。
- **当前品牌实现**：[notice_provider.dart](../../lib/xboard/providers/notice_provider.dart)要求ready/已登录，未就绪或游客不请求便返回空态；已发请求失败传播 AsyncError，成功返回空列表才表示面板没有公告；[notice_read_store.dart](../../lib/xboard/util/notice_read_store.dart)按当前认证Token的SHA256前8位保存已读（空Token或读取异常回退anon），不是稳定账号ID，弹窗入口有实例打开状态与mounted检查。
- **依赖／平台／接缝**：输入F01/F05/F03/F14；显示依赖F21；Token分区随认证值变化；同账号重登且Token改变时可能重新未读，不承诺每次登录必然重现；分区不等于所有迟到UI回调都有会话门禁。无公告专用底座接缝。
- **回归入口与必测分支**：[已读存储](../../test/xboard/util/notice_read_store_test.dart)、[打开生命周期](../../test/xboard/widgets/notice_open_lifecycle_test.dart)、[正文HTML](../../test/xboard/golden/notice_content_html_test.dart)；弱网、销毁、重复点击、退出后回调分别核对。
- **限制／状态**：UB-GAP-09为用户暂缓的退出后迟到公告问题，不能在升级中自动加入会话保护或标为已解决。

<a id="f26"></a>
### F26 邀请、佣金、提现与分享链接

提现要求余额至少 200 元且已发放记录至少 10 条，方式只取本轮后台结果，预检不等同审核/打款；写入结果不明先只读核对。分享页缓存的是公共主备地址（五分钟），不缓存个人邀请码。见 UB-GAP-23 和现行金额契约。

- **归类／要求**：自有。保留现有商业业务；接口写入不自动套用读取重试（REQ-API）。渠道与金额细节取CONTRACTS，未明确的新业务规则不由文档推断。
- **原版0.9.2**：原版没有邀请返佣或ShareLink。
- **当前品牌实现**：[invite_provider.dart](../../lib/xboard/providers/invite_provider.dart)加载邀请信息、佣金记录及提现配置；分享页复制链接到剪贴板，未接系统分享面板；无邀请码并不等于每次重读都创建：本轮生成许可在首读前消耗；只有读到确实无码、页面仍有效、写操作未占用、无待核对资金操作且没有生成结果待确认，才调用 generateInviteCode。页面仍有效时若首读失败，同一会话重进不会重新获得生成许可；用户可点「重新获取邀请码」再次授权，生成结果未确认时该按钮只查询。成功后重读；写结果未确认时，页面只查询，不重复创建；[invite_commission_page.dart](../../lib/xboard/pages/invite_commission_page.dart)与[commission_records_page.dart](../../lib/xboard/pages/commission_records_page.dart)消费；[share_link_provider.dart](../../lib/xboard/providers/share_link_provider.dart)为guest接口，enabled=false是正常未配置态。
- **依赖／平台／接缝**：输入F03/F05/F14；分享页面[share_friend_page.dart](../../lib/xboard/pages/share_friend_page.dart)可不依赖登录。邀请码创建状态按SDK会话隔离，但内存中的写结果待核对状态不提供重启/跨设备幂等。无专用底座接缝。
- **回归入口与必测分支**：[invite_request_lifecycle_test.dart](../../test/xboard/providers/invite_request_lifecycle_test.dart)、[invite_dispatch_recovery_test.dart](../../test/xboard/sdk/invite_dispatch_recovery_test.dart)、[commission_amount_http_test.dart](../../test/xboard/sdk/commission_amount_http_test.dart)、[commission_input_test.dart](../../test/xboard/pages/commission_input_test.dart)。
- **限制／状态**：字段/并发回归不等于真实提现到账、剪贴板交互或后端支付链成功；没有专属ShareLink设备证据时保持待验。

<a id="f27"></a>
### F27 首页实时流量与速度单位

- **归类／要求**：自有展示+复用流量provider。维护约束：实际实时流量、套餐额度和节点延迟不能混为同一指标；单位转换依据当前代码，不将界面标签当原始单位。
- **原版0.9.2**：原版`lib/providers/app.dart`的Traffics维护流量序列，来自Core流量读取。
- **当前品牌实现**：[xb_traffic_adapter.dart](../../lib/xboard/shell/adapters/xb_traffic_adapter.dart)读取trafficsProvider.list.last，空列表用0；[xb_speed_card.dart](../../lib/xboard/shell/tabs/home/xb_speed_card.dart)将字节/秒乘8转换为Kbps/Mbps，首页延迟另读F12独立状态。
- **依赖／平台／接缝**：输入底座Traffics，F08运行切换影响流量源；依赖F21布局。FA-traffics为直接复用锚点，图标/布局变化不应改单位或样本选择。
- **回归入口与必测分支**：[xb_traffic_adapter_test.dart](../../test/xboard/shell/adapters/xb_traffic_adapter_test.dart)、首页布局/延迟测试；真实Core采样、断开后归零与低速阈值需分别核对。
- **限制／状态**：Provider替身测试不证明真实吞吐；不把速率与接口返回的累计流量/套餐剩余互换。

<a id="f28"></a>
### F28 品牌浏览器UA与底座globalUa

- **归类／要求**：自有HTTP政策+复用底座通用UA。品牌管理流量按平台固定浏览器UA，用户已撤销强制覆盖底座globalUa；撤销覆盖的出处为REQ-IPV6及PATCHES接缝点#7（2026-06-09历史决定）。三条链分别按实际消费者核对，不以UA策略承诺网络可达。
- **原版0.9.2**：原版`lib/state.dart`的GlobalState.ua读取patchClashConfig.globalUa并回退packageInfo.ua，B1-globalua定位此getter。
- **当前品牌实现**：[xboard_user_agent.dart](../../lib/xboard/config/xboard_user_agent.dart)为SDK、Bootstrap、密文下载、探针/更新业务通道提供current；[xboard_release_dio.dart](../../lib/xboard/services/xboard_release_dio.dart)与module配置SDK。底座GlobalState.ua并不是XboardUserAgent.current的别名；第三条链是[lib/common/constant.dart · browserUa](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/constant.dart)，品牌exit_ip_probe直接使用它，首页F11及更新地区探测F16均为消费者，固定浏览器字符串不随品牌UA切换；安装包下载仍用XboardUserAgent.current，不能混同探测UA。
- **依赖／平台／接缝**：输入平台身份，作用F02/F03/F06/F14/F16/F18（教程回退阅读器也使用品牌UA）；B1-globalua只标底座依赖。浏览器实际请求与第三方SDK不保证使用该Dart UA。
- **回归入口与必测分支**：[xboard_user_agent_test.dart](../../test/xboard/config/xboard_user_agent_test.dart)、bootstrap同步配置和HTTPS路由测试；检查具体生产消费者而非只断言字符串。
- **限制／状态**：固定UA值取源码，不在文档复制版本；远端UA模板当前未接入，不因上游默认UA更新直接覆盖品牌通道。

## 平台兼容与支持范围

以下是源码声明与历史成品观察的边界，不是覆盖全部系统版本的实测认证；成品和设备结果唯一见Docs/STATUS。构建工具版本取native_toolchain/锁文件，不能把compileSdk、Runner系统或部署目标单独当作用户设备兼容结论。两个品牌共用平台链，但各自身份/签名/资源仍需验收。

| 平台 | 当前发行目标/格式 | 源码门槛与依赖 | 实测与待确认 |
| --- | --- | --- | --- |
| Android | ARM64-v8a、armeabi-v7a APK；不发行x86 | [Gradle](../../android/app/build.gradle.kts)的app minSdk继承`flutter.minSdkVersion`，core/service/common及gomobile的当前下限配置为24；targetSdk/compileSdk当前均为37，由版本目录管理；它们不是最低系统版本。最终merged manifest和APK ABI/版本码/签名才是安装判据 | 历史A的#141双APK已确认minSdk24；证据与设备边界见Docs/STATUS；不能用compileSdk37称“必须Android37”，也不能承诺任意32位设备可装 |
| Windows | AMD64、ARM64 setup.exe | [Inno](../../windows/packaging/exe/inno_setup.iss)声明MinVersion=10.0；[VC策略](../../tool/windows/vc_runtime.json)及原生库共同约束运行条件，教程/客服WebView依赖分别核对 | 不支持Win7的当前安装入口；不能从10.0推定所有Win10发行版都已实测；Windows ARM64 使用独立原生 runner 和 ARM64X 检查，不能由 AMD64 结果代验 |
| macOS | AMD64、ARM64 DMG | [Xcode工程](../../macos/Runner.xcodeproj/project.pbxproj)部署目标12.0，Info.plist继承该值；插件/最终Mach-O最低版本仍需成品核验 | macOS12是工程声明，不是全系统实测；当前无本轮Mac实机记录，Gatekeeper/Keychain及插件行为待验 |
| Linux AMD64 | AppImage、DEB、RPM | [DEB依赖](../../linux/packaging/deb/make_config.yaml)：ayatana-appindicator、libsecret、WebKitGTK4.1、libsoup3、libcurl；[RPM](../../linux/packaging/rpm/make_config.yaml)声明libsecret/WebKit/libsoup/libcurl，尚未声明appindicator；包名和可运行性需目标发行版验证。实际ELF/glibc和打包库另验 | 不宣称所有Linux通用；Runner Ubuntu22.04是打包基线，不是所有用户发行版的保证。AppImage客服使用浏览器，仍不能推断整个包无系统依赖 |
| Linux ARM64 | AppImage、DEB；无ARM RPM | 架构专属原生库/ELF及实际包依赖；GitHub原生目标，VDS模拟构建路线退役 | 无本轮原生设备兼容矩阵；不得在x64宿主测试通过后写ARM64设备通过 |
| iOS | 无当前正式发行目标 | iOS插件源码、后台架构枚举或工具候选不等于可发布客户端 | 未承诺支持；恢复目标须独立评估与授权 |

升级或更换工具链时重新核对：Android合并清单和设备ABI、Windows安装器及PE运行库、macOS各架构Mach-O/插件部署目标、LinuxELF解释器/glibc和动态依赖，再做对应设备验证。结果只更新实际版本/发行版范围，不把单台成功扩大成整个平台认证。

## 两品牌与平台依赖矩阵

### 品牌维度：共享实现不等于身份可共用

| 检查对象 | 品牌A / OmoFly | 品牌B / 袋鼠加速 | 唯一来源与检查方式 |
| --- | --- | --- | --- |
| F01—F28业务规则 | 同一套品牌业务代码 | 同一套品牌业务代码 | 本文各F项；测试名带brand_a/b不能单独证明使用了真实发布配置 |
| 包名、scheme、服务、目录、默认端口 | 独立A身份 | 独立B身份；不允许中文的内部标识使用daishu | [brands.json](../../tool/identity/brands.json)、[brand_identity.dart](../../tool/brand_identity.dart)，逐品牌检查注入结果；不在本文复制常量值 |
| 显示名、图标、字体 | A显示名/资源 | B中文显示名/资源及必要ASCII名称 | [图标校验](../../tool/test/system_icon_assets_test.dart)、[品牌B Android源资源回归](../../tool/test/android_brand_icon_resources_test.py)（不覆盖A及最终包全部图标）、[Windows标题](../../tool/test/windows_title_encoding_test.py)；显示名与包名不同层 |
| API、Bootstrap/fallback、客服标识 | A受限输入 | B受限输入 | flavor/Secrets按构建授权取得；本文不记录端点、密码或Token。最终包用[check_fallback_assets.py](../../tool/check_fallback_assets.py)验证，不能拿A输入替B |
| 原签名/升级/内部编号 | 本品牌旧包连续性 | 本品牌旧包连续性 | 最终APK签名和versionCode、Windows安装身份、macOS Bundle ID；对应[品牌正式契约](../../tool/check_android_release_contract.py)和F19。原证书验签缺口见UB-GAP-08；产品版本/底座版本/Actions序号不是同一个编号 |
| Android内部码 | 同品牌产品构建号加策略偏移 | 同品牌产品构建号加策略偏移 | [android_version_policy.json](../../tool/android_version_policy.json)当前offset=1000000；旧main源码直接赋flutter.versionCode，但旧最终APK仍须读取实际ABI输出；不把产品build、原生码和Sentry release当一个值 |
| 跨分支编号唯一性 | 目标为同品牌全发布历史唯一 | 目标为同品牌全发布历史唯一 | 当前仅源分支内安全回写，未实现全局预留；B的#132/#146重复build35已核对。UB-GAP-07登记代码待办，本轮不改分配器；合并取max只防回退，不保证并发唯一 |
| Sentry release与符号 | A发布身份 | B发布身份 | [项目检查](../../tool/test/sentry_projects_test.py)、每目标构建证据；只读核对当前结果见STATUS，不复制数量到本表 |
| 数据迁移及清理 | 仅A可证明归属的记录/目录 | 仅B可证明归属的记录/目录 | F05/F19/F20；A/B/原版三者并存、退出、卸载交叉负控，不能按进程显示名推断所有权 |

### 各平台安装/退出边界

P01—P07对应系统入口、原版依赖与品牌差异。四个正式平台均检查F01—F28；Linux按格式、macOS按架构拆分原生验收。下表只记录不同点，避免将同一业务政策复制四遍。

| ID / 平台 | 原版0.9.2依赖入口（相对原版根；固定commit见上） | 当前品牌接入／必须保持 | 回归入口与原生验收 |
| --- | --- | --- | --- |
| P01 Android ARM64 / ARMv7 | `android/app/src/main/kotlin/com/follow/clash/MainActivity.kt`、`android/app/src/main/kotlin/com/follow/clash/ServiceController.kt`、`android/app/src/main/kotlin/com/follow/clash/TileService.kt`；`lib/core/lib.dart`的CoreLib（由CoreController选择）；Gradle及gomobile | F01/F08沿Service/VPN生命周期；F19用品牌applicationId与运行通道，AGP兼容和sourceSet资源独立；F16由 [xboard_android](../../plugins/xboard_android/pubspec.yaml) 注册 ApkInstallerPlugin，系统安装界面接管，不提前保证安装完成；F17原生Crisp；F18平台WebView | [安装插件及路径](../../tool/test/android_update_paths_test.py)、[Android身份/通道](../../tool/test/android_brand_identity_test.dart)、[真实Gradle身份/AGP兼容](../../tool/test/android_brand_identity_gradle_test.py)、[真实Flutter插件版本码](../../tool/test/android_version_gradle_test.py)、[APK资源契约](../../tool/check_android_release_contract.py)。设备必须覆盖旧正式包更新、权限拒绝、后台/磁贴、VPN断连、客服；不发行x86。非首页启停边界见UB-GAP-14。TV及通知/启动器资源待验见UB-GAP-13/15。 |
| P02 Windows AMD64 / ARM64 | `windows/runner/main.cpp`、`lib/core/service.dart`的CoreService、`lib/providers/actions/system.dart`、`lib/common/proxy.dart`、`services/helper`、Inno模板 | F08/F13借Core/Helper和系统代理；F19提前数据目录锁及专属服务；F16安装准备先捕获本品牌代理归属，停进程后按归属清理；VC 检查在文件安装后收尾。卸载沿独立入口，可选用户数据清理另需交互确认；MinVersion=10.0、CloseApplications/RestartApplications为品牌显式声明，原版v0.9.2未声明，不将未声明解释为Inno默认禁用。品牌额外VC门禁、可选安全数据清理、WebView退出修复保留；不再增加用户已拒绝的服务路径/最终进程复查 | [原版事件顺序](../../tool/test/windows_upstream_installation_test.py)、[VC原生进程](../../tool/test/windows_vc_runtime_process_test.ps1)、[目录安全删除](../../tool/test/windows_brand_data_cleanup_test.ps1)、[WebView退出](../../tool/test/windows_webview_shutdown_test.py)。原生Windows需覆盖中文路径、已运行覆盖/取消、Helper、代理及junction竞争。非首页启停边界见UB-GAP-14。 |
| P03 macOS AMD64 | `lib/core/service.dart`的CoreService、`macos/Runner/AppDelegate.swift`、`macos/Runner/MainFlutterWindow.swift`、`macos/Runner/Info.plist`、`macos/Runner.xcodeproj/project.pbxproj`中的FlutterGeneratedPluginSwiftPackage；原版快照没有Podfile；退出沿底座SystemAction | 品牌另保留macos/Podfile及CocoaPods插件适配，需与SPM依赖和最终库一起核对；F19 Bundle ID/Keychain/偏好目录/显示名注入；F16浏览器下载DMG，不使用Android/Windows安装器；F17桌面WebView窗口聚焦，F18教程WebView；F22 dSYM及单架构库 | [macOS成品清单](../../tool/test/macos_final_inventory_test.py)、[符号回执](../../tool/test/sentry_macos_receipt_validation_test.py)、[存储恢复](../../test/xboard/sdk/token_storage_recovery_test.dart)。原生Keychain、Gatekeeper、Finder/Dock、覆盖安装和退出待设备证据。非首页启停边界见UB-GAP-14。系统下限/成品依赖边界见UB-GAP-03。 |
| P04 macOS ARM64 | 与P03入口共用，但原生运行库和符号必须是ARM64 | 不能将AMD64清单/测试结果当ARM64结果；原版亦有声明12与部分Mach-O minOS13矛盾，用户要求系统支持跟随原版，不擅自改门槛 | 与P03相同入口按ARM64独立跑；对照原版实际成品及macOS12/13设备，具体矛盾见UB-GAP-03对应STATUS，不能用Xcode部署目标代替成品检查。非首页启停边界见UB-GAP-14。 |
| P05 Linux AppImage AMD64 / ARM64 | `linux/runner/my_application.cc`、`lib/core/service.dart`的CoreService、`lib/providers/actions/system.dart`、`lib/common/path.dart`、`services/helper/src/service/linux.rs` | F19品牌应用/Helper/单实例/目录；F16当前按APPIMAGE环境变量选择替换目标，尚未核验当前进程归属（UB-GAP-20），启动失败恢复并重启旧版，失败恢复及成功交接后均可能保留备份，未有统一清理策略；F17浏览器环境净化及格式识别，F18仍有回退阅读器。ARM64正式构建走GitHub，VDS路线已退役 | [AppImage重启](../../tool/test/appimage_restart_test.py)、[浏览器环境](../../tool/test/crisp_appimage_browser_test.dart)、[品牌原生路径](../../tool/test/brand_data_runtime_test.py)。真实AppRun、系统代理/Helper、HOME符号链接、外链子进程与新旧进程交接另验；两个架构ELF各查。非首页启停边界见UB-GAP-14。系统下限/成品依赖边界见UB-GAP-03。 |
| P06 Linux DEB / RPM | 同Linux底座：`linux/runner/my_application.cc`、`lib/core/service.dart`、`lib/providers/actions/system.dart`、`lib/common/path.dart`、`services/helper/src/service/linux.rs`；另有`linux/packaging/deb`、`linux/packaging/rpm` | 客服继续内嵌WebKit，教程回退行为不变；共享Linux下载代码不等于支持包管理器自动覆盖，更新目标当前只按APPIMAGE变量判断，非AppImage进程也可能继承它，误替换风险见UB-GAP-20；缺失变量时返回installFailed并提示手动安装。RPM现行仅AMD64 | [WebView身份](../../tool/test/linux_webview_identity_test.py)、[原生发行迁移](../../tool/test/native_release_migration_test.py)；真实包依赖、安装/卸载、systemd及WebKit辅助进程须目标发行版验收，不能套AppImage浏览器结论。非首页启停边界见UB-GAP-14。系统下限/成品依赖边界见UB-GAP-03。 |
| P07 iOS | 仓内可能存在iOS工程/移动插件及平台枚举 | 当前正式 workflow 无 iOS 发行目标；只核对共享改动会否破坏保留源码，不因为有枚举就接入新平台 | 工具链、原生依赖、签名/打包与设备测试均待单独评估授权；没有测试入口或证据时标待确认，不列通过 |

安装/退出是不同平台契约：Windows用户取消向导不应提前退出客户端；Android调起安装器不等于安装完成；macOS网页打开不等于DMG已安装；AppImage旧进程退出与新版exec/回滚需单独确认。系统退出仍复用原版，不引入U05的额外严格协议。

## 模块迁移后的运行时文件基线

2026-12-15，R68 和 R96 在 R49–R66 的基线上新增两个运行时文件，当前合计 **29 个**。`lib/providers/state/proxies.dart` 的代理许可须与 `SetupAction` 对照：离开排除 Wi-Fi 不得仅凭运行计时恢复系统代理，旧回执不能解锁新请求。`lib/providers/database.dart` 的 `Profiles.commitFileRefresh` 须与 `RiverpodProfileSyncPort` 一起核验：同步与手选任一顺序都保留新元数据和最新选择，数据库提交至流回读之间的窗口不能漏测。升级时分别运行 `setup_action_test.dart` 与 `riverpod_profile_sync_port_selection_test.dart`。

R49–R66 继续沿用下述 27 个运行时文件。升级时在 `setup.dart` 复查已排队的启停、恢复与传输超时不能提前放行清理；对照 `bootstrap.dart` 的品牌启动校验，实测首页、托盘、自动启动和 Flutter 磁贴。启动拒绝必须保留已排队的配置应用，SSID 连续变化不能留下运行中的旧监听；停止不等待启动归属校验。Android 独立原生启动与 Flutter 接管分别验收。

2026-12-15，R30–R48 在下方历史比较起点上新增两个上游运行时文件，手写运行时文件合计 **27 个**。新增 `lib/providers/actions/setup.dart` 只读检查已应用 Profile，`android/app/src/main/kotlin/com/follow/clash/plugins/ServicePlugin.kt` 只读确认同一停机意图下的原生状态。`lib/providers/actions/proxies.dart` 增加分组发布代次校验；`lib/main.dart` 在 Linux 目录锁冲突时补显式唤起。升级须保留手工连接、切模式不误判、拒停保留配置、迟到分组不覆盖新配置及无会话总线的静默唤起对照。原表的跨版本变动频次仍按原 25 个文件解释。

2026-12-14，客户端 `bda8f5b6` 加 R1–R12 复核修复，对照 `deba70d80d2af509171f9c6465de9d14719f0399`。上游既有改删文件 93 个（含长行滚动测试适配），其中手写运行时文件 **25 个**。这是下次升级的比较起点，不是修改授权或文件数量上限。登记、构建期变换与行为验收仍分别核对，见[逐项审计及迁移结果](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/seam-review-20261214/README.md#处理后复核)。

按 `7fd417fb` → `be847366` → `deba70d8` 的上游同路径变动分组。先复核连续两轮变动的 12 个文件，重点看启动顺序、状态发布、窗口行为、编辑器和内核兼容。路径重叠不代表发生过冲突。

| 优先复核组 | 路径（花括号展开） |
|---|---|
| 连续两轮变动（12） | `core/protocol.go`、`lib/{application,bootstrap,main}.dart`、`lib/common/{constant,window}.dart`、`lib/database/database.dart`、`lib/manager/window_manager.dart`、`lib/models/clash_config.dart`、`lib/pages/editor.dart`、`lib/providers/actions/proxies.dart`、`lib/ui/scaffold/scaffold.dart` |
| 仅最近一轮变动（12） | `lib/common/{link,protocol,proxy,tray}.dart`、`lib/core/desktop/{helper_client,launcher,lifecycle}.dart`、`lib/providers/config.dart`、`plugins/rust_api/rust/src/proxy/windows.rs`、`plugins/rust_api/rust/src/tray/macos/status.rs`、`plugins/rust_api/rust/src/window/{mod,windows/mod}.rs` |
| 最近一轮未变动（1） | `lib/common/path.dart` |

Windows 复核 Rust 正式信号订阅前的同线程激活交接；Linux 核对 `activate-window` 替换，macOS 核对重开及终止通知移交。CodeForge 插件已恢复上游。长行回归保留原宽度下限，按布局结果最多等六帧。升级时检查插件是否仍仅从键盘调用 `FindController.show/hide`，以 `test/xboard/config/editor_shortcuts_test.dart` 分别验证查找、替换、Escape、鼠标按钮、剪贴板和输入法。窗口复核保存尺寸优先、最小尺寸先于定位；托盘复核菜单和实际快捷键注册一致。跨平台符号夹具要同时携带 `tool/cmake/xboard_sentry_targets.cmake`。

在客户端根目录复算现有改删路径。升级时替换为**新真实上游**，先查全量差异中的新增路径、删除和改名，再按职责与上表逐项对照。即使数量相同也要核对进出项；文件移入自有插件后，仍需验证下方 `MODULE-` 定位对应的能力。

```bash
git diff --no-renames --ignore-submodules=dirty --diff-filter=MD --name-status deba70d80d2af509171f9c6465de9d14719f0399 --
```

## 接缝与复用锚点索引

本表只把既有登记关联到行为ID。`SEAM` 前缀定位已登记接入，`MODULE-` 定位迁入自有模块的实现，`A/B/FA-*` 含纯定位或复用符号，不能混称接缝数量；没有专用锚点的依赖用文件/符号定位。机器数据和完整授权/历史只维护在 Docs/PATCHES、[FLCLASH_ANCHORS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/FLCLASH_ANCHORS.md)。

| 索引组 → 行为 | 既有文件/入口与锚点 | 升级/退役判据 |
| --- | --- | --- |
| S01 启动/HTTP → F01/F02/F04/F14/F15/F22 | `lib/main.dart`：`SEAM1-httpoverrides`、`SEAM1-runapp`、`SEAM-sentry-startup`、`A1-globalstate-init`、`A4-init-error`、`E1-fluttererror-onerror`；`lib/bootstrap.dart`：`A5-providercontainer`、`SEAM-bootstrap-update`、`SEAM-bootstrap-welcome`；`B1-globalua`仅定位原版GlobalState.ua（F28），不是品牌浏览器UA；首次TLS默认也是该既有初始化接缝中的调用 | 容器、网络override、监控、迁移和品牌异步阶段顺序不能丢；上游有相似启动恢复不代表品牌fallback/更新门禁可删 |
| S01 启动窗口 → F01 | `lib/bootstrap.dart`：`SEAM-bootstrap-silent-launch`；`lib/common/window.dart`：`SEAM-startup-window-owner` | 联查 `lib/main.dart` 的 `onSilentLaunchKnown` 形态条件、迁移前后回调、`showWhile` 超时释放和错误页 `prepareBoundInitFailure` / `showBoundInitFailure`。上游须覆盖慢 I/O 前静默生效、激活优先、迟到绑定复核和失效请求隔离，才能按等价范围退役。尺寸策略另见 S09。 |
| S02 身份/存储 → F01/F05/F19/F20 | `SEAM-instance-entry`、`MODULE-instance-lock`、`SEAM-bootstrap-lock`、`SEAM-brand-support-root`、`SEAM-profile-db-open`；`lib/xboard/storage/data_directory_lock.dart`、`lib/common/path.dart`、`lib/database/database.dart` | 只有原版在品牌数据目录、跨安装路径、多进程与busy/重试契约全部满足后才评估退役；需原生锁/迁移负控，不仅单进程单元测试 |
| S03 Profile/连接/节点复用 → F06/F08/F10/F12 | `B3-putprofile`、`B4-deleteprofile`、`B5-addprofileformurl`、`B8-profiles-put`、`B8-profiles-del`、`C3-currentprofileid`、`FA-proxiestabstate`、`FA-isstart`、`FA-corestatus-provider`、`FA-corestatus-enum`、`B6-profile-normal`、`FA-startbutton`；`FA-proxygroupview`与`FA-proxycard`是原版页面参照，品牌节点不直接复用这两个Widget | F06保存边界见[PATCHES登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌订阅保存边界调整2026-11-01)。多数是复用锚点，不意味着修改上游方法。返回值、失败回滚、延迟应用及selectedMap变化时，先审对应F项，不强行保留旧底座实现。单节点测速在途与设备验收边界见 UB-GAP-21。 |
| S04 模式 → F09/F10/F11 | `SEAM-brand-mode-menu`、`SEAM-brand-mode-write`、`SEAM-brand-mode-load`；`FA-brand-mode-default` 与 `FA-changemode` 定位上游默认值和执行 | 默认 `Mode.rule` 直接复用；品牌加载和写入仍必须归一。上游若改变缺省或提供等价可配置策略，验证所有旁路入口后再决定合并/退役 |
| S05 平台身份/Helper → F13/F16/F19 | `SEAM-brand-constants`、`SEAM-brand-protocol`、`SEAM-brand-default-port`、`SEAM-brand-helper-binary`、`SEAM-brand-windows-helper`、`SEAM-brand-helper-registry`、`SEAM-brand-linux-helper`、`SEAM-brand-linux-webkit`；原生Manifest/Runner/安装器另见PATCHES品牌注入记录 | 同名字段不等于同一用途。必须分别核对进程、锁、目录、服务、scheme、端口和窗口系统标识；不能将显示名替换当隔离完成 |
| S06 构建/资源/符号 → F02/F16/F17/F19/F22 | `SEAM-android-plugin-compat`、`SEAM-sentry-gomobile`、`SEAM-sentry-go-hook`、`SEAM-sentry-windows-rust`、`SEAM-native-output-encoding`、`SEAM-native-cache-content`、`SEAM-native-helper-toolchain`、`SEAM-sentry-rust-profile`、`SEAM-sentry-helper-profile`、`SEAM-sentry-linux-symbols`、`SEAM-sentry-linux-runtime-copies`、`SEAM-sentry-macos-pods`、`SEAM-sentry-macos-runner`、`SEAM-sentry-windows-c-language`、`SEAM-sentry-windows-symbols`；Android #4系列sourceSet及身份注入 | 原生hook环境/空缓存/中文路径/行尾/最终资源必须从正式入口验证；资源或符号生成器迁移后，不能只保留旧文件名或放宽清单检查 |
| S07 Windows安装/卸载 → F16/F19/F20 | `SEAM-windows-vc-runtime`、`SEAM-windows-prepare-chain`、`SEAM-windows-owned-data-cleanup`、`SEAM-windows-uninstall-data-gate`；`windows/packaging/exe/inno_setup.iss` | 常规关闭/Helper/遗留代理跟随原版；品牌VC门禁和用户数据所有权保护不是同一件事。不能以“精简安装器”为由删除安全数据边界 |
| S08 客服/教程窗口 → F16/F17/F18/F22 | `MODULE-crisp-focus-windows`、`MODULE-crisp-focus-linux`、`MODULE-crisp-focus-macos` 位于 `plugins/xboard_desktop`；`SEAM-tutorial-webview-shutdown`、`SEAM-tutorial-mutex-compat` 仍在 Windows CMake | [原生窗口负控入口](../../tool/test/crisp_desktop_compat_test.py)与实窗开关、重复点击、退出分别验；macOS 尽力激活，不因未抢到焦点而废弃有效会话 |
| S09 外壳/主题 → F21及各页面 | `SEAM9-home`、`D3-navitem-freezed`、`D4-pagelabel-enum`；`FA-toolsview`为F23保留但未找到生产调用的适配方法参照；`FA-traffics`是F27直接使用的provider；`lib/manager/window_manager.dart`与`lib/common/window.dart`既有品牌窗口记录 | 原版主界面改版不自动覆盖品牌Home/Nodes/Shop/Mine；ThemeMode.system已复用；用户字体选择衔接缺口见F21/UB-GAP-19，不能把Material默认字体继承写成完整复用上游字体，不重新增加旧主题默认补丁 |

以下是同一 S01—S09 索引的补充定位。它们已经在机器清单中，不新增逻辑接缝或改动上游文件。

| 归属 | 既有机器 ID | 应保护的品牌行为 |
| --- | --- | --- |
| S01 / F01 | `plugins/xboard_desktop` 的 `MODULE-startup-window-windows`、`MODULE-startup-window-linux`、`MODULE-startup-window-macos` 定位 `showStartupWindow` | 主窗口未挂接时允许重试，Rust 不可用时仍可请求显窗；与 S08 的客服窗口分开验。 |
| S01 / F22 | `SEAM-sentry-core-attempt`、`SEAM-sentry-core-exit`、`SEAM-sentry-core-observer` | 桌面 Core 启动尝试与退出证据按同次启动关联；诊断不能阻塞启动。 |
| S02 / F05、F20 | `MODULE-preferences-queue`、`MODULE-preferences-commit`、`MODULE-preferences-snapshot`、`SEAM-preferences-facade-revision`、`SEAM-preferences-facade-reload` | 写入顺序、成功后提交内存快照、旧 reload 不覆盖新值；同时检查底层存储与上层缓存。 |
| S03 / F06、F08、F10、F12 | `SEAM-core-legacy-setup`、`SEAM-selection-invalidate`、`SEAM-selection-owner`、`SEAM-delay-current-result` | 旧 setup 输入兼容；切换节点/配置后不接受旧选择或旧测速回执。 |
| S05 / F13、F19 | `SEAM-brand-helper-unit`、`SEAM-brand-external-links-disabled` | Linux Helper unit 按品牌隔离；禁用品牌外部协议唤起不等于禁用桌面二次激活。 |
| S09 / F21、F27 | `SEAM-prism-brand-host`、`SEAM-macos-tray-measured-line` | Prism 宿主保留品牌页面兼容层；macOS 托盘文字测宽与菜单栏重绘单独验证。 |

## 未使用功能与待核对的间接影响

U项同时列出明确暂缓的品牌增强，但不把已使用的底座能力归为未使用；尤其U04保留底座恢复入口，U05保留正常退出，详见各行。

| ID / 分类 | 用户要求与当前源码事实 | 影响链、回归及处理 |
| --- | --- | --- |
| U01 原版仪表盘布局：未使用 | 品牌使用 Home/Nodes/Shop/Mine 外壳（宽屏另列设置）；不自动采用上游`lib/views/dashboard/dashboard.dart`布局 | 仍共享actions、theme、状态和设置；查F08—F13/F21、S09。上游只改布局可不接入，改provider则必须继续追踪 |
| U02 上游IP探测展示/缓存：未使用于品牌卡片 | F11使用Dio七源，原版`lib/providers/outbound_ip.dart`和`lib/providers/routed_probe.dart`保留给其他消费者 | RouteTracker仍是F11依赖；上游缓存/初始化改动可能间接触发品牌重测，不能把整组IP模块判成无关。以exit_ip_lifecycle回归和真实路由事件核对 |
| U03 隐藏超时节点：用户不需要，但存在间接影响 | 用户要求不接入；[proxies状态](../../lib/providers/state/proxies.dart)的filterGroupsState→visibleGroupsState→_hideTimeoutProxies仍读配置，品牌nodesView消费该链 | 后续已含该字段的配置或F23完整备份恢复可带入true；选中项保留，通常减少非选中超时节点，首页回退项需单独验证（UB-GAP-04）；列为已知源码影响、未修复，非期望规则。下一步需真实provider+旧配置回归，不能只用默认false替身；本轮不改实现 |
| U04 统一备份恢复协调：明确暂缓 | 用户暂不处理把BackupAction恢复、回滚与订阅写入统一协调的方案；底座`lib/providers/actions/backup.dart`的BackupAction仍被使用，未接入的是品牌统一协调覆写，不是恢复功能本身 | 仍依赖底座数据库/目录/恢复格式。审F06/F20和原版BackupAction，但不擅增恢复覆写接缝；现有写入队列不覆盖全部恢复路径 |
| U05 严格退出握手/安装全局门禁：明确不采用 | 用户选择跟随原版`windows/packaging/exe/inno_setup.iss`及`lib/providers/actions/system_exit.dart`的正常清理/退出，取消额外服务路径核验、结束进程复查等保护 | 按F16/P02/S07核对上游事件和品牌身份；保留已接受边界，不能借升级重新加入被拒绝设计。AppImage自替换恢复是另一个已授权能力，不随之删除 |
| U06 非正式平台：未交付 | iOS 不在当前正式发行矩阵，Windows ARM64 已归 P02；存在工程或架构枚举不构成支持承诺 | 按P07检查共享影响；新增目标先评估工具链、原生依赖和签名，再取得授权，不能靠套用其他平台测试判通过 |

## 缺口索引与证据边界

以下只关联行为ID和影响，实时状态及关闭证据唯一维护在Docs/STATUS/CONTRACTS；不在这里另维护“全通过”表。

| 局部缺口 | 相关行为／平台 | 当前状态维护入口 |
| --- | --- | --- |
| UB-GAP-01 | F01/F05/F08/F19/F22 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-02 | F09,F11 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-03 | P03/P04/P05/P06 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-04 | F10/U03 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-05 | F06,F20 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-06 | F07 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-07 | F19/F22；品牌编号矩阵 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-08 | F19；品牌签名矩阵 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-09 | F25 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-10 | F13b,F23 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-11 | F23 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-12 | F19/F21；Android应用内logo | 状态与关闭条件唯一见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |
| UB-GAP-13 | F19/P01；Android TV资源和范围 | 状态与产品待确认项唯一见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |
| UB-GAP-14 | F01/F08/F23；P01—P06非首页启停 | 当前原生调用已存在；是否额外约束待确认，见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |
| UB-GAP-15 | F19/P01；品牌B Android启动器/通知应用图标 | 状态与设备验收统一见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |
| UB-GAP-16 | F01/F06/F08 | 启动守卫与品牌订阅同步风险，状态唯一见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |
| UB-GAP-17 | F06/F19/F23 | 配置品牌停用外部协议；保留旧注册记录与未品牌化分支的外部影响，见 STATUS |
| UB-GAP-18 | F19/F20 | Android文档提供器，状态见同一STATUS索引 |
| UB-GAP-19 | F21/S09 | 字体选择与品牌主题衔接；状态和关闭条件见STATUS，不以默认主题对照替代选择字体验收 |
| UB-GAP-20 | F16/P05/P06 | AppImage更新目标仅由环境变量指定；风险与关闭条件见STATUS |
| UB-GAP-21 | F12/S03 | 单节点在途 phase 已接入节点行；受控与设备网络验收边界见 STATUS |
| UB-GAP-22 | F12/S03 | 分组测速跨页与容器/会话归属；状态与关闭条件见 STATUS |
| UB-GAP-23 | F26 | 提现余额、已发放记录及渠道预检；状态与关闭条件见 STATUS |
| UB-GAP-24 | F07 | 零元订单无支付方式时的暂缓项；状态与关闭条件见 STATUS |
| UB-GAP-25 | F08/F16/P02—P06 | 桌面退出清理与进程交接证据边界；状态与关闭条件见 STATUS |
| UB-GAP-26 | F08/F13/P01 | Android 通知拒绝、真实原生回调与替身的差异；状态与关闭条件见 STATUS |
| UB-GAP-27 | F10/F12/S03 | 单节点无结果重试和嵌套目标固定；状态与关闭条件见 STATUS |


已修复过的漏洞应成为回归条件，不成为必须复制的旧行为：全局GLOBAL被二次过滤、暂停显示为已连接、点击读取旧认证、旧异步结果串会话、IP结果被迟到通知清空、数据库中断迁移不可重入。各自测试入口已在F项登记；本轮没有重新跑这些Flutter或原生测试，不以文档完善关闭任何设备问题。

## 使用与维护入口

升级步骤、差异映射和补丁退役规则只维护在[UPGRADING](UPGRADING.md)；命令/测试框架只维护在[WORKFLOWS](WORKFLOWS.md)；可合并与可发布条件只维护在[ACCEPTANCE](ACCEPTANCE.md)，升级材料位置和保留规则只维护在[MATERIALS](MATERIALS.md)。下表仅说明各现有测试覆盖哪一层，不再次规定执行流程。

## 回归入口层级：存在、覆盖与实际执行分开

F项列出的“必测分支”是升级验收目标，不表示所列文件已经覆盖全部场景；缺口必须追加测试或安排原生/设备验收。下面说明已反查的关键入口性质，本轮只读核对，没有重跑这些测试。

| 入口类型／实例 | 实际覆盖层 | 覆盖边界（执行方法统一见WORKFLOWS） |
| --- | --- | --- |
| `test/xboard/bootstrap_sync_phase_test.dart` | XboardModule同步接线，SDK/存储有替身 | Flutter套件；不能代替真实SDK网络或原生首次启动 |
| `test/xboard/config/xb_mode_hotkeys_test.dart` | 真HotKeyManager处理注入的事件流，真实品牌配置政策 | 证明Dart侧循环/旧direct归一，不等于操作系统快捷键注册及托盘原生交互已验 |
| `test/xboard/shell/tabs/exit_ip_lifecycle_test.dart`、`test/xboard/widgets/tutorial_linux_navigation_test.dart` | provider/Widget时序；包含品牌参数和平台主题/覆盖 | 本轮未运行；前者探测结果替身、后者Linux平台模拟不能代替真实网络或Linux桌面 |
| `test/xboard/services/xb_update_https_routing_test.dart` | 回环HTTPS/CONNECT及生产Dio策略 | 真实本地连接与证书夹具；不连接生产API，不代表所有用户运营商/系统路由 |
| `tool/test/android_brand_identity_gradle_test.py` | 实际Gradle/AGP的身份DSL和插件兼容 | 不是版本码专项；在准备好JDK/Gradle的授权主机运行，不能因.py而称轻量本地检查 |
| `tool/test/android_version_gradle_test.py` | 真实Flutter Gradle插件、AGP单/双ABI版本码及旧策略负控 | 正式workflow单列调用；不是最终APK签名/清单读取，后者另由check_android_release_contract检查 |
| `tool/test/crisp_appimage_browser_test.dart` | 直接执行生产格式识别/环境净化及真实无害子进程 | 独立main脚本，不是testWidgets；[distributor_preflight.py](../../tool/distributor_preflight.py)使用打包工具包图；实际命令见WORKFLOWS的回归入口选择 |
| `tool/test/windows_upstream_installation_test.py` | 安装器顺序结构/负控，加Windows限定的MSVC代理政策fixture | 非Windows会跳过native项；Python部分通过不等于真实ISCC安装、取消或卸载通过 |
| `tool/test/appimage_restart_test.py` | Linux下提取并执行实际重启脚本、无害进程、恢复/等待分支 | 不构建客户端，但依赖Linux/proc；脚本回归不代表新版Flutter实例启动成功 |
| `test/xboard/services/geo_update_completion_test.dart` | 请求应答、匹配资源完成、错误/超时及监听移除 | 注入事件验证；不是七天全调度或真实Geo下载验收 |
| 成品脚本/原生设备 | APK资源签名/版本、PE、Mach-O、ELF、系统服务、WebView及真实业务 | 按各P项分别取得品牌/架构证据；这里只提供入口，不声明本轮执行或自动关闭G项 |

## 第三方依赖对应关系

Dart依赖的实际解析版本取[pubspec.lock](../../pubspec.lock)，直接约束取[pubspec.yaml](../../pubspec.yaml)；原生部分另核对Gradle/Pod/Swift/CMake及[native_toolchain.json](../../tool/native_toolchain.json)。版本锁定、源码测试、最终入包是三层证据，不能仅更新Dart版本表。

| 依赖 | 品牌/底座使用关系 | 行为编号及升级检查 |
| --- | --- | --- |
| material_ui | 上游组件基础，品牌也直接使用 | F07/F18/F21/F23；主题、字体继承、导航/弹窗和渲染资源 |
| flutter_riverpod | 两层共享状态、监听和生命周期 | F01/F03—F12/F15/F24—F27；自动重试、dispose、watch/listen、旧会话有效性 |
| flutter_secure_storage | 品牌Token存储 | F05/F19/F20；原生后端、读写验证、Keychain与持久降级 |
| sentry_flutter | 品牌监控 | F01/F22；启动偏好、原生捕获、debug ID及匹配符号 |
| flutter_inappwebview及平台包 | 品牌教程 | F18/F16；注册、数据目录、WebView2、C++退出资源及原生依赖 |
| desktop_webview_window / crisp_chat | 品牌桌面/移动客服；本地crisp_chat兼容副本 | F17/F19/F22；窗口聚焦/销毁、原生SDK版本、Android资源；AppImage仍外部浏览器 |
| xboard_desktop / xboard_android | 品牌仓内 Flutter 插件，分别面向桌面三平台和 Android | F01/F17 核对生成注册、主窗口显窗与客服句柄复用；F16/F19 核对引擎注册、合并后的 Manifest、Provider 和更新文件交接 |
| connectivity_plus | 宿主及品牌网络观察 | F04/F11/F13；宿主网络事件与DNS/本地IP、品牌网络观察和IP路由联动；集合事件、未知/错误、桌面服务及VPN标记 |
| drift / sqlite3 | 底座主库与品牌外挂库 | F06/F20/F23；主库 schema 23 与外挂库 schema 2 分别迁移、原生锁/隔离线程/备份格式 |
| cryptography | 品牌密文及存储降级保护 | F02/F05/F06；算法/编码/tag验证和错误处理，不能仅验证能解某个样例 |
| path_provider / shared_preferences | 共享路径和配置；品牌加归属/首次默认 | F01/F02/F05/F06/F13/F14/F16/F17/F19/F20/F22/F24/F25；原生路径、缓存/落盘、账号与品牌隔离 |
| dio | 品牌HTTP、订阅、更新及IP请求 | F02/F03/F06/F11/F14/F15/F16/F18；适配器、超时、证书及取消 |
| url_launcher | 品牌客服/教程/支付等外部跳转 | F07/F15/F16/F17/F18/F25；平台支持、失败回退与进程环境 |
| markdown | 公告 Markdown 转 HTML | F25；HTML 优先、渲染兼容与旧正文 |
| flutter_html / html | 品牌HTML展示与解析 | F18/F25/F07；链接回调、渲染与输入兼容 |
| emoji_regex | 品牌文字与emoji分段 | F07/F18/F21/F25；Unicode匹配及字体回退 |
| drift_flutter | 品牌外挂数据库接入 | F20；打开路径、迁移与原生依赖，区别底座主库 |
| crypto | 品牌摘要计算 | F05/F06/F17/F20/F24/F25；会话清理、订阅owner/缓存、客服身份及公告Token分区，不等于加密 |
| yaml | 品牌订阅解析 | F06；格式、错误与兼容性 |
| path | 品牌路径处理 | F17/F18/F19/F20；客服/教程资源路径、归属与数据库目录 |
| 上游内置二维码算法 | 非支付用途 | 原版配置导入等功能仍有调用；F07 不再生成付款码，升级核对内置算法许可与第三方依赖清单 |

## 用户决定的出处

“归类／要求”中的产品决定按下表追溯；维护约束来自[CONVENTIONS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md)及ACCEPTANCE，不伪装成用户逐字指令。日期为归档记录日期；未单列的决定日期明确待确认，只影响溯源精度，不改已有授权范围。

| 来源ID／相关F | 日期与负责出处 | 追溯范围 |
| --- | --- | --- |
| REQ-MODE / F09 | 2026-10-28，[PATCHES品牌两模式](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌两模式约束2026-10-28新增运行时接缝) | 仅智能/全局，底座枚举保留，旧direct归一 |
| REQ-IP / F11 | 2026-10-28，[七源恢复记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-28-品牌首页恢复0893七源ip机制源码与回归完成待设备验收)；本轮显示修复见STATUS | 旧七源与全局证书策略；后续显示修复不是配置完成握手 |
| REQ-THEME / F21 | 2026-10-18，[主题决定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#主题默认-theme-system-2026-10-18) | 历史 system 默认；后续一次性浅色迁移及其后保留选择以 F21 为准 |
| REQ-FONT / F21 | 2026-10-22起，[字体核查记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-22-windows换字体后的文字显示异常用户反馈待复现) | 原版字体继承方案；决定具体日期未单列，不把最初故障归因当已证事实 |
| REQ-CRISP / F17 | 2026-10-25，[桌面兼容登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#crisp-040-桌面窗口兼容接缝2026-10-25) | 桌面插件升级与AppImage浏览器边界 |
| REQ-UPDATE / F15/F16 | 2026-10-17恢复前台更新、2026-10-29安装决定；[更新契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#免登录自更新) | 检查/下载能力保留，24小时策略、取消摘要校验与上游退出边界 |
| REQ-NET / F02/F04/F06/F14 | [SECURITY](../../SECURITY.md)与[网络契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#重试和端点切换)，多次决定日期按各来源；单一统一日期不适用 | Xboard代理继承/证书放行、IP与第三方区别；首启TLS默认见PATCHES的v0.9.2记录 |
| REQ-IDENTITY / F19/F20 | 2026-10-23起，[并存隔离记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-23-原版与双品牌并存审计及隔离实施) | 原版/A/B身份、路径、服务与旧数据归属 |
| REQ-API / F03/F07/F26 | 2026-10-26交付记录及[请求恢复契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#重试和端点切换) | 多候选恢复、写操作不重放、业务拒绝不显示HTML |
| REQ-REFRESH / F24 | 源码SubscriptionTriggers记录2026-06-02决定；当前平台接线见ARCHITECTURE | 24小时恢复前台业务刷新；D07 的原失败耗窗已被同世代成功计时替代 |
| REQ-IPV6 / F13/F28 | 2026-06-09，[PATCHES接缝点#7](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md) | 首次默认IPv6开启，旧globalUa强制注入已撤销；不覆盖用户后续选择 |
| REQ-SETTINGS / F13/F18/F23 | [当前架构](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md)及本表生产入口；既有用户要求日期待确认 | 复用新版配置/深层设置能力，不等于每个适配方法已接线 |
| REQ-NOTICE / F25 | 2026-10-27，[公告决定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-27-公告入口异步生命周期复核未修复) | 只修销毁后Ref及重复弹窗，迟到公告暂缓 |
| REQ-OTHER / F05/F08/F10/F22、U04/U05 | [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)对应修复/暂缓记录及[SECURITY](../../SECURITY.md) | 登录存储/退出、暂停与安全停止、全局分组复用、业务降噪、暂缓恢复协调；不统一编造决定日期 |
