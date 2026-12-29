# 当前升级对照基线与功能归属

**正式维护基线（2026-12-19 用户确认）**：本表随品牌业务代码持续维护。日常改动按[功能变更的文档闭环](WORKFLOWS.md#功能变更的文档闭环)同步；升级前按[逐项登记办法](UPGRADING.md#逐项登记与漏项检查)冻结当时版本、生成清单，交付前按[验收门槛](ACCEPTANCE.md#升级合并与发布门槛)复核。现有编号是核查起点，不限制新版本的分析范围。

**下一次升级先区分三份输入**：用户实际安装的上一正式版、开始适配前冻结的品牌代码、目标上游。正式版到冻结点之间尚未出包的行为单列；不能只比后两份。下方 v0.9.3 → v0.9.5 是复核实例，不能把其中旧提交、产品编号或验收状态直接沿用到下一版。
**按场景复验**：[第四批 50 轮](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#升级参考第四批五十轮复核)按编号列出触发输入、预期分支与证据边界。升级时用目标版本重新判断，不把旧缺陷当作保留要求。


| 手上有什么 | 先查哪里 | 要回答的问题 |
|---|---|---|
| 新上游 tag 或提交 | [差异采集](WORKFLOWS.md#升级差异采集) → [路径反查与漏项检查](WORKFLOWS.md#从变化路径反查行为) → [改名和子模块实例](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#改名与子模块反查) | 哪些旧路径消失、调用迁移或默认值改变？主仓未改的消费者是否受影响？ |
| 具体功能或故障 | [F01–F28](#主链路逐项对照) → [逐编号源码与复验入口](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#发布后工作区逐项反查) | 旧行为由谁触发、何时算成功，失败后留下哪些状态？ |
| 某个平台或底座文件 | [P01–P07](#各平台安装退出边界) → [S01–S09](#接缝与复用锚点索引) → [U01–U06](#未使用功能与待核对的间接影响) | 平台身份、原生入口、旧配置和未启用功能是否仍有间接影响？ |
| 候选已通过测试 | [缺口索引](#缺口索引与证据边界) → [验收标准](ACCEPTANCE.md#升级合并与发布门槛) | 哪些是实际设备结果，哪些只测了替身，哪些差异还需要明确决策？ |

用途：记录品牌 A/B 实际维护的功能、复用的底座行为和对应接缝。当前底座是 **FlClash v0.9.5**；下文标为“原版0.9.2”的链接是首次审计的历史对照。流程见 [UPGRADING](UPGRADING.md)，接缝登记见 [PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md)，机器定位见 [FLCLASH_ANCHORS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/FLCLASH_ANCHORS.md)，设备及发布证据见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)。

## 基线身份

**正式版比较轴（2026-12-17）**：上次 OmoFly 0.0.1+58、袋鼠加速 0.0.1+45（v0.9.3）→ 本次 A62 `19b85d38`、B63 `ee74af97`（v0.9.5）。A62 与 B63 两棵发行树仅差 B 的编号回写，均锁定 SDK `ac37daec`、Mihomo `fea29264`、Prism `cae9a435`。A58/B45 的包与源码绑定尚未取得，不能沿用新版本的依赖。按[跨版交接](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/release-a62-b63.md)核对源码证据、迁移和待验边界；按[产品变更](../../CHANGELOG_XBOARD.md)区分包内行为和后续主线修订。

**当前主线**：FlClash v0.9.5 上游 `deba70d80d2af509171f9c6465de9d14719f0399`，升级对照见[行为差异](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md)。用 `git ls-tree HEAD core/Clash.Meta plugins/prism_ui` 核对当前 gitlink；工具链、发行 SDK 和模块 CI 输入分别读 [native_toolchain.json](../../tool/native_toolchain.json)、[release-config.json](../../tool/release-config.json) 和 [xboard-ci.yml](../../.github/workflows/xboard-ci.yml)。各安装包所含改动按构建快照判断。

**升级前业务参考（2026-12-09，非成品版本）：**客户端业务源码 `3bdb8f483d239430c9fdb5642f5a026c76860a7d`，配套 SDK `2cb06d2569fffc6370a44ac4427cafabaf6b41df`，接缝资料 `8205cf7f7233db3213b53ed56b90541c003ce695`。核对接缝的原版是 `be84736605527034689c95bf27828ff27d912c5e`，不是品牌提交。品牌源码与此上游的 Core/Prism gitlink 相同，分别为 `024245dc72bc92f48237f865119afe0cd53ac9e6`、`63450c0ac0e8e1b2c0f3ed4ad7926dc94e083185`；Flutter 固定 `3.47.6`。本地 Core CA 文件不是额外源码版本。

**实际合并输入**：`3bdb8f48` 的发行 SDK 为 `3eb13230`，模块 CI 默认 Docs 为 `75995a33`。冻结旧品牌 `aa0dd07d` 的 `lib` 树相同，但已改用 SDK `2cb06d25`、CI Docs `8205cf7f`；[升级归档](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/baseline.json)的 Docs 工作快照 `010a387b` 是另一项输入。候选 `5b81d4e3`、合并 `e89af393` 和 A62/B63 不可互换。上一正式版以 `23d710c5` 作源码对照，旧包 SHA 绑定未取得。

**下次接手**：核对[发行 SDK](../../tool/release-config.json)、[模块 CI 输入](../../.github/workflows/xboard-ci.yml)及[已知固定引用偏差](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#模块-ci-默认-docs-输入待同步)。复验成品用实际构建记录，复验源码用对应提交及已登记的工作区差异。下次升级重新冻结，不能把以下快照用作永久版本号。

### 从正式版到下一次冻结点

下表回答“哪些行为不能从上一次正式包推断”。同一项要分开验证：**旧包覆盖安装后能否保留用户数据**，以及**升级底座后是否丢了正式包尚未包含的修复**。表中最后一列是复验要求，不是设备验收结果。

| 参考点 / 功能 | 与 A62/B63 的差异 | 下一次升级优先复验 |
|---|---|---|
| 已提交 `29ac7572` · [F10](#f10) | 仅 GLOBAL 标签及菜单置顶；正式版已能选 GLOBAL | 旧选中项和实际出口不随排序改变 |
| 以下为 `29ac7572` 后工作区 · [F01](#f01) / [F06](#f06) / [F08](#f08) | Android 降级冷恢复跳过自动订阅同步 | 两种降级下分测首次触发和回前台；预置离线验证补发条件，另测真实冷启顺序、手动恢复与交互登录 |
| 网络与资料 · [F04](#f04) / [F24](#f24) | 网络流报错后继续监听，关闭后重连；跨页手动刷新共享忙态 | 明确离线后报错再恢复；资料已返回、版本仍在途时切页，换号后结束旧请求 |
| 出口与测速 · [F09](#f09) / [F11](#f11) / [F12](#f12) | 切模式后自动查询至少等 1 秒，过滤非法 IP，IPv4 优先；单点测速只修正了测试断言 | 迟到 IPv4、取消、仅 IPv6、短时间连续切换；测速旧值→在途→新值或超时 |
| 设置 · [F13](#f13) / [F23](#f23) | IPv6 首次写入迁至配置迁移；移除品牌七天 GEO 调度 | 已有配置且无初始化待办时，缺标记不得覆盖；显式关闭 GEO 时 VPN 连上也不应由品牌另发请求 |
| 版本提示 · [F15](#f15) / [F16](#f16) | 已打开弹窗跟随撤回和强更变化；浏览器操作也复查清单 | 按[两次升级验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/PLATFORM_REGRESSION.md#自更新排障与平台验收)分开发起端与目标安装器，验明确撤回、请求失败、强更双向切换及交接前后 |
| Linux 安装 · [F16](#f16) / [P05、P06](#各平台安装退出边界) | Linux 核验目标镜像归属并修复 Bash 下执行失败回退 | 由旧包发起的首次升级仍跑旧逻辑；再从含修复的版本升级一次，核对无关镜像、备份和回退 |

以[未发布变更](../../CHANGELOG_XBOARD.md#未发布)、[差异采集](WORKFLOWS.md#升级差异采集)和当前 Git 状态反查增量；本次新增 `xb_appimage_owner.dart`、`_update_check_fixture.dart`，删除品牌 GEO 服务及其专有测试，说明只看 `git diff` 或只统计文件数量都会漏项。历史 [v0.9.5 回溯](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md)保留当时行为，当前约束按下方 F 条目和 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引)复核。

**依赖变化容易被总数掩盖**：正式版和本次工作区实有 `lib/xboard` Dart 文件均为 247 个。后者新增 `lib/xboard/services/subscription_triggers.dart → lib/common/boot_guard.dart`，不再由品牌 GEO 服务直接导入 `lib/core/core.dart`、`lib/core/event.dart`；IPv6 的枚举引用移至首次迁移。升级时按[工作区预览](WORKFLOWS.md#包含未跟踪文件的工作区预览)核对增删和引用方向。直接引用消失不表示不再依赖 Core 的行为。

### 更早版本只作追溯

上轮主线底座为 v0.9.3（固定上游 `be84736605527034689c95bf27828ff27d912c5e`）。下表及下文原版 v0.9.2 链接保留为冻结对照，不能将其当作当前底座；v0.9.3 逐功能变化和已接受差异见 [v0.9.3 历史核查表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/behavior-differences.md)，当前缺口见 STATUS。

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
- **已有编号稳定不重用**。F01—F28 是当前功能，a/b 子项用于拆同一功能的层次；S01—S09 只是本文的接缝索引组，**不是新接缝、锚点或数量**；P 为平台入口，U 为未接入，UB-GAP 为本表局部缺口，不占用项目已有 D/G 编号。新增独立行为时同步功能目录、标题和显式锚点；退役项保留去向和间接影响。缺口对应关系与当前状态见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引)。测试链接只证明入口存在，实际运行范围看对应批次证据。
- 关系字段区分**输入/直接调用**与**下游/联查**：后者表示升级影响范围，不宣称页面直接调用彼此；同一个宿主事件的并列消费者也不是串行处理链。
- 下文F项默认适用于**品牌A和品牌B × Android/Windows/macOS/Linux**；平台专属差异必须叠加P表，不以共用代码代替各品牌成品或原生验收。iOS 只做共享影响分析；Windows ARM64 已进入正式矩阵，制包与设备支持面仍分开验收。

v0.9.5 先看[升级后的品牌行为对照](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md)和[发行依赖清单](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/brand-dependencies-release.json)。旧v0.9.2基线的包/相对导入、导出候选及配置/入口清单见[只读依赖报告](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.2/DEPENDENCY_CONFIG_REACHABILITY.md)；v0.9.3后续依赖审查见[升级入口](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/README.md)。这是报告模式，不能替代符号解析、运行证明或现有禁止规则。

### 从代码反查功能

**两个方向分别检查**：从一个变更文件出发，先看[上游路径反查表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#上游路径反查表)如何归组，再查 F 项和实际消费者；从一个 F 项出发，查同名旧实现、未改动的依赖方、测试和设备缺口。路径覆盖回答“是否遗漏变更”，行为核对回答“升级后还能否按要求工作”。两份记录都要以本次输入重新生成或填写。

**升级时的起点**：先按[逐项登记办法](UPGRADING.md#逐项登记与漏项检查)建立本次记录，再看[发布后逐编号反查](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#发布后工作区逐项反查)和[早期逐功能核查](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#第三组逐项核查与回归)。后者是 v0.9.5 发布后的回溯，不是下一版的通过记录。未改动的品牌文件也要查[直接依赖与导出链反例](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#未修改的品牌消费者)。

下次升级先从[双向依赖与配置读写](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#双向依赖与配置读写)按变动路径找 F 项，再复查平台、接缝及未使用项。比如 `providers/config.dart` 既被品牌页面读取，又反向导入品牌模式策略；只查页面会漏掉旧配置归一。对照[各阶段固定输入](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#各阶段固定输入)时，发行 SDK 与模块 CI 的 Docs 引用分别取值。

**找不到文件名时**：查[辅助文件反查表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#从辅助文件反查功能)，再用[工作区预览](WORKFLOWS.md#包含未跟踪文件的工作区预览)对照两个阶段的 `brand_paths` 和 `outside_main_graph`。同名文件必须带目录：`lib/xboard/models/confirmed_order.dart` 定义报价与冲突数据，`lib/xboard/services/confirmed_order.dart` 才负责提交编排；`lib/xboard/shell/tabs/home/home_latency_provider.dart` 是兼容导出，状态由 `lib/xboard/providers/home_latency_provider.dart` 维护。

**有实现或测试，不等于有生产入口**：本次从 `lib/main.dart` 沿本包 Dart 指令可到达 239 个品牌文件，另 8 个在图外。除了桌面预览入口和一份生成文件，下列六项必须区分。若下一版从图外移入图内，先查触发点、产品决定和状态副作用，不自动视为启用。

| 反查目标 | 本次看到的边界 | 升级时用来排除误判的对照 |
|---|---|---|
| F01 / F21 语言 | `lib/xboard/l10n/xboard_locale_resolution.dart` 的多语回退未进入主图 | 形态 A 看 `XboardModule` 强制简中和实际请求语言；不要从 ARB 或 `locale_resolution_test.dart` 推断开放语种 |
| F02 / F03 救援与预热 | `lib/xboard/services/bootstrap_manual_import.dart`、`lib/xboard/services/ip_mirror_prewarmer.dart` 在图外 | 查手动入口、落盘和热应用，查预热的实例化与请求；与真正的网络恢复、订阅竞速分验（G17、G03） |
| F05 / F23 登录后跳转 | `lib/xboard/providers/pending_destination_provider.dart` 及其生成文件在图外 | 登录前保存、登录后恢复及实际目标页要有连续证据，不能只测数据结构（G12） |
| F07 待付提示与超时 | `lib/xboard/pages/pending_order_section.dart`、`lib/xboard/services/checkout_service.dart` 在图外 | 正式订单列表自己渲染待付卡；使 `pendingOrderProvider` 失效不等于挂载该区块。状态辅助类中的五分钟不能当成支付页轮询截止或后端取消期限（G02） |

反向例子：`lib/xboard/widgets/xboard_consent_dialog.dart` 在图内，但 `xboard_module.dart` 只从中导入 `kXbConsentKey`。实际欢迎弹窗看 F01。按同样方法检查 `show`、条件导入、Provider 覆盖、原生回调和入口参数。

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
| [F13](#f13) | 系统代理、TUN、DNS、IPv6与Geo更新 | 复用执行+自有首次默认，Geo 跟随上游 |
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

**就绪不等于已登录**：[同步启动阶段](../../lib/xboard/xboard_module.dart)先写端点、绑定 SDK 与会话监听，再置 `bootstrapReadyProvider=true`，之后才注入存储、等待 `completeAuthentication`。此时按 SDK 内存会话与代次恢复，不额外读盘决定登录状态。消费账号的入口须另查认证；[同步启动回归](../../test/xboard/bootstrap_sync_phase_test.dart)验证最终身份与冷启动同步，不能证明所有中间帧。

**首屏与同意记录**：[Application](../../lib/application.dart) 两种形态都保留宿主 Manager 栈，形态 A 另包 `XbUiCompatibilityHost`，首页路由用 `XboardAppShell` 替代 `HomePage`。[Bootstrap._handlerDisclaimer](../../lib/bootstrap.dart) 以 `acceptedDisclaimerVersion` 判断是否需要确认；形态 A 弹[品牌欢迎页](../../lib/xboard/widgets/xb_welcome_dialog.dart)，不接受非形态 A 的桌面环境变量代答。`firstLaunchProvider` 另按存储预读无凭据且无旧 `xb_consent_v1` 键判定，只查键存在，不是新欢迎页的同意版本。退出后再次冷启可能同时满足“首次游客”与“不再弹欢迎页”，须分验两个状态。

**离线冷启顺序**：`XboardModule` 在安装网络观察器前先触发 T2，`interfaceUnavailableProvider` 初值为 false。已有账号在无网络环境启动，通常走“先尝试、失败后恢复”而非预置离线的 `_deferred` 分支。只有触发前已发布离线位才暂存。分别记录首次资料请求、订阅同步、验证网络后的重试；不能用预置离线夹具证明系统首个事件一定先到。

**Android 启动降级（UB-GAP-16）**：[BootGuard](../../lib/common/boot_guard.dart) 默认仅 Android 启用。`_initData` 在创建容器前[判定上次启动](../../lib/common/boot_record.dart)：上次仍是 `starting` 且无匹配的新鲜外部停止记录才累计；缺退出原因也能累计，不能据此认定崩溃。通常为 `skipAutoSetup`，累计至少两次且上次记录有 Profile ID 时为 `clearProfile`，清空的是当前选择，即使与记录中的失败 ID 不同。会尝试保存但不检查 `saveConfig` 返回的 false；不删行或文件。两种降级经提示仍执行 `startCore`、置 `initProvider`，跳过 `initStatus`，随后才 `markRunning`。另验 [F06 自动触发门禁](#f06)，不能用[内存启动记录测试](../../test/common/boot_guard_test.dart)推断 Android 退出原因采集、偏好落盘或实际应用结果。

**形态和同目录唤起**：[配置](../../lib/xboard/config/xboard_config.dart)缺 `XB_FORM_A` 时默认 false；[发行流水线](../../tool/release_pipeline.py)的 `compose` 校验 flavor 后对两个品牌均写入 true。形态 A 的 Windows/Linux 在拿目录锁时额外通知或登记持锁实例；失败不改变锁归属，未拿锁的实例退出。[Windows](../../lib/xboard/startup/windows_data_activation.dart)按品牌和规范化锁路径区分，只有明确否定才再试，最多 20 次、总等待预算 1 秒、单次至多 500 ms。[Linux](../../lib/xboard/storage/linux_data_activation.dart)用数据目录内的 Unix socket，连接失败至多尝试 10 次，已连接后丢应答不重放。此通知不同于 Rust 激活，交接时仍须保留启动监听。见[Windows 通道替身](../../test/xboard/startup/windows_data_activation_test.dart)与[Linux 本地通信](../../test/xboard/startup/linux_data_activation_test.dart)。

B+ 保留 [lib/main.dart](../../lib/main.dart) 的 `main()` 为唯一正式入口。`startClient` 编排数据、容器和正式应用；每次启动创建一个 [XbLaunchSession](../../lib/xboard/startup/xb_launch_session.dart)，持有 Rust 结果、窗口监听、绑定、显窗重试、退出和首帧信号。仅形态 A 先挂[只读等待页](../../lib/xboard/widgets/xb_startup_screen.dart)，页面负责提示和回调，不依赖偏好和账号容器。正常替换等待页时，销毁回调交出窗口；订阅另等 `launch.handoff` 包装的正式 `Application` 完成框架帧且引擎已光栅化首帧。偏好损坏或拒绝免责声明导致退出后，`bootstrap.attach()` 返回 false 时中止宿主后续初始化；正式 `runApp` 后已发起的品牌异步阶段不等 `attach` 的结果。`23d710c5` 尚无这套等待页，`aa0dd07d` 已有首帧门槛，发行版再由独立启动会话处理迟绑定和恢复。

形态 A 三桌面升级时分开对照：

- **等待与失败**：慢启动 5 秒后可继续等待或退出。Rust 就绪不等于已绑定；未绑定时仅等待页自动请求等绑定，显式激活和错误页可立即用 [XboardDesktop.showStartupWindow](../../plugins/xboard_desktop/lib/xboard_desktop.dart)。错误页即使早于 Rust 也沿用等待页的会话监听，绑定后只准备一次关闭保护和标题栏。[会话监听](../../lib/xboard/startup/xb_launch_session.dart)在持有窗口时响应系统终止；普通 `onWindowClose` 仅在错误页触发退出，等待页的主动退出按钮另走回调。等待页重试间隔封顶 8 秒、不限次数，错误页每个请求最多调度 1、2、4、8 秒四次重试，不重启 Rust。
- **静默与激活**：`Bootstrap._initData` 按已存布尔值、迁移值先后通知会话，容器就绪后改读实时设置。设置未知时无法保证静默；已知静默时两页都不自动显示，显式激活仍可唤起。激活取代旧自动请求和重试，转入错误页保留显式意图。等待期激活还经 `requestWindowOnAttach` 交给正式 `Bootstrap._initApp`，`takeWindowRequest` 仅覆盖本次静默显隐决定，不改偏好。插件先成功时，后台复核迟到绑定，不阻塞新激活；仍可见不再聚焦，若首次绑定隐藏窗口则按当前意图恢复。
- **超时与交接**：[Window.showWhile](../../lib/common/window.dart) 在出队、显示后、聚焦后复核等待页请求。单次条件显窗 2 秒超时须同时结束调用方等待、释放本操作占用的队列位置，后续显隐仍可执行。交接、退出、转入错误页或请求过期后，旧请求不再追加动作，迟到失败不回滚新状态；已发出的原生动作不可撤销。

五个 Linux 受控入口分别覆盖[双形态锁等待](../../test/xboard/widgets/xb_startup_window_entry_test.dart)、[无 Rust 显窗](../../test/xboard/widgets/xb_startup_runner_fallback_test.dart)、[迟到绑定](../../test/xboard/widgets/xb_startup_late_window_binding_test.dart)、[双形态静默回调](../../test/xboard/widgets/xb_startup_silent_entry_test.dart)及[取得锁后仅 Rust 失败](../../test/xboard/startup/xb_launch_entry_failure_test.dart)。临时版本和 `Bootstrap` 仅从标注 `@visibleForTesting` 的 `startClient` 注入；[入口条件反转负控](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#按改动选测试和验收)不代替真实迁移验收。另验[窗口恢复与队列交接](../../test/xboard/startup/xb_launch_recovery_test.dart)及[首帧信号先后、失败和退出](../../test/xboard/startup/xb_launch_frame_test.dart)，不能用替身推断三桌面实窗结果。

**缺口关联**：UB-GAP-01/14/16，当前进度和关闭条件见本文缺口索引所指STATUS。

- **归类／要求**：自有+复用。维护约束：单实例占有先于共享数据写入；首屏就绪、SDK可用与内核可用不能混为同一状态；保留品牌欢迎与上报选择。
- **原版0.9.2**：[lib/main.dart · main](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/main.dart)依次准备Rust、system、bootstrap、HttpOverrides；[lib/bootstrap.dart · Bootstrap._initData](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/bootstrap.dart)处理迁移、容器和启动恢复。原版没有Xboard同步/异步阶段。
- **当前品牌实现**：两种形态共用数据、运行时、容器和 HTTP 初始化链。入口与 [lib/bootstrap.dart](../../lib/bootstrap.dart) 在桌面共用 [DataDirectoryLock](../../lib/xboard/storage/data_directory_lock.dart)，保护偏好、监测与迁移。`_rustReady` 首读才启动 Rust：形态 A 桌面占位帧可早于锁取得，非形态 A 由桌面偏好迁移步骤后的 `waitForRust()` 触发。配置迁移在其后：`xbMigrateBrandDefaults` 协调[首次 TLS 与 IPv6 默认](../../lib/xboard/config/xb_tls_defaults.dart)及 F21 一次性浅色迁移；工作区已将 IPv6 从 `initProvider` 监听移到这里（F13）。两种形态均等待 [XboardModule.bootstrap](../../lib/xboard/xboard_module.dart)，正式 `runApp` 后立即调 `bootstrapAsync`；[lib/xboard/providers/xboard_providers.dart](../../lib/xboard/providers/xboard_providers.dart)表示品牌门禁。拒绝欢迎页前已发起托盘与首次 Profile 更新；到期自动更新 URL 可能已被处理。另验拒绝后未挂接定时器、链接与快捷方式。
- **依赖／平台／接缝**：F01a=桌面单实例，F01b=品牌同步/异步，F01c=原版BootGuard/错误页。启动直接接入F02/F05/F19/F20/F22；就绪变化影响F08/F15。接缝S01/S02。Android另有Service/Activity，桌面已无客服标题栏引擎分流；按P矩阵验。
- **回归入口与必测分支**：启动异常、等待中退出、正式首帧交接、无合法fallback、内核未就绪、第二实例、重开恢复分别验证。[启动会话](../../test/xboard/startup/xb_launch_session_test.dart)、[test/xboard/bootstrap_sync_phase_test.dart](../../test/xboard/bootstrap_sync_phase_test.dart)、[test/xboard/bootstrap_async_phase_test.dart](../../test/xboard/bootstrap_async_phase_test.dart)、[test/xboard/storage/single_instance_lock_test.dart](../../test/xboard/storage/single_instance_lock_test.dart)。
- **限制／状态**：源码已定位；上述测试存在不等于本轮执行；启动、显窗与多实例交接需设备验收，见UB-GAP-01。

<a id="f02"></a>
### F02 Bootstrap、缓存与fallback

**启动四个观测点**：分开记录本地候选、SDK 初始化结果、控制器已验证赢家和实际读取地址。`bootstrapReady` 先于冷恢复完成；`seedEndpoints` 只播种，不把候选第一项认作已验证赢家。工作区先通过 `applyApi` 设置并回读 `sdk.baseUrl`，再由 `onApiSwitch` 发布。负控：分别模拟切换抛错和未生效，核对控制器、`apiEndpointProvider`、SDK 与 F15 的 `isApiReadyFor`。

**本地双失效**：损坏缓存尝试删除，再读品牌 fallback。两者都不可用时，模块仍尝试以配置中的开发端点初始化 SDK，可能 `ready=true`；面板按 `isApiBase` 核对显式 HTTP(S) 入口，订阅出厂地址仍由 `_factorySeed` 限制为 HTTPS。对[解密后的 payload](../../lib/xboard/models/bootstrap_payload.dart)，`decryptAndValidate` 要求 envelope 版本至少 1、解密和解析通过、规范化后至少有一个合格 API 地址和一个非空订阅入口，不证明可达。若同步阶段未建竞速控制器，异步阶段直接返回，不补建 SDK。

**异常配置和回执**：用 `bootstrap_async_phase_test.dart` 检查缓存首项无效时跳到合格镜像或留空。用 `endpoint_race_controller_http_test.dart` 验证查询、片段、点段及损坏编码的镜像没有请求、首选或可用回调；`encrypted_subscription_service_test.dart` 验证全部无效时不回退原站。SDK `test/core/http/login_recovery_test.dart` 让首入口返回 503，备用返回带凭据的内层失败或冲突，必须终止且不提升地址、不记恢复；对照无标记和双层成功回执。

**退出时的取消边界**：[模块](../../lib/xboard/xboard_module.dart)观察到已认证会话结束时，将在途启动轮标记失败并请求取消。工作区 `raceStartup` 在切换地区、提交结果和启动下一组探针前检查启动轮归属。已发探针仍可能完成，不回滚已播种的公共配置。远端 API 探测等待期间若订阅选择已由新网络或真实下载接管，旧轮不再重启订阅竞速。另验无远端结果时并行两组的取消。

**持久化分开核对**：本地缓存和 next URL 列表是两次独立写入，`writeCache`、`writeNextBootstrapUrls` 不核实偏好写入的布尔回执。分别注入首次写失败、第二次写失败和两次之间退出，重启核对读到的 payload、镜像顺序及已撤回地址；本轮可用不代表下轮仍可用。

**失败后的再入**：正常异步初始化仍 single-flight。`_retryBoot` 仅在失败、非在途且预算允许时由恢复前台或网络观察器发起探测轮的回调触发；同模块最多三次，十秒间隔从上一次重试发起时计，慢失败返回后不必再等完整十秒。不是定时拉配置，更不要求网络探测先成功。每次重新进入 `_bootstrapAsyncPhase` 还会发起 F15 的非节流 `autoCheck`，不重新开启首次 API 初始化门。

[远端获取](../../lib/xboard/services/bootstrap_fetcher.dart)按缓存 next 在前、编译期镜像在后的顺序去空去重，串行尝试；默认总预算 30 秒、单次 5 秒，仅瞬时网络错误或超时同镜像再试一次。新 next 不递归拉取；写缓存只保留 `https://` 前缀，过滤后为空则尝试移除旧列表。分查[预算和取消](../../test/xboard/services/bootstrap_deadline_test.dart)、[候选撤回与空镜像](../../test/xboard/bootstrap_async_phase_test.dart)和[镜像变更验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUSINESS_REGRESSION.md#bootstrap-配置恢复与镜像变更验收)。D13 不承诺底层工作按时全部停止；G17 [手动导入服务](../../lib/xboard/services/bootstrap_manual_import.dart)没有生产 UI 入口。“下一轮”通常在冷启动；若写入 next 后竞速中登出、本轮失败收尾，恢复可在同一进程重新读取镜像。单纯探针全败不置此获取失败位。

- **归类／要求**：自有。用户要求：保留两品牌独立配置/出厂fallback及全局代理继承；维护约束：密文验证失败不得当成有效配置。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：原版没有品牌Bootstrap或AES配置自举；其通用HTTP在[lib/common/http.dart · FlClashHttpOverrides](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)。不能把原版Profile下载当作相同功能。
- **当前品牌实现**：[loadLocal](../../lib/xboard/services/bootstrap_local_loader.dart)依次读缓存密文、品牌fallback；[lib/xboard/services/bootstrap_decryptor.dart](../../lib/xboard/services/bootstrap_decryptor.dart)验证；[_bootstrapAsyncPhase](../../lib/xboard/xboard_module.dart)后台拉取远端，合并缓存next_bootstrap_urls与品牌bootstrapUrls；有效配置先替换两组候选，再依次竞速 API 和订阅。远端不可用时并行重探当前允许列表，不把已撤回的本地地址重新加入。没有镜像不计为一次拉取失败。[本地写入](../../lib/xboard/services/bootstrap_local_loader.dart)分别保存密文和下一轮镜像地址，失败不阻断本轮启用，不保证两者同时落盘。取消不能撤销已开始的写入。
- **依赖／平台／接缝**：输入为F14网络政策和F19品牌资源；本地阶段供F01启动，候选变化供F03竞速。S01/S06只负责启动/入包，加载解密本身是自有代码。Android assets、桌面data/flutter_assets必须分别读取成品，A包不得含B的fallback。
- **回归入口与必测分支**：缓存坏/缺失、远端坏/超时、fallback缺失/串品牌、异步迟到。[test/xboard/services/bootstrap_local_loader_test.dart](../../test/xboard/services/bootstrap_local_loader_test.dart)、[test/xboard/services/bootstrap_fetcher_test.dart](../../test/xboard/services/bootstrap_fetcher_test.dart)、[tool/check_fallback_assets.py](../../tool/check_fallback_assets.py)。
- **限制／状态**：品牌私密值不写入基线；实际出包与配置顺序证据查STATUS，不能仅凭源码assets声明验收。

<a id="f03"></a>
### F03 API竞速、换址与异常恢复

隔离负控：同 URL 同时出现在面板和订阅池时，面板冷却不阻断订阅探测。首次选址和同址确认不计数；两池分别累积 4 次切换，只更新一池，下一次切换仅未变池达到 5 次。换网重置两池，超过 30 分钟的记录不参与计数。用[回环启动测试](../../test/xboard/bootstrap_async_phase_test.dart)双向验证远端单池更新不打断另一池，订阅失效即清空 Provider；用[控制器测试](../../test/xboard/services/endpoint_race_controller_test.dart)验证重复配置、失效结果及取消后只补测未完成池。

带路径 API：用 [HTTPS 回环用例](../../test/xboard/services/endpoint_catalog_recovery_test.dart) 核对 `/dsapi`、`/omoapi`、多层转义路径、同域前缀间 503 换址和独立冷却；游客探针、登录、版本及公开目录不得携带旧账号凭据，订阅和公告仍要鉴权，订单不重发。另验混合候选、全无效配置和无缓存首启尾斜杠归一化。

工作区补验：重复 URL 按首个地区去重；同域不同前缀与 IPv6 端口分别验下载命中和下次优先级。原订阅自定义端口不传给未声明端口的镜像。用损坏路径编码和无效地址验证后续候选仍可用；同组两路挂起及跨区等待时撤回候选，核对未开始的旧请求不会发出，撤回后重加也不接收旧轮地址记忆。

兼容切换的并发验收覆盖串行探测和完整竞速交界：首个地址失败、兜底探针挂起时并发调用，单地址场景一共只发两次探测；换网后则允许立即开始新轮。

**恢复判定**：订阅、公告、版本检查各自从握手断连开始验证；备用返回 HTTP 200 但面板解析抛错时，不提升地址、不记录恢复。仅未知字段的订阅、缺失公告列表和内层失败须保留原缓存，与合法无套餐、有效空列表分开验。SDK `login_recovery_test.dart` 核对单前缀大小写和分隔空白规范化、重复前缀拒绝、条件保存后实际鉴权头。混合池可切至已列出的 HTTP 地址，纯 HTTPS 池不生成 HTTP。原订阅 URL 有空段、点段、坏转义时验零派发；无效镜像与超时并存时验有效地址自动重试且只落地一次。

**数据与缓存负控**：在 `endpoint_catalog_recovery_test.dart` 核对失败公告保留旧快照、成功空列表清除快照、失败或空对象订阅不覆盖套餐且不返回链接、真实无套餐仍能识别。另验前后有空白的空 Bearer 不触发切址；`encrypted_subscription_service_test.dart` 核对转义前缀、令牌和查询的实际派发路径。

**握手提前断连（工作区）**：双品牌 API 仍允许不受信任的证书。升级 Dart/Dio 时用 SDK `test/core/http/handshake_recovery_test.dart` 复查真实握手中断的异常映射、HTTPS 备用、冷却、严格校验与订单写入负控；核对客户端恢复面包屑和最终告警只附本轮诊断。67 发行引用未包含此变更。

**三种选择不能互换**：`raceApi` 和 `raceSubscription` 都探游客配置；VPN 无效时全组并发，有效时先海外、全败才轮到中国及未知。手动 `recheckApi` 则按地区排序去重后一次并发，默认等 10 秒，不分两轮。SDK 对允许恢复的请求优先尝试仍在候选内的当前地址，再按地区顺序串行，每个可用地址至多一次；登录和验券 POST 可恢复，生成邀请码等写入即使是 GET 也不重放。默认总计/单址 30/5 秒，`getSubscribe` 为 60/10 秒，与 F05 登录等待和 F06 文件下载分开计时。见[重试契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#重试和端点切换)。

**候选撤回与冷却**：API 地址、顺序或地区改变时使旧恢复轮失效，移除已撤地址的选择和健康记录；普通竞速排除入口冷却项，未测全不能据失败报整组不可用。验证窗口可重探冷却地址。SDK 在交给底层适配器前再验候选、URI、会话和操作有效性；已证实未派发的拒绝按取消处理，已派发写操作不因换址重发或撤回。升级要分别卡住派发前、响应前和 SDK 已选新址三个时点。工作区另验 API 和订阅换池后旧轮不启动兜底组、竞速途中首个回包地址进入冷却后其他健康地址仍可胜出、A→B→A 后迟到请求不改选址。兼容切换另验换网后新轮无需等旧轮，旧轮完成不释放新锁。

**探针与界面**：`23d710c5` 对成功标志只排除 `success=false` 和 `status=fail`，正式版按下述规则正向验值。另查[重定向负控](../../test/xboard/services/endpoint_catalog_recovery_test.dart)与[HTML 及迟到响应](../../test/xboard/services/endpoint_race_controller_test.dart)。[首页提示](../../lib/xboard/widgets/xb_panel_notice.dart)优先展示明确离线。工作区用[提示组件测试](../../test/xboard/widgets/xb_panel_notice_test.dart)验首次失败静默、5 秒补测、连续失败后橙色“服务连接异常”、手动失败即时反馈、30/60/120 秒有限复查及五分钟过期。覆盖切页中断、前后台、SDK 成功、部分冷却、换池迟到与手动复用；确认没有订阅或网络恢复联动。用[首页测试](../../test/xboard/shell/tabs/home_tab_test.dart)验标题栏原有提示恢复和正文位置不变。

补验[初始网络通知](../../test/xboard/services/xboard_network_observer_test.dart)：启动失败后 300 毫秒重复失败不告警，原定 5 秒补测仍执行。提示组件分首次、已告警两阶段验证全冷却续查、分批恢复与永久冷却上限；手动重试需一次补齐冷却或 VPN 后备候选，原请求不重复，切页取消后旧结果无效、剩余复查仍可继续。

**既有接线**：从 `23d710c5` 至 A62/B63 和当前主线，只有形态 A 在 [XboardModule](../../lib/xboard/xboard_module.dart) 监听[已确认的节点变更](../../lib/xboard/shell/adapters/xb_confirmed_route.dart)。仅同一 Profile 和模式下连续两次有效回读的叶名不同才算变更；经过空值、换模式或换 Profile 会重置。变更后，在 VPN 有效且有候选的条件下合并 300ms 仅重竞速 API，不全量重置健康记录，也不重取 Bootstrap。验证成功可解除胜出来源的传输冷却，保留路由冷却；成功验证的网络世代为可见页的只读失败补读提供信号，不重放支付等写操作。

- **归类／要求**：自有。用户要求：可恢复请求可遍历候选地址，不只换一次；保留业务拒绝语义，HTML不直接显示给用户。维护约束：写操作不能套用读取重放。 决定出处：REQ-API（见文末）。
- **原版0.9.2**：原版不含Xboard API/认证端点池；只依赖[lib/common/http.dart · createHttpClient](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)宿主网络政策。原版节点测速不是API可用性探测。
- **当前品牌实现**：[EndpointRaceController](../../lib/xboard/services/endpoint_race_controller.dart)选择候选，[lib/xboard/sdk/xboard_service_impl.dart](../../lib/xboard/sdk/xboard_service_impl.dart)接SDK；[SDK ApiRecovery.run](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/api_recovery.dart)按操作策略及错误分类恢复，[HttpService](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/http_service.dart)维护请求与有效性。游客配置探针不跟随重定向；响应须为 2xx，解析后顶层和 `data` 均为对象，若含 `success`、`status` 则须分别为 true、`success`。`data: {}` 也可通过，不验证具体配置字段；HTML 200 不能通过；普通业务拒绝不成为 API 赢家。见[探针 HTTP 回归](../../test/xboard/services/endpoint_race_controller_http_test.dart)。
- **依赖／平台／接缝**：F03a 是竞速，F03b 是请求恢复，两者入口不同但共享候选和结果。`acceptRecoveredApi` 即使同址也清除旧失败提示，不伪造游客配置成功。SDK 先换址时，普通旧竞速丢弃；仍有效的网络验证窗口可发布恢复信号，但不能覆盖新 SDK 赢家。输入为F02候选、F14网络及F05会话有效性，F04提供重竞速触发。下游联查F05/F07/F15/F18等API消费者。底座仅S01网络注入；允许恢复的请求以[固定 SDK 对应的 `permitsApiRecovery`](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/api_recovery.dart)为准，按方法和路径匹配，不能按 GET 一概重放。A62/B63 已包含套餐节点与下载清单；普通 403（含 HTML）不换址，只有符合 SDK 结构检查的 Cloudflare 1034 例外。升级须在实际 SDK 固定提交核对，链接指向维护分支。
- **回归入口与必测分支**：403/405网关响应与业务JSON拒绝、候选耗尽、并发切址、换号和取消、写响应不明。[test/xboard/services/endpoint_race_controller_test.dart](../../test/xboard/services/endpoint_race_controller_test.dart)、[test/xboard/services/endpoint_probe_tls_test.dart](../../test/xboard/services/endpoint_probe_tls_test.dart)、[SDK恢复测试](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/http/api_recovery_test.dart)。
- **限制／状态**：探测成功不保证某个业务API成功；不能据竞速胜出自动清除所有业务路由故障记录。预算与重新选回故障地址的现状不在文档任务中改写。

<a id="f04"></a>
### F04 物理网络、VPN有效状态与前后台

**Windows 监听激活（A62/B63 后，G04）**：`connectivity_plus` 7.2.0 在 Windows 成功激活时立即发送首报；Flutter 可能只上报 `NetworkManager::StartListen`，不通知流错误或结束。品牌层等首报 3 秒，超时取消订阅，通常隔 1/2/4 秒重查并重订阅，连续无首报最多补试 3 次。之后保留最后监听，立即补查并在恢复前台时重查。首报到达后停止此保护，迟到查询不得覆盖新事件。换插件时先确认仍有首报保证；见[受控回归](../../test/xboard/services/xboard_network_observer_test.dart)。其他平台沿用原逻辑。

[网络观察器](../../lib/xboard/services/xboard_network_observer.dart)按接口类型去重、排序，排除 `vpn` 和 `none`，并非按 IP 或 Wi‑Fi 名称判断。首次在线合并 300 ms 后探测，不调用 `networkChanged`；已有离线记录再恢复在线不属于首报。有效 VPN 初值为假不追加探测。后续物理集合或有效 VPN 变化立即使旧探测和 SDK 恢复轮失效，清健康记录、面板提示与订阅首选，保留 API 选择；共用 300 ms 计时，到点才开启验证窗口并竞速两组候选。离线取消该计时，此时切 VPN 也不由观察器发起竞速。

**工作区流恢复（G04）**：[平台查询](../../lib/xboard/providers/xboard_connectivity_provider.dart)失败发空列表表示未知，只有单项 `none` 让 `isOfflineProvider` 报离线。查询或打开流遇 `MissingPluginException` 停止尝试；其他查询异常仍订阅。流内错误保留上次状态和原订阅；流关闭或其他打开异常按 1、2、4 秒递增至 30 秒重查再订阅。收到流数据才重置退避，释放时取消计时和订阅。空列表或仅 `vpn` 会解除 `interfaceUnavailableProvider`，但不改观察器记忆的物理集合和 `_online`；刚离线后收到未知值不能算恢复。计费网络见 F16；UB-GAP-26 专指 Android 通知权限拒绝。

**前后台独立入口**：[生命周期观察器](../../lib/xboard/services/xboard_lifecycle_observer.dart)每次 `resumed` 都检查待重试、触发更新检查和后台竞速，即使物理网络观察器当前抑制探测。仅从非前台进入时主动开启验证窗口；重复 `resumed` 不等于反复发布恢复。只有 Android/Windows 另进 [F24](#f24) 的 24 小时分支。明确离线时该分支跳过，不排队；只有触发时已观察到离线，登录/冷恢复才按容器和会话代次暂存，验证成功后经 `onAuthenticated` 重过门禁，退出清空。正常 T2 在网络观察器接线前补查，此时离线位默认 false，物理断网不等于已进入延迟补发。`resumed` 对已有重试的催办早于账号窗口判断。补发与 [F06](#f06) 的既有传输失败重试分开计数。物理网络变化后先恢复前台，同代 300 ms 计时仍可再竞速，但不重复开窗。分计探测轮数和恢复通知数。

- **归类／要求**：自有接线+复用事件。用户要求：连接/断开、恢复前台及物理网络变化重新评估API；维护约束：未知网络不能当作已断网，暂停不等于有效VPN。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/application.dart · _handleConnectivityChanged](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/application.dart)处理宿主网络事件；[lib/providers/route_state.dart · RouteTracker](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/route_state.dart)维护路由世代；[lib/providers/actions/setup.dart · syncSuspend](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)执行按需暂停。
- **当前品牌实现**：[XboardNetworkObserver](../../lib/xboard/services/xboard_network_observer.dart)以isStart&&!suspend和物理网络集合变化通知竞速；[lib/xboard/providers/xboard_connectivity_provider.dart](../../lib/xboard/providers/xboard_connectivity_provider.dart)提供事件；XboardModule保持跨Tab订阅。
- **依赖／平台／接缝**：输入为F08有效VPN状态和connectivity事件，直接调用F03竞速；首次观察即为有效，或 VPN 从无效变为有效时，触发 F15 节流检查。F11是另一条宿主路由事件消费者，不经过本观察器。S01启动接线；物理网络变化不自动刷新全部订阅/API业务。
- **回归入口与必测分支**：重复/乱序网络事件、vpn标签变化、Wi-Fi到移动网、未知/错误事件、暂停恢复、退后台。[test/xboard/services/xboard_network_observer_test.dart](../../test/xboard/services/xboard_network_observer_test.dart)、[test/xboard/services/subscription_triggers_test.dart](../../test/xboard/services/subscription_triggers_test.dart)。
- **限制／状态**：真实Android网络回调和Linux网络服务可用性另验；Widget替身不能证明系统实际发出了事件。

<a id="f05"></a>
### F05 登录、登出与会话持久化

**三层归属**：[登录服务](../../lib/xboard/sdk/xboard_service_impl.dart)用 UI attempt 判操作是否仍有效，SDK `loginResult` 不自动存证；`saveTokenIfSession` 按原 SDK revision 排队比较并保存，若建立客户端身份失败，仅条件清除本次保存产生的 revision。[认证编排](../../lib/xboard/providers/auth_state_provider.dart)复核 SDK 快照和凭据、等旧清理后再发布客户端 `sessionRevision`，带 attempt 的新会话才记录 `interactiveSessionRevision`。同一已建立快照重复完成不再触发登录；重存相同凭据仍是新 SDK 代次。见[迟到保存和补偿](../../test/xboard/sdk/xboard_service_session_test.dart)、[换号与失效](../../test/xboard/providers/auth_session_expiry_test.dart)。

**自动退出**：[SDK 拦截器](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/auth/auth_interceptor.dart)只对受保护请求的 401 或命中认证失效提示的 403 按请求代次调用 [expireSession](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/auth/token_manager.dart)。公开请求、普通权限 403、断网均不应注销。并发失效只产生一次 `expired`；`bindSdkSessions` 还要核对事件前代次、当前快照代次及未认证状态。`signedOut` 同样清理但不弹过期提示，迟到的 A 事件不能清 B。`_endSession` 先废止旧请求并切游客，重复退出共享即时清理任务；手动退出清理失败只在仍属本次游客时提示。按[认证回归](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUSINESS_REGRESSION.md#认证失效与换号回归)区分请求错误、会话事件和导航。

[凭据存储](../../lib/xboard/sdk/secure_storage_token_storage.dart)以按品牌隔离的 v2 记录为准，写后重载核对；原生写入或读回失败转加密回退，运行中原生读取故障仅可迁移匹配当前键的已验证副本。无可信副本或记录损坏则尝试提交空回退，不复活旧凭据。隔离桌面品牌不导入或清理无归属旧键。删除先提交空会话，再异步清理旧密钥；提交失败仍结束 SDK 内存会话，但不能保证重启不恢复。[服务层](../../lib/xboard/sdk/xboard_service_impl.dart)按捕获的 SDK 代次清凭据；生命周期 `endSession` 默认传出删除异常，兼容 `logout` 显式容错，两者都会在 `finally` 尝试清理已知归属的订阅缓存。

**注册与找回密码**：[共用发码表单](../../lib/xboard/shell/sheets/auth_verification_form.dart)先查启动就绪、离线和邮箱，再开始冷却。限流和结果未确认保留冷却；其他明确失败在请求仍有效时释放。修改邮箱不让旧收件人的错误显示到新邮箱；本地校验未通过不会取代在途发码，真正提交才推进请求号。[注册成功](../../lib/xboard/shell/sheets/register_sheet.dart)后先复核页面、邮箱和认证尝试，仍有效才另发登录；此处直接等待，不套用登录弹窗的 15 秒限制，第二步失败提示手动登录，不重发注册；[密码重置](../../lib/xboard/shell/sheets/forgot_pwd_sheet.dart)仅明确成功时提示用新密码登录，不自动建会话。

**交互登录进度**：[壳层](../../lib/xboard/shell/xboard_app_shell.dart)挂载[进度组件](../../lib/xboard/shell/widgets/xb_login_progress.dart)，限定交互登录会话。350 ms 后才允许展示，6 秒与 20 秒是慢等待和逾期提示，不是取消下载的超时。进入 `coreUnavailable` 会重置等待计时；失败可重试，空闲或内核暂不可用须到逾期，派发前还查会话、接口、Core 和在途同步。折叠不取消服务。见[双品牌进度回归](../../test/xboard/shell/xb_login_progress_test.dart)。

A66/B66 后，双品牌各平台按账号登录、套餐信息、代理内核、可用线路四行显示。第三行读取底座连接状态，Windows 恢复时显示「重启中」。第四行独立显示获取、等待和应用进度，内核就绪不代表线路可用。进入配置写入前通知 `applying`，期间继续抑制重复刷新及测速；线路确认后自动收起，首页「已就绪」保留两秒。已有可用线路不强制弹窗。

独立登录弹窗在无可用接口时先提示；先等待前次会话清理并复核路由；15 秒从等待 `loginForRequest` 返回的 Future 算起，涵盖条件存证和 `establish`，不包括前置清理；注册成功后的二步登录直接等待，不套用这层 15 秒限制。等待超时不等于底层操作已撤销。提交期间仅保留原按钮忙态，不提供「停止等待」。关闭弹窗不自动取消已发出的认证；迟到结果仍受 attempt/会话保护，不能用旧窗口关闭新路由。

登录连接失败的手动线路重检复用[LoginSheet](../../lib/xboard/shell/sheets/login_sheet.dart)与[EndpointRaceController.recheckApi](../../lib/xboard/services/endpoint_race_controller.dart)，只调用游客配置GET，保留输入，成功后仍由用户提交登录；F02提供候选来源，F03负责竞速及SDK分层冷却，切网或恢复前台发起新竞速会使旧轮失效，单纯退后台不取消该轮。回归见[手动探测](../../test/xboard/services/manual_api_recheck_test.dart)、[登录页](../../test/xboard/shell/sheets/login_recheck_test.dart)及[失效轮次接管](../../test/xboard/shell/sheets/login_recheck_round_test.dart)，后者验证重开和编辑输入时的迟到结果，不验证系统生命周期；范围和状态见 Docs 契约及 STATUS。品牌自有入口，不新增底座接缝。

首探补测负控：在启动探测前、进行中以及手动轮仍在途但启动阶段已结束时取消。保持网络、候选和前后台不变，分别验关闭登录弹窗、修改输入、连续换手、补测失败、退出登录；未确认地址只补一轮面板探测，已确认地址不追加探测。旧结果不得回写，新请求不重放登录或订阅。另用[版本检查](../../test/xboard/services/xb_update_service_test.dart)确认早期检查等待新赢家，成功后只读一次版本。

用[回环 HTTP](../../test/xboard/services/endpoint_race_controller_http_test.dart)让两个入口均返回 503，确认全冷却补测只发匿名游客请求，仅恢复赢家且保留登录路由冷却；部分冷却时只探可用入口。用[网络观察器](../../test/xboard/services/xboard_network_observer_test.dart)覆盖 300 毫秒防抖，配合版本检查验证换网、换池时旧成功不能释放等待，最新轮成功只查一次版本、失败不发版本请求。无人接管、空池和连续换池见手动探测测试。

- **归类／要求**：自有+平台存储依赖。用户要求：修复登录保存失败和退出转圈；维护约束：落盘失败不得伪装登录成功，旧会话迟到结果不能写入新会话。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：原版没有Xboard登录；[lib/common/preferences_store.dart · AtomicFilePreferencesStore](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/preferences_store.dart)及[lib/common/path.dart · AppPath](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/path.dart)仍影响宿主偏好目录。
- **当前品牌实现**：[AuthStateNotifier._endSession](../../lib/xboard/providers/auth_state_provider.dart)协调清理；[lib/xboard/sdk/secure_storage_token_storage.dart](../../lib/xboard/sdk/secure_storage_token_storage.dart)负责持久读写/恢复；[AuthSessionSnapshot](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/auth/auth_session.dart)提供会话revision快照供调用方隔离旧结果。主动退出区分即时停用与延后磁盘清理；后者失败可在游客页提示，不代表旧会话仍可使用。SDK 登录优先取 `auth_data`，仅 null 回退 `token`；空串失败。返回值可能带 `Bearer `，条件保存时才去掉精确前缀。
- **Windows/Linux 偏好**：[CommittedPreferencesStore](../../lib/xboard/storage/committed_preferences_store.dart) 只复用底座初读，原子写成功后才发布快照。升级分别验证[失败候选隔离](../../test/xboard/storage/preferences_store_recovery_test.dart)、[门面旧回填](../../test/xboard/storage/preferences_facade_reload_race_test.dart)与 [Windows 原生文件故障](../../test/xboard/storage/preferences_store_windows_native_test.dart)。
- **依赖／平台／接缝**：输入为F19/F20的存储路径与SDK会话；结束会话清理F06，使F07及F26邀请/佣金/提现provider失效并重置F24恢复前台节流；F17客服重置由XboardModule认证状态监听另行触发，不是_endSession直接调用；不保证清除AppImage外部浏览器会话。S02目录/早锁影响桌面，macOS Keychain、Windows/Linux安全存储及fallback不同，Android安装签名/系统存储另验。
- **回归入口与必测分支**：写入返回失败、读回不符、旧fallback、退出未连接/已连接、换号期间旧请求/清理迟到。[test/xboard/sdk/token_storage_recovery_test.dart](../../test/xboard/sdk/token_storage_recovery_test.dart)、[test/xboard/providers/logout_test.dart](../../test/xboard/providers/logout_test.dart)、[SDK会话HTTP回归](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/auth/auth_http_session_test.dart)。
- **限制／状态**：表单和登录进度测试不覆盖原生凭据存储；macOS实机存储仍属原G05及UB-GAP-01，不能因测试能读写内存替身关闭。

<a id="f06"></a>
### F06 加密订阅到Profile及内核应用

**本地空间不足（A62/B63 后）**：`storageFull` 与网络错误、账号拒绝、内核未就绪分开。登录进度、节点空态、刷新反馈与客服诊断分别核对；不覆盖已确认的套餐限制，不开启成功冷却。查 [F20](#f20) 的落盘证据及[双品牌重试](../../test/xboard/services/xboard_subscription_service_test.dart)。

**降级拦截在触发层（工作区修复，非 A62/B63）**：[模块](../../lib/xboard/xboard_module.dart)在安装认证跃迁监听后补查一次冷恢复。[SubscriptionTriggers._fireSyncContainer](../../lib/xboard/services/subscription_triggers.dart) 在 F01 降级且交互代次不等于当前会话代次时跳过自动 `sync`，包括离线后同会话补发及 Android 回前台；资料刷新仍按各自门禁执行。交互登录、[节点标题手动刷新](../../lib/xboard/shell/tabs/nodes/nodes_tab.dart)及付款完成可同步；首页和「我的」资料按钮不等于节点刷新。此门禁不取消已排重试，也不禁止端口重选；非延迟登录的 `onVerifiedNetwork` 仍可通过 `recoverNetwork` 重试本会话已有的传输失败。并看[降级×交互触发正反控](../../test/xboard/services/subscription_triggers_test.dart)和[直接写入端口对照](../../test/xboard/services/boot_guard_subscription_interleaving_test.dart)：前者替换降级值和服务并预置离线，验证条件分支而非真实 T2 先后；后者绕过触发器，不能据此判修复失效。前者调用的 `onManualRefresh` 不是节点按钮生产路径。

**下载与探针**：[组装入口](../../lib/xboard/providers/xboard_providers.dart)将带地区候选与网络、订阅池代次绑定的回调交给服务。SDK 先取 URL；[实际下载](../../lib/xboard/services/encrypted_subscription_service.dart)去重后组内最多两路，空候选才保留原 URL。VPN 有效且两档都有地址时先海外、至多用剩余预算一半，再试中国及未知；否则同组。默认总计 40 秒、单址 5 秒（D13）。首个解密且 YAML 根映射含 `proxies` 列表或 `proxy-providers` 映射的结果胜出，仍须 Core 校验。裸 401/403/404 按下载地址失败处理，不走 F05 SDK 过期。成功落地后以 `winnerEndpoint` 记住完整入口。验同域不同路径、IPv6 端口：探针选 A、下载 B 成功，下一轮探针选 A 后仍优先 B；B 失效且 C 成功后改为 C。旧网络数据能否落地另查会话与归属。

**配置摘要复用**：[订阅端口](../../lib/xboard/services/riverpod_profile_sync_port.dart)的 `_onReuse` 只处理匹配的待确认 ID；仍挂载、归属检查未失效、已初始化、仍选中该 ID 且组列表为空时才补读分组，不重推 YAML。对照[错 ID 与已有分组负控](../../test/xboard/services/riverpod_profile_sync_port_busy_test.dart)，区分已复用配置与组读取成功。

**竞速与重试**：[订阅竞速](../../lib/xboard/services/endpoint_race_controller.dart)当前轮胜出时即使选回同址也通知可用。已登录时调用 [recoverPending](../../lib/xboard/services/xboard_subscription_service.dart)，仅在重试计时器仍有效且没有在途同步时提前执行；仅切换地址不会无条件再拉订阅。

[启动检查](../../lib/xboard/services/riverpod_profile_sync_port.dart)结合当前账号的归属索引、主库行及[可读非空文件](../../lib/xboard/services/xb_profile_file_write.dart)判断本地记录是否存在，不证明内容有效或线路可达。仅确认本地没有记录时才可在正式首帧后先下载；本地证据未知仍等 Core，校验和应用也须等 Core。该首帧门槛已存在于升级前冻结快照。提交前失败尝试回滚；主库提交后若回读或激活失败，保留新行与文件，不能承诺所有失败都恢复旧配置。历史重复 Profile 在新配置写入、选中并确认归属后清理。同账号遇到未完清理显示排队，不强制释放锁。[订阅回归](../../test/xboard/services/xboard_subscription_service_test.dart)与[账号写入队列](../../lib/xboard/storage/profile_mutation_queue.dart)分别定位。

区分网络层取消和领域 `cancelled`：换网时 `ApiRecovery.reset` 可中断在途读，无响应异常可经 SDK `NetworkException` 映成 `unknown`，不能直接套用注入 `cancelled` 的停止断言。同一会话的传输失败在新验证世代可重开一次有界重试；与本地 SQLite/文件重试分开。`beforeWrite` 在暂存前预留品牌及归属索引；写完后归属暂不可读可进入 `confirmationPending`，下次先在同一写队列核实归属、索引、主库行及文件，不把待确认当新下载失败。退出只停用当前选中的所属 Profile，不断开手工配置；运行标记已清仍须检查 `profileRunSettled` 和 VPN 状态，有 Android 服务通道还等 `xbAwaitStopped`，停用未确认保留恢复材料。孤儿 Profile 文件清理不递归删除归属尚待核实的暂存目录。

**缺口关联**：UB-GAP-05/16/17，当前进度和关闭条件见本文缺口索引所指STATUS。

**已核对升级差异**：v0.9.1默认600ms的applyProfileDebounce在v0.9.2改为按上次下发耗时限制于2–10秒；品牌订阅端口会申请此路径，但Profile ID变化还会由CoreManager下一帧调用fullSetup；它在initProvider=false时直接返回而不应用，就绪后才强制申请应用、不经该去抖。`applyProfileDebounce(force: true)` 仍去抖，不能与直接 `fullSetup` 混淆。同 ID 刷新由 [commitFileRefresh](../../lib/providers/database.dart) 串行合并元数据与最新选择，见[并发写入对照](../../test/xboard/services/riverpod_profile_sync_port_selection_test.dart)。同 ID 刷新、初始化和强制应用等分支不同，不将调度下限差直接等同用户端至少多等1.4秒。语义唯一见[运行边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。

- **归类／要求**：自有下载/文件写入+复用校验与Profile应用。用户要求：保留加密订阅、代理继承及证书政策；维护约束：下载/解密/保存/选中/内核生效必须分清，写入须隔离当前会话；现有持久owner键实际为Token派生哈希，不是稳定账号ID。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/providers/actions/profiles.dart · ProfilesAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/profiles.dart)处理Profile源、校验和文件；[lib/providers/actions/setup.dart · applyProfile](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)应用到内核。原版没有Xboard密文和账号归属索引。
- **当前品牌实现**：[lib/xboard/services/encrypted_subscription_service.dart](../../lib/xboard/services/encrypted_subscription_service.dart)下载解密，[lib/xboard/services/xboard_subscription_service.dart](../../lib/xboard/services/xboard_subscription_service.dart)调度；[lib/xboard/services/riverpod_profile_sync_port.dart](../../lib/xboard/services/riverpod_profile_sync_port.dart)复用底座validateProfile并通过[品牌文件写入器](../../lib/xboard/services/xb_profile_file_write.dart)暂存/替换/恢复，检查会话后保存Profile并在Core就绪后申请应用；[lib/xboard/storage/profile_mutation_queue.dart](../../lib/xboard/storage/profile_mutation_queue.dart)协调品牌写入。生产写前另查初始化和连接；单测直接调用 `putFileProfile` 时，未初始化也可选中 ID 而不申请应用。
- **依赖／平台／接缝**：F06a=取密文，F06b=解密校验，F06c=文件/主库/外挂索引，F06d=请求应用，F06e=内核结果；输入为F01就绪、F05归属、F14网络、F20存储，应用结果影响F08/F10。S02 同 ID 刷新队列、S03 Profile 启停边界；四平台路径/锁语义不同。无法识别恢复材料的保留警告接F22，按固定类别进程级去重，不携带标记正文。 直接依赖[CoreController.validateProfile](../../lib/core/controller.dart)对age密文/分享链接原地改写候选、[CoreMethodException](../../lib/core/method.dart)的错误分类和[appPath.getProfilePath](../../lib/common/path.dart)路径；校验后读取候选字节，不能提前缓存校验前内容。原版Profile.saveFile的后续变更不再自动作用到品牌文件订阅，但URL导入仍复用它。[底座孤儿清理](../../lib/common/task.dart)不扫描profiles子目录，品牌归属恢复清理由自有写入器承担。边界登记见[PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌订阅保存边界调整2026-11-01)。
- **回归入口与必测分支**：损坏密文、取消、账号切换、DB忙、校验失败、半写回滚、内核尚未ready。补充[文件恢复测试](../../test/xboard/services/xb_profile_file_write_test.dart)、[真实port校验测试](../../test/xboard/services/profile_write_validation_test.dart)和[Windows原生脚本](../../tool/test/windows_profile_file_write_test.ps1)，覆盖临时Core错误与耗尽、只读/目录、外部改写、回滚失败留存、归属隔离及成功/退出清理、本次暂存部分删除失败保留标记；真实非root权限与不存在/链接对照见[Linux原生夹具](../../tool/test/linux_profile_permissions_test.py)，已有Dart工具参数与权限见BUSINESS_REGRESSION；主要归属回归另见[恢复清理测试](../../test/xboard/services/profile_recovery_cleanup_test.dart)与[退出接线](../../test/xboard/providers/logout_test.dart)。传输失败重试会重新取 URL、下载解密。临时 Core 校验不可用时优先复用本会话有效的内存候选；若等待或排队期间候选过期，`onCoreReady` 在仍有同会话延后读取、无在途同步且 Core 可用时也可重新下载。见[候选过期与换号对照](../../test/xboard/services/xboard_subscription_service_test.dart)。重试预算有限；Windows写入占用恢复只重试本次本地操作，是另一层预算。具体次数与分类唯一见[ARCHITECTURE同步阶段](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#同步阶段副作用与结果边界)。Windows脚本需已有Dart，可传-DartExecutable或设置有效的FLUTTER_ROOT，目前不是CI自动执行项。[test/xboard/services/encrypted_subscription_service_test.dart](../../test/xboard/services/encrypted_subscription_service_test.dart)、[test/xboard/services/xboard_subscription_service_test.dart](../../test/xboard/services/xboard_subscription_service_test.dart)、[test/xboard/services/riverpod_profile_sync_port_cleanup_test.dart](../../test/xboard/services/riverpod_profile_sync_port_cleanup_test.dart)。
- **限制／状态**：putFileProfile或sync失败可能发生在提交之后；调用applyProfileDebounce不等于内核已生效。owner.json格式升级须审计旧读取器：当前未知schema保留告警，但ef8c2866旧实现会抛错，不能倒推所有旧版本均兼容。统一备份恢复与写入协调仍按U04暂缓，不把该缺口写成已解决。

<a id="f07"></a>
### F07 套餐、订单和支付

**订单读取与完成**：[订单列表](../../lib/xboard/pages/order_list_page.dart)首批强刷，按 SDK 的全量快照每 50 条本地分页，详情返回重新读取，不用打开详情前的在途请求确认交易。取消订单另走 `order/cancel` 并核对写入应答。[支付页](../../lib/xboard/pages/order_payment_page.dart)仅对已尝试付款的待付单或开通中订单安排 5 秒周期检查，另受前台、离线、可见性、失败类型与在途读取限制。已尝试支付后即使渠道明确拒绝，只要详情仍待付，也可能继续查状态；轮询不代表再次提交。完成或折抵在当前订单上下文内只触发一次 `onOrderCompleted`，取消回执本身不触发。复查只防终态退回非终态；同单随后改报完成或折抵，仍可能触发，须单测冲突终态。`_resetContext` 会重置标志，不能推断跨服务实例全局去重。`syncAfterPayment` 对已发出的强制补读可再排一次，尚在排队或准备时合并，防止把付款前的旧权益当作最终结果。

[商店](../../lib/xboard/shell/tabs/shop/shop_tab.dart)区分游客与账号目录。渠道从 `sdk.payment.getPaymentMethods` 读取，发起付款走 `sdk.order.checkoutOrder`，回到支付页按原订单详情核实终态。两份旧对照含付款码，A62/B63 仅外跳。核对[支付页测试](../../test/xboard/pages/order_payment_page_test.dart)、[订单写入包络](../../test/xboard/sdk/order_write_envelope_http_test.dart)与[替单优惠券](../../test/xboard/sdk/confirmed_order_coupon_http_test.dart)。

商店与下单页复用[套餐节点弹窗](../../lib/xboard/widgets/xb_plan_nodes_dialog.dart)。[详情入口](../../lib/xboard/widgets/xb_plan_details.dart)经 [planNodesReadProvider](../../lib/xboard/providers/catalog_read_cache.dart)按会话代次与套餐 ID 复用 10 分钟内的成功结果，同一实例按套餐合并在途读取；未命中才调用 `XboardService.getPlanNodes`。只作购买前展示，不依赖已选代理组，也不写 Profile。客户端编译所用的 sibling SDK 必须包含 `PlanApi.getPlanNodes`；不能以 SDK `main` 有该方法推断发行固定引用也有。

商店默认展示最短可售周期；结算优先使用同一身份下的有效手选，否则优先年付。游客点击结算只打开登录；`_observeOwner` 发现认证状态或代次变化会清周期和确认弹窗。验游客月付→登录→相同 ID 不同价格，重新点击应按账号目录结算。未知状态/周期不能当待付/月付；展示快照不作为报价或交易资格。零元无渠道限制见 UB-GAP-24。

**入口与迟到回执**：生产续费走 [plan_navigation](../../lib/xboard/navigation/plan_navigation.dart) → 商店定位，不能用独立挂载的 `PlanRenewLoader` 或 `PlanListPage` 证明实际商店卡片。两处流量重置均打开同一弹窗。支付详情返回列表必重读；同一上下文在返回后才收到取消成功或 `CheckoutPaid` 可再强刷一次，失败和换会话不套用。见[迟到回执测试](../../test/xboard/pages/order_list_force_refresh_test.dart)。

**三次读取不能相互代替**：套餐全目录、按 ID 核价和实际 `save` 的资格判断不同。重置查全目录，当前同 ID 允许续费并不保证重置报价能显示；隐藏或满员时须分验。写结果未知，没单号时后续提交只重读、不自动解锁；有单号则另查该单完整性、套餐和周期。付款服务读回完成可转成 `CheckoutPaid`，支付页仍须独立读到终态才触发 T3，见 [F24](#f24)。

**取消与退款分验**：本地面板的 `order.cancel.after` 在取消事务提交后执行。若后置钩子抛出被捕获的异常，旧单已取消、余额已退也可能收到失败。替单路径即使读回已取消，原取消请求未确认成功也不继续建单。退款不等于恢复全局券次数：本地 `CouponService.use` 建单即扣全局次数，个人已用计数排除待付和取消单。仅为源码边界；隔离环境另核一次退款、重复取消拒绝、新单零创建和最后一次用券后取消。

**渠道负控**：当前适配器只把布尔 `is_available=false` 视为关闭，数字 0 不等价；ID 还须非空。渠道最小和最大金额未传入品牌 UI。固定手续费必须是绝对值小于 10¹⁴ 的整数分，单项越界可导致整表失败。分别验证失败后的渠道重试、成功空列表和零元无渠道，不以可选渠道证明后端会接受金额。

**替单与并发**：[提交入口](../../lib/xboard/services/confirmed_order.dart)经 `confirmOrder` 进入[决策逻辑](../../lib/xboard/sdk/confirmed_order_decision.dart)，直接读取完整订单快照与精确单号详情，不依赖列表第一页。处理中、多笔待付或证据冲突均不放行。即使同套餐也需明确同意替换；返回后重验旧单、绑定的订阅、目录原价及适用优惠券。取消回执成功且详情确认取消后，还要复读订单、订阅及报价才可创建一次。即使查到已取消，取消回执不明也不能接着下单。新单须用返回的非旧单号核实套餐、周期和待付状态才进支付；无单号不按金额或时间猜测。见[替单与只读核对测试](../../test/xboard/sdk/confirmed_order_decision_test.dart)。

`XboardServiceImpl._orderSession` 按 SDK 实例与认证代次共享订单写锁和替单待核对状态，重建服务不解锁，不能推断跨进程幂等。支付和普通取消派发前另读本单确认待付；写结果不明只查同单号，分别仅 `completed`、`cancelled` 能据此确认原操作。`discounted` 可由详情触发权益刷新，不能反推本次 checkout 成功；支付回执、浏览器返回或验证网络恢复都不能代替详情终态。复验[支付与认证页面](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUSINESS_REGRESSION.md#支付与认证页面回归路径)时同时记录写次数和只读核对次数。

**首页提醒与续费入口（2026-11-04 接入，2026-11-22 下调入口阈值）**：品牌自有[流量分档](../../lib/xboard/shell/tabs/home/xb_traffic_notice.dart)、[首页额度](../../lib/xboard/shell/tabs/home/xb_home_quota.dart)及[套餐导航](../../lib/xboard/navigation/plan_navigation.dart)复用F24账号资料；首页按原始用量区分 90/95/100 档（2026-12-14 起）。95% 是内部分类，额度控件从 90% 到不足 100% 使用同一警示色，达到 100% 才切换；按各阈值前后一字节核对。加载中或可恢复错误时可显示同归属的上次资料，但重置按钮禁用；展示提醒不等于允许下单。“我的”旧提醒移除，首页续费改为定位商店中的当前套餐，不直接下单；重置点击时重读当前账号与 90% 门槛，并核对当前会话的套餐拒绝状态，打开确认弹窗而非直接下单；弹窗绑定原会话/服务和订阅，过滤迟到加载及下单结果，源码预检见[重置页记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/reset-traffic-session-20261104/README.md)，回归见[reset_traffic_session_test](../../test/xboard/pages/reset_traffic_session_test.dart)。契约见[首页套餐与流量提醒](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#首页套餐与流量提醒)。回归见[提醒与周期](../../test/xboard/shell/tabs/xb_traffic_notice_test.dart)、[真实Shell导航](../../test/xboard/shell/home_plan_navigation_test.dart)，无底座接缝；实际预检和待出包边界统一见STATUS。

**历史关联**：UB-GAP-06 用于追溯旧辅助入口，不是当前待接线项。零元单无支付渠道的现行边界见 UB-GAP-24。

- **归类／要求**：品牌业务只交给系统外部支付页面或应用，不生成付款二维码。操作绑定原会话和订单，不重复写入；打开收银台和返回客户端都不等于已到账。兼容当前 Xboard 金额字段，保留真实异常上报。
- **原版0.9.2**：原版没有面板商业业务。邀请、佣金、分享另见 F26。
- **当前品牌实现**：[XBoardOrderApi](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/panels/xboard/apis/xboard_order_api.dart) 保留面板协议；[服务适配](../../lib/xboard/sdk/xboard_service_impl.dart) 将两种通道的地址归一到外跳结果。[支付页](../../lib/xboard/pages/order_payment_page.dart) 只打开允许的支付链接，不能跳转时引导改选渠道，回来按本单详情核对。未知支付类型在默认面板解析时先抛异常，客户端只读核对订单，不能把适配器兜底 `CheckoutFailed` 当作默认路径，也不能重发付款。
- **依赖／平台／接缝**：直接依赖F03请求恢复、F05会话、F14网络及共享UI；联查F21主题/F22异常分类。无订单专用底座接缝。两品牌业务页面共用，服务端配置/实际订单独立；所有平台的外部支付打开后都需查订单终态。
- **回归入口与必测分支**：确认期间换号/换服务、旧结果迟到、非法优惠券、支付打开失败、订单写响应不明。[test/xboard/pages/plan_confirmation_lifecycle_test.dart](../../test/xboard/pages/plan_confirmation_lifecycle_test.dart)、[test/xboard/pages/async_reload_error_test.dart](../../test/xboard/pages/async_reload_error_test.dart)、[SDK订单并发](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/adapters/xboard/order_cache_concurrency_test.dart)。
- **限制／状态**：旧版 `retryableCheckout` 已移除。当前结算经 `confirmOrder` 核实、确认和替换旧单，不按同套餐自动复用；不能用源码核对替代真实支付验收。

<a id="f08"></a>
### F08 连接、断开、暂停和恢复

**A69/B69 后工作区**：复用 `SEAM-sentry-core-observer`，Helper 启动异常仅传固定分类，原启动事件可附冷启动恢复结果。Windows 冷启动直启系统码 2、Helper 启动失败或手动/自动重启失败仍断开时，检查本机内核文件；仅确认缺失才提示检查隔离区或重新安装。不依据 Sentry 开关决定是否提示，不新增启动、授权或恢复动作。验证见[恢复与文件检查](../../test/xboard/providers/auth_session_expiry_test.dart)、[隔离事件](../../test/xboard/services/sentry_bootstrap_test.dart)。

**Windows 断核恢复（A62/B63 后）**：登录进度和节点页通过 [XbCoreRestart](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart) 共用一个手动重启操作。A66/B66 后，节点页断核空态与嵌入进度卡使用居中主按钮，标题栏不重复显示；重启期间显示转圈和「重启中…」。要求已登录、初始化完成且断开，派发前和结果返回时核 SDK 及客户端会话。调用现有 `CoreAction.restartCore`，不新建连接意图；原有运行意图可恢复，停止状态只申请应用配置。连回后沿既有监听续办。分验 [双击、失败和迟到点击](../../test/xboard/shell/tabs/nodes_tab_test.dart)、[SDK 换号、停止和恢复被拒](../../test/xboard/providers/auth_session_expiry_test.dart)。不代表 Helper 或握手故障已修复。

**A66/B66 之后，未出包**：Windows 外壳在冷启动前挂接[一次性恢复](../../lib/xboard/shell/adapters/xb_core_startup_recovery.dart)。只对拿到进程租约且未看到对端或退出码的握手超时，在初始化完成、同一有效登录会话仍断开时复用上述重启动作一次。手动操作优先，已连回、换号、安全模式、已卸载不自动重启；需要 TUN 授权或再次失败仍断开时提示手动操作。关闭 Sentry 仍能本地恢复。升级时重查首帧挂接、诊断、进程回收和初始化完成的顺序，勿将普通断开或请求超时当作冷启动握手超时。

[恢复回归](../../test/xboard/providers/auth_session_expiry_test.dart)须覆盖正式 `AppState` 初值 `connecting` 与测试容器默认的 `disconnected`。监听注册时立即读取状态，否则同值写入不通知，首次握手超时会漏掉恢复。内核连回但配置应用失败时提示检查线路，不重复重启。

Windows 节点页、登录弹窗及折叠进度卡在初始化后断核或重连期间隐藏手动刷新和重试入口，派发前复查状态，拦截上一帧的迟到点击。快捷键或 TUN 授权直接触发底座重启时，按初始化后的 `connecting` 判断重连；首次启动不显示重启。品牌重启额外等到配置应用结束。失败仍断开时继续隐藏，恢复后按当前同步状态恢复入口，不取消已在途的订阅同步。只有已有待续任务才会自动继续，空态不承诺自动刷新。双品牌验证见[登录进度测试](../../test/xboard/shell/xb_login_progress_test.dart)。

**非首页启停**：[托盘](../../lib/common/tray.dart)通过 [CommonAction.toggleRunning](../../lib/providers/actions/common.dart) 发起启动时，若 Core 已断开，先登记 `resumeOnRestart` 再请求 `restartCore`；其他情况才直接走 `setRunning`。底座热键也调用该动作，但品牌桌面壳不挂载此热键管理器。首页连接球另走自己的检查；[断核重启测试](../../test/providers/action_test.dart)使用替身，不能证明全部品牌门禁或端口已绑定。

首页先检查认证、到期与套餐拒绝状态，再从可见入口递归查找非内置候选，可经过隐藏子组，不测试连通性。首页的 [confirmConnectProfile](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart) 固定按 `initializing: false` 预检，返回后再查会话和首页状态；Flutter 发起监听前另经 [confirmProfileStart](../../lib/xboard/services/profile_start_guard.dart) 复核会话、归属、已知阻断及 Profile。正常启动要求 Core 已连接，且 `profileApplied(id)` 确认当前 Profile 的 `SetupState` 与应用时一致；它不比较全部设置。即使模式已改，前者仍可能为真而 `inputsApplied()` 为假，需另查补排应用。初始化分支允许并行应用。见[启动实现](../../lib/providers/actions/setup.dart)和[状态差异断言](../../test/providers/setup_action_test.dart)。桌面进入排除 Wi-Fi 先撤销代理许可，恢复须当轮校验和监听应答，拒绝时停旧监听，无应答不能当作停妥。`handleStartListener` 回执不保证端口已绑定。Android 无 Flutter 快启不经过该 Dart 校验。见[启动守卫](../../test/xboard/services/profile_start_guard_test.dart)和[启停回归](../../test/providers/setup_action_test.dart)。

Android `startListener` 先发 Core 命令（无应答可继续，明确错误则中断），再请求服务；通道 false/null 表示拒绝，true 仅表示已请求启动。[Android stopListener](../../lib/core/lib.dart) 先请求停服务，[ServicePlugin.stop](../../android/app/src/main/kotlin/com/follow/clash/plugins/ServicePlugin.kt) 发出 `requestStop()` 即回 true，不等状态机完成。随后向 Core 发停止命令，可忽略该命令无应答。服务通道返回 false 或空且 Core 命令成功或无应答时才报 `service_refused`；底座按无应答处理，不回滚停止意图，仍属当前请求才清流量并抛错。设备验证须区分正常 stop、完整退出/代理与 TUN 清理（UB-GAP-25），以及 Android 通知权限拒绝的真实回调与测试替身（UB-GAP-26）。

**点击与返回边界**：[连接球 `_handleTap`](../../lib/xboard/shell/tabs/home/xb_connect_orb.dart)按当前运行意图确定方向，只有启动才做首页预检；异步返回后检查动作代次及是否仍需启动。800 ms 防连点期间，若预检中被外部启动，仍允许点击停止。仅启动且 `initProvider` 为假时传 `initialize: true`；`setRunning` 返回 false 转为 `XbConnectionRejected`，true 仍可能是请求被取代、暂停或待补排应用。监听前的守卫最多等 5 秒；当前停止请求遇普通异常回滚运行意图，无应答则不回滚，清流量后报错。对照[停止负控](../../test/xboard/shell/tabs/xb_connection_target_test.dart)。SAFE_MODE 当前正式入口未设置，Android 启动守卫降级另核对[自动同步门禁](../../test/xboard/services/subscription_triggers_test.dart)和[配置应用边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。

- **归类／要求**：自有展示+复用执行。用户要求：跟随上游按需连接/自动恢复；连接失败正确处理。维护约束：点击门禁和实际操作使用同一个最新目标，不依据旧帧认证。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：[lib/providers/actions/setup.dart · setRunning/syncSuspend](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)管理请求世代、运行意图、监听器和失败回滚；[lib/providers/state/proxies.dart · isStart](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/state/proxies.dart)并不是系统VPN已确认的证明。
- **当前品牌实现**：[nextStartTarget/setStatus](../../lib/xboard/shell/adapters/xb_connect_adapter.dart)固定目标；[_checkConnectBlock](../../lib/xboard/shell/tabs/home/home_tab.dart)点击时读认证；[lib/xboard/shell/tabs/home/xb_connect_orb.dart](../../lib/xboard/shell/tabs/home/xb_connect_orb.dart)区分准备/连接/未连接/已连接/暂停。5 秒上限仅指启动守卫，不含首页预检、VPN 选项及监听命令。已有运行服务即使关闭 autoRun 也可接管，摘要命中仍验守卫。
- **依赖／平台／接缝**：输入为F01就绪、F05认证门禁和F06已选Profile；执行使用底座SetupAction，结果通知F04/F11，联查F09/F13配置。S01/S03是既有接入及复用定位。Android Service/VPN、桌面Core/Helper/代理路径见P矩阵。
- **回归入口与必测分支**：未重绘的登录/退出、连续点击、真实stop失败/无响应、暂停后点停止、自动恢复。[test/xboard/shell/tabs/xb_connection_target_test.dart](../../test/xboard/shell/tabs/xb_connection_target_test.dart)、[test/xboard/shell/tabs/xb_connection_failure_test.dart](../../test/xboard/shell/tabs/xb_connection_failure_test.dart)、[test/xboard/shell/tabs/xb_paused_connection_test.dart](../../test/xboard/shell/tabs/xb_paused_connection_test.dart)、[test/providers/setup_action_test.dart](../../test/providers/setup_action_test.dart)。
- **限制／状态**：Android 启动降级时，冷恢复会话跳过首次自动同步、离线延迟登录补发及回前台同步，不取消同会话已有的失败重试。资料刷新、交互登录、节点手动刷新及支付后同步见 [F06](#f06) 和 UB-GAP-16；非首页入口见 UB-GAP-14；运行意图为false不能等同原生停止完成；保留上游无响应时的安全语义，不强行回显暂停。设备结果仍按UB-GAP-01。

<a id="f09"></a>
### F09 智能／全局模式及入口一致性

品牌首页问号在手机和桌面都打开[居中模式说明](../../lib/xboard/shell/tabs/home/mode_info_dialog.dart)。智能使用豆绿分流图标和「日常推荐」，全局使用雾蓝汇流图标；「知道了」保留品牌渐变，只关闭弹窗，不切换模式。

**切换时序**：[模式控件](../../lib/xboard/shell/tabs/home/xb_mode_segment.dart)点击即调用 `setMode`，游客仅半透明，异常 direct 不高亮并提示；滑块过渡 240 ms，禁用动画时立即定位。[CoreManager](../../lib/manager/core_manager.dart)监听 `updateParamsProvider` 变化，经 `updateConfigDebounce` 使用[默认 600 ms](../../lib/common/function.dart)防抖。若同时需要 TUN 授权，`requestAdmin` 取得新授权后可能改走内核重启，而非直接热更新。工作区新增的 1 秒只约束 F11 首页自动探测，不延迟选模式、改分组或手动重试。分验[控件反向切换](../../test/xboard/shell/tabs/xb_mode_segment_test.dart)及[探测时序](../../test/xboard/shell/tabs/exit_ip_lifecycle_test.dart)。

- **归类／要求**：自有规则+复用模式执行。用户要求：品牌仅智能(rule)/全局(global)，隐藏直连，旧direct归一rule；保留底座三态枚举，不新增第三个品牌模式。 决定出处：REQ-MODE（见文末）。
- **原版0.9.2**：[lib/providers/actions/setup.dart · changeMode](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)修改PatchClashConfig并切GLOBAL组；[lib/common/tray.dart · mode menu](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/tray.dart)及hotkey入口原版支持三态。
- **当前品牌实现**：[lib/xboard/config/xb_mode_policy.dart](../../lib/xboard/config/xb_mode_policy.dart)用于载入、写入归一及托盘菜单。旧对照在创建默认配置时也调用归一；现 [Provider 构造](../../lib/providers/config.dart)直接用 `PatchClashConfig` 的 `Mode.rule` 默认值。若上游改默认模式，须复核无配置启动，不能只测旧 direct 恢复；[lib/xboard/shell/adapters/xb_mode_adapter.dart](../../lib/xboard/shell/adapters/xb_mode_adapter.dart)展示和纠偏。“只改模式”限归一函数；恢复写入还会规范控制器密钥，setter 拒绝无效端口并保留旧值，启动 override 不走该 setter。
- **依赖／平台／接缝**：直接写入底座PatchClashConfig/SetupAction；旧值由F20配置恢复进入，变化影响F10分组、F11检测及F13配置应用，联查F08展示。S04是已登记模式接缝。桌面托盘/快捷键与四平台配置恢复/首页都需一致；Android磁贴不是模式切换入口。
- **回归入口与必测分支**：旧direct、托盘菜单切换、品牌桌面不挂载热键管理器、快速切换与GLOBAL联动、非品牌保持三态。[test/xboard/config/xb_mode_policy_test.dart](../../test/xboard/config/xb_mode_policy_test.dart)、[test/xboard/config/xb_mode_hotkeys_test.dart](../../test/xboard/config/xb_mode_hotkeys_test.dart)、[test/xboard/shell/adapters/xb_mode_adapter_test.dart](../../test/xboard/shell/adapters/xb_mode_adapter_test.dart)。
- **限制／状态**：`changeMode` 先更新配置并在全局模式选择 GLOBAL，`updateConfig` 热更新由 [Core](../../core/config.go) 执行 `tunnel.SetMode`，模式值变化时标为 `routeMoved`；同一热更新若还改变 IPv6，则后续 `routeReset` 优先，即使模式没变也可推进路由状态。失败不自动回滚模式高亮；热更新不等于完整 Profile 应用。Android 无 Flutter 引擎的快捷启动另读已存 `SetupParams` 和运行配置文件；参数有 `selectedMap`、`options` 而没有独立 mode，热更本身不重写该文件。测切换模式后不做完整应用即结束进程，再快启并核对实际模式。F11／UB-GAP-02记录严格配置完成关联未实现，不把模式高亮当生效确认。

<a id="f10"></a>
### F10 节点列表与当前选择

**从手选到确认**：分开记录组内意向、`now`、可见候选和回滚基准。手选 B 后 `now` 仍为 A 时，普通 selector 的 `getCurrentSelectedName` 可取 B；计算组可优先取回读 A。开超时过滤后，若 A 是负延迟而 B 合法，列表未必仍显示 A，不能断言实际出口永远可见。对照 [选择动作](../../lib/providers/actions/proxies.dart)、[解析优先级](../../lib/models/common.dart) 和 [过滤](../../lib/common/compute.dart)。

**保留名与徽标**：仅在生成选择组的路径中，若静态节点占用 `GLOBAL`，`globalRuntimeNames` 在运行配置改用 `GLOBAL (全局)`，必要时追加 `·2` 等序号，并同步修改组成员、默认选择、空组回退和拨号代理引用，不改订阅原件。组装时没有同步改写 `rules` 的目标名；“规则文本保留”不保证同名目标仍指原节点。另测 `MATCH,GLOBAL`、新组手选另一节点、切回智能后的规则命中和实际出口，不能仅测 `MATCH,manual`。已存在同名组则先退出。[实际节点列表](../../lib/xboard/shell/tabs/nodes/xb_node_group.dart)按名称包含“专线”“客户端”或“专享”显示徽标；[套餐预览](../../lib/xboard/widgets/xb_plan_nodes_dialog.dart)读 `officialOnly`。二者不是同一数据源，徽标不决定路由。

**自动组范围**：[品牌策略](../../lib/xboard/config/xb_global_policy.dart)仅覆盖当前品牌索引匹配、无脚本、走 `profileBase` 的普通订阅。[Go 合并](../../core/xboard_global.go)保留自带 GLOBAL；自动组按静态代理原顺序剔除特殊出口及可识别的信息项，保留有效手选，否则取首个真实代理，无代理时使用 REJECT。智能模式沿规则组解析，缺回读仍可能展示候选，不能作为实际确认。核对[模板](../../test/xboard/config/xb_global_policy_test.dart)和[真实 Core 用例](../../core/xboard_global_test.go)。

**分组与回读**：[节点页](../../lib/xboard/shell/tabs/nodes/nodes_tab.dart)以 `canUseNodes` 核对实时会话和已确认归属，含手工配置。智能隐藏 GLOBAL；全局把 GLOBAL 置顶，其他组仍列出但[禁止切入](../../lib/xboard/shell/adapters/xb_group_tabs.dart)，缺 GLOBAL 不借其他组展示。切回智能优先恢复仍可见的浏览组。[节点行](../../lib/xboard/shell/tabs/nodes/xb_node_group.dart)可先高亮意向，对勾看组内回读；当前线路在智能模式定位可见跳，遇 Relay/LoadBalance 可保留之前的可见父跳；全局只查有效且可显示的首跳。下游组缺失回读或成环时，首跳仍可能有标记，而运行中首页下钻到叶子的结果为空。`selectNode` 经[底座选择动作](../../lib/providers/actions/proxies.dart)先写意向，防抖后派发并快速回读；请求检查组内最新序号、选择代次、Profile ID 和 Core 对象身份；100 ms 快速回读防抖期间仅切模式或同对象断连，不等于上述归属一定失效。无异常但 `changed=false` 仍可能推进后续回滚基准。选点抛错或返回非空消息才按有效性和选择匹配回滚。仍有效且 `changed=true` 时，清连接失败也会 `markPicked`，不撤回选择；未变则跳过这两步。见[选择失败与过期回读](../../test/providers/proxies_action_test.dart)。

`_verifiedNodeDelays` 是容器内存态，冷启不从磁盘重建旧手测样本。覆盖安装后的冷启动与保留容器的断核、换网分验。节点行用 `nodeSample` 按实际叶子和测试 URL 读取 `_verifiedNodeDelays`，`23d710c5` 和 A62/B63 都会标出旧世代样本作为参考，不代表新出口。没有对应手动样本时，仅世代 0 回退到底座共享延迟表；只有用户再次测速才逐项替换手动记录，首页自动测速不覆盖。认证状态或 Profile ID 变化清除展示记录。分组目标/重试与在途显示联查 F12、UB-GAP-22/27。

**补充边界**：撤回“选中超时节点会被过滤”的旧推断。`computeHideTimeout` 保留 `getCurrentSelectedName` 的解析结果、子分组及不可测类型。selector 有效选择意向 B 可优先于 Core 的 `now=A`，此时负延迟的 A 仍可能被滤。复验 A/B 交错时的实际勾选、首页回读和失败回滚。普通过滤项只保留 null 或正延迟，0 和负值均可被滤；结果为空时恢复本次输入列表（可已受搜索限制）。首页断开预览回退首个真实节点时，该回退项可能不在过滤结果中，仍需真实provider验证。v0.8.93没有该字段；品牌默认false，当前品牌界面未找到直接写入口；完整恢复含true的配置（包括原版0.9.1及以后备份）、手工修改或随后保存的配置都可能保留它，不限定备份必须由原版直接生成，不能归因于0.8.93普通迁移。过滤依据为delaysAtLastTestBatchProvider快照：初始化/重建、`sortNum` 变化（底座 `delayTest` / `delayTestGroups` 收尾，品牌逐项 `fixedProxyDelayTest` 不递增，故不能假定品牌整组完成即重滤）或延迟表清空会更新，不是每个单节点结果即时重滤。见UB-GAP-04。

- **归类／要求**：自有页面+复用分组/选择。全局保留隐藏 GLOBAL；自有静态订阅按 F06/F09 生成独立选择组，不沿用内建组的 DIRECT 首选。维护约束：乐观选择失败回滚，首页/节点页对当前分组与叶子节点一致。 决定出处：REQ-OTHER（原版全局分组行为复用；具体决定日期待确认）。
- **原版0.9.2**：[lib/providers/state/proxies.dart · currentGroupsState/proxiesTabState](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/state/proxies.dart)对rule/global/direct采用不同分组过滤；[lib/providers/actions/proxies.dart · changeProxyDebounce](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/proxies.dart)处理选择及回滚。
- **当前品牌实现**：[xb_nodes_adapter.dart](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart)中nodesView消费过滤后的proxiesTabState；currentSelection另读原始groupsProvider和selectedMap下钻叶子。两者的数据来源不能合称同一个provider；`_resolveSelection` 在全局模式缺 GLOBAL 时不再沿用旧版首组回退；智能模式找不到可见非 GLOBAL 组时仍可能用原始首组。该回退不代表连接入口一定放行。自有订阅的自动空组 REJECT 不算可用线路；手工组如实显示。`isStartProvider` 为真（运行计时存在，含暂停）时 GLOBAL 缺少有效回读不以候选替代；运行计时为空时才允许预览。A62/B63 已包含此规则，主线 `29ac7572` 才将分组显示置顶。
- **依赖／平台／接缝**：输入为F06生成的Profile/底座groups、F09模式和选择状态；结果被首页及F12测速使用，选择变化也触发F11。S03的FA-proxiestabstate等仅为复用锚点，不是新增接缝。四平台同provider链，桌面/手机交互另验。
- **回归入口与必测分支**：rule→global→rule、hidden组、未手选GLOBAL、选择失败、旧分组残留。[分组切换](../../test/xboard/shell/tabs/nodes_mode_transition_test.dart)、[首页与叶子](../../test/xboard/shell/adapters/xb_nodes_selection_test.dart)、[迟到失败、重叠选择和 Profile A→B→A](../../test/xboard/shell/adapters/proxy_selection_owner_validation_test.dart)。
- **限制／状态**：U03：共享filterGroupsState仍读取hideTimeoutProxies；明确列为已知间接影响，不把当前实现当用户希望保留的行为。

<a id="f11"></a>
### F11 出口IP探测、调度与显示

[RouteTracker](../../lib/providers/route_state.dart) 的字段变化不是一律触发。品牌路由监听只比较 `coreEpoch`、`hostEpoch`、`routeVersion`，单独变化的 `picks` 不会经这条监听刷新；`selectedMap`、模式、端口、暂停和已验证网络世代另有监听。

- **归类／要求**：自有探测+复用网络/路由通知。首页保留原七个 JSON 来源和 Cloudflare trace，按用户要求移除 ChatGPT，跟随全局证书政策；手动刷新可见检测状态。维护约束：迟到结果不覆盖新轮，保留旧值时必须标注不是新成功。 决定出处：REQ-IP（见文末）。
- **原版0.9.2**：[lib/providers/outbound_ip.dart · OutboundIpProbe](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/outbound_ip.dart)通过Core查询，[lib/providers/routed_probe.dart · RoutedProbe](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/routed_probe.dart)以路由stamp/hits验证缓存；不是品牌 Dio 探测。
- **当前品牌实现**：[lib/xboard/services/exit_ip_probe.dart](../../lib/xboard/services/exit_ip_probe.dart)首页八源并发，每源仅接受 HTTP 200、正文上限 64 KiB，仅接受合法 IPv4/IPv6 和两字母国家码。首个有效 IPv4 立即胜出；先到的 IPv6 暂存，等同一轮其余来源结束或各自 10 秒期限到达，仍无 IPv4 才返回首个有效 IPv6。取消时丢弃暂存结果；[lib/xboard/providers/exit_ip_provider.dart](../../lib/xboard/providers/exit_ip_provider.dart)集中触发、取消及generation隔离；[lib/xboard/shell/tabs/home/xb_ip_card.dart](../../lib/xboard/shell/tabs/home/xb_ip_card.dart)区别首测/手动、上次结果复核及复核失败；首次同步、仅路由版本变化或已验证的网络世代变化可保留旧显示并复核，后续 Core 或宿主世代变化则清旧值。`refresh` 先清客服地址，仅当前轮合格结果可写入；单纯退后台取消探测，不清已有客服地址（见 F17）。
- **依赖／平台／接缝**：F11a 首页八源；F16 更新地区另用原七源，3 秒内首个有效 IP 与国家码即胜出，不按地址族等待，二者不共享状态。修改源/解析/取消策略须联查F16。UA直接依赖[lib/common/constant.dart · browserUa](../../lib/common/constant.dart)，联查F28；F11b=全局路由，F11c=事件调度，F11d=状态展示。直接监听F08运行/暂停、F09模式、F10选择、mixedPort和代理认证，以及底座RouteTracker/appVisible，HTTP使用F14；与F04品牌竞速观察器是并列消费者，不调用其race。S01 HttpOverrides是既有依赖，IP本身没有新增底座接缝。
- **回归入口与必测分支**：首测快于RouteTracker首次同步、迟到版本通知、真实世代变化、同快照、取消/失败/恢复。[test/xboard/services/exit_ip_probe_test.dart](../../test/xboard/services/exit_ip_probe_test.dart)、[test/xboard/shell/tabs/exit_ip_lifecycle_test.dart](../../test/xboard/shell/tabs/exit_ip_lifecycle_test.dart)、[test/xboard/shell/tabs/xb_ip_card_test.dart](../../test/xboard/shell/tabs/xb_ip_card_test.dart)。
- **限制／状态**：UB-GAP-02：期间没有前台强制刷新的同一存活 `XbExitIpNotifier` 从最后一次模式变化起等 1 秒，与最后一次自动通知的 300 ms 合并窗口取较晚者。切换后 600 ms 收到路由变化，999 ms 仍不发，1000 ms 才发；连切重新计时。可见条件为 `shown && screensSeen`，inactive 可仍属 shown；隐藏时取消探测但不重置模式计时。覆盖底座默认防抖，不代表配置完成，保留路由复核。[手动刷新](../../lib/xboard/shell/adapters/xb_network_adapter.dart)在前台取消等待、保留上次结果并立即探测，卡片加载中禁点。后台取消在途，恢复时仅待刷新才补查；无变化的成功结果不按固定时限重测。#144/#146 含显示修复；[A62/B63](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/release-a62-b63.md)已有九源，但首页只要求非空地址与两字母国家码，先到即取。1 秒等待、地址格式校验和 IPv4 优先是后续工作区改动，真机复验未关闭。

<a id="f12"></a>
### F12 节点测速与首页延迟

**在途证据边界**：工作区只加强了[单点夹具](../../test/xboard/shell/adapters/group_delay_production_boundary_test.dart)的断言，未改生产测速逻辑。夹具直接调用 `testNode`，核对旧值 124 → 31 ms、在途隐藏并转圈、回执 120 → 30 ms。`single-null` 是没有旧值；`single-no-reply` 则有旧值但本轮没有回执，结束后显示超时。首页和节点行仅显示时[正值整数除以 4](../../lib/xboard/util/format.dart)，原始 1–3 ms 显示 0 ms 仍是成功，选优、临界复测和颜色均看原始值。

**分层并发**：品牌整组池上限 10，整组中的每个节点和手动单点均经 `fixedProxyDelayTest`；[底座动作](../../lib/providers/actions/proxies.dart)使用 [32 个并发位](../../lib/common/constant.dart)，[Go](../../core/delay.go)有 50 个槽位；各层共享范围不同，不可相加。首页 `_measureHome` 直接调用 `core.testDelay`，不经过上述 10/32 两层 Dart 队列，默认串行最多三轮。一次测量先取定叶子和 URL；[首页测量代次](../../lib/xboard/providers/home_latency_provider.dart)的选路监听绑定叶名，不直接绑定 URL。同叶仅改 URL 时，另验是否有其他失效事件挡住旧结果。Go 等槽未获位返回 nil，目标不存在或普通失败为 -2，超时为 -1，不能从展示值反推已经探测。

**整组冷却**：[XbGroupDelayAction](../../lib/xboard/shell/tabs/nodes/xb_group_delay_action.dart) 按原始组名记录在途进度，60 秒冷却跨组、跨页面共享。已验证换网会停止旧批次重试和补位；若 Core 持续连接且会话和 Profile 仍有效，即使没有节点完成，收尾也开始冷却；整组动作抛错但收尾时仍属有效批次，同样开始冷却。Core 断开则取消，不启动本轮冷却，快速重连也不续跑旧队列。已发原生请求未必立即停止。对照[整组重试](../../test/xboard/shell/adapters/group_delay_retry_test.dart)和[生产动作边界](../../test/xboard/shell/adapters/group_delay_production_boundary_test.dart)。

**单节点在途与失效**：节点行经 `nodeTesting` 同时查看底座 pending 集合与目标 phase；不能用旧延迟是否为 0 代替在途标记。确认路由世代变化后，节点与首页重新判断有效延迟；旧对照 `23d710c5` 的单点入口只发一次，A62/B63 在当轮仍有效时仅对 -1 或临界正值重测一次，`null` 与 -2 不追加单点请求；当轮仍有效时 `null` 以 -1 写入展示记录，不能由超时文案反推网络已探测。整组冷却与单点独立。UB-GAP-21 的受控接线与真实网络验收分开。

**空 URL 的两种键**：固定 URL 指 Dart 侧本轮选定的请求键。若该值为空，[Go](../../core/delay.go) 回退当前测试 URL 并在回执中带回它；品牌手动样本仍可用空键，底座共享表使用回执 URL。分别观察两个表，不由一个表未命中推断未测速。

**不同组能否并行**：[整组动作](../../lib/xboard/shell/tabs/nodes/xb_group_delay_action.dart) 按组名防重。首组结束前，若尚无共享冷却，可以切到另一组发起测速。每个有效收尾都重新开始共享 60 秒窗口；会话变化使在途任务失效，不主动清掉已有冷却。

**目标与预算**：单点在开始时、整组在每个成员获得品牌池槽时固定实际叶子和有效 URL，重试不随嵌套组改选漂移。同一轮整组或适配器跨组 `refresh` 中，别名与直接节点仅在这两项都相同时共用最多三次尝试，转圈和进度仍按列表成员计。单点和整组都以回执正期限的 95% 为临界，缺失或非正期限按 15000 ms；14249 ms 不触发、14250 ms 触发，末次慢成功保留实测值。固定探测期间 [Go 钩子](../../core/hooks.go)抑制同目标、同 URL 无归属的延迟事件，底座仅在请求仍有效时发布本次回执。单点、整组均要核对 Core、容器、Profile、网络世代及实时 SDK 会话；离页本身不取消整组，断核或切 Profile 后即使切回也不续跑。这里的 Profile 切换指 ID 改变；同 ID 覆盖订阅并不直接按内容摘要隔离样本。保持会话、网络及 Core 不变，替换同名同 URL 的服务器并延迟旧结果，分查列表回填、历史标记与实际出口。对照[共享预算与失效负控](../../test/xboard/shell/adapters/group_delay_production_boundary_test.dart)。

**首页补测**：[首页](../../lib/xboard/shell/tabs/home/home_tab.dart)可见、已登录且连接未暂停、归属和目标可用、本轮尚未尝试时补测。Core 未连接或节点读取处于 `loading`、`refreshQueued` 时不派发，在途测量失效。无应答和 `empty_result` 继续下一轮；其他测速异常提前结束，即使前轮已有正值，也不发布本次共享结果，有效轮首页置空。这里检查 Core 连接状态，不等于 F10 的对象身份校验。正常完成只把最低正值（没有则 -1）写回共享延迟表，首页无正值显示空，已尝试失败不因重绘反复补测。只有同目标和同 URL 无手动记录时才登记节点行进度。首页以叶名再次解析时可能用设置 URL，列表可用父组 URL；结果按两者分键，但 `xbMeasuringNodesProvider` 只按名称判忙。同叶异址补测仍可能遮住列表旧值并拦截点击，须分别复验数据保留和界面表现。选择次组不直接替换首页线路的延迟；真实改路或回滚另判失效。切换订阅刷新状态不等于请求整组测速。

- **归类／要求**：自有调度+复用Core探测。维护约束：不同组/节点及批次结果不串用；无结果、检测中、超时分开显示。保留品牌并发与首页当前叶子测量，不自动照搬原版整组策略。
- **原版0.9.2**：[lib/providers/actions/proxies.dart · ProxiesAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/proxies.dart)和[lib/core/controller.dart · getDelay](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/core/controller.dart)提供代理测试入口；上游UI状态不是品牌延迟缓存。
- **当前品牌实现**：[measureCurrentNodeBest](../../lib/xboard/shell/adapters/xb_nodes_adapter.dart)与[providers/home_latency_provider.dart](../../lib/xboard/providers/home_latency_provider.dart)处理首页独立测量状态/generation，监听运行、暂停、认证、Profile和模式重置；同名home目录文件仅为兼容export。底座执行请求，首页延迟不直接复用节点页历史表。
- **依赖／平台／接缝**：输入为 F10 组/叶子和测试 URL，按上方两条路径派发；品牌每次探测固定 15 秒，Go [等槽和网络探测](../../core/delay.go)各有独立预算，传输保护为 35 秒；单点临界值 14250 ms，整组临界复测和失败重试共用三次预算。F06/F09改变测试目标；不依赖IP探测结果。S03复用锚点。Android/桌面访问同Core接口，跨网络实际延迟另测；不能用UI主题测试当网络测试。
- **回归入口与必测分支**：切组/节点后的迟到值、超时重试、退出页面、测量期间配置变化。[test/xboard/shell/adapters/xb_nodes_latency_lifecycle_test.dart](../../test/xboard/shell/adapters/xb_nodes_latency_lifecycle_test.dart)、[test/xboard/shell/tabs/measuring_nodes_test.dart](../../test/xboard/shell/tabs/measuring_nodes_test.dart)。
- **限制／状态**：网络抖动不是代码回归自动通过的证明；显示单位/空值以Docs/CONTRACTS为准。

<a id="f13"></a>
### F13 系统代理、TUN、DNS、IPv6与Geo更新

**系统代理与资源**：[代理状态](../../lib/providers/state/proxies.dart)仅在 PAC 模式传脚本，运行意图还取决于未暂停及恢复许可。实测须区分手动代理、PAC 和 TUN。[自动资源更新](../../lib/providers/actions/resources.dart)先处理图标和脚本；遍历规则提供者时逐项检查 Core，未连接即停止这一循环，不代表此前下载被撤回。

桌面[系统代理队列](../../lib/common/proxy.dart)只发布最新意图的启用／关闭结果，重试须与当前目标及失败回执匹配。macOS 未指定 TUN DNS 模式时使用 `native`。旧 `autoSetSystemDns=false` 不是新版禁止修改 DNS 的保证；[旧记录恢复](../../lib/common/system_dns.dart)在写入返回 false 时仍清记录，抛异常则中断清理。见[受控拒绝测试](../../test/common/system_dns_test.dart)，实机必须核对恢复前后系统值。

**源码补充**：首页系统代理/TUN开关位于双栏布局，条件是内容宽度达到840逻辑像素，不以OS判断；Android宽屏也可能显示。属于既有布局行为，不认定0.9.2新增回归；Android上的实际效果与是否保留待验证/决定。Geo事件归属见UB-GAP-10。

**接管与 Android VPN**：宽屏 Android 出现 TUN 控件不等于授权路径相同。[requestAdmin](../../lib/providers/actions/setup.dart) 真正请求授权且返回 `AuthorizeCode.error` 时会关闭该 TUN 配置并提示；与 Android 系统 VPN 的授权、原生快捷启动分验。

**资源更新入口**：`ResourcesAction.autoUpdate` 先检查 `geoAutoUpdate` 且防并发，再按 `geoUpdateInterval` 更新远程图标、脚本和规则提供者，不包含 Geo。资源页手动“全部更新”调用 `updateAll`，包含 `GeoResource` 各项，不以自动开关为前提。[Core](../../core/geo.go)按库拒绝重复手动请求，受理后异步下载；`onGeoUpdate` 仅在结束、未跳过且无错误时标记路由变化。受理不等于下载成功，联查 UB-GAP-10。

**自动 Geo**：[完整配置与热更新](../../core/config.go)分别调用 `reconcileGeoUpdater`、`syncGeoUpdater`；热更新仅在开关或间隔改变时重新注册或停止。锁定的 `core/Clash.Meta/component/updater/update_geo.go` 中，`getUpdateTime` 取 GeoIP、MMDB、ASN、GeoSite 顺序里首个可读文件的修改时间，过期可立即更新；非正间隔、取不到时间或首次过期更新失败不会进入该轮定时循环。只更新启用的库，GeoIP 与 MMDB 按模式二选一。核对[注册、停止和同库并发测试](../../core/config_test.go)，另验实际文件时间和内容。

**DNS 生效顺序**：[完整配置](../../lib/common/task.dart)发现订阅 DNS 缺失或未启用时先补启用、fake-ip 及默认双 DoH，再合入显式覆盖，再应用模块网络设置；其后 `appendSystemDns` 可补入缺失的 `system://`，安全模式最后清空 `dns.listen`。DNS 启用时，内核完整构建解析器取顶层 IPv6 与 `dns.ipv6` 的交集；[热更新](../../core/config.go)改变顶层开关并不在该分支重建解析器。分别对照两个 DNS 值、顶层关转开、热更与全量应用后的 AAAA 解析。此项与首页优先展示 IPv4 无关。

**新装/升级差异**：[旧根配置迁移](../../lib/models/config.dart)只将非空 `appSettingProps.testUrl` 补到缺 `test-url` 的 `patchClashConfig`。随后仅当旧补丁配置缺 `general-override-keys` 时，`_withLegacyGeneralOverrideKeys` 补回 unifiedDelay、tcpConcurrent、ipv6、geodataLoader；已有 `test-url` 非 null 且不同于默认值时也补其覆盖键（包括空串）。新默认集合为空，品牌首次设置补 IPv6。实际下发还受 Profile YAML 与内核默认影响；生产模板内容待核实。详见[配置应用边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#配置应用的返回去抖与迁移边界)。


- **归类／要求**：复用执行+自有首次默认，Geo 复用上游。用户要求：使用新版原有配置与执行入口，保留品牌首次IPv6默认策略（不表示品牌设置页布局等同原版）；维护约束：用户后续选择不被启动覆盖，开关显示不能替代系统状态。 决定出处：REQ-SETTINGS / REQ-IPV6（见文末）。
- **原版0.9.2**：[lib/models/clash_config.dart · PatchClashConfig/toUpdateParams](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/clash_config.dart)的ipv6默认false，覆盖键决定传给内核哪些值；[lib/providers/actions/setup.dart · updateConfig](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/setup.dart)与系统/Helper应用设置。
- **当前品牌实现**：[Bootstrap](../../lib/bootstrap.dart)在建容器前经[品牌默认值](../../lib/xboard/config/xb_brand_defaults.dart)进入[首次配置迁移](../../lib/xboard/config/xb_tls_defaults.dart)。仅 F14 首次初始化待办成立且历史 IPv6 完成标记不为 true 时，合并 `ipv6: true` 与 `GeneralOverrideKey.ipv6`；保存并回读两项后才写入、回读完成标记，再清待办。失败中止，重启从磁盘判断；已有配置无待办时，即使缺标记也保留原选择。核对[首次与旧值](../../test/xboard/seam7_default_ipv6_test.dart)、[写入失败负控](../../test/xboard/config/xb_tls_defaults_test.dart)。双栏首页通过[接管适配器](../../lib/xboard/shell/adapters/xb_takeover_adapter.dart)写 `networkSettingProvider.systemProxy` 和 `patchClashConfigProvider.tun.enable`，系统执行另验。
- **版本边界**：原版[0.9.2](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/core.dart)与 `23d710c5` 的 `geoAutoUpdate` 默认均为 false；上游 `1b2ea11e` 改为 true，现 [PatchClashConfig](../../lib/models/clash_config.dart) 与 [UpdateParams](../../lib/models/core.dart) 默认均开启，间隔仍为 24 小时。缺键用默认值，显式 false 和自定义间隔须保留。A62/B63 仍在容器就绪后按标记设置 IPv6，另有 VPN 连接后七天一次的四库请求。当前工作区已前移 IPv6 初始化，移除额外 Geo 调度、同类型事件等待器和成功时间戳读写；F23 资源页仍可手动更新。
- **依赖／平台／接缝**：F13a=设置/系统执行，F13b=Core 自动更新与资源页手动更新；输入为初始化和已保存设置，联查F14网络/证书。S01/S05是既有身份/初始化边界，不为 Geo 增加新接缝。Android系统VPN授权与桌面代理/Helper权限不同，各OS系统状态另验。
- **回归入口与必测分支**：新安装/旧配置/覆盖键缺失、手动关闭后重开、权限拒绝、设置失败、断开清理。[配置迁移](../../test/xboard/config/xb_v092_config_migration_test.dart)、[监听与恢复](../../test/providers/setup_action_test.dart)、[系统代理队列](../../test/common/proxy_test.dart)、[代理回执与重试](../../test/xboard/shell/tabs/xb_proxy_feedback_test.dart)、[Geo 资源动作](../../test/providers/geo_resource_action_test.dart)。另验显式关闭、默认开启、间隔变更、手动更新与真实下载；系统状态按 P 矩阵实测。
- **限制／状态**：这里的“默认”是品牌首次配置和原版字段默认分别记录，不声称所有实际订阅或所有设备IPv6均已生效。

<a id="f14"></a>
### F14 TLS及HTTP代理政策

[宿主 Dart 代理回调](../../lib/common/http.dart)仅对 host 等于 `127.0.0.1` 的地址直接放行，其他地址按运行计时、暂停、混合端口与认证选路，不直接读取桌面 `proxyResumePermitProvider`。解除暂停到系统代理恢复获准之间，Dart 请求与系统设置可能处于不同状态；[回调测试](../../test/xboard/services/global_http_proxy_policy_test.dart)不证明真实 HTTPS 出口。

- **归类／要求**：自有业务政策+复用宿主。用户要求：品牌首次默认关闭校验TLS；Xboard业务通道忽略证书并继承代理；IP按全局；第三方组件维持现状。 决定出处：REQ-NET（见文末）。
- **原版0.9.2**：[lib/models/config.dart · AppSettingProps.checkCertificate](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/config.dart)默认true；[lib/common/http.dart · FlClashHttpOverrides](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/http.dart)决定Dart宿主网络；内核节点协议不是同一通道。
- **当前品牌实现**：[xbMigrateWithInitialTlsDefault](../../lib/xboard/config/xb_tls_defaults.dart)在新旧配置键均不存在时先持久化 pending 标记，再保存 `checkCertificate=false` 并读回。已有任一配置键且没有 pending 才跳过覆盖；有 pending 时即使已生成配置也继续未完成的初始化；[XboardReleaseHttp](../../lib/xboard/services/xboard_release_dio.dart)集中业务独立放行并关闭持久连接；IP 继承宿主。宿主开关也经 [Core 选项](../../lib/providers/state/system.dart) 传给内核相应下载；[显式 CA 负控](../../core/certificate_test.go)中传入 `ZeroTrust` 的下载仍拒绝不受信证书。Android 旧持久化顶层字段只补嵌套选项缺项，显式 false 优先，见[协议对照](../../core/legacy_setup_validation_test.go)。暂停时应用选择 DIRECT 不能证明系统实际出口直连。支付渠道图标直接用宿主 HttpClient，证书失败可只显示占位，须和 SDK 付款请求分验。
- **依赖／平台／接缝**：F14a=首次全局默认，F14b=Xboard业务，F14c=IP，F14d=第三方/节点。初始化接入F01；下游为F02/F03/F06/F11/F16/F18等HTTP消费者。S01既有bootstrap/HttpOverrides接缝；各平台原生浏览器/客服不保证跟随Dart。[模块](../../lib/xboard/xboard_module.dart)向 SDK 注入 `sdkHttpConfig`；实际禁用持久连接分别在 [SDK `_initializeDio`](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/http_service.dart) 和客户端 `buildReleasedIsolatedDio`。SDK 显式 SOCKS5 装配成功才绕过宿主 HTTP 代理，失败重建客户端继承宿主；品牌默认未指定 SOCKS5。F11/F16 地址探测每轮新建并关闭客户端，均随宿主证书开关，不套用安装包下载策略。
- **回归入口与必测分支**：首次写失败重入、已有配置/损坏配置、连接/断开后同HTTPS不复用旧代理隧道、探针TLS。[test/xboard/config/xb_tls_defaults_test.dart](../../test/xboard/config/xb_tls_defaults_test.dart)、[test/xboard/services/xb_update_https_routing_test.dart](../../test/xboard/services/xb_update_https_routing_test.dart)、[test/xboard/services/endpoint_probe_tls_test.dart](../../test/xboard/services/endpoint_probe_tls_test.dart)。
- **限制／状态**：证书放行是用户接受的产品政策，不是本轮建议修改的缺陷；范围和风险唯一见SECURITY，不能泛化为所有协议全局放行。

<a id="f15"></a>
### F15 更新检查与24小时时窗

工作区用 `xb_update_recovery_test.dart` 分别验证同一在途检查复用、切换后新检查不等旧请求、旧自动结果晚于新手动成功时不再发第三个 GET，以及 SDK 自身换址成功时不重复读取。

**版本与入口**：[更新服务](../../lib/xboard/services/xb_update_service.dart)用原始 `XB_BUILD_NUMBER`（缺省 0），不使用 Android 原生偏移码。Android 读取进程 ABI，Windows 优先 `PROCESSOR_ARCHITEW6432`，缺失再读 `PROCESSOR_ARCHITECTURE`。免登录检查，恢复前台和有效 VPN 触发共用进程内时钟，从成功完成起算，恰满 24 小时可再查，无每日定时器。冷启动、手动与下载前复查本身不推进时钟。F02 失败后再入也走非节流检查，即使同进程、同址、未满 24 小时也可能再提示。已有赢家与 SDK 匹配即可读，不要求本次刚完成探测。失败待恢复且无自动检查在途时，将就绪基址与 `failedBase` 比较：相同不循环；若失败在实际读取前，`failedBase` 可为空，首次匹配的地址即可补查。

自动检查、[关于页](../../lib/xboard/pages/xb_about_page.dart)和[我的刷新](../../lib/xboard/shell/tabs/mine/mine_tab.dart)成功无更新时清全局提示，失败保留。有新版时，关于页不排自动提示，仅当前路由直接弹；我的普通刷新发布提示，账号失败重试不附带检查。[首页更新入口](../../lib/xboard/shell/tabs/home/home_tab.dart)直接打开已有清单。关于页缺 SDK 或可恢复失败时登记待查，后续网络验证即使同址也可重试；仍在途或路由被遮挡时错过的通知不保证重放。排队提示展示前重读，与已打开的弹窗分验。

**强更与撤回（D11/G15）**：A62/B63 的遮罩取初始 `force`，系统返回只受忙态限制；应用内复查无更新仍用旧地址，浏览器路径未统一复查。当前工作区的[更新弹窗](../../lib/xboard/widgets/xb_update_dialog.dart)按全局最新 `force`（无值时取弹窗快照）和忙态统一控制遮罩、系统返回与“以后再说”。强更失败可重试，降为普通更新仍须等操作结束才能关闭。此限制仅在弹窗内生效，安装成功交接可按 F16 结束弹窗。

下载、直接浏览器、失败回退、重开和换源在 SDK 可用时复查。成功返回 `data=null` 或版本不高于当前即清提示；复查确认无更新或全局清单从有变无时，撤下尚未交接完成的对应路由，取消可中止的探测或传输。检查失败或无 SDK 可沿用弹窗缓存；其他入口发布非空清单只同步关闭策略，不替换在途线路。下载器最后一次检查取消后进入平台安装分支，不保证还能阻止替换或唤起；浏览器已接单也不可撤销。见[双品牌模拟路由](../../test/xboard/widgets/xb_update_selection_test.dart)与[撤回、迟到 URL 和强更双向切换](../../test/xboard/widgets/xb_update_browser_sources_test.dart)，设备交接另验。

- **归类／要求**：自有调度/面板版本协议。用户要求：保留应用内检查更新，其他平台恢复前台也按24小时规则；维护约束：失败/取消不冒充成功检查，不在API未ready时误报。 决定出处：REQ-UPDATE（见文末）。
- **原版0.9.2**：[lib/common/request.dart · checkForUpdate](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/request.dart)查原版release；[lib/providers/actions/common.dart · autoCheckUpdate/checkUpdateResultHandle](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/common.dart)处理原版版本提示。
- **当前品牌实现**：[XbUpdateService](../../lib/xboard/services/xb_update_service.dart)等待有效API、区分冷启动/手动/成功后24小时，XboardModule通过[xboard_lifecycle_observer.dart](../../lib/xboard/services/xboard_lifecycle_observer.dart)接恢复前台；冷启动检查来自XboardModule的bootstrap异步阶段；F24账号刷新是另一回调/时窗；品牌 bootstrap 门禁阻止上游自动更新混入。每次独立自动检查成功且仍有新版可再次提醒；冷启动与前台共用同一请求时只发布一次结果，复用结果仍可启动节流窗口；「以后再说」只关闭本次。路由遮挡时推迟，同版同强制状态不叠弹，普通重建、下载前复核不新发提醒；见 [Shell 回归](../../test/xboard/shell/xboard_app_shell_test.dart)。线上查询键为 `current`，包括值 0；`currentVersionCode` 只是 Dart 入参。
- **依赖／平台／接缝**：输入为F03有效API、F14网络和版本响应，由F01启动、生命周期与F04有效VPN回调触发；更新信息交给F16。S01的SEAM-bootstrap-update为既有门禁。四平台生命周期不同，手动检查与自动时窗不得错误共用成功时间戳。
- **回归入口与必测分支**：早期resumed、有效API迟到、失败重试、24小时边界、手动检查、跨品牌版本来源。[test/xboard/services/xb_update_service_test.dart](../../test/xboard/services/xb_update_service_test.dart)。
- **限制／状态**：API重新竞速不等于执行版本检查；源码/测试存在不能证明设备每次恢复都会收到相同生命周期事件。

<a id="f16"></a>
### F16 下载、安装交接与退出

**Linux 回退边界（UB-GAP-28）**：安装阶段失败由 Dart 尝试恢复，旧进程退出后的 `exec` 失败由等待器处理。A62/B63 的等待器在 Bash 下可能跳过恢复；`8ed37007` 的 `execfail` 方案仍漏 Bash 5.1。当前等待器在失败返回时直接恢复，在 Dash 退出时走 EXIT，先撤销陷阱再尝试旧镜像。新版已启动再退出 126/127 不回滚。等待器来自**发起更新的版本**，旧版更新到修复版仍使用旧脚本，须再从修复版发起一次更新验证。见[解释器对照](../build-failures/README.md#appimage-exec-recovery)与[#244/#245 复验](../build-failures/README.md#release-244-245)。

**切网与换源**：[更新弹窗](../../lib/xboard/widgets/xb_update_dialog.dart)在传输期间收到不再需要计费授权的网络报告时撤销本轮许可，再切回蜂窝需重新确认。清单重查不接下载取消令牌，返回时另查挂载与中断状态。[下载器](../../lib/xboard/services/xb_apk_downloader.dart)遇容器不符可继续下一源；非首源须仍在前台，本地文件系统异常不靠换镜像恢复。

**点击选源**：“选择线路中…”还可能包含清单重查及等待有效 API 的时间；地区探测和其后的镜像 GET 各有独立的 3 秒预算，不是整个界面共用的上限。更新与浏览器下载入口新建独立地区探测（最多3秒，不改变首页IP）；CN/海外优先，地区组内随机，URL去重并冻结本轮顺序。检测失败回退接口region，仍未知保留后台顺序；之后对候选做有界 Range GET，确认可读的排前，未探通仍作更新备选；探测不证明整个包完整。应用内传输在蜂窝或无法确认非计费网络时先征求同意；传输中断网或转为未获准的计费网络会中断，本次手动重试从头下载，不与单次尝试的有限续传混淆。续传、同源重取及换源检查前台状态，首源传输和最后安装交接不靠前台状态拦截；切后台不等于取消。浏览器交接不等于应用内传输。浏览器只能确认打开请求；其出口由浏览器自身、代理扩展和系统网络配置决定，可能与探测不同；智能分流下探测与应用内下载域名也可能不同出口。具体实现与回归见xb_update_region.dart、xb_update_sources.dart和xb_update_region_test/xb_update_selection_test，实际验收归STATUS。

**重试与交接**：[单源下载](../../lib/xboard/services/xb_update_source_download.dart)仅对合格的中断尝试恢复，同源、无编码转换且有强 ETag 时才可尝试一次 Range，另至多一次从头重取；残片不跨镜像或手动重试。进程内[下载租约](../../lib/xboard/services/xb_update_lease.dart)阻止重复下载，Windows 交互安装器启动后持有到该进程退出，不等于 U05 的全局安装门禁。Android/Windows 成功交接后等待 500 ms，仍挂载才 `Navigator.pop()`。它与撤回时按路由实例移除不同；插入覆盖页后须检查是否误退栈顶，尚未实测。Linux 请求退出，macOS 走浏览器。首次点击和回退浏览器会拦截明确离线；重开或换源没有同一离线预检，查版失败仍可能尝试缓存地址。空列表不调用浏览器。首次唤起失败可顺试后续源；重开或换源复查后，版本号与 URL 集合未变才复用顺序、只试选定源，否则重选。

**Linux 归属（UB-GAP-20）**：A62/B63 下载后只检查 `APPIMAGE` 非空及文件存在，未证明目标归属。当前工作区在暂存前用[独立归属核验](../../lib/xboard/services/xb_appimage_owner.dart)比对 AppRun 标记、当前可执行文件、FD 1023 的只读 FUSE 挂载，以及与本进程共享保活管道的守护进程启动时间、镜像和 `/dev/fuse`。从该进程的可执行文件引用备份；替换前复核原目标和暂存文件，回滚与重启前核对新文件身份，拒绝覆盖被换入的文件。最终检查与重命名并非原子操作。见[交接及换文件负控](../../tool/test/update_handoff_test.dart)，模拟 `/proc` 不替代实包。

Linux 未按安装格式提前阻断下载。DEB/RPM 即使继承 AppRun 变量也须通过同一核验；`APPIMAGE` 缺失或无法证明归属时返回 `installFailed`，界面提示手动安装，不自动打开浏览器。是否提前提示待产品决定。F17 的客服分流不提供替换授权。

- **归类／要求**：自有更新能力+复用退出/安装器。用户要求：保留应用内下载/安装和AppImage自替换；取消安装包SHA256校验；常规退出不加严格握手；Windows 安装器已有的服务与进程归属核验按 P02 保留。 决定出处：REQ-UPDATE（见文末）。
- **原版0.9.2**：[lib/providers/actions/common.dart · checkUpdateResultHandle](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/common.dart)可打开原版发布页；[lib/providers/actions/system.dart · handleExit](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/system.dart)执行正常退出；[windows/packaging/exe/inno_setup.iss · PrepareToInstall/InitializeUninstall](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/windows/packaging/exe/inno_setup.iss)负责安装事件。
- **当前品牌实现**：[lib/xboard/services/xb_apk_downloader.dart](../../lib/xboard/services/xb_apk_downloader.dart)与[lib/xboard/widgets/xb_update_dialog.dart](../../lib/xboard/widgets/xb_update_dialog.dart)分平台交接；[lib/xboard/services/xb_appimage_install.dart](../../lib/xboard/services/xb_appimage_install.dart)/[lib/xboard/services/xb_appimage_restart.dart](../../lib/xboard/services/xb_appimage_restart.dart)处理旧包恢复，触发条件见 P05；Windows `23d710c5` 安装前检查 VC、安装后清理代理；`aa0dd07d` 已改为先捕获代理归属、后置 VC 检查，A62/B63 沿用该顺序。PrepareToInstall停核前记录本品牌监听，卸载Helper、停止进程后由安装器清理已释放的同一代理，不运行旧客户端；文件和图标安装后检测/补装VC，完成页区分就绪、待重启和失败。续传分验：206 区间头不合格可整包重取，区间头合格但落盘长度不符则报错，不保证同源再取。
- **依赖／平台／接缝**：输入为F15更新信息、[独立七源地区探测](../../lib/xboard/services/xb_update_region.dart)（不读 F11 首页八源结果）、F14下载网络、F19身份/临时目录；仅 Linux 下载交接持有 `SystemAction.handleExit` 回调；Windows 仍运行，等待交互安装器接管。Windows 可选数据删除联查F20，成品符号联查F22。S06/S07；严格按P01—P06区分，不能将Win/AppImage退出策略套到Android/macOS。
- **回归入口与必测分支**：取消下载/UAC/安装向导、启动失败/恢复失败、保留备份、旧实例退出、地区优先、组内随机与本轮冻结顺序。[test/xboard/services/xb_apk_downloader_routing_test.dart](../../test/xboard/services/xb_apk_downloader_routing_test.dart)、[tool/test/appimage_restart_test.py](../../tool/test/appimage_restart_test.py)、[tool/test/windows_upstream_installation_test.py](../../tool/test/windows_upstream_installation_test.py)。
- **限制／状态**：[Unix 架构探测](../../lib/xboard/util/unix_update_abi.dart)优先用 `uname -m`，失败、超时或无法识别时按进程 ABI 回退，更新检查和 AppImage 校验共享结果。[下载包检查](../../lib/xboard/services/xb_update_package.dart)核对 APK 的 ZIP 与 Manifest、Windows PE 结构、AppImage 的 ELF 架构及类型和 SquashFS，见[容器负控](../../test/xboard/services/xb_update_package_test.dart)。这不验证发布者签名，启动安装器不等于覆盖完成；不校验SHA的决定不等于忽略HTTP失败、无效文件或平台安装失败。[桌面退出](../../lib/providers/actions/system_exit.dart)的三秒看门狗可在清理结束前调用退出，须另查旧进程、代理、DNS、Core 和新实例。严格全局退出握手按 U05 不实施。

<a id="f17"></a>
### F17 Crisp客服

保留 `MineTab` 对 SDK 当前会话与客户端代次的双重校验；升级后复跑 `auth_session_expiry_test.dart` 的六个 Crisp 场景，覆盖资料读取和 IP 会话查询期间切号。

**A69/B69 后工作区**：Android 双品牌由 [3.0.2 桥接](../../plugins/crisp_chat/android/src/xb/java/com/alaminkarno/flutter_crisp_chat/FlutterCrispChatPlugin.java)独立承载 `CrispChatboxView`。首帧后前台空闲预热、资料成功后仅内存准备；点开才批量提交字段，动态 IP 仍在会话就绪后单独绑定。原 Java 目录只作来源对照。升级核查 [CrispOwner](../../plugins/crisp_chat/android/src/xb/java/com/alaminkarno/flutter_crisp_chat/CrispOwner.java) 同账号重开、退出与切号重置、失败阻断及未打开时零资料写入。SDK 待发送队列不保证后台签收。

[我的入口](../../lib/xboard/shell/tabs/mine/mine_tab.dart)允许游客匿名咨询，未配置站点 ID 时隐藏客服；游客教程显示“登录后可见”且不可点。Android 成功打开客服后可显示可关闭的“继续聊天”，设置 Tab 不挂载该浮层；认证状态变化重置显示状态。

[访客 IP 筛选](../../lib/xboard/services/crisp_client_ip.dart)在旧正式版对照 `23d710c5` 仅取大陆 IPv4，`3bdb8f48` 已允许符合过滤规则的公网 IPv4/IPv6。成功打开后补写前重查账号归属、会话 ID 和最新信号，地址失效时须仍绑定且空值写入成功才能清旧字段；再次聚焦先解绑，取消后旧窗口可能仍在但不再同步 IP，游客不写。见[迟到地址与清除回归](../../test/xboard/services/crisp_client_ip_test.dart)。

登录、登出触发的 `reset` 立即使旧任务失效，实际重置排在在途写入之后；重置失败须先重试成功才能打开下一会话。桌面打开失败或取消时当前代负责撤下加载窗口，已有更新代时交给排队的 reset。例外见 [dismissFailedOpen](../../lib/xboard/services/crisp_chat_driver.dart)：重新聚焦时调用者失效，若窗口在更早一代已显示、会话就绪且未加载失败，仍保留该窗口。见[会话回归](../../test/xboard/services/crisp_session_lifecycle_test.dart)。

Linux [客服分流](../../lib/xboard/services/crisp_appimage_browser.dart)优先比对 AppRun 标记和当前可执行文件；两项标记都没有时才兼容旧 `APPDIR`、`APPIMAGE` 和实际执行目录。单有 `APPIMAGE` 不足以分流。只净化浏览器子进程的环境，工作目录选镜像外的有效 HOME 或 `/`；启动器返回成功不证明客服页面已加载。

- **归类／要求**：自有接入+第三方SDK。用户要求：两个品牌保留客服，桌面升级desktop_webview_window 0.4.0，AppImage走浏览器；Android保留原生SDK并修复资源崩溃。 决定出处：REQ-CRISP（见文末）。
- **原版0.9.2**：原版无 Crisp，普通退出看 [SystemAction.handleExit](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/system.dart)。旧品牌 `23d710c5` 和 `aa0dd07d` 扩展 `plugins/window` 实现客服聚焦；A62/B63 已移到 `plugins/xboard_desktop`，不能用上游窗口导出文件证明客服接线。
- **当前品牌实现**：[mine_tab.dart · _openSupport](../../lib/xboard/shell/tabs/mine/mine_tab.dart)先按 usesExternalBrowser 分流；AppImage 走[外部浏览器](../../lib/xboard/services/crisp_appimage_browser.dart)，访客 URL 仅带 website_id。内嵌分支由[服务](../../lib/xboard/services/crisp_support_service.dart)隔离会话，已登录点击时先读共享账号资料，出错且未在加载则先失效，缺值时最多等 10 秒。可恢复错误或超时可在同代次且入口可见时重试，不自动降为游客。Android 在点击后、加载聊天前向 SDK 提交身份和一组字段；桌面在会话就绪后逐项写入并显示。已登录且打开成功的会话可补写经确认的公网 IPv4/IPv6。驱动见[平台适配](../../lib/xboard/services/crisp_chat_driver.dart)。兼容副本与 Android SDK 资源在正式链检查。
- **依赖／平台／接缝**：输入为F05当前会话、F19品牌配置及第三方插件；生命周期/崩溃联查F22。S08窗口聚焦/Win退出，S06 Android兼容与资源检查。Android原生，Win/Mac/DEB/RPM内嵌，AppImage 浏览器；其他桌面内嵌打开失败时，除取消、未配置或窗口已关闭外，可经恢复弹窗重试或另开访客浏览器。按实际格式检测与平台驱动选择，不仅看文件名。
- **回归入口与必测分支**：打开中换号/关闭、旧回调、退出释放、AppRun污染环境、APK关键资源/引用链。[test/xboard/services/crisp_session_lifecycle_test.dart](../../test/xboard/services/crisp_session_lifecycle_test.dart)、[tool/test/crisp_appimage_browser_test.dart](../../tool/test/crisp_appimage_browser_test.dart)、[tool/check_android_release_contract.py](../../tool/check_android_release_contract.py)、[tool/test/windows_webview_shutdown_test.py](../../tool/test/windows_webview_shutdown_test.py)。
- **限制／状态**：真实客服打开及崩溃是否捕获另验，符号成功不证明第三方进程已接入Sentry；外部浏览器自行保管Cookie/会话，客户端登出/reset不能保证清除它，不把嵌入式账号隔离结论外推到AppImage。

<a id="f18"></a>
### F18 教程与链接导航

**Windows 回包保护（A62/B63 后）**：沿 S08 的[构建副本](../../windows/xboard_webview_shutdown.cmake)核对每个 `InAppWebView` 的弱生命周期标记；析构开始时失效，旧 JS 成功和错误回包均不得向替换视图执行脚本。[原生回调测试](../../tool/test/windows_webview_shutdown_test.py)复用同一地址并保留另一存活实例。升级时复查导航完成、消息入口、JS 回包与执行完成；真机还要在下载弹窗期间换镜像、切子教程及退出。

[教程目录与详情](../../lib/xboard/providers/tutorial_provider.dart)分开请求：登录后先取 `knowledge/list` 元数据，目录只取“官方客户端”和“改IP教程”两类；目录在线读取限 20 秒，不含外层快照读写；点文章才取 `knowledge/fetch?id=…`，在线目录和在线／缓存详情核对正整数 ID，旧目录快照仅按类型解码，零 ID 仍可能进入详情请求。新鲜快照可免请求，过期先显示再刷新；可恢复错误与确定拒绝分验。改 IP 教程要求资料已就绪、指定套餐未过期，空到期时间视为长期有效，不看剩余流量。详情按自身 `category` 判断，缺失时 SDK 默认为空，不自动继承目录限制。升级须对照目录和正文分类不一致、缓存及站内跳转，不能用前端筛选证明后端授权。

[下载弹窗](../../lib/xboard/widgets/tutorial_download_dialog.dart)每轮清单限等 15 秒，外跳前核对当前路由和镜像。[正文页](../../lib/xboard/pages/tutorial_detail_page.dart)复核认证代次、面板池、端点和权限。同一面板换址可由[新阅读器](../../lib/xboard/widgets/tutorial_webview.dart)接续：暂停交接最多 30 秒，须重新确认文章 ID、原始正文和套餐限制一致；仅资源基址变化不算换文。正文改变、丧失资格、离页或等待超时则撤下原弹窗。见[换址、快照和迟到探测回归](../../test/xboard/widgets/tutorial_manifest_recovery_test.dart)。

**同址换池**：教程内存缓存随认证状态、当前端点和服务变化而重建，但键不含整个候选池；磁盘另含展示分区。将池 A/B 改为 A/C、保持选中 A 和服务不变，分验旧目录、正文命中、强刷与进程重启；不能从磁盘隔离推断内存同步失效。

Windows 原生阅读前按生成的完整 HTML 的 UTF-8 字节数判断，达到 2 MiB 即提示改用浏览器，不自动外跳。主框架 `onReceivedError` 进入失败态；`onReceivedHttpError` 分支只标记子资源错误，不能推断主框架 HTTP 503 也触发同一失败界面。子资源失败保留正文并可重载。[阅读器回归](../../test/xboard/widgets/tutorial_webview_test.dart)用约 6 MiB 内容验证超限，未卡 2 MiB 临界；仅断言主框架错误回调存在，503 注入针对 Android/macOS 模拟子资源。临界前后与主文档失败另验。

- **归类／要求**：自有阅读器+平台WebView。用户要求：教程保留阅读器及回退；不能跟随AppImage客服一律改浏览器。维护约束：内部教程与普通外链分开，旧页面回调无效。 决定出处：REQ-SETTINGS（见文末）。
- **原版0.9.2**：原版没有Xboard知识库阅读器；宿主退出、窗口和平台依赖来自底座，共享网络政策见F14。
- **当前品牌实现**：Android、Windows、macOS 用 `TutorialWebView` 原生阅读，Linux 走 [HTML 回退](../../lib/xboard/widgets/tutorial_html_fallback.dart)。原生加载错误可重试或另开浏览器，缺 Windows 运行库另有 WebView2 下载入口，不自动切到 HTML 回退。两条路径复用 `_open`，同源且 fragment 为 `/docs/正整数` 的链接走内部教程；另验普通外链和旧世代回调。目录/已读正文快照 24 小时不因读取续期；改 IP 教程按当前有效套餐 6/29/30/36 判断。
- **下载协议演进**：四平台 11 个官方安装包锚在原位置按平台及槽位接管。`23d710c5` 用 `current=0` 查版本；`3bdb8f48` 客户端已调用 `getDownloadManifest`，但当时发行固定的 SDK `3eb13230` 尚无该接口。冻结点 `aa0dd07d` 已固定 `2cb06d25`，A62/B63 用 `ac37daec`。独立 `/api/v1/guest/app/download` 不传 `current`（Linux DEB/RPM 传 `format`）；探测成功交浏览器，未探通转手选，无匹配不回落旧地址或调用自更新安装。见[下载弹窗回归](../../test/xboard/widgets/tutorial_download_test.dart)。
- **依赖／平台／接缝**：输入为F03知识库API、F05当前会话、F14正文网络政策及品牌资源基址；S08为Windows WebView兼容/退出。Linux回退正文/外链与AppImage客服是独立功能，macOS/Android/Windows各自WebView权限另验。
- **回归入口与必测分支**：跳转按钮、相对URL、内部教程、普通外链、失败回退、换页后回调。[test/xboard/widgets/tutorial_linux_navigation_test.dart](../../test/xboard/widgets/tutorial_linux_navigation_test.dart)、[test/xboard/pages/tutorial_pages_test.dart](../../test/xboard/pages/tutorial_pages_test.dart)。
- **限制／状态**：阅读器源码可用不等于任意后台HTML都兼容；Linux回退不证明Mac/Windows原生WebView行为。

<a id="f19"></a>
### F19 品牌身份、目录、图标及并存

**目录与服务**：[品牌路径](../../lib/xboard/storage/brand_paths.dart)在配置 `XB_NATIVE_ID` 的桌面启用隔离。Linux 要求绝对 HOME，只接受绝对 XDG data/cache 根，否则用 HOME 下的默认根，再按品牌 ID 分目录；Windows/macOS 依赖注入身份后的平台目录。走品牌缓存路径的桌面临时文件落在 `temporary`。不要外推到全部临时文件：Linux 长路径激活别名可用 `/tmp`，AppImage 等待器使用系统临时目录，恢复备份留在镜像旁。Linux Helper 的 unit、socket 和包入口按品牌区分，包内同名二进制不能用来认领进程。见[身份注入](../../tool/brand_identity.dart)与[双品牌目录夹具](../../tool/test/brand_data_runtime_test.py)。

**Windows Helper 回退**：[HelperClient](../../lib/core/desktop/helper_client.dart)通过 Rust 读取服务注册表的运行端口。缺值或异常时，只有 `helperServiceIdentity == appHelperService` 才回退到上游默认端口 47890，独立品牌服务回退到 0。须在 Windows 分别跑默认值和非默认 `XB_HELPER_WINDOWS_SERVICE`，不以一次运行声称两条回退均通过。[身份测试](../../test/xboard/services/brand_helper_identity_test.dart)的注册表替身只在 Windows 注册，Linux 跑同一文件只可证明相应平台的路径检查。

**补充边界**：编号/验签缺口见UB-GAP-07/08，资源修复与设备状态见UB-GAP-15；配置品牌的客户端已停用外部协议注册/导入，运行和升级时不主动清理旧注册，Windows 卸载另见 P02；上游无品牌路径保留。不要把 Android FilesProvider 文档授权与 scheme 激活混为一谈；文件授权见 UB-GAP-18，协议激活见 UB-GAP-17。

**启动屏后续调整（2026-11-02）**：品牌B启动屏亮色保留原图，暗色通过drawable-night只显示透明背景原始红图；独立于启动器和通知图标。五密度及小尺寸几何回归通过，[当时记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/android-brand-b-splash-20261102/README.md)未验 APK，后续[源码交付](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/pre-upgrade-commit-20261108/README.md)不代替真机显示验收。

**早期 `dd61c4e9` 冻结点后的变化**：`6055a4be` 修改品牌B Android三份adaptive资源及回归；VDS build36同号包和设备待验见[批次记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/brand-b-build36-vds-icon-replacement/README.md)。几何测试只覆盖B，不能用作A或所有最终包的图标证明。

**资源缺口入口**：`39d8c95b`/`a32c7397` 已在 Android 准备阶段复制所选 PNG，并核对最终 APK 内 Flutter logo 字节。首页、[欢迎弹窗](../../lib/xboard/widgets/xb_welcome_dialog.dart)与宽布局侧栏均读取 `assets/images/icon.png`，不能按桌面组件排除 Android。A62/B63 已通过双 ABI 流水线资源检查，独立验包、真机显示和 TV 范围仍见[STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)的UB-GAP-12/13。


- **归类／要求**：自有隔离+复用平台集成。用户要求：原版、A、B可并存，名字/目录/服务不冲突；中文不可用处B使用daishu；升级保持原签名和可识别包身份。 决定出处：REQ-IDENTITY（见文末）。
- **原版0.9.2**：[lib/common/constant.dart · packageName](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/constant.dart)、[lib/common/path.dart · AppPath](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/path.dart)、原生Runner和Helper使用原版身份。显示名、applicationId、服务名不是同一个字段。
- **当前品牌实现**：[tool/identity/brands.json](../../tool/identity/brands.json)维护公开内部身份，[tool/brand_identity.dart](../../tool/brand_identity.dart)构建注入，[lib/xboard/storage/brand_paths.dart](../../lib/xboard/storage/brand_paths.dart)选择目录；品牌flavor提供显示/资源及受限配置，不在本文复制值。`verify_brand_identity.py` 未核 `XB_BRAND_SLUG` 与 `XB_HELPER_LINUX_UNIT`；后者缺失会改查原版 unit，须另核 unit 与 socket 实际归属。
- **依赖／平台／接缝**：身份源供F01/F05/F13/F16/F17/F20/F22使用；S02/S05/S06。A/B各自包名、目录、端口、服务、scheme、签名、fallback、Sentry项目须查实际生成物；共享代码不替代B成品验收。
- **回归入口与必测分支**：A/B/原版三者共存、中文/Unicode/单引号、重复注入、不同启动目录、原生通道与最近任务名。[tool/test/brand_identity_cli_test.py](../../tool/test/brand_identity_cli_test.py)、[tool/test/brand_data_runtime_test.py](../../tool/test/brand_data_runtime_test.py)、[tool/test/android_brand_identity_test.dart](../../tool/test/android_brand_identity_test.dart)、[tool/test/windows_title_encoding_test.py](../../tool/test/windows_title_encoding_test.py)。
- **限制／状态**：UB-GAP-01包括旧包升级/真实注册表/桌面快捷方式；身份表为内部标识真源，不能以营销显示名推断包ID。

<a id="f20"></a>
### F20 数据库、旧数据迁移及恢复

**空间不足与二次回滚**：[profileStorageFull](../../lib/xboard/storage/profile_storage_failure.dart) 沿 Drift 远程异常、`CouldNotRollBackException.cause` 和 `XbProfilePreparationFailure.cause` 查原始错误，不按异常正文匹配，不扩大 BUSY 重试。用[文件库限页与重开](../../test/xboard/services/profile_postcommit_reopen_test.dart)分别验证写入前后状态：主库失败并成功补偿时旧行和 YAML 保留，提交后清理失败则保留新行与文件。回滚本身失败要留存恢复材料，不能据失败返回断定目标仍是旧内容。

**三个版本号分开**：[偏好迁移](../../lib/common/migration.dart)的数据格式 `currentVersion=1`，一次性配置升级 `upgradeVersion` 由 4 升至 5；它们都不是 Drift schema。`Migration.run` 以迁移前 `getConfigMap()` 是否非空值决定是否逐版变换（空 Map 也算已有）。第 5 步修正旧默认绕过域名和 DNS `fakeIpFilter`。仅有 `clash_config` 且数据格式为 0 时，旧补丁可被并入，但本轮跳过逐版变换并可直接写升级标记 5。完整备份恢复不重跑这组变换；标记已为 5 时再导入旧 `172.2*`，下次启动也不能假定会自动修正。仅 `_upgrade` 保存变换结果返回 false 时留旧值、不推进升级标记；更早的 `_migrate` 先调用 `restore`，保存失败且偏好存储可用时抛错，不保证前序副作用已回滚；[标记写入](../../lib/common/preferences.dart)等待 `setInt` 但未检验其布尔返回值，需另验写失败后重载与冷启。[配置夹具](../../test/common/migration_test.dart)不代替真实品牌偏好。

**旧库证据**：[品牌保留测试](../../test/xboard/storage/v093_profile_migration_test.dart)显式设置 `user_version=21`；[底座规则测试](../../test/database/migration_v1_to_v2_test.dart)另有合成 23 → 26 场景。两者不等于 A58/B45 实际旧库在中断、重开和覆盖安装后可用。

**跨目录与库内迁移**：桌面[旧偏好导入](../../lib/xboard/storage/legacy_brand_migration.dart)只接受精确品牌键、格式合格且各来源一致的 v2 fallback 记录；新记录（含退出状态）优先，不搬整库、通用设置或旧安全存储，不删除源文件。已在目标数据域的主库才按下述版本升级。[外挂索引](../../lib/xboard/data/xboard_database.dart)在隔离桌面随品牌支持目录，Android 沿用默认位置；升级到 schema 2 时在事务内重建两条归属触发器，保留已有重复行供恢复，禁止新增冲突或改写归属。

[主库升级](../../lib/database/database.dart)按来源版本依次执行：低于 24 合并脚本与附加规则语义（旧脚本模式先禁用全局规则，悬空脚本被清并转 standard 后不恢复这些规则），低于 25 时只为全局或非 custom Profile 的非 SUB_RULE 型 MATCH 规则标记自定义出口，仅迁移非 custom Profile 的非空 `match_target` 到 `exit_targets`，再清空所有 Profile 的旧字段，低于 26 补 MITM 授权字段与记录。不可假定旧版能读取迁移后主库。[启动失败清数据](../../lib/main.dart)先核对桌面目录锁；Android 重置品牌凭据并阻止旧凭据回流，Windows/Linux 使用 [CommittedPreferencesStore](../../lib/xboard/storage/committed_preferences_store.dart) 时先重置 Flutter 偏好并写入阻止旧数据回流的标记；重置失败不继续清除数据库和 Profile，隔离 macOS 阻止旧目录再次导入。[底座清档](../../lib/common/app_data.dart)删除主库、WAL/SHM 和 profiles 目录，未在该函数中删除 `xboard_index`。重登后须对照残留归属、主库行及文件，不能把空主库当成无旧索引。见[Android 清档重启](../../test/xboard/startup/xb_android_recovery_test.dart)、[桌面目录锁](../../test/xboard/startup/xb_unlocked_recovery_test.dart)、[损坏偏好](../../test/xboard/startup/xb_corrupt_preferences_test.dart)与[窗口恢复](../../test/xboard/startup/xb_launch_recovery_test.dart)。

v0.9.2 主库 schema 21 是历史输入；v0.9.3 主库 schema 23，当前 v0.9.5 主库 schema 26，品牌外挂库仍为 schema 2。上游备份格式含 MITM 模块及本地附件，不包含 CA 私钥；格式可读不是已验证旧品牌数据恢复。

**旧归档的三个反例**（UB-GAP-05/18，见[恢复阶段](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#备份恢复的阶段边界)）：

- 行与文件分验：主库有行但归档缺 YAML 时，已有同 ID 文件可能留下；不可读行被过滤后，另有有效脚本仍可能使覆盖恢复替换整组数据。分别试空库和已有同 ID 的目标。
- 授权与文件分验：旧库升至 26 的 `_recordMitmConsent` 按本机 `appPath.mitmModulesDirPath` 读取模块，可能与归档暂存内容不同。恢复后 [recheckConsent](../../lib/providers/actions/mitm_modules.dart) 重新判断 `asksConsent`，不据此重算 `accepted`。复验启用、脚本数为零且两端同名异内容；不能据此认定已复现权限绕过。
- 设置与主库分验：只恢复配置、只恢复资料和完整覆盖分别测。覆盖或合并取本次写回前的本机策略，不以归档内的策略决定本次恢复。`writeConfig` 先更新 Provider，后由 [StoreAction](../../lib/providers/actions/store.dart) 防抖保存，未检查保存的布尔回执。恢复返回 true 后立即退出再重开，单独查偏好落盘。另测非空选中 ID 在恢复后缺行：底座 `recoverMissingProfile` 在列表非空时可改选首行，须另核对品牌归属与最终启动结果。主库提交后，缓存失效、写设置或模块恢复失败不属于文件补偿阶段；仍须另查外挂索引。

- **归类／要求**：复用主库+自有归属/有限重试。用户要求：主库跟随新版；修复数据库锁和迁移中断恢复。维护约束：不能整体搬运原版共享目录或借重试重复副作用。统一备份协调暂缓。 决定出处：REQ-IDENTITY（见文末）。
- **原版0.9.2**：[lib/database/database.dart · Database](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/database/database.dart)主库schema21；[lib/common/migration.dart · Migration.run](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/migration.dart)迁移配置；[lib/providers/actions/backup.dart · BackupAction.restore](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/backup.dart)是底座恢复入口。
- **当前品牌实现**：[主库文件连接](../../lib/xboard/storage/profile_database_access.dart)在建表或迁移前先设 `busy_timeout=1000` 毫秒，再切换 WAL。仅对固定 Profile ID 和值的幂等自动提交写做有限重试：解开 Drift 远程异常后，SQLite 扩展码 5 或 261 最多三次尝试，间隔 100 ms，每次尝试和等待前检查 Ref、服务存活、退出标记与会话代次，不逐次重读外挂归属。`BUSY_SNAPSHOT`、`LOCKED` 不重放；这不是文件、事务、ID 分配或全部 I/O 的总超时。
- **依赖／平台／接缝**：输入为F19隔离目录及上游schema/配置；F01启动调用迁移，F05/F06读写归属记录，底座BackupAction另有恢复路径。S02早锁及SEAM-profile-db-open；Android与桌面锁语义不同，外挂库与主库迁移不是同一事务。
- **回归入口与必测分支**：中断重开、旧重复数据、事务失败、只读/占用、换号旧清理、目录隔离。[test/xboard/data/xboard_database_migration_test.dart](../../test/xboard/data/xboard_database_migration_test.dart)、[test/xboard/storage/profile_database_access_test.dart](../../test/xboard/storage/profile_database_access_test.dart)、[test/xboard/storage/brand_paths_test.dart](../../test/xboard/storage/brand_paths_test.dart)。
- **限制／状态**：U04明确未统一BackupAction与品牌订阅写入协调；已有profile_mutation_queue不能证明所有恢复入口参与。

<a id="f21"></a>
### F21 主题、字体、设置与界面外壳

**Windows 品牌输入框（A62/B63 后）**：[xbTextInput](../../lib/xboard/widgets/xb_text_input.dart)统一处理键盘和菜单的复制、剪切、粘贴，覆盖 F05 认证、F07 优惠码、F26 佣金提现。写入失败不得删除选区；等候时编辑、移焦、销毁或发起新操作，迟回不得改写输入。保留密码遮挡与长度限制。见[受控回归](../../test/xboard/widgets/xb_text_input_test.dart)。底座子页和独立分享按钮另验。

**设置未保存时切换**：从宽屏 Android 进入访问控制并改名单。系统返回走 `maybePop`，侧栏重选或切页可能经 `popUntil` 直接弹栈。分别核对保存、放弃、取消和切回后的实际值，不能拿返回键的提示证明所有离页方式都会询问。

**导航边界**：形态 A 的 [XboardAppShell](../../lib/xboard/shell/xboard_app_shell.dart) 在宽窄两种布局都把内容 Navigator 放在 `XbBrandTheme` 下。外壳按窗口逻辑宽度 ≤600 走底栏，>600 走侧栏；从独立设置页缩窄会切回最近的普通 Tab，`closeSubpages: false` 仍保留已推入的子页。重选当前 Tab 则可能把内容栈退到首层；分别测缩窄、返回和重复点击。内容双栏和弹窗另看[各自宽度来源](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#ui-外壳与底座-adapters)。

**宿主与迁移**：[Application](../../lib/application.dart)把主题模式、文字缩放和液态玻璃传给 `PrismApp`，形态 A 在根导航上方加 `XbUiCompatibilityHost`；[品牌主题](../../lib/xboard/widgets/xb_ui_kit.dart)另取当前亮暗与品牌色。A62/B63 已包含按 `flavorId` 标记的一次性浅色迁移，先完成 TLS 默认迁移，再保存并回读浅色配置，最后写入并回读标记；任一步报告失败不能当作完成。见[双品牌新旧配置和重开回归](../../test/xboard/config/xb_tls_defaults_test.dart)。浅色步骤不改其他主题字段；底座版本迁移独立执行，旧标记 3 仍会关闭侧栏模糊，4 不重跑该步。旧字体夹具用 `systemFontFamily`，不能用未读取的 `fontFamily` 证明恢复。

「我的 → 打开官网」是品牌外壳/F05 认证协作入口。[入口](../../lib/xboard/shell/tabs/mine/mine_tab.dart)打开[居中弹窗](../../lib/xboard/shell/tabs/mine/official_site_dialog.dart)，[独立探测](../../lib/xboard/services/official_site_race.dart)并发读取官网，单站及整轮 5 秒，首个有效网页胜出。通过[服务](../../lib/xboard/sdk/xboard_service_impl.dart)复核赢家，已登录时须从独立验证过证书的面板获取 HTTPS 名单；原签发链接仍验证默认官网同源，只允许将校验后的快捷登录片段交给本轮可信站点。名单不可用回退默认 HTTPS 官网，全部探测失败仅可取消或重试。详见[契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#打开官网与快捷登录)。

用[探测回环](../../test/xboard/services/official_site_race_test.dart)验慢站、重定向、错误页、超时及取消；[服务回归](../../test/xboard/sdk/official_site_test.dart)验来源、候选身份、面板切换、冲突回执与片段；[页面测试](../../test/xboard/shell/tabs/mine_tab_test.dart)验真实 HTTPS 访客/登录链到浏览器启动调用、覆盖、退后台和失败重试。SDK `test/core/http/official_sites_test.dart` 覆盖宿主允许无效证书时的名单拒绝。真实浏览器跳转、域名部署和快捷登录兑换另需设备验证。

更换主题须核对双品牌 `scripts/startup-template.js` 的 `site-base-path`、版本标记和应用挂载点。补验 HTTP 200 维护页先返回、标记跨块、首段不足 1 KiB 且连接保持、64 KiB 扫描边界。面板往返切换、撤回再加入、换网、配置与名单读取中、签发请求排队、签发途中和最终交接前分别注入失效。派发前签发次数应为零，派发后不得启动浏览器。

**作用域入口**：窗口模糊/色调、液态玻璃和原生子页见[架构主题作用域](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#主题选项的作用域核对)。按实际宽度布局、最近Navigator及Theme祖先追踪，不直接按Android/桌面OS分类；Android宽屏也可能进入内层导航。应用内logo另见UB-GAP-12。

**资源核对**：共用侧栏与Android资源范围见[F19](#f19)，不另维护一份缺口说明。


- **归类／要求**：自有外壳+部分复用主题；字体选择衔接有待处理缺口。历史要求是系统亮暗自适应和平台默认字体；设置使用新版入口。是否继承新版自选字体仍待决定（UB-GAP-19）。后续品牌决定：每个品牌首次应用此迁移时统一浅色（含旧 system/dark），成功保存、回读并打标后，尊重用户再次选择。见 [xb_brand_defaults.dart](../../lib/xboard/config/xb_brand_defaults.dart)。 决定出处：REQ-THEME / REQ-FONT（见文末）。
- **原版0.9.2**：[lib/models/config.dart · ThemeProps](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/models/config.dart)默认ThemeMode.system；[lib/common/system_fonts.dart · system fonts](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/common/system_fonts.dart)枚举可选字体，[lib/providers/actions/theme.dart · ThemeAction](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/actions/theme.dart)负责亮暗/视图等状态；字体选择与回退由lib/manager/theme_manager.dart的watchAppTheme及lib/ui/font.dart处理，ThemeAction不承担字体应用。
- **当前品牌实现**：[lib/xboard/widgets/xb_theme.dart](../../lib/xboard/widgets/xb_theme.dart)及品牌Home/Nodes/Shop/Mine展示；[lib/xboard/shell/tabs/mine/xb_settings_page.dart](../../lib/xboard/shell/tabs/mine/xb_settings_page.dart)连接设置；[xb_layout_adapter.dart](../../lib/xboard/shell/adapters/xb_layout_adapter.dart)转发isMobileViewProvider（按宽度，不按OS），[xb_emoji_text.dart](../../lib/xboard/widgets/xb_emoji_text.dart)保留文字字体继承并单独处理emoji。窗口尺寸/标题栏配色、中文语言策略仍有品牌差异；底座原生子页见F23。
- **依赖／平台／接缝**：亮暗/缩放复用上游状态，但XbBrandTheme仅传亮暗和品牌色，新建ThemeData未继承用户fontFamily及上游汉字fallback；经ThemeManager/ThemeAction更新viewSize等上游状态间接依赖；品牌样式为自有，未发现lib/xboard直接调用ThemeAction，供Home/Nodes/Shop/Mine和各业务页面消费；联查F08/F09展示、F19标题/资源。S09外壳/标题/窗口尺寸；Android缩放、Win字体替换、Mac/Linux fallback分别验。一次性迁移后仍可选 system。Windows 品牌普通文字优先 Microsoft YaHei UI，非 Windows 仍用平台默认。
- **回归入口与必测分支**：亮暗切换、旧偏好重开、中文字体、字体缺字、桌面最小尺寸/缩放。[test/xboard/widgets/xb_font_inheritance_test.dart](../../test/xboard/widgets/xb_font_inheritance_test.dart)、[test/xboard/shell/tabs/dark_mode_test.dart](../../test/xboard/shell/tabs/dark_mode_test.dart)、[test/xboard/shell/tabs/xb_settings_page_test.dart](../../test/xboard/shell/tabs/xb_settings_page_test.dart)。
- **限制／状态**：UB-GAP-19登记字体衔接缺口；[主题负控](../../test/xboard/widgets/xb_font_inheritance_test.dart)已验证外层 `FixtureUserSelectedFont` 不会被品牌正文继承；从实际设置选择字体、重启及设备字形仍待验。具体验证范围见[字体选择验收计划](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/DEVICE_ACCEPTANCE.md#字体选择与品牌主题验收计划)。像素golden和真实系统字体为不同证据，不能把截图变化直接归因为系统字体；语言/品牌布局是有意差异。

<a id="f22"></a>
### F22 异常分类、Sentry与符号链

`38f93e14` 后运行期诊断：核对 Windows IPC 与 macOS 分发/托盘四处只读观察点，保留 `runtime_evidence_test.dart` 的授权、限频、聚合和隐私边界。Android 要验证 NDK 收到 `extra.xb_runtime`，不能以 Flutter scope 或 nativeSdkIntegration 标记代替真实崩溃验证。随 Flutter 升级复核 `ImageFilter.isShaderFilterSupported` 与 Impeller 的对应关系。客服原生桥接只在采样命中后返回预热状态与 WebView 主版本。

**Windows 运行期提交压力**：两品牌外壳监听 [WindowsPressureMonitor](../../lib/xboard/providers/windows_pressure_provider.dart)，沿用 `ffi` 读取[系统与当前进程计数](../../lib/xboard/services/windows_commit.dart)。保留可见窗口提醒、图片缓存回收、自动出口 IP 延迟与恢复、手动重试和独立的 Sentry 授权检查。升级后复跑 `windows_commit_test`、`sentry_bootstrap_test`、`auth_expiry_navigation_test`、`exit_ip_lifecycle_test`，Windows AMD64/ARM64 各自实测原生计数。该保护不修改内核生命周期或 VM 线程创建逻辑。

**上报策略**：两品牌四端的[设备偏好](../../lib/xboard/services/sentry_reporting_preference.dart)缺键默认开启，读取失败本次禁用；允许上报且 DSN 非空才初始化。保存偏好变更后立即停止新的品牌业务捕获，尽力关闭 SDK，须重启生效；`close` 返回不能证明原生崩溃处理器已卸载。用户 2026-10-15 决定继续使用 `sentry_flutter` 9.30.1、CLI 2.58.4，暂缓 10.x，保留原始诊断策略。升级前按[Sentry 兼容核对](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/SENTRY.md#sentry-sdk-升级前的兼容核对)逐项确认采集和原生依赖。

诊断预算放行后，仅 Windows `processCreationFailed` 且系统错误码为 2 时补查报告时的 Core 文件类型。异步读取后复核启用状态、配置与观察器。报告时文件存在与否不能证明进程创建失败时的文件状态。

**启动监控与重复告警**：`SentryBootstrap` 启动偏好读取默认预算 500 ms，未确认启用则按禁用处理。后续原生安装等待默认 750 ms，超时停止等待并置为需重启，不强行取消原生任务。不带异常对象和堆栈的 SDK warning 仅在匹配[固定传输错误名单](../../lib/xboard/services/sdk_warning_budget.dart)时按完整消息合并 10 分钟，覆盖账号资料、版本、公告三类 GET；下一次放行才附带上个窗口抑制数。不是所有异常统一限流。

当前进程标签按 ABI 写 `xb.platform/xb.arch`，见[进程标签测试](../../test/xboard/services/sentry_process_tags_test.dart)。`supportsDesktopCoreStartup` 只接受品牌 A/B 的 Windows、macOS；另有 Windows 非静默冷启动性能采样，`considerWindowsLaunch` 每进程只判一次，先按 5% 抽样再受独立预算限制。通用 `tracesSampleRate=0` 不排除专用 `windows.cold_start` 事务。限额测试不代表历史 B42 每次故障均已归因。[发行工作流](../../.github/workflows/release-package.yml)默认 `upload=false`，不上传草稿包、不回写编号，仍调用 [Sentry postbuild](../../tool/postbuild_sentry_symbols.py)。CI 提前检查上传凭据；配置 DSN 时需 `uploaded_and_processed`，空 DSN 则可返回 `skipped/not_configured`，不能据任务成功推断已上传。编号回写另要求上传开启、打包成功且来源为分支。

**发布身份关联**：UB-GAP-07记录编号重复及Sentry release碰撞边界，不能只按release名确认唯一包。

- **归类／要求**：自有上报/构建治理+复用错误入口。用户要求：邮箱密码/优惠券等预期业务拒绝不生成独立Issue，真实异常继续上报；匹配符号自动上传，尊重上报选择。 决定出处：REQ-OTHER（见文末）。
- **原版0.9.2**：[lib/main.dart · FlutterError.onError/runZonedGuarded](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/main.dart)记录错误；原版构建原生资产的Go/Rust/Helper流程不是本项目Sentry验收链。
- **当前品牌实现**：`startClient` 先设置 `FlutterError.onError`，再按偏好经 [SentryBootstrap](../../lib/xboard/services/sentry_bootstrap.dart) 安装主进程监测；不保证早于桌面等待页触发的 Rust 初始化。`bootstrap.attach` 不覆盖 handler，`initProvider=true` 时只作幂等兜底。[SDK 分类器](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/core/http/expected_business_rejection.dart)按方法、路径、状态和响应内容判定预期拒绝；[模块桥接](../../lib/xboard/xboard_module.dart)将其只记为面包屑，重试成功也只留上下文。相同文案的 5xx、带异常诊断或未匹配响应不能仅凭文案降级。分类不改变业务结果或重试策略。[tool/postbuild_sentry_symbols.py](../../tool/postbuild_sentry_symbols.py)及[tool/release_pipeline.py](../../tool/release_pipeline.py)关联本轮成品、符号和服务端处理。套餐节点 GET 的合规 `feature_disabled`、`plan_unavailable` 可把 404 归为预期拒绝；换未知码作负控，另查面包屑与独立事件。
- **依赖／平台／接缝**：F01安装监控、F19提供发布身份，消费SDK业务错误分类；联查F03/F05/F16/F17异常与退出。S01/S06/S08为既有原生hook/退出边界。A/B项目与release独立，Android双ABI/Win PDB/Linux debug/Mac dSYM按P矩阵检查。
- **回归入口与必测分支**：预期业务错误/真实异常、偏好开关、缓存失效、上传失败/取消及恢复、符号匹配。[test/xboard/services/sentry_bootstrap_test.dart](../../test/xboard/services/sentry_bootstrap_test.dart)、[SDK预期拒绝日志](https://github.com/wvjh3z/Xboard_sdk/blob/main/test/core/http/business_rejection_logging_test.dart)、[tool/test/sentry_macos_receipt_validation_test.py](../../tool/test/sentry_macos_receipt_validation_test.py)。
- **限制／状态**：有符号附件/上传命令成功不等于逐ID完成或真实崩溃可解析；独立原生进程覆盖和预编译库限制继续列原G19及UB-GAP-01，不改Sentry设置。

<a id="f23"></a>
### F23 底座原生子页及设置恢复

**macOS DNS 历史（A69/B69 后工作区）**：两品牌形态 A 在 `bootstrap` 根容器绑定 [XbMacDnsQueries](../../lib/xboard/shell/adapters/xb_macos_dns_queries.dart)。[事件及列表回归](../../test/xboard/shell/adapters/xb_macos_dns_queries_test.dart)验证逐条通知、计数、倒序查找、暂停快照、容量和 `fullSetup` 清空。同步上游时核查请求页及仪表板仍按节流读取完整快照，时间线仍按索引读取；逐条复制整表的成本较高，详见 [A69/B69 专项](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/sentry-device-statistics-20261112/ab69-review-20261230.md#macos-dns-队列对照)。

**进程查找**：[通用设置](../../lib/views/config/general.dart)关闭“始终查找进程”时，旧对照写 `off`，正式版写 `strict`。现 [配置模型](../../lib/models/clash_config.dart)遇旧 `off` 等未知值或缺键也取 `strict`，不能解释为完全关闭查找。升级要同时核对反序列化、切换写入及 Core 实际参数。

**设置和诊断**：[设置页](../../lib/xboard/shell/tabs/mine/xb_settings_page.dart)嵌入态和整页均直接展示可用分组，不提供搜索框。客服诊断先生成[本地快照](../../lib/xboard/shell/adapters/xb_support_diagnostic.dart)，确认才复制预览的原文，不请求 API、不自动发送。显示接口、面板、Core、代理操作、订阅和更新状态，不是系统实测。仍挂载且未取消的更新弹窗才[记录结果](../../lib/xboard/providers/update_diagnostic.dart)：忽略 busy，成功和安装取消不会抹去上次失败，故当前状态可与最近异常并存。

[原生页适配器](../../lib/xboard/shell/adapters/xb_native_page_adapter.dart)以最近的 Navigator 推入。旧 `RequestFeed.recent/live` 在新版分别改为 `RequestsView()`（默认 `ConnectionStatus.all`）与 `ConnectionStatus.active`。核对入口默认过滤器，不能只验页面能打开。[进阶配置](../../lib/views/config/advanced.dart)还可进入代理、规则提供者、过滤器、图标集等二级页；MITM 区受 `rsFeature` 控制，当前关闭。

**源码补充**：不能按旧独立页面类名判定不可达。自定义资源在[进阶配置](../../lib/views/config/advanced.dart)内分区展示；请求、连接共用 [RequestsView](../../lib/views/connection/requests.dart)，两者都可切换到 DNS 分段。品牌设置隐藏语言、原版关于与免责声明，保留[品牌关于](../../lib/xboard/pages/xb_about_page.dart)。未找到独立热键设置、日志或开发者页面的品牌入口；通用设置仍能切换 `openLogs`、`onlyStatisticsProxy`（F27）及选择 UA（F28）。品牌桌面运行时不注册全局热键；剪贴编辑与托盘点击保留。升级时核对品牌 manager 栈、原生子页、编辑器和 macOS 菜单注入，非品牌保留上游行为。

**资源更新**：[资源页](../../lib/views/resources.dart)点行编辑地址，从菜单单独同步 MMDB、ASN、GEOIP、GEOSITE，也可[全部更新](../../lib/providers/actions/resources.dart)。[Core](../../core/geo.go)可拒绝已在更新的同类请求；受理即返回，下载另行执行。[GeoResourceAction](../../lib/providers/actions/geo_resource.dart)按类型接收终态，单项区分成功、跳过和错误；批量关闭逐库成功提示，下载失败仍可另报。列表任一资源忙时批量按钮停用；直接调用批量动作还覆盖远程图标、规则提供者和带地址脚本，跳过忙键。批量调用返回无错不证明四库落盘。A62/B63 尚有 VPN 连上后的品牌七天检查，当前工作区已移除该调度、同类型等待器和时间戳读写；关闭自动更新后仍可手动更新。

**缺口关联**：UB-GAP-11/17，当前进度和关闭条件见本文缺口索引所指STATUS。

- **归类／要求**：复用页面/执行+自有导航。既有决定：保留新版设置能力，品牌只组织入口；来源REQ-SETTINGS。ToolsView方法存在不等于品牌页面实际进入整张工具页。
- **原版0.9.2**：[ToolsView](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/views/tools.dart)含主题、备份恢复、进阶、资源和通用设置，访问控制限 Android。请求与连接须联查[导航项](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/views/navigation.dart)及[更多入口筛选](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/providers/state/navigation.dart)，移动布局可经更多、桌面走主导航，不能从一个页面推断两端都挂载。
- **当前品牌实现**：[xb_settings_page.dart](../../lib/xboard/shell/tabs/mine/xb_settings_page.dart)经[xb_native_page_adapter.dart](../../lib/xboard/shell/adapters/xb_native_page_adapter.dart)提供主题、访问控制、通用、进阶、请求、连接和资源入口，没有备份恢复方法。当前语言和“其他”组隐藏，原版About/免责声明不是当前可见入口；品牌设置已移除备份与恢复。原生一级 push 页面 Android 可见 7 个、桌面 6 个，访问控制仅 Android；还须沿通用设置的按需连接/UA/映射和进阶配置的网络/DNS/脚本/附加规则继续核对，一级数量不是全部可达页面数。旧版入口对照见[历史配置与可达性清单](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.2/DEPENDENCY_CONFIG_REACHABILITY.md#f23实际可达性)。桌面设置Tab也嵌入XbSettingsPage，不再嵌入ToolsView；适配器保留 `openNativeTools` 方法，本轮lib/xboard搜索未找到生产调用。
- **依赖／平台／接缝**：直接依赖底座视图/动作，输入受F19路径与配置影响。[解包](../../lib/common/backup.dart)先校验配置文件与版本，`onlyProfiles` 也不绕过该步骤。[BackupAction](../../lib/providers/actions/backup.dart) 只在完整恢复且有配置时构造 `Config` 并在主库恢复后写设置，可能引入 U03 `hideTimeoutProxies`。若允许和拒绝包名列表均为空，沿用本机整组访问控制，即使备份显式关闭；任一非空才取归档设置。不代表品牌设置仍能发起恢复；ResourcesView手动Geo更新与F13b共用Core/完成事件，需并发核对。S09/FA-toolsview是参照，不应误标为已使用Widget。
- **回归入口与必测分支**：[导航测试](../../test/xboard/shell/adapters/xb_native_page_adapter_test.dart)仅观察 `openNativeTools` 后 push 计数增加，未断言目的页、次数或所有生产子页副作用；[设置页测试](../../test/xboard/shell/tabs/xb_settings_page_test.dart)另覆盖诊断预览、无搜索框的设置分组、备份入口移除及双品牌四平台模拟进入通用设置。联查[资源页](../../test/views/resources_view_test.dart)、[单项终态与拒绝](../../test/providers/geo_resource_action_test.dart)、[批量动作](../../test/providers/resources_action_test.dart)，实际文件更新和底座 Config 恢复另验。
- **限制／状态**：备份统一协调仍按 U04 暂缓；手动 Geo 和 Core 自动 Geo 沿用上游，品牌不再按同类型终态推断自己的更新结果，见 UB-GAP-10。

<a id="f24"></a>
### F24 账号资料刷新与订阅触发

**资料与到期提示**：[自动刷新](../../lib/xboard/providers/account_refresh.dart)需要已有成功接收时间；当前资料报错时从监听建立时重新等 30 分钟，切页或生命周期变化导致监听重建可重新起算。定时器触发还要检查读者、网络和会话。[首页额度](../../lib/xboard/shell/tabs/home/xb_home_quota.dart)有套餐时按[到期时间](../../lib/xboard/providers/subscription_expiry.dart)计算：无期限为长期有效，剩余不超过七天含已到期可提示续费，天数向下取整，不满一天按小时向上取整。旧展示资料不能点击续费或重置。

**页面刷新**：旧版对照恢复路径直接重拉账号资料；当前四端由 [Shell](../../lib/xboard/shell/xboard_app_shell.dart) 在首页或「我的」可见、无子页覆盖时监听 30 分钟复查。自动读不占手动冷却、不查版本或同步订阅。A62/B63 已有两页共享的 60 秒冷却；当前工作区又将[手动忙态](../../lib/xboard/providers/account_refresh.dart)覆盖到「我的」资料已返回但版本仍在途的窗口，旧账号迟到回调不得解除新账号忙态。

- [首页按钮](../../lib/xboard/shell/tabs/home/xb_account_orb.dart)只重读账号资料；[我的标题按钮及下拉](../../lib/xboard/shell/tabs/mine/mine_tab.dart)并行等待资料和版本检查。页面仍挂载且同会话资料成功才启动普通刷新冷却，「我的」还失效返佣比例。失败卡重试共用忙态，但跳过冷却检查、不启动新冷却，也不查版本或失效返佣比例。
- [节点标题按钮](../../lib/xboard/shell/tabs/nodes/nodes_tab.dart)直接 `sync(force: true)`，没有下拉同步。在同步和共享终态均为 `ok` 但仍有拒绝或已到期时，另重读账号资料。已进入的资料复核失败会提前返回。若本轮 `ok` 但共享状态已被较新非 `ok` 覆盖，可能跳过复核且不提示成功，仍按本轮结果启动独立 60 秒冷却；20 秒只解除界面等待，原任务继续防重。登录进度组件另有受会话和状态约束的强制重试（F05）。`SubscriptionTriggers.onManualRefresh` 同时强刷订阅并失效资料，但 `lib/` 未找到生产调用，不能用其单测说明这些按钮的行为。

**非页面触发**：[XboardModule](../../lib/xboard/xboard_module.dart)监听登录跃迁（T1）并补查已登录冷启动（T2）；就绪且已认证时请求强制订阅同步并失效共享资料。T2 补查早于网络观察器接线，只有当时已明确离线才延后两项，网络验证后按容器和会话代次补做；切换 API 地址本身不触发。当前工作区 Android BootGuard 降级且本代次不是交互登录时，`_fireSyncContainer` 跳过自动订阅同步，覆盖冷恢复、延迟补发及下述 `onResume`，不拦账号资料读取。[支付页](../../lib/xboard/pages/order_payment_page.dart)在当前订单上下文首次观察到 `completed` 或 `discounted` 时触发 T3；同页更换服务并重置上下文可再次触发。经就绪和认证门控调用 `syncAfterPayment` 并失效资料，单纯离页不触发。

- **归类／要求**：自有调度+复用生命周期。既有24小时刷新与登录门控来源REQ-REFRESH；维护约束：账号资料API与加密订阅下载是两个动作，不能以其中成功推断另一完成。
- **原版0.9.2**：原版没有Xboard账号资料；Flutter生命周期只提供事件，不能自动推导品牌刷新窗口。
- **当前品牌实现**：[生命周期观察器](../../lib/xboard/services/xboard_lifecycle_observer.dart)在四端 `resumed` 先调用 `onRecoverPending`（尝试恢复 Bootstrap，已登录时另调订阅 `recoverPending`），仅 Android/Windows 进入 [SubscriptionTriggers.onResume](../../lib/xboard/services/subscription_triggers.dart)，四端再独立检查更新、后台重选端点。此 24 小时分支与当前 Tab 无关，要求就绪、已认证、未明确离线、无同类在途且首次或距上次成功已满 24 小时；离线直接返回，不排队。通过后按上述降级规则请求非强制同步，独立复用[账号资料](../../lib/xboard/providers/user_profile_provider.dart)在途请求或不足 30 分钟的成功结果；非加载中且有错、无成功时间或已过期则重读。同一轮、同代次资料成功（含复用）且仍就绪、已认证才启动 Stopwatch，不等待订阅成功。我的手动刷新资料成功后，待版本检查也结束，仍受监听的返佣资料可另读 `invite/fetch`，不是账号资料重发；失败卡重试不附带。
- **依赖／平台／接缝**：输入F01/F05及生命周期；调用F06和账号API（F03/F14），与F15独立。24 小时从本进程该次恢复取得有效资料起算，失败不占窗口，退出重置。
- **回归入口与必测分支**：[触发器](../../test/xboard/services/subscription_triggers_test.dart)核对降级、离线补发、新鲜资料零新增请求、失败不耗窗和恰满 24 小时；[手动忙态](../../test/xboard/shell/tabs/home_account_refresh_test.dart)核对版本仍在途及换号；[支付终态](../../test/xboard/pages/order_payment_page_test.dart)核对 T3。设备复验分开计数资料、订阅和更新请求；首页满 30 分钟可在 24 小时窗内重读，首次恢复也可能不新增资料请求。
- **限制／状态**：D07 失败耗窗是更早的历史问题；`23d710c5` 的 `SubscriptionTriggers` 已在同会话资料读取成功后才启动恢复节流。新版另有 30 分钟在线资料复用，不能把两个时窗混算；独立 `staleAccountDisplayProvider` 可读同归属旧资料供展示，不是权威账号恢复或写操作依据。

<a id="f25"></a>
### F25 公告、未读与弹窗生命周期

**首页入口优先级**：[标题栏](../../lib/xboard/shell/tabs/home/home_tab.dart)由外到内检查系统代理失败、网络断开或面板探测失败、已登录用户的同步异常、更新、公告。看到旧缓存不代表按钮始终可见；另测离线点“知道了”后的回退。同步异常按钮只失效失败且未加载中的来源，不走 F24 两个资料按钮的忙态和冷却。

**提醒与已读不是同一张表**：[弹窗](../../lib/xboard/widgets/xb_announcement.dart)自动或手动展示后，`_NoticeProgress.shown` 在会话内记录整批已提示版本；`opened` 只在未读详情实际展示后更新该条，并异步尝试持久化。没有已读记录或 `updatedAt` 增大才算未读；自动打开时按全部未读的 `createdAt` 降序、同时间按 ID 降序选首条。[正文分区](../../lib/xboard/providers/display_snapshot.dart)结合品牌、面板范围与展示归属；[已读映射](../../lib/xboard/util/notice_read_store.dart)使用 `currentUserIdHash()`，不是正文分区键。合并同 ID 时保留较新版本并移到末尾，超过 128 条从首项淘汰。仅看列表不算已读，界面消除未读也不证明已落盘。

**宽窄切换负控**：公告成功时间与退避计时保存在组件实例内。让内容宽度跨 840 再返回，分别验证原定退避、五分钟查新和已提示记录；实例被替换不等于保留原计时。

**查新与正文缓存**：可见时通常成功后 5 分钟再查，返回时若无等待中的退避且距成功已满 1 分钟，可立即重查。可恢复错误依次等 1、2、4、8、16、30 分钟，之后保持 30 分钟；不可恢复错误停止定时查新。另有网络恢复补读。[正文快照](../../lib/xboard/util/notice_read_store.dart)读取不按 TTL 过期，空列表或序列化后超过 512 KiB 尝试删除，写入失败不阻止在线展示，不能保证旧磁盘记录已清除。

同一份公告有两条读取路径：符合登录及 bootstrap 条件时，`noticeDiskSnapshotProvider` 可先按展示分区读取缓存；`noticeStateProvider` 还要求至少一个可见读者才发起在线请求。可恢复错误可保留同归属旧内容供手动打开；不可恢复错误隐藏入口，成功空列表则以空态覆盖旧展示并在有分区键时尝试删除该分区正文。自动提醒必须是当前在线读取结果，且首页活跃、无优先更新或遮挡路由，展示前再核对会话和结果身份。只看缓存徽标不能证明本轮联网成功。

公告保留后端 HTML，并支持 Markdown 转换后复用 HTML 展示。`23d710c5` 在展示前整批写已读；`aa0dd07d` 改为展示回调后整批写，正式版改为逐条写。A62/B63：前台可见时定期查新，后台停查；自动提醒直接展示发布时间最新的一条未读正文，手动「查看公告」打开全部列表（有公告才显示，更新优先），只在一条详情实际显示后合并该版本已读，不为标记重取列表；退出后迟到公告的暂缓项不能由渲染测试关闭。

- **归类／要求**：自有。保留当前公告和已读能力；历史只授权修销毁后Ref与重复弹窗，退出后的迟到公告明确暂缓（REQ-NOTICE）。
- **原版0.9.2**：原版没有面板公告/按账号已读表，不与原版更新通知混同。
- **当前品牌实现**：[notice_provider.dart](../../lib/xboard/providers/notice_provider.dart)要求ready/已登录，未就绪或游客不请求便返回空态；当前只读第一页；本地面板先筛 `show=true`，再按 sort 升序、ID 降序取前 5 条，隐藏项不占名额，服务再过滤 `show=true`，只在这批内选最新未读，不是全站按发布时间取最新；明确读取失败传播 AsyncError。过滤后可能为空，SDK 也会把部分异常 `data` 兼容成成功空列表（例如 HTTP 200、`status: fail`、`data: []` 已到达公告解析器），不能据空列表断定后台无公告；[notice_read_store.dart](../../lib/xboard/util/notice_read_store.dart)按当前认证Token的SHA256前8位保存已读（空Token或读取异常回退anon），不是稳定账号ID，弹窗入口有实例打开状态与mounted检查。
- **依赖／平台／接缝**：输入F01/F05/F03/F14；显示依赖F21；Token分区随认证值变化；同账号重登且Token改变时可能重新未读，不承诺每次登录必然重现；分区不等于所有迟到UI回调都有会话门禁。无公告专用底座接缝。
- **回归入口与必测分支**：[已读存储](../../test/xboard/util/notice_read_store_test.dart)、[打开生命周期](../../test/xboard/widgets/notice_open_lifecycle_test.dart)、[正文HTML](../../test/xboard/golden/notice_content_html_test.dart)；弱网、销毁、重复点击、退出后回调分别核对。
- **限制／状态**：[当前弹窗](../../lib/xboard/widgets/xb_announcement.dart)核对登录状态、会话代次与 `displaySnapshotKeyProvider` 展示分区；详情另查当前路由，实际展示后才记已读。UB-GAP-09 的历史暂缓范围与现行保护须分开，未由组件测试证明所有退出、迟到与落盘交错。

<a id="f26"></a>
### F26 邀请、佣金、提现与分享链接

**邀请码取消负控**：[读取与生成](../../lib/xboard/providers/invite_provider.dart) 在等待读写排队前消耗本轮生成许可。分开测三种情况：已发出信息读取后页面失效、仍在排队未读取就失效、发起生成后收到 cancelled。第一种和第三种有归还许可的分支，第二种可能在进入读取时提前退出；另核 SDK 待确认标记和会话代次。许可变化不等于请求已发或一定重发。

**生成邀请码**：[SDK 的 invite/save](https://github.com/wvjh3z/Xboard_sdk/blob/main/lib/src/panels/xboard/apis/xboard_invite_api.dart) 虽用 GET 但按写操作处理。提交后再取邀请信息，找 `status=false` 且内容非空的可用码；未确认时不能仅凭 GET 方法重发。见[并发与未知结果负控](../../test/xboard/sdk/boolean_write_http_test.dart)。

[提现预检](../../lib/xboard/pages/withdraw_commission_dialog.dart)只接受首批 0–10 条的计数，11 是异常结果而非更高资格；不表示用户总流水最多 10 条。[客户端服务](../../lib/xboard/sdk/xboard_service_impl.dart)直接经 SDK HTTP 读取 `user/info` 的 `commission_balance` 和 `invite/details` 首页十条，先验原始响应再计数。有效空页为不足，损坏或矛盾响应为无法核实，不按好友数或未经核验的 `total` 放行。

[已发放流水](../../lib/xboard/services/withdraw_eligibility.dart)在 `23d710c5` 和 `aa0dd07d` 已拒绝重复 ID（整页失败，不是去重后计数），并优先取内层非空 total、否则取外层核页长。A62/B63 另查正整数分、页内累计安全范围，逐层校验 total 且要求一致。负控：10 条有效记录、内层 10 外层 11，旧判断可放行、新判断拒绝；重复 ID 两侧均拒绝。见[资格负控](../../test/xboard/sdk/withdrawal_record_count_test.dart)。[分享复制](../../lib/xboard/widgets/xb_copy_action.dart)写入中拒绝重复点击，成功状态维持 3 秒，页面失活后不采纳旧反馈；见[复制回归](../../test/xboard/pages/share_copy_test.dart)。

返佣页的首批记录数用于展示：空时不显示条数，满 50 显示至少 50。资格另取首批 10 条。提现要求余额至少 200 元且已发放记录至少 10 条，资格通过后进入表单才取渠道，只接受本轮返回的方式，失败或空列表可重试、不可提交，不回退本地列表。提交前重查余额与已发放流水，金额变化须重新确认，并非提交时再取渠道。划转也在写前重读余额。`/user/transfer` 传分，`/user/ticket/withdraw` 传方式与账户、不传金额。见[金额 HTTP 回归](../../test/xboard/sdk/commission_amount_http_test.dart)。提现与划转共用会话操作锁，结果不明时重开弹窗仍只能核对；余额变化不能证明原操作成功，提现申请成功也不等于打款。见 UB-GAP-23 和现行金额契约。

**申请受理不等于冻结余额**：提现调用成功后页面可释放互斥。隔离环境按“工单审核中→划转佣金→主余额抵单”核对每笔余额；本地 `UserController.transfer` 不以待审工单为前置条件，不把申请提示视为已打款。与未知结果的会话锁分开验证。

**提现取消时序**：在二次核对余额和流水时关闭页面或更换服务，先查是否停止写入。进入写调用后，[会话账本](../../lib/xboard/providers/invite_provider.dart)按结果类型决定待核对，`XbNetwork` 含取消也算；即便 SDK 能证明零派发，界面仍可能进入待核对。相同认证代次重建服务不会自动解除。不能从 UI 反推请求已到服务器。

**客户端下载分享**：[分享地址](../../lib/xboard/providers/share_link_provider.dart)在当前缓存实例按 API 端点复用五分钟，缓存公共主备地址，不缓存个人邀请码。[复制文案](../../lib/xboard/widgets/xb_share_links.dart)只含下载地址和浏览器提示，不附邀请码、不改 URL。普通「分享好友」游客也可用。邀请返佣页仍须取得有效码才开放复制。持码的当前可见邀请页[恢复前台](../../lib/xboard/pages/commission_read_view.dart)可只读复核；邀请码刷新中或失败时不提供旧码复制。端点缓存与页面旧值分验：同一会话和服务的页面切址后刷新失败，仍可能复制旧链接；成功返回禁用则隐藏分享区。

**官网邀请（工作区）**：独立读取 [OfficialSiteList](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#官网邀请)。[分享测试](../../test/xboard/pages/share_copy_test.dart)验站名列表、无底色链环、根域、子目录、有无尾斜杠、IPv6、端口和大小写，复制仅含完整邀请地址；[HTTP 组件测试](../../test/xboard/pages/commerce_read_http_test.dart)验失败重试到系统剪贴板调用；[邀请码测试](../../test/xboard/pages/commission_input_test.dart)验首次无码、创建未确认只查询、换号迟到、单次码恢复前台与窄屏双倍字号。SDK `test/core/http/official_sites_test.dart` 覆盖匿名换址、禁用、空列表及插件专用冷却。普通「分享好友」不加入该区域。

- **归类／要求**：自有。保留现有商业业务；接口写入不自动套用读取重试（REQ-API）。渠道与金额细节取CONTRACTS，未明确的新业务规则不由文档推断。
- **原版0.9.2**：原版没有邀请返佣或ShareLink。
- **单次邀请码再次创建（工作区）**：[页面回归](../../test/xboard/pages/commission_input_test.dart)验证创建结果不明、查询得码、刷新无码、主动重新获取、复制新码。[双品牌 HTTP 回环](../../test/xboard/providers/invite_request_lifecycle_test.dart)和[直接 SDK 查询交叉用例](../../test/xboard/sdk/invite_dispatch_recovery_test.dart)应在确认期间仅保存 1 次，用尽后明确创建才累计 2 次。SDK `test/panels/xboard/apis/user_centric_responses_test.dart` 另验旧阳性回包、迟到空列表、内层失败和无效码不能误解除保护。
- **当前品牌实现**：[invite_provider.dart](../../lib/xboard/providers/invite_provider.dart)加载邀请信息和佣金记录，也保留 `withdrawConfigProvider`。旧版对照和正式版的[提现弹窗](../../lib/xboard/pages/withdraw_commission_dialog.dart)均直接调用 `widget.owner.getWithdrawMethods` 取渠道，不依赖该 Provider 的缓存；分享页复制链接到剪贴板，未接系统分享面板；无邀请码并不等于每次重读都创建：自动生成许可在首读前消耗；若首读返回前 Provider 被销毁且本轮原有许可，返回时会归还该许可；只有读到确实无码、页面仍有效、写操作未占用、无待核对资金操作且没有生成结果待确认，才调用 generateInviteCode。页面仍有效时若首读失败，同一会话重进不会重新获得生成许可；失败态的「刷新邀请码」只查询。成功查到无码且没有待确认写入后，才可点「重新获取邀请码」再次授权；已有邀请码或生成结果未确认时仍只查询。见[失败后重查负控](../../test/xboard/pages/commission_input_test.dart)。成功后重读；写结果未确认时，页面只查询，不重复创建；[invite_commission_page.dart](../../lib/xboard/pages/invite_commission_page.dart)与[commission_records_page.dart](../../lib/xboard/pages/commission_records_page.dart)消费；[share_link_provider.dart](../../lib/xboard/providers/share_link_provider.dart)为guest接口，enabled=false是正常未配置态。
- **依赖／平台／接缝**：输入F03/F05/F14；分享页面[share_friend_page.dart](../../lib/xboard/pages/share_friend_page.dart)可不依赖登录。邀请码创建状态按SDK会话隔离，但内存中的写结果待核对状态不提供重启/跨设备幂等。无专用底座接缝。
- **回归入口与必测分支**：[invite_request_lifecycle_test.dart](../../test/xboard/providers/invite_request_lifecycle_test.dart)、[invite_dispatch_recovery_test.dart](../../test/xboard/sdk/invite_dispatch_recovery_test.dart)、[commission_amount_http_test.dart](../../test/xboard/sdk/commission_amount_http_test.dart)、[commission_input_test.dart](../../test/xboard/pages/commission_input_test.dart)。
- **限制／状态**：字段/并发回归不等于真实提现到账、剪贴板交互或后端支付链成功；没有专属ShareLink设备证据时保持待验。

<a id="f27"></a>
### F27 首页实时流量与速度单位

工作区：双品牌 macOS 新装默认关闭菜单栏网速，升级保留，用户重启后保持选择。速度卡从 `FixedList` 按末项下标读取，上传与下载独立按显示值和单位更新；窗口隐藏或切页暂停监听。另验节点刷新只驱动按钮、测速及刷新冷却按单调时间恢复、首页保活切页时取消出口 IP 探测，恢复按需补查。详见[设备验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/PLATFORM_REGRESSION.md#桌面系统代理与排除网络)。

**停止负控**：`SetupAction._stop` 本地清空当前和累计值，底层 `resetTraffic` 不等待远端完成，UI 零值不证明 Core 已清桶；[已发出的采样](../../lib/providers/actions/common.dart)在等待两次读取后分别回填，没有再次检查运行代次。应测停止后迟到响应，不能从清空动作推断之后必然保持零值。另分 [Core 崩溃回调](../../lib/manager/core_manager.dart)：停止运行计时不等于经过 `_stop` 清零。预置非零值，在无读取在途时断核，观察旧末帧与重连首帧。Core 采用独立秒桶，不是每两次 Dart 读取间的平均值。

[运行时刷新](../../lib/providers/actions/setup.dart)在有启动时间且应用可见时立即采样，随后每秒触发；macOS 非安全模式且启用托盘速率时隐藏也可采样。每轮用 `updateTraffic().whenComplete(_updateRunTime)` 排序；[流量动作](../../lib/providers/actions/common.dart)遇在途读取直接返回，不排队。当前与累计读取均向 [Core](../../core/connection.go) 传 `onlyStatisticsProxy`，并发读取、分别处理失败；当前值读取失败不追加零帧，已有末帧可能继续显示。隐藏暂停采样不清零；仍有效的停机请求走到 `_stop` 清理时才清序列和累计值。`onlyStatisticsProxy` 只选统计桶。对参与统计的连接，Core 建连时取链的 `Last()`（首元素），按代理表中的出口类型判直连；自定义名的 Direct 仍排除，查不到该名则计入代理桶。

- **归类／要求**：自有展示+复用流量provider。维护约束：实际实时流量、套餐额度和节点延迟不能混为同一指标；单位转换依据当前代码，不将界面标签当原始单位。
- **原版0.9.2**：原版`lib/providers/app.dart`的Traffics维护流量序列，来自Core流量读取。
- **当前品牌实现**：[xb_traffic_adapter.dart](../../lib/xboard/shell/adapters/xb_traffic_adapter.dart)读取 `trafficsProvider` 末帧，空列表用0；[xb_speed_card.dart](../../lib/xboard/shell/tabs/home/xb_speed_card.dart)将字节/秒乘 8 按十进制换算，非正值显示 0 Kbps，低于 1 Mbps 取整 Kbps，1 至不足 100 Mbps 保留一位，达到 100 Mbps 取整，首页延迟另读 F12 独立状态。[macOS 托盘](../../lib/common/tray.dart)用 `Traffic.trayTitle` 的字节率，不乘 8。测宽及重绘合并已由 Swift 迁至 [Rust](../../plugins/rust_api/rust/src/tray/macos/status.rs)，类型检查不代替 AppKit 实机重绘。
- **依赖／平台／接缝**：输入底座Traffics，F08运行切换影响流量源；依赖F21布局。FA-traffics为直接复用锚点，图标/布局变化不应改单位或样本选择。
- **回归入口与必测分支**：[运行时计时](../../test/providers/setup_action_test.dart)、[分路读失败](../../test/providers/common_action_test.dart)、[末帧适配](../../test/xboard/shell/adapters/xb_traffic_adapter_test.dart)、[首页速度卡](../../test/xboard/shell/tabs/xb_speed_card_test.dart)。另验先选单位再舍入：124999 B/s 显示 1000 Kbps，125000 B/s 显示 1.0 Mbps，12500000 B/s 显示 100 Mbps。真实 Core 采样、切换统计范围与停机后迟到结果另验。
- **限制／状态**：Provider替身测试不证明真实吞吐；不把速率与接口返回的累计流量/套餐剩余互换。

<a id="f28"></a>
### F28 品牌浏览器UA与底座globalUa

[底座 Request](../../lib/common/request.dart)的预发布查询会读 GitHub 发布列表，遇 Dio 异常可改查 Atom 并用 HEAD 探测；均沿用底座 `dio` 的 `browserUa`。这是上游更新分支，不是 F15 面板更新的备用地址。[请求测试](../../test/common/request_test.dart)的回退断言不等于逐请求 UA 实测。

- **归类／要求**：自有HTTP政策+复用底座通用UA。品牌管理流量按平台固定浏览器UA，用户已撤销强制覆盖底座globalUa；撤销覆盖的出处为REQ-IPV6及PATCHES接缝点#7（2026-06-09历史决定）。三条链分别按实际消费者核对，不以UA策略承诺网络可达。
- **原版0.9.2**：原版`lib/state.dart`的GlobalState.ua读取patchClashConfig.globalUa并回退packageInfo.ua，B1-globalua定位此getter。
- **当前品牌实现**：按三个实际来源核对。
  1. [XboardUserAgent.current](../../lib/xboard/config/xboard_user_agent.dart) 经 [XboardReleaseHttp](../../lib/xboard/services/xboard_release_dio.dart) 提供给 SDK `httpConfig` 和品牌 Dio 工厂。Bootstrap、密文下载、端点竞速、更新镜像探测及应用内安装包下载均走此链；历史 `XB_SUBSCRIBE_UA` 仍在品牌配置中读取，不是这些请求的实际 UA。
  2. 通用设置的 [UserAgentsView](../../lib/views/config/user_agents.dart) 写 `globalUa`；底座 Profile 下载由 `_clashDio` 给客户端安装 `findProxy`，在回调执行时取 [GlobalState.ua](../../lib/state.dart)，回退 `packageInfo.ua`。[生成 Core 配置](../../lib/common/task.dart)另以 `realPatchConfig.globalUa ?? defaultUA` 写 `global-ua`，默认值来自 [SetupAction](../../lib/providers/actions/setup.dart)。修改底座选择不覆盖品牌管理请求。Core 的 HTTP 规则源有非空自带 User-Agent 时优先用它；缺失或空才回退全局值，不能只查生成配置。
  3. 底座 [browserUa](../../lib/common/constant.dart) 供 [Request](../../lib/common/request.dart) 的 `dio`、`releaseDio` 和品牌 [exit_ip_probe](../../lib/xboard/services/exit_ip_probe.dart) 使用。首页 F11 与更新地区探测 F16 均属此链，不能与更新镜像探测混同；外跳后的浏览器 UA 由浏览器决定。
- **依赖／平台／接缝**：输入平台身份，作用F02/F03/F06/F14/F16/F18（教程回退阅读器也使用品牌UA）；B1-globalua只标底座依赖。[支付渠道图标加载器](../../lib/xboard/services/payment_channel_icon_loader.dart)没有设置该品牌 UA，浏览器实际请求与第三方 SDK 也不保证使用它。
- **回归入口与必测分支**：[平台字符串](../../test/xboard/config/xboard_user_agent_test.dart)、[密文下载请求头](../../test/xboard/services/encrypted_subscription_service_test.dart)（替身仅断言 Mozilla 前缀及不含 flclash）、[SDK 初始化配置](../../test/xboard/bootstrap_sync_phase_test.dart)、[底座 UA 选择](../../test/views/user_agents_test.dart)与[配置生成](../../test/common/task_test.dart)。分别验默认值与自选值下各消费者的实际请求头；iOS 字符串测试不扩大 P07 发行范围。
- **限制／状态**：固定UA值取源码，不在文档复制版本；远端UA模板当前未接入，不因上游默认UA更新直接覆盖品牌通道。

## 平台兼容与支持范围

[系统版本支持决定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#系统版本支持跟随原版)以原版 **v0.9.2** 为准。[v0.9.2](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/README.md) 与[当前底座 v0.9.5](https://github.com/chen08209/FlClash/blob/deba70d80d2af509171f9c6465de9d14719f0399/README.md) 均写 Windows 10+、macOS 12+。声明与成品冲突时保留设备待验，不单独提高品牌系统下限；原版的 Android x86_64、Windows 便携 ZIP 等不自动进入品牌正式发行矩阵。

[正式工作流](../../.github/workflows/release-package.yml)的 Windows/Linux ARM64 使用 Flutter master 源码安装通道，固定 stable 3.50.4 提交 `fd84ba6db81a704a5cc59ea539c3ecc244c930b3`，Runner 分别为 `windows-11-arm`、`ubuntu-24.04-arm`；其余目标（含 macOS ARM64）使用 stable 3.50.4。其他工具版本联查 [native_toolchain](../../tool/native_toolchain.json) 与锁文件。两个品牌共用平台链，各自身份、签名、资源及设备结果按 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md) 核对。

| 平台 | 当前发行目标/格式 | 源码门槛与依赖 | 实测与待确认 |
| --- | --- | --- | --- |
| Android | arm64-v8a、armeabi-v7a APK；不发行 x86/x86_64 | [app](../../android/app/build.gradle.kts) 的 minSdk 继承 `flutter.minSdkVersion`；core/service/common、xboard_android 和 [gomobile 的 androidapi](../../android/core/build.gradle.kts) 取[版本目录](../../android/gradle/libs.versions.toml)的 24。app targetSdk/compileSdk 均为 37，不是最低系统版本 | [历史 A #141 双 APK](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run141/README.md) 确认 minSdk 24；新包须复查合并清单、ABI、版本码和签名，不承诺任意 32 位设备可装 |
| Windows | AMD64、ARM64 setup.exe | [Inno](../../windows/packaging/exe/inno_setup.iss) 声明 MinVersion=10.0，排除 Win7；[VC 策略](../../tool/windows/vc_runtime.json) 的 x64 最低 14.44.35211.0，ARM64 最低 14.52.37029.0；教程/客服 WebView 依赖分别核对 | [verify_bundle](../../tool/windows_architecture.py) 分架构查 Release 目录的 PE 与 `data/app.so` 的 ELF。`EnableLoopback.exe` 为独立 x86 工具；ARM64 下标为 x64 的 `vcruntime140_1.dll` 须另过签名和 ARM64X 检查。不能代替最终安装器和各系统实测 |
| macOS | AMD64、ARM64 DMG | [Xcode工程](../../macos/Runner.xcodeproj/project.pbxproj)部署目标12.0，Info.plist继承该值；插件/最终Mach-O最低版本仍需成品核验 | macOS12是工程声明，不是全系统实测；当前无本轮Mac实机记录，Gatekeeper/Keychain及插件行为待验 |
| Linux AMD64 | AppImage、DEB、RPM | [DEB依赖](../../linux/packaging/deb/make_config.yaml)：libsecret、WebKitGTK4.1、libsoup3、libcurl；[RPM](../../linux/packaging/rpm/make_config.yaml)声明libsecret/WebKit/libsoup/libcurl，两种包的该依赖表都未声明 appindicator；包名和可运行性需目标发行版验证。实际ELF/glibc和打包库另验 | 不宣称所有Linux通用；Runner Ubuntu22.04是打包基线，不是所有用户发行版的保证。AppImage客服使用浏览器，仍不能推断整个包无系统依赖 |
| Linux ARM64 | AppImage、DEB；无ARM RPM | 架构专属原生库/ELF及实际包依赖；GitHub原生目标，VDS模拟构建路线退役 | 无本轮原生设备兼容矩阵；不得在x64宿主测试通过后写ARM64设备通过 |
| iOS | 无当前正式发行目标 | 没有根级 iOS 应用工程；插件源码和共享平台分支见 P07 | 未承诺支持；新增目标须独立评估与授权 |

**历史成品边界（UB-GAP-03）**：[原版 v0.9.2 ARM64 DMG](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run141-fix/README.md) 和[品牌 A #141](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run141/README.md) 均为 plist 12、Core/sqlite3/objective_c 的 Mach-O 最低 13。#141 的 AMD64、ARM64 DEB 所需 GLIBC 符号最高分别为 2.35、2.39。以上不能外推到 Intel DMG、其他 Linux 格式或 A62/B63。升级时逐包复查 Mach-O 切片、ELF 解释器、动态依赖和版本符号，再按系统和发行版做设备验证。

## 两品牌与平台依赖矩阵

### 品牌维度：共享实现不等于身份可共用

| 检查对象 | 品牌A / OmoFly | 品牌B / 袋鼠加速 | 唯一来源与检查方式 |
| --- | --- | --- | --- |
| F01—F28业务规则 | 同一套品牌业务代码 | 同一套品牌业务代码 | 本文各F项；测试名带brand_a/b不能单独证明使用了真实发布配置 |
| 包名、scheme、服务、目录、默认端口 | 独立A身份 | 独立B身份；不允许中文的内部标识使用daishu | [brands.json](../../tool/identity/brands.json)、[brand_identity.dart](../../tool/brand_identity.dart)，逐品牌检查注入结果；不在本文复制常量值 |
| 显示名、图标、字体 | A显示名/资源 | B中文显示名/资源及必要ASCII名称 | [图标校验](../../tool/test/system_icon_assets_test.dart)、[品牌B Android源资源回归](../../tool/test/android_brand_icon_resources_test.py)（不覆盖A及最终包全部图标）、[Windows标题](../../tool/test/windows_title_encoding_test.py)；显示名与包名不同层 |
| API、Bootstrap/fallback、客服标识 | A受限输入 | B受限输入 | flavor/Secrets按构建授权取得；本文不记录端点、密码或Token。[资源检查](../../tool/check_fallback_assets.py)对 APK 核验 fallback 和应用内 logo，Linux 核对构建目录及传入的发行包，Windows/macOS 核对构建目录中的 fallback。不能代替最终 EXE/DMG、接口或客服配置核验，也不能拿 A 输入替 B |
| 原签名/升级/内部编号 | 本品牌旧包连续性 | 本品牌旧包连续性 | 最终APK签名和versionCode、Windows安装身份、macOS Bundle ID；对应[品牌正式契约](../../tool/check_android_release_contract.py)和F19。原证书验签缺口见UB-GAP-08；产品版本/底座版本/Actions序号不是同一个编号 |
| Android内部码 | 同品牌产品构建号加策略偏移 | 同品牌产品构建号加策略偏移 | [android_version_policy.json](../../tool/android_version_policy.json)当前offset=1000000；旧main源码直接赋flutter.versionCode，但旧最终APK仍须读取实际ABI输出；不把产品build、原生码和Sentry release当一个值 |
| 跨分支编号唯一性 | 目标为同品牌全发布历史唯一 | 目标为同品牌全发布历史唯一 | 新版上传前按[品牌账本](../../tool/release_number_reservation.py)预留，绑定 run、SHA 和来源 ref；失败不回收，整批[回读](../../tool/confirm_release_inventory.py)成功才推进源分支下限。UB-GAP-07 另核旧分支、本地与外部 CI。B #132/#146 重复 build35、#244/#245 部分出包说明分支计数不等于可用号 |
| 原生构建和分发 | A 的前缀及证书 | B 的前缀及证书 | 保留[预演与 AppVersion 映射](../../tool/release_plan.py)、setup/rust_api 开关拒绝、[原生输入输出关联](../../tool/release_proof.py)、[批次验收](../../tool/release_review.py)和手动「客户端质量检查」原生测试。升级时重核 gomobile AAR、Core/Helper 复制位置、macOS 签名与 UUID、Gradle 变体、插件的实际路由和不支持组合。仅对使用 Go 底座的版本采用本轮原生测试规则 |
| Sentry release与符号 | A发布身份 | B发布身份 | [项目检查](../../tool/test/sentry_projects_test.py)、每目标构建证据；只读核对当前结果见STATUS，不复制数量到本表 |
| 数据迁移及清理 | 仅A可证明归属的记录/目录 | 仅B可证明归属的记录/目录 | F05/F19/F20；A/B/原版三者并存、退出、卸载交叉负控，不能按进程显示名推断所有权 |

### 各平台安装/退出边界

**矩阵核对**：[工作流](../../.github/workflows/release-package.yml)的 `all` 包含 Android 与六个桌面目标。`desktop` 只选 Windows AMD64、Linux 双架构、macOS 双架构，不含 Windows ARM64；`desktop-except-linux-amd64` 再减 Linux AMD64。验收 P02 时须单查 `windows-arm64` 或 `all` 的对应任务，不能凭目标名称判断。

**先判发行入口是否可用**：新 OpenChamber 机的构建目录规则禁止签名材料进入运行目录。当前本地 Android 发布器在源码副本内落地签名，不能按原样在该机发正式版。检查[本地发行前提](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUILD_RELEASE.md#android-本地试编与产物核验)，另核 SDK 生成、两个 ABI 的最终签名和符号覆盖。此约束不表示 GitHub Actions 同样不可用。

**从任务追到文件**：[发行上下文](../../tool/prepare_release_context.dart) 默认不开 Windows ZIP，RPM 只在 Linux AMD64 默认启用；[发行管线](../../tool/release_pipeline.py)的 `package_arguments` 指定 Android 双 ARM 拆包，`expected_artifacts` 与 `normalize` 核对产物。表单默认 Android；[项目约定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#本机构建环境退役)是获准构建后，除非明确指定单目标，否则为指定品牌选择“全部平台”。`all` 每品牌 7 个平台任务对应 11 个安装包（2 APK、2 EXE、2 DMG、2 AppImage、2 DEB、1 RPM）；这是预期集合，实际批次见[正式版交接](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/release-a62-b63.md)。

**更新选包与安装分验**：[XbUpdateService._resolveAbi](../../lib/xboard/services/xb_update_service.dart) 在 Android 按运行二进制 `Abi.current()` 选包；Windows 优先读 `PROCESSOR_ARCHITEW6432`，缺失再读 `PROCESSOR_ARCHITECTURE`，不含 ARM64 则取 x64；[Linux/macOS](../../lib/xboard/util/unix_update_abi.dart) 缓存 `uname -m` 结果，失败或无法识别时按进程 ABI 兜底。应用内下载交接前，[matchesUpdatePackage](../../lib/xboard/services/xb_update_package.dart) 分查 APK 容器与清单、Windows PE 结构、AppImage ELF 架构与 SquashFS 边界；不验证安装器内载荷架构，也不恢复已取消的客户端 SHA256 校验。复验：[ABI](../../test/xboard/services/update_abi_test.dart)、[容器](../../test/xboard/services/xb_update_package_test.dart)，Windows 环境变量和转译进程仍需原生核对。

P01—P07对应系统入口、原版依赖与品牌差异。四个正式平台均检查F01—F28；Linux按格式、macOS按架构拆分原生验收。下表只记录不同点，避免将同一业务政策复制四遍。系统支持按[已确认的兼容原则](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#系统版本支持跟随原版)核对，工程声明、产物约束和设备证明分列。

| ID / 平台 | 原版0.9.2依赖入口（相对原版根；固定commit见上） | 当前品牌接入／必须保持 | 回归入口与原生验收 |
| --- | --- | --- | --- |
| P01 Android ARM64 / ARMv7 | `android/app/src/main/kotlin/com/follow/clash/MainActivity.kt`、`android/app/src/main/kotlin/com/follow/clash/ServiceController.kt`、`android/app/src/main/kotlin/com/follow/clash/TileService.kt`；`lib/core/lib.dart`的CoreLib（由CoreController选择）；Gradle及gomobile | F01/F08沿Service/VPN生命周期；F19用品牌applicationId与运行通道，AGP兼容和sourceSet资源独立；仅 APK 安装插件的手工注册已退役，[MainActivity](../../android/app/src/main/kotlin/com/follow/clash/MainActivity.kt) 仍手工加入 App、Battery、Link、Service、Tile、WifiSsid 六个插件，F16 由 [xboard_android](../../plugins/xboard_android/pubspec.yaml) 注册 ApkInstallerPlugin；[路径清单](../../plugins/xboard_android/android/src/main/res/xml/xboard_update_file_paths.xml)仅开放内外缓存的 `update/`，交接时临时授权读取该 URI，未预检未知来源安装授权。安装拒绝与通知拒绝分别验证，调起不证明安装完成；F17原生Crisp；F18平台WebView | [安装插件及路径](../../tool/test/android_update_paths_test.py)、[Android身份/通道](../../tool/test/android_brand_identity_test.dart)、[真实Gradle身份/AGP兼容](../../tool/test/android_brand_identity_gradle_test.py)、[真实Flutter插件版本码](../../tool/test/android_version_gradle_test.py)、[APK资源契约](../../tool/check_android_release_contract.py)。设备必须覆盖旧正式包更新、权限拒绝、后台/磁贴、VPN断连、客服；不发行x86。非首页启停边界见UB-GAP-14。TV及通知/启动器资源待验见UB-GAP-13/15。 |
| P02 Windows AMD64 / ARM64 | `windows/runner/main.cpp`、`lib/core/service.dart`的CoreService、`lib/providers/actions/system.dart`、`lib/common/proxy.dart`、`services/helper`、Inno模板 | F08/F13借Core/Helper和系统代理；F19提前数据目录锁及专属服务；F16安装准备先捕获本品牌代理归属，停进程后按归属清理；VC 检查在文件安装后收尾。`GetCustomSetupExitCode` 在 VC 失败时返回 4000，静默待重启时返回 3010，两者均不放行启动。卸载沿独立入口，确认前已尝试卸载 Helper、停止进程，并在旧程序存在时运行 `--clear-stale-proxy`；可选用户数据清理另需交互确认；MinVersion=10.0、CloseApplications/RestartApplications为品牌显式声明，原版v0.9.2未声明，不将未声明解释为Inno默认禁用。品牌额外VC门禁、可选安全数据清理、WebView退出修复保留；停止前按安装目录的完整映像路径核验进程，卸载服务前检查命令及运行 PID 归属；没有最终退出握手。`InitializeUninstall` 在确认前已有停止副作用，取消后检查实际运行状态 | [原版事件顺序](../../tool/test/windows_upstream_installation_test.py)、[VC原生进程](../../tool/test/windows_vc_runtime_process_test.ps1)、[目录安全删除](../../tool/test/windows_brand_data_cleanup_test.ps1)、[WebView退出](../../tool/test/windows_webview_shutdown_test.py)。原生Windows需覆盖中文路径、已运行覆盖/取消、Helper、代理及junction竞争。非首页启停边界见UB-GAP-14。 |
| P03 macOS AMD64 | `lib/core/service.dart` 的 CoreService、`macos/Runner/AppDelegate.swift`、`macos/Runner/MainFlutterWindow.swift`、`macos/Runner/Info.plist`、`macos/Runner.xcodeproj/project.pbxproj` 的 FlutterGeneratedPluginSwiftPackage；退出沿底座 SystemAction | 相对 `deba70d8` 另有 macos/Podfile，核对 CocoaPods、SPM 与最终库。F19 注入 Bundle ID 和显示名，另验 Keychain 与偏好隔离；F16 浏览器下载 DMG；F17 桌面 WebView 聚焦，F18 教程 WebView；F22 [package_environment](../../tool/release_pipeline.py) 单独指定 x86_64 并排除 arm64，逐库核对切片与 dSYM | [发行环境](../../tool/test/release_pipeline_test.py)、[macOS成品清单](../../tool/test/macos_final_inventory_test.py)、[符号回执](../../tool/test/sentry_macos_receipt_validation_test.py)、[存储恢复](../../test/xboard/sdk/token_storage_recovery_test.dart)。[浏览器换源测试](../../test/xboard/widgets/xb_update_browser_sources_test.dart)不证明下载或安装完成；原生 Keychain、Gatekeeper、Finder/Dock、下载取消、DMG 覆盖及退出待设备证据。非首页启停边界见 UB-GAP-14。系统下限/成品依赖边界见 UB-GAP-03。 |
| P04 macOS ARM64 | 与P03入口共用，但原生运行库和符号必须是ARM64 | 不能将AMD64清单/测试结果当ARM64结果；原版亦有声明12与部分Mach-O minOS13矛盾，用户要求系统支持跟随原版，不擅自改门槛 | 与P03相同入口按ARM64独立跑；对照原版实际成品及macOS12/13设备，具体矛盾见UB-GAP-03对应STATUS，不能用Xcode部署目标代替成品检查。非首页启停边界见UB-GAP-14。 |
| P05 Linux AppImage AMD64 / ARM64 | `linux/runner/my_application.cc`、`lib/core/service.dart`的CoreService、`lib/providers/actions/system.dart`、`lib/common/path.dart`、`services/helper/src/service/linux.rs` | F19品牌应用/Helper/单实例/目录；F16 在暂存前验证镜像归属，替换前复核路径，回滚和启动前核对已安装文件身份（UB-GAP-20）。[安装阶段](../../lib/xboard/services/xb_appimage_install.dart)替换后，若提交重启或请求退出抛错，先尝试取消等待，再恢复备份；恢复失败保留备份，路径进入内部异常；界面只提示手动安装，不能要求用户从提示中找路径。进入[重启脚本](../../lib/xboard/services/xb_appimage_restart.dart)后按 F16 核对 `exec` 失败恢复与宿主差异（UB-GAP-28）；等待旧 PID 超时或新进程已启动后崩溃均不触发该回退，备份可能保留，未有统一清理策略；F17浏览器环境净化及格式识别，F18仍有回退阅读器。ARM64正式构建走GitHub，VDS路线已退役 | [替换与 exec 失败恢复](../../tool/test/update_handoff_test.dart)、[旧 PID 等待与取消](../../tool/test/appimage_restart_test.py)、[浏览器环境](../../tool/test/crisp_appimage_browser_test.dart)、[品牌原生路径](../../tool/test/brand_data_runtime_test.py)。真实AppRun、系统代理/Helper、HOME符号链接、外链子进程与新旧进程交接另验；两个架构ELF各查。非首页启停边界见UB-GAP-14。系统下限/成品依赖边界见UB-GAP-03。 |
| P06 Linux DEB / RPM | 同Linux底座：`linux/runner/my_application.cc`、`lib/core/service.dart`、`lib/providers/actions/system.dart`、`lib/common/path.dart`、`services/helper/src/service/linux.rs`；另有`linux/packaging/deb`、`linux/packaging/rpm` | 客服继续内嵌WebKit，教程回退行为不变；共享Linux下载代码不等于支持包管理器自动覆盖，继承 AppRun 变量不构成镜像归属证明（UB-GAP-20）；核验失败或缺失变量时返回installFailed并提示手动安装。RPM现行仅AMD64 | [WebView身份](../../tool/test/linux_webview_identity_test.py)、[原生发行迁移](../../tool/test/native_release_migration_test.py)、[包脚本夹具](../../tool/test/linux_release_packages_test.py)；替身 systemd 不证明真实服务已卸载，真实包依赖、安装/卸载、systemd及WebKit辅助进程须目标发行版验收，不能套AppImage浏览器结论。非首页启停边界见UB-GAP-14。系统下限/成品依赖边界见UB-GAP-03。 |
| P07 iOS | [原版编辑器](https://github.com/chen08209/FlClash/blob/7fd417fb9a9a277c6a9339a8ac87f907df7c25f7/lib/pages/editor.dart) 使用 `TargetPlatform.iOS`，原版无品牌 Crisp 插件 | [品牌插件](../../plugins/crisp_chat/pubspec.yaml) 声明 iOS `FlutterCrispChatPlugin`，不表示正式应用支持 iOS。应用自己的 [SupportPlatform.currentPlatform](../../lib/enum/enum.dart) 只识别 Windows、macOS、Linux、Android，其他平台抛 `UnsupportedError`；无根级 iOS 工程和正式任务 | 查插件 `ios/`、应用枚举、[CoreController](../../lib/core/controller.dart) 与发行上下文。只核对共享影响；新增工具链、签名、打包和设备验证须另行评估授权，不列通过 |

**按需连接与权限**：[按需设置页](../../lib/views/config/on_demand.dart)的定位权限永久拒绝后，Android 转应用详情、Windows 经确认再转隐私设置、macOS 显示指引，Linux 无此定位权限入口。Android 另查[电池限制](../../android/app/src/main/kotlin/com/follow/clash/plugins/BatteryPlugin.kt)：小米无限制名单与其他系统的电池优化豁免分验。不能把读取 Wi-Fi 名称失败、通知拒绝和无法获 VPN 授权合成一个故障。

**原生分支复验**（两品牌分别记录）：

- **P01**：[AppPlugin.onRequestPermissionsResultListener](../../android/app/src/main/kotlin/com/follow/clash/plugins/AppPlugin.kt) 收到通知权限结果后设置跳过标记并回调 `true`，拒绝通知仍可继续启动链。[状态机替身](../../android/tests/app/ServiceStateMachineTest.kt) 传 `false` 验的是取消分支（UB-GAP-26）。[原生状态机](../../android/app/src/main/kotlin/com/follow/clash/ServiceStateMachine.kt) 无 App 网关时不会弹通知和局域网请求，VPN 启用时必须已有 VPN 权限；缺局域网权限且栈为 system/mixed 时检查 gVisor 回退。通知、局域网、VPN 与安装授权分别验；[ApkInstallerPlugin](../../plugins/xboard_android/android/src/main/kotlin/com/follow/clash/xboard/ApkInstallerPlugin.kt) 的 `ACTION_VIEW` 调起不证明安装完成。另验通知请求中普通 Activity 脱离回 false、配置重建仅解绑及重绑后拒绝仍回 true。
- **P02**：[客户端](../../lib/xboard/services/xb_apk_downloader.dart) 用 `ProcessStartMode.normal` 无参数启动交互安装器，保留句柄，不指定原目录、不立即退出。与 `deba70d8:windows/packaging/exe/inno_setup.iss` 安装后调用 `ClearStaleProxy` 不同，品牌 `PrepareToInstall` 只在捕获成功时尝试清理；捕获失败仍执行停服、停进程。分验安装准备前取消、停进程后取消和卸载确认前停止，取消不保证旧实例仍在运行。卸载确认前旧 EXE 的 [Rust 清理](../../plugins/rust_api/rust/src/proxy/windows.rs)按本地地址和端口释放判定，不做安装器那套品牌路径核验。`usPostUninstall` 另按安装目录字符串清理匹配注册项，包括静默卸载。负控：Inno 等待终止超时仍可能尝试清理已捕获的代理；另记旧进程是否退出，不与代理工具的 5 秒预算混算。
- **P03/P04**：[AppDelegate](../../macos/Runner/AppDelegate.swift) 不因最后窗口关闭自动终止；系统终止请求发通知并返回 `terminateCancel`，Dock 重开发另一通知。沿 [Rust 观察器](../../plugins/rust_api/rust/src/window/macos/mod.rs) 到 [WindowManager](../../lib/manager/window_manager.dart)，分别查 `onWindowShouldTerminate` 请求退出、`onWindowActivate` 显窗。两种架构分别复验；浏览器打开不证明 DMG 安装成功。
- **P05**：[XbAppImageRuntime.identify](../../lib/xboard/services/xb_appimage_owner.dart) 联查 AppRun 标记、当前可执行文件、fd 1023 挂载、FUSE 进程与共同管道。无法确认则拒绝替换。最终复核与 rename 非原子；`exec` 失败恢复由**发起更新的旧实例**提供，`29ac7572` 后工作区的 Bash 修复不能倒推到 A62/B63。实际设备须从修复版再发起更新。生产脚本第六参固定新镜像身份，文件被替换或改成目录时可在 `exec` 恢复陷阱安装前返回 125。旧五参目录阻断夹具的 `restore_failed` 日志不是这一路的必要条件。
- **P06**：[品牌注入](../../tool/brand_identity.dart) 改写服务名和安装路径。[DEB](../../linux/packaging/deb/make_config.yaml) 仅 `remove` / `purge`、[RPM](../../linux/packaging/rpm/make_config.yaml) 仅卸载参数 `0` 时进入 Helper 清理；unit 非符号链接且 `ExecStart` 整行匹配才尝试停用、删除 unit、重载。`systemctl` 失败可被忽略；升级、异品牌路径及符号链接均须做保留负控。

**三个 Linux 判断不可互代**：[System.isAppImage](../../lib/common/system.dart) 只查 `APPIMAGE` 键是否存在，命中就不走 Helper，`authorizeCore` 拒绝提权；其他 Linux 还看 systemd。F17 客服看 AppRun 与当前程序，F16 自替换另看挂载和守护进程。用继承了空值或旧变量的 DEB/RPM 分别验这三条链。

**登录自启与连接自启**：桌面 [AutoLaunch](../../lib/common/launch.dart) 管系统登录入口，不等于 `initStatus` 中的 `autoRun`。Linux [自启文件](../../plugins/rust_api/rust/src/launch/linux.rs) 存在不等于 `Exec` 仍能指向卸挂后的 AppImage；macOS [SMAppService](../../plugins/rust_api/rust/src/launch/macos.rs) 不存在时返回 false。`_apply` 等待设置但不检查布尔结果，分别验开关、系统注册及下次登录。

**桌面退出共同边界（P02—P06，UB-GAP-25）**：[Core 生命周期](../../lib/core/desktop/lifecycle.dart) 普通 `stop` 要求确认退出，最终 `close` 可容忍未确认。[SystemAction.handleExit](../../lib/providers/actions/system.dart) 经[退出协调器](../../lib/providers/actions/system_exit.dart) 尽力清理资源、关窗、关 Core、退出应用；三秒 watchdog 可先行请求退出。复验[生命周期](../../test/core/desktop/lifecycle_test.dart)与[退出顺序](../../test/providers/system_action_test.dart)，再查真实 PID、代理、DNS 与 TUN 恢复；不引入 U05 的额外严格协议。

## 模块迁移后的运行时文件基线

**先查全量，再查下表。** A62、B63 和 `29ac7572` 分别对照 `deba70d8`，均新增 1107 个路径，删除 `.github/release_template.md`、`.github/workflows/{build,pages}.yaml`。既有桌面 `.cc` 和 `.swift` 改动是 [Linux](../../linux/flutter/generated_plugin_registrant.cc)、[Windows](../../windows/flutter/generated_plugin_registrant.cc)、[macOS](../../macos/Flutter/GeneratedPluginRegistrant.swift) 生成注册。新增文件不在 35 项中，至少另查 [GLOBAL 合并](../../core/xboard_global.go)、[桌面启动诊断](../../lib/core/desktop/startup_diagnostic.dart)、品牌业务目录、仓内插件、原生注册及构建钩子。生成注册只能证明仓库中有接线，不能代替最终软件包验收。

**当前口径（2026-12-19，`deba70d8` → A62/B63 与 `29ac7572`）**：相对上游的既有改删路径 108 个（105 M、3 D），其中 **35 个改动的手写运行时文件**：26 Dart、4 Go、4 Rust、1 Kotlin。只计算既有文件，不含自有新增、测试、生成物、清单、安装器和构建工具。下列数量不是接缝数，也不是授权上限。

相对原 29 项，另有固定测速 `core/delay.go`、`core/hooks.go`、`lib/core/interface.dart`、`lib/models/core.dart`，静态订阅 `core/profile_base.go` 及启动失败页 `lib/pages/error.dart`。`core/protocol.go` 已在早期清单内，不重复计数。下列阶段说明按当时的代码解释，完整路径以本节表格为准。

2026-12-15，R68 和 R96 在 R49–R66 的基线上新增两个运行时文件，当时合计 **29 个**。`lib/providers/state/proxies.dart` 的代理许可须与 `SetupAction` 对照：离开排除 Wi-Fi 不得仅凭运行计时恢复系统代理，旧回执不能解锁新请求。`lib/providers/database.dart` 的 `Profiles.commitFileRefresh` 须与 `RiverpodProfileSyncPort` 一起核验：同步与手选任一顺序都保留新元数据和最新选择，数据库提交至流回读之间的窗口不能漏测。升级时分别运行 `setup_action_test.dart` 与 `riverpod_profile_sync_port_selection_test.dart`。

R49–R66 当时沿用 27 个运行时文件。升级时在 `setup.dart` 复查已排队的启停、恢复与传输超时不能提前放行清理；对照 `bootstrap.dart` 的品牌启动校验，实测首页、托盘、自动启动和 Flutter 磁贴。启动拒绝必须保留已排队的配置应用，SSID 连续变化不能留下运行中的旧监听；停止不等待启动归属校验。Android 独立原生启动与 Flutter 接管分别验收。

2026-12-15，R30–R48 在下方历史比较起点上新增两个上游运行时文件，手写运行时文件合计 **27 个**。新增 `lib/providers/actions/setup.dart` 只读检查已应用 Profile，`android/app/src/main/kotlin/com/follow/clash/plugins/ServicePlugin.kt` 只读确认同一停机意图下的原生状态。`lib/providers/actions/proxies.dart` 增加分组发布代次校验；`lib/main.dart` 在 Linux 目录锁冲突时补显式唤起。升级须保留手工连接、切模式不误判、拒停保留配置、迟到分组不覆盖新配置及无会话总线的静默唤起对照。下方跨版本分组已按当前 35 个文件重算。

2026-12-14，客户端 `bda8f5b6` 加 R1–R12 复核修复，对照 `deba70d80d2af509171f9c6465de9d14719f0399`。上游既有改删文件 93 个（含长行滚动测试适配），其中手写运行时文件 **25 个**。这是当时的中间快照，不能作为当前完整清单。登记、构建期变换与行为验收仍分别核对，见[逐项审计及迁移结果](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/seam-review-20261214/README.md#处理后复核)。

按 `7fd417fb` → `be847366` → `deba70d8` 的上游同路径变动分组。以下以 `--no-renames` 比较同一路径，先复核连续两轮变动的 18 个文件，重点看启动顺序、状态发布、窗口行为、编辑器和内核兼容。路径重叠不代表发生过冲突。

| 优先复核组 | 路径（花括号展开） |
|---|---|
| 连续两轮变动（18） | `android/app/src/main/kotlin/com/follow/clash/plugins/ServicePlugin.kt`、`core/protocol.go`、`lib/{application,bootstrap,main}.dart`、`lib/common/{constant,window}.dart`、`lib/core/interface.dart`、`lib/database/database.dart`、`lib/manager/window_manager.dart`、`lib/models/{clash_config,core}.dart`、`lib/pages/{editor,error}.dart`、`lib/providers/actions/{proxies,setup}.dart`、`lib/providers/database.dart`、`lib/ui/scaffold/scaffold.dart` |
| 仅最近一轮变动（14） | `core/hooks.go`、`lib/common/{link,protocol,proxy,tray}.dart`、`lib/core/desktop/{helper_client,launcher,lifecycle}.dart`、`lib/providers/config.dart`、`lib/providers/state/proxies.dart`、`plugins/rust_api/rust/src/proxy/windows.rs`、`plugins/rust_api/rust/src/tray/macos/status.rs`、`plugins/rust_api/rust/src/window/{mod,windows/mod}.rs` |
| 最近一轮未变动（3） | `core/{delay,profile_base}.go`、`lib/common/path.dart` |

Windows 复核 Rust 正式信号订阅前的同线程激活交接；Linux 核对 `activate-window` 替换，macOS 核对重开及终止通知移交。CodeForge 插件已恢复上游。长行回归保留原宽度下限，按布局结果最多等六帧。升级时检查插件是否仍仅从键盘调用 `FindController.show/hide`，以 `test/xboard/config/editor_shortcuts_test.dart` 分别验证查找、替换、Escape、鼠标按钮、剪贴板和输入法。窗口复核保存尺寸优先、最小尺寸先于定位；托盘复核菜单和实际快捷键注册一致。跨平台符号夹具要同时携带 `tool/cmake/xboard_sentry_targets.cmake`。

在客户端根目录复算上述 108 个改删路径；比较当前工作树时去掉 `29ac7572`，另查未跟踪文件和子模块状态。升级时替换为**新真实上游**，先查全量差异中的新增路径、删除和改名，再按职责与上表逐项对照。即使数量相同也要核对进出项；文件移入自有插件后，仍需验证下方 `MODULE-` 定位对应的能力。

```bash
git diff --no-renames --ignore-submodules=dirty --name-status deba70d80d2af509171f9c6465de9d14719f0399 29ac7572 --
git diff --no-renames --ignore-submodules=dirty --diff-filter=MD --name-status deba70d80d2af509171f9c6465de9d14719f0399 29ac7572 --
```

## 接缝与复用锚点索引

两表按行为关联 [PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md) 与 [FLCLASH_ANCHORS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/FLCLASH_ANCHORS.md)。本次对照的 125 个机器定位中，`SEAM` 前缀 90 个、`MODULE-` 自有模块 10 个、其他定位或复用符号 25 个。升级时用 ID 双向核对新增、迁移和退役，再查 PATCHES 中无专用锚点的文件及调用者；定位数不等于文件数或逻辑接缝数。首次 IPv6、模式切换后 IP 等待和移除品牌 GEO 调度均不新增底座接缝。

| 索引组 → 行为 | 既有文件/入口与锚点 | 升级/退役判据 |
| --- | --- | --- |
| S01 启动/HTTP → F01/F02/F04/F13/F14/F15/F21/F22/F28 | `lib/main.dart`：`SEAM1-httpoverrides`（实际定位 `XboardModule.bootstrap`）、`SEAM1-runapp`（`launch.handoff`）、`SEAM-sentry-startup`、`A1-globalstate-init`（`bootstrap.init`）、`A4-init-error`、`E1-fluttererror-onerror`；`lib/bootstrap.dart`：`A5-providercontainer`、`SEAM-bootstrap-update`、`SEAM-bootstrap-welcome`；`B1-globalua` 在 `lib/state.dart` 定位 `GlobalState.ua`，非品牌浏览器 UA | 早期监控 → `bootstrap.init` 内[首次 TLS/IPv6](../../lib/xboard/config/xb_tls_defaults.dart)与[一次性浅色迁移](../../lib/xboard/config/xb_brand_defaults.dart) → 建容器 → 安装 `HttpOverrides.global`、`request.attach` → 品牌同步启动 → 应用交接 → `bootstrapAsync`。已有配置无待办时，缺 IPv6 标记也要保留用户选择；不恢复启动后监听写入。 |
| S01 启动窗口 → F01 | `lib/bootstrap.dart`：`SEAM-bootstrap-silent-launch`；`lib/common/window.dart`：`SEAM-startup-window-owner` | 联查 `lib/main.dart` 的 `onSilentLaunchKnown` 形态条件、迁移前后回调、`showWhile` 超时释放和错误页 `prepareBoundInitFailure` / `showBoundInitFailure`。先等动态色、目录锁及配置读取，未知静默值期间不保证抑制显窗。上游须覆盖已知静默值后、慢迁移前静默生效、激活优先、迟到绑定复核和失效请求隔离，才能按等价范围退役。尺寸策略另见 S09。 |
| S02 身份/存储 → F01/F05/F19/F20 | `SEAM-instance-entry`、`MODULE-instance-lock`、`SEAM-bootstrap-lock`、`SEAM-brand-support-root`、`SEAM-profile-db-open`；`lib/xboard/storage/data_directory_lock.dart`、`lib/common/path.dart`、`lib/database/database.dart` | 只有原版在品牌数据目录、跨安装路径、多进程与busy/重试契约全部满足后才评估退役；需原生锁/迁移负控，不仅单进程单元测试 |
| S03 Profile/连接/节点复用 → F06/F08/F10/F12 | `B3-putprofile`、`B4-deleteprofile`、`B5-addprofileformurl`（`addProfileFromLink`）、`B8-profiles-put`、`B8-profiles-del`、`C3-currentprofileid`、`FA-proxiestabstate`、`FA-isstart`、`FA-corestatus-provider`、`FA-corestatus-enum`、`B6-profile-normal`、`FA-startbutton`（`CommonAction.toggleRunning`，非首页连接球直接调用）；`FA-proxygroupview`与`FA-proxycard`是原版页面参照，品牌节点不直接复用这两个Widget | F06保存边界见[PATCHES登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌订阅保存边界调整2026-11-01)。多数是复用锚点，不意味着修改上游方法。返回值、失败回滚、延迟应用及selectedMap变化时，先审对应F项，不强行保留旧底座实现。单节点测速在途与设备验收边界见 UB-GAP-21。 B4/B8 删除是底座参照，品牌停用确认后直接清文件与库行；B5 是链接导入，不是品牌文件刷新。 |
| S04 模式 → F09/F10/F11 | `SEAM-brand-mode-menu`、`SEAM-brand-mode-write`、`SEAM-brand-mode-load`；`FA-brand-mode-default` 与 `FA-changemode` 定位上游默认值和执行 | 复用默认 `Mode.rule`；[品牌策略](../../lib/xboard/config/xb_mode_policy.dart)在加载、写入时将 `direct` 归一为 `rule`，托盘只列智能/全局。另验[出口 IP](../../lib/xboard/providers/exit_ip_provider.dart)最后一次切换后自动探测至少等 1 秒，路由通知不能提前放行。只延迟品牌自动探测，不延迟 `changeMode`，不引入配置回执。 |
| S05 平台身份/Helper → F13/F16/F19 | `SEAM-brand-constants`、`SEAM-brand-protocol`、`SEAM-brand-default-port`、`SEAM-brand-helper-binary`、`SEAM-brand-windows-helper`、`SEAM-brand-helper-registry`、`SEAM-brand-linux-helper`、`SEAM-brand-linux-webkit`；原生Manifest/Runner/安装器另见PATCHES品牌注入记录 | 同名字段不等于同一用途。必须分别核对进程、锁、目录、服务、scheme、端口和窗口系统标识；不能将显示名替换当隔离完成 |
| S06 构建/资源/符号 → F02/F16/F17/F19/F22 | `SEAM-android-plugin-compat`、`SEAM-sentry-gomobile`、`SEAM-sentry-go-hook`、`SEAM-sentry-windows-rust`（历史 ID，现 [Rust 符号捕获](../../plugins/rust_api/hook/xboard_symbols.dart)覆盖四端）、`SEAM-native-output-encoding`、`SEAM-native-cache-content`、`SEAM-native-helper-toolchain`、`SEAM-sentry-rust-profile`、`SEAM-sentry-helper-profile`、`SEAM-sentry-linux-symbols`、`SEAM-sentry-linux-runtime-copies`、`SEAM-sentry-macos-pods`、`SEAM-sentry-macos-runner`、`SEAM-sentry-windows-c-language`、`SEAM-sentry-windows-symbols`；Android #4系列sourceSet及身份注入 | 原生hook环境/空缓存/中文路径/行尾/最终资源必须从正式入口验证；资源或符号生成器迁移后，不能只保留旧文件名或放宽清单检查 |
| S07 Windows安装/卸载 → F16/F19/F20 | `SEAM-windows-vc-runtime`、`SEAM-windows-prepare-chain`（现定位 `ssPostInstall` 的 VC 收尾）、`SEAM-windows-owned-data-cleanup`、`SEAM-windows-uninstall-data-gate`；[Inno 模板](../../windows/packaging/exe/inno_setup.iss) | 另查 `PrepareToInstall`：先捕获代理归属，核验 Helper 命令及服务 PID 对应映像（PID 为 0 须已停止），再停进程，仅捕获成功才请求清理代理。`XbCanStartApp` 要求 VC 已检查、无阻断且无需重启。仅非静默卸载、用户明确选“是”才请求清理品牌数据，默认保留。 |
| S08 客服/教程窗口 → F16/F17/F18/F22 | `MODULE-crisp-focus-windows`、`MODULE-crisp-focus-linux`、`MODULE-crisp-focus-macos` 位于 `plugins/xboard_desktop`；`SEAM-tutorial-webview-shutdown`、`SEAM-tutorial-mutex-compat` 仍在 Windows CMake | [原生窗口负控入口](../../tool/test/crisp_desktop_compat_test.py)仅在明确开启的 Windows/Linux 测试主机运行，与实窗开关、重复点击、退出分别验；macOS 尽力激活，不因未抢到焦点而废弃有效会话 |
| S09 外壳/主题 → F21/F23/F27 | `SEAM9-home`、`D3-navitem-freezed`、`D4-pagelabel-enum`；`FA-toolsview` 为 F23 保留的适配方法参照，未找到品牌生产调用；`FA-traffics` 是 F27 直接使用的 provider；`lib/manager/window_manager.dart` 与 `lib/common/window.dart` 复用品牌标题和[尺寸策略](../../lib/xboard/config/desktop_policy.dart) | 品牌壳独立于原版仪表盘。底座默认 `system`；S01 按品牌首次迁移到 `light`（含旧 `system/dark`），成功后尊重选择。字体另见 UB-GAP-19。桌面优先使用已存尺寸，否则初始 1280×800，最小 1000×680；不恢复旧主题默认补丁。 |

以下是同一 S01—S09 索引的补充定位。它们已经在机器清单中，不新增逻辑接缝或改动上游文件。

| 归属 | 既有机器 ID | 应保护的品牌行为 |
| --- | --- | --- |
| S01 / F01 | `plugins/xboard_desktop` 的 `MODULE-startup-window-windows`、`MODULE-startup-window-linux`、`MODULE-startup-window-macos` 定位 `showStartupWindow` | 主窗口未挂接时允许重试，Rust 不可用时仍可请求显窗；与 S08 的客服窗口分开验。 |
| S01 / F22 | `SEAM-sentry-core-attempt`、`SEAM-sentry-core-exit`、`SEAM-sentry-core-observer` | 品牌 Windows/macOS 的[启动观察](../../lib/core/desktop/startup_diagnostic.dart)仅对 `DirectCoreLease` 采集启动期退出码；Helper 不提供该项。[生命周期](../../lib/core/desktop/lifecycle.dart)在清理前截止观察，仅对仍有效的失败请求通知观察器。不外推至 Linux。 |
| S02 / F05、F20 | `MODULE-preferences-queue`、`MODULE-preferences-commit`、`MODULE-preferences-snapshot`、`SEAM-preferences-facade-revision`、`SEAM-preferences-facade-reload` | 写入顺序、成功后提交内存快照、旧 reload 不覆盖新值；同时检查底层存储与上层缓存。 |
| S03 / F06、F08、F10、F12 | `SEAM-core-legacy-setup`、`SEAM-selection-invalidate`、`SEAM-selection-owner`、`SEAM-delay-current-result` | 兼容旧 setup 输入；[选择队列](../../lib/providers/actions/proxies.dart)不能把旧回执直接当当前线路。另验同组新请求拒绝后较早成功的回滚基准补偿，换配置、控制器或另有新选择时不可串写。 |
| S05 / F13、F19 | `SEAM-brand-helper-unit`、`SEAM-brand-external-links-disabled` | Linux Helper unit 按品牌隔离；禁用品牌外部协议唤起不等于禁用桌面二次激活。 |
| S09 / F21、F27 | `SEAM-prism-brand-host`、`SEAM-macos-tray-measured-line` | Prism 宿主保留品牌页面兼容层；macOS 托盘文字测宽与菜单栏重绘单独验证。 |
| S01 / F01、F21 | `SEAM-startup-activation-sink`、`SEAM-startup-activation-windows`、`SEAM-init-error-surface` | Rust 尚未订阅时的二次激活、窗口显示与错误页主题；不能把激活回执当成就绪。 |
| S02 / F06、F20 | `SEAM-profile-refresh-queue` | 同 ID 订阅刷新保留并发手选，区分数据库提交与内存回读。 |
| S03 / F01、F06、F08 | `SEAM-profile-start-check`、`SEAM-profile-start-binding`、`SEAM-profile-run-settled`、`SEAM-applied-profile`、`SEAM-android-stop-ack` | 校验当前账号和配置；分别验证初始化、普通启动、原生停止确认与清理。 |
| S03 / F06、F09、F10 | `SEAM-brand-global-binding`、`SEAM-brand-global-policy`、`SEAM-brand-global-merge`、`SEAM-group-publication` | [Setup](../../lib/providers/actions/setup.dart) 仅在无脚本且有 `profileBase` 时查询[当前品牌托管索引](../../lib/xboard/config/xb_global_policy.dart)。[运行时合并](../../core/xboard_global.go)保留自带 GLOBAL 组，静态节点按原序，节点同名另改运行引用；无静态名称时用 `include-all-proxies`，并非按静态类型拒绝。旧快照不得覆盖新组。 |
| S03 / F12 | `SEAM-delay-budget`、`SEAM-delay-transport-guard`、`SEAM-delay-fixed-action`、`SEAM-delay-owned-result`、`SEAM-delay-event-owner` | 排队与实际探测分预算，核对结果归属、共享事件抑制及过期样本。 |
| S03 / F12 | `SEAM-delay-fixed-input`、`SEAM-delay-budget-output`、`SEAM-delay-go-input`、`SEAM-delay-go-output`、`SEAM-delay-go-budget`、`SEAM-delay-go-outcome` | Dart/Go 请求、返回字段及旧端缺字段、超时优先级要成对复核。 |
| S05 / F08、F13 | `SEAM-proxy-resume-permit`、`SEAM-system-proxy-result`、`SEAM-windows-proxy-ownership` | [代理状态](../../lib/providers/state/proxies.dart)要求未暂停、已启动且有恢复许可；分查代理回执与归属。Helper 服务名、注册表键还需按 S06 验注入。GEO 由[上游 Core](../../core/geo.go)按配置更新，不再联动 VPN 连接，不恢复品牌七天任务、事件等待器或时间戳写入。 |
| S06 / F19、F22 | `SEAM-native-remap-toolchain` | Rust 工具链、源码根路径重映射与符号匹配，不能只验文件存在。 |
| S09 / F09、F21、F23 | `SEAM-brand-keys-host`、`SEAM-brand-keys-search`、`SEAM-brand-keys-editor`、`SEAM-brand-keys-tray`、`SEAM-brand-keys-mac-menu` | 桌面全局热键、查找、编辑器、托盘和 macOS 菜单分别检查；保留文本编辑。标题使用 `WindowHeaderContainer.title`。 |

## 未使用功能与待核对的间接影响

**反查示例（U03）**：macOS [托盘分组菜单](../../lib/common/tray.dart)用过滤前的组，可选点和执行底座整批测速。整批结束推进 `sortNum` 后，品牌列表可能重新过滤。分别核对托盘候选、品牌列表与首页选中项；托盘测速不能套用 F12 品牌按钮的预算。

U项同时列出明确暂缓的品牌增强，但不把已使用的底座能力归为未使用；尤其 U04 保留底座恢复能力，品牌入口已移除，U05保留正常退出，详见各行。

| ID / 分类 | 用户要求与当前源码事实 | 影响链、回归及处理 |
| --- | --- | --- |
| U01 原版仪表盘布局：未使用 | [Application](../../lib/application.dart) 在形态 A 挂载 [XboardAppShell](../../lib/xboard/shell/xboard_app_shell.dart)，使用 Home/Nodes/Shop/Mine，宽屏另列设置；不采用 `lib/views/dashboard/dashboard.dart` 布局 | 复查 F08—F13/F21、S09。上游只改布局可不接入；共享 action、主题或 provider 变化须用品牌壳验证，至少覆盖宽窄切换及从设置返回。 |
| U02 上游 IP 探测展示/缓存：未使用于品牌卡片 | F11 [首页八源](../../lib/xboard/services/exit_ip_probe.dart)同轮优先有效 IPv4，无 IPv4 才用有效 IPv6；F16 [更新地区七源](../../lib/xboard/services/xb_update_region.dart)独立限时 3 秒，不偏好地址族。均不读取上游 `outbound_ip.dart` / `routed_probe.dart` 缓存 | 共享 [RouteTracker](../../lib/providers/route_state.dart) 是变化通知，不是就绪条件。复验 S04：自动探测取最后切模式后 1 秒与最后通知后 300 ms 的较晚时点，快速切换重计，手动重试立即执行；慢应用仍靠后续路由变化复测。真实路由见 UB-GAP-02。 |
| U03 隐藏超时节点：用户不需要，但存在间接影响 | 用户要求不接入；[proxies状态](../../lib/providers/state/proxies.dart)的 `filterGroupsState` 在空查询时经 `visibleGroupsState`，非空时先搜索再走 `_hideTimeoutProxies`，仍读配置。`nodesView`、F08 的 `hasConnectRoutes` 与 F12 的 `testGroupDelay` 都读过滤后的 `proxiesTabStateProvider`，嵌套组另有原始组查询 | 旧配置或带配置的底座恢复可带入 true；[过滤实现](../../lib/common/compute.dart)保留选中项、子组和不可探测类型；其他项保留无记录或正值，过滤后为空则恢复传入的组成员。按 `delaysAtLastTestBatchProvider` 快照过滤，刷新时机见 [F10](#f10) 和[底座批次测试](../../test/providers/state_derived_test.dart)，不因品牌单点收尾立即重滤。首页回退项需单独验证（UB-GAP-04）；列为已知源码影响、未修复，非期望规则。下一步需真实provider+旧配置回归，分别对照旧 true、全超时、选中项、首页原始组、连接门禁和实际测速成员；[整组动作夹具](../../test/xboard/shell/adapters/group_delay_production_boundary_test.dart)替换了该 Provider，不能证明过滤链 URLTest/Fallback 的非空 now 优先于显式锁；两项全超时、锁 a 而 now=b 时可只剩 b，高亮目标 a 无可见行。复验勾选、锁定和实际测速成员。 |
| U04 统一备份恢复协调：明确暂缓 | 旧版设置可进入恢复，A62/B63 起品牌[设置页](../../test/xboard/shell/tabs/xb_settings_page_test.dart)不提供入口。底座 [BackupAction](../../lib/providers/actions/backup.dart) 在文件复制或数据库恢复失败时尝试 `putBack`；主库提交后的缓存清理、MITM 或配置写入失败不在该补偿范围内 | 复查 F06/F20/F23、UB-GAP-05，分别验入口和底座恢复。现有写入队列不覆盖全部恢复路径；不新增根容器覆写来统一恢复与订阅写入。 |
| U05 严格退出握手/安装全局门禁：明确不采用 | 普通退出跟随上游。S07 的 Helper、代理归属、VC 校验和 F15/F16 弹窗按最新强更状态及忙态限制关闭，都是局部保护。不能据早期按名称停止的记录删除当前保护 | 按 P02/P05/P06 分验。AppImage 的[镜像归属](../../lib/xboard/services/xb_appimage_owner.dart)、[替换交接](../../lib/xboard/services/xb_appimage_install.dart)和[失败回退](../../lib/xboard/services/xb_appimage_restart.dart)是独立能力；不能确认归属则拒绝替换。等待旧 PID 退出不证明网络清理完成。 |
| U06 非正式平台：未交付 | [正式 workflow](../../.github/workflows/release-package.yml) 的 `all` 仅 Android、Windows、Linux、macOS；Windows ARM64 属 P02，`all` 和 `windows-arm64` 包含它，`desktop` 与 `desktop-except-linux-amd64` 不包含。iOS 无发行目标 | 按 P07 核对共享插件源码和枚举；不能用桌面组合任务代验 Windows ARM64，亦不能据插件源码推定 iOS 可交付。新增目标先评估工具链、依赖与签名，再取得授权。 |

## 缺口索引与证据边界

以下只关联行为ID和影响，实时状态及关闭证据唯一维护在Docs/STATUS/CONTRACTS；不在这里另维护“全通过”表。

| 局部缺口 | 相关行为／平台 | 当前状态维护入口 |
| --- | --- | --- |
| UB-GAP-01 | F01/F05/F08/F19/F22 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-02 | F09,F11 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-03 | P03/P04/P05/P06 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
| UB-GAP-04 | F08/F10/F12/U03 | 当前状态与关闭条件统一见[STATUS缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)，不在本表另行更新进度 |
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
| UB-GAP-17 | F06/F19/F23 | 配置品牌停用外部协议；区分遗留关联、Windows 卸载清理和未品牌化分支，见 STATUS |
| UB-GAP-18 | F19/F20 | Android文档提供器，状态见同一STATUS索引 |
| UB-GAP-19 | F21/S09 | 字体选择与品牌主题衔接；状态和关闭条件见STATUS，不以默认主题对照替代选择字体验收 |
| UB-GAP-20 | F16/P05/P06 | AppImage 更新目标归属和交接期复核；设备验证与备份保留见 STATUS |
| UB-GAP-21 | F12/S03 | 单节点在途 phase 已接入节点行；受控与设备网络验收边界见 STATUS |
| UB-GAP-22 | F10/F12/S03 | 分组测速跨页与容器/会话归属；状态与关闭条件见 STATUS |
| UB-GAP-23 | F26 | 提现余额、已发放记录及渠道预检；状态与关闭条件见 STATUS |
| UB-GAP-24 | F07 | 零元订单无支付方式时的暂缓项；状态与关闭条件见 STATUS |
| UB-GAP-25 | F08/F16/P02—P06 | 桌面退出清理与进程交接证据边界；状态与关闭条件见 STATUS |
| UB-GAP-26 | F08/F13/P01 | Android 通知拒绝、真实原生回调与替身的差异；状态与关闭条件见 STATUS |
| UB-GAP-27 | F10/F12/S03 | 单点超时／临界复测与整组固定叶子、URL 预算；状态与关闭条件见 STATUS |
| UB-GAP-28 | F16/P05 | Linux AppImage 启动失败回退已在 Bash 和 Dash 上复验，成品待验；与 UB-GAP-20 的目标归属分开，关闭条件见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) |


已修复过的漏洞应成为回归条件，不成为必须复制的旧行为：全局GLOBAL被二次过滤、暂停显示为已连接、点击读取旧认证、旧异步结果串会话、IP结果被迟到通知清空、数据库中断迁移不可重入。各自测试入口见 F 项；已运行范围按[分批验证记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md)判断，不以修订文档关闭设备问题。

## 使用与维护入口

升级步骤、差异映射和补丁退役规则只维护在[UPGRADING](UPGRADING.md)；命令/测试框架只维护在[WORKFLOWS](WORKFLOWS.md)；可合并与可发布条件只维护在[ACCEPTANCE](ACCEPTANCE.md)，升级材料位置和保留规则只维护在[MATERIALS](MATERIALS.md)。下表仅说明各现有测试覆盖哪一层，不再次规定执行流程。

## 回归入口层级：存在、覆盖与实际执行分开

先分清“有文件”“测试已注册”“本次真的执行”“断言能证明什么”。[模块 CI](../../.github/workflows/xboard-ci.yml) 不会因基线增加一个链接就自动扩展。F01、F13、F20、F23、F27、F28 在[发布后反查表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#发布后工作区逐项反查)中另有 8 个不在默认模块作业命令内的 Flutter 测试，另核对桌面身份和 Helper 的编译条件。见[补跑入口](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#升级基线的条件测试与额外入口)。

F 项列出的“必测分支”是升级验收目标，不表示所列文件已经覆盖全部场景。下表说明入口性质；[第二组指定回归](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#第二组逐项核查与回归)及[原 G04 反例](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#本轮受控验证)只代表相应快照。后续工作区修复及已执行范围按 [STATUS 缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引) 逐项核对，原生及设备验收另计。

| 入口类型／实例 | 实际覆盖层 | 覆盖边界（执行方法统一见WORKFLOWS） |
| --- | --- | --- |
| `test/xboard/bootstrap_sync_phase_test.dart` | XboardModule同步接线，SDK/存储有替身 | Flutter套件；不能代替真实SDK网络或原生首次启动 |
| `test/xboard/config/xb_tls_defaults_test.dart`、`test/xboard/seam7_default_ipv6_test.dart` | 配置保存、回读、标记失败重试，已有配置缺标记仍保留 IPv6 选择；另验一次性浅色迁移 | 受控存储和参数转换；未证明真实升级数据、系统 IPv6 或 TLS 链路 |
| `test/xboard/services/xboard_network_observer_test.dart`、`test/xboard/services/subscription_triggers_test.dart` | G04 流报错后继续监听、流关闭后重查、销毁取消；D07 同会话资料成功才起算 24 小时，失败可重试 | 模拟网络流与时间；分查设备切网、订阅实际同步和账号资料请求，不把触发计数当成功数 |
| [品牌宿主](../../lib/application.dart) → [XbDesktopKeyboard](../../lib/xboard/config/desktop_shortcuts.dart) | 桌面品牌壳拦截 Escape、关闭脚手架查找及编辑器快捷键 | [品牌快捷键](../../test/xboard/config/desktop_shortcuts_test.dart)、[编辑器](../../test/xboard/config/editor_shortcuts_test.dart)；与下行手动挂载的底座测试区分 |
| `test/xboard/config/xb_mode_hotkeys_test.dart` | 测试手动挂载 HotKeyManager，注入事件流；不是当前品牌壳的挂载路径 | 证明Dart侧循环/旧direct归一，不等于操作系统快捷键注册及托盘原生交互已验 |
| `test/xboard/shell/tabs/exit_ip_lifecycle_test.dart` | 替身探测与虚拟时钟：切模式后 600 ms 路由通知，至 999 ms 不探测、满 1 秒才探测；快速切换重新计时 | 联查后台、手动重试、旧结果作废；不证明底座慢配置已应用 |
| `test/xboard/services/exit_ip_probe_test.dart`、`test/xboard/services/xb_update_region_test.dart` | 首页地址解析、IPv4 优先、IPv6 兜底及取消；地区首个有效地址、地区分组 | 不代替真实双栈网络、宿主代理和运营商路由 |
| `test/xboard/widgets/tutorial_linux_navigation_test.dart` | Linux 平台模拟下的教程导航 | 第 38 轮为历史执行记录，不证明 Linux 桌面 WebKit 或外部浏览器可用 |
| `test/xboard/widgets/xb_update_browser_sources_test.dart`、`test/xboard/widgets/xb_update_selection_test.dart` | D11 重查强更双向变化、忙态、失败与明确撤回，选源与浏览器分支 | 受控弹窗及交接替身；另验 Android 返回手势与系统安装 |
| `test/xboard/services/xb_update_https_routing_test.dart` | 回环HTTPS/CONNECT及生产Dio策略 | 真实本地连接与证书夹具；不连接生产API，不代表所有用户运营商/系统路由 |
| `tool/test/android_brand_identity_gradle_test.py` | 实际Gradle/AGP的身份DSL和插件兼容 | 不是版本码专项；在准备好JDK/Gradle的授权主机运行，不能因.py而称轻量本地检查 |
| `tool/test/android_version_gradle_test.py` | 真实 Flutter Gradle 插件、AGP 单/双 ABI 版本码及旧策略负控 | 正式 workflow 单列调用。`check_android_release_contract.py` 核对最终 APK 的包名、版本、ABI、清单及安装链。CI 与本地均要求密钥库和 APK 签名证书匹配独立的 A62/B63 历史指纹，升级保留双品牌密钥库连同 APK 一起被替换的负控；覆盖安装另按 UB-GAP-08 留证 |
| `tool/test/crisp_appimage_browser_test.dart` | 直接执行生产格式识别/环境净化及真实无害子进程 | 独立main脚本，不是testWidgets；[distributor_preflight.py](../../tool/distributor_preflight.py)使用打包工具包图；实际命令见WORKFLOWS的回归入口选择 |
| `tool/test/windows_upstream_installation_test.py` | 安装器顺序及归属负控；非 Windows 主机有 rustc 时也执行 Rust 代理部分失败与停止重试夹具 | 原生端口策略负控仅 Windows；非 Windows 的结构检查不证明 ISCC 安装、取消或卸载 |
| `tool/test/appimage_restart_test.py` | 旧 PID、超时、取消、宿主工具；另以备份测试截断、缺文件、目录阻挡、缺解释器、新旧均无效和执行后返回 126/127 | `/bin/sh` 必测，另跑本机存在的 Bash、Dash；`XFLCLASH_TEST_BASH` 可额外指定 Bash 5.1 或 5.2 可执行文件，六参测试还模拟丢失 EXIT |
| `tool/test/update_handoff_test.dart` | 模拟 `/proc`、临时镜像及真实子进程；分验归属不明、交接期间换文件、`exec` 失败与新进程启动后退出 | 客户端包图先有 UB-GAP-28 回退对照 28/28，再有 UB-GAP-20 扩展夹具 38/38，不能相加。正式 distributor、受限 `/proc`、双品牌双架构成品从修复版再更新另验 |
| `test/views/resources_view_test.dart`、`test/providers/geo_resource_action_test.dart` | 上游 GEO 资源页开关、间隔与手动动作回执；品牌七天调度和等待器已移除 | 另验 `core/geo.go` 自动更新、旧配置显式关闭及设备文件下载；历史品牌事件夹具不再是入口 |
| 成品脚本/原生设备 | APK资源签名/版本、PE、Mach-O、ELF、系统服务、WebView及真实业务 | 按各P项分别取得品牌/架构证据；这里只提供入口，不声明本轮执行或自动关闭G项 |

## 第三方依赖对应关系

按 `pubspec.lock` 的 `dependency` 字段，旧对照 `23d710c5` 至 A62/B63 与 `29ac7572`，直接运行依赖 61 → 53、直接开发依赖 17 → 17、传递依赖 176 → 170。同底座原版 `deba70d8` 分别为 34、13、149。`win32` 6.4.0 从直接改为传递依赖；`file_picker` 12.3.0 → 13.3.3，复查[底座文件选择](../../lib/common/picker.dart)。

旧 `window`、`tray`、`proxy`、`launch_at_startup`、`app_links`、`wifi_ssid` 已不在新锁文件。复查[窗口](../../lib/common/window.dart)、[托盘](../../lib/common/tray.dart)、[系统代理](../../lib/common/proxy.dart)和[桌面自启](../../lib/common/launch.dart)的 Rust 调用；[链接](../../lib/common/link.dart)和 [Wi-Fi SSID](../../lib/plugins/wifi_ssid.dart) 区分 Android 原生通道、桌面 Rust。包名消失不表示对应功能退役。

反查 `lib/xboard/` 中手写 Dart 的 `package:` 导入和导出，排除 `dev/`、`generated/`、`flutter` 和本包 `fl_clash`，正式版与 `29ac7572` 各引用 35 个外部包名。这里包含 sibling SDK 和本地插件，与上文 35 个既有运行时改动文件不是同一集合。平台自动注册的插件可能没有 Dart 导入，例如 `xboard_android`。

`23d710c5` → `ee74af97` 锁文件：material_ui 1.5.0 → 1.13.0，prism_ui 0.1.2 → 0.1.3，markdown 7.3.0 → 7.3.1；flutter_riverpod 3.4.3、sentry_flutter 9.30.1、desktop_webview_window 0.4.0 未变。路径依赖版本号相同不代表实现相同，另查 gitlink、仓内插件与 [SDK 固定输入](../../tool/release-config.json)。

[pubspec.yaml](../../pubspec.yaml) 声明 Dart `>=3.10.0 <4.0.0`、Flutter `>=3.50.0`；[pubspec.lock](../../pubspec.lock) 的已解析包图要求 Dart `>=3.13.2 <4.0.0`、Flutter `>=3.50.0`。[正式链](../../.github/workflows/release-package.yml) 分别对客户端、`../Xboard_sdk` 和 [setup_hooks](../../plugins/setup/setup_hooks/pubspec.lock) 执行 `--enforce-lockfile`。主锁文件的 11 个 path 包含传递依赖 `setup_hooks`；路径版本不绑定源码内容。

原生另查 [Core](../../plugins/setup/hook/build.dart) 与 [Rust](../../plugins/rust_api/hook/build.dart) 构建钩子、[Go 模块](../../core/go.mod)及 [go.sum](../../core/go.sum)、[Rust API](../../plugins/rust_api/rust/Cargo.lock) 与 [Helper](../../services/helper/Cargo.lock) 各自的 Cargo.lock。`23d710c5` → A62/B63 变更了 Core 的 go.mod/go.sum 和 Rust API 的 Cargo.lock；这三份在 A62/B63 与 `deba70d8` 间一致。Gradle、CMake、[品牌 Podfile](../../macos/Podfile) 和 [Swift 包解析](../../tool/resolve_macos_packages.py) 仍须结合原生构建记录、最终插件及库清单核对。

| 依赖 | 品牌/底座使用关系 | 行为编号及升级检查 |
| --- | --- | --- |
| flutter_xboard_sdk | `../Xboard_sdk` 路径依赖；两个版本的锁文件均为 `1.23.3+xfork`，但 SDK `3eb13230` → `ac37daec` 有 36 个 `lib/` 文件差异 | F03/F05–F07/F15/F18/F24–F26；按实际发行提交复核请求恢复、认证、套餐节点、下载清单和订单响应，不按版本字符串判断一致 |
| freezed_annotation / riverpod_annotation | 品牌模型与 Provider 生成输入 | F02/F05/F07/F24；复核序列化、默认值、会话销毁与生成输出 |
| package_info_plus | [品牌关于](../../lib/xboard/pages/xb_about_page.dart)、[内核标签](../../lib/xboard/widgets/xb_base_version_label.dart)读取平台 `version` | F19/F21；与产品版本、内部构建号及监控身份分开核验 |
| flutter_svg | [模式说明](../../lib/xboard/shell/tabs/home/mode_info_dialog.dart)、[支付图标](../../lib/xboard/widgets/xb_payment_channel_icon.dart)直接使用 | F07/F09；区别公告 HTML 扩展与业务图标资源 |
| prism_ui / rust_api | 底座 Prism 宿主；Rust 承接桌面窗口、托盘和系统代理能力 | F01/F13/F17/F21/F27；区分品牌 Material 子树、独立窗口插件与底座 Rust 信号，核对原生注册及各架构资源 |
| material_ui | 品牌 Material 子树及业务组件 | F07/F18/F21/F23；主题、字体继承、导航/弹窗和渲染资源 |
| flutter_riverpod | 两层共享状态、监听和生命周期 | F01/F03—F12/F15/F24—F27；自动重试、dispose、watch/listen、旧会话有效性 |
| flutter_secure_storage | 主包 10.3.1、`flutter_secure_storage_darwin` 0.3.2；[生产存储工厂](../../lib/xboard/sdk/secure_storage_token_storage.dart) 的 macOS `usesDataProtectionKeychain: false` 是运行选项，不能按历史注释中的 9.2.4/3.1.3 推断当前依赖 | F05/F19/F20；Android 保留 ESP 读取、关闭算法变化迁移和出错重置；复查原生读回、Keychain 隔离与持久降级 |
| sentry_flutter | 品牌监控；[package_environment](../../tool/release_pipeline.py) 在 Windows ARM64 覆盖 `SENTRY_NATIVE_BACKEND=breakpad`，AMD64 不作该覆盖 | F01/F22；[架构与后端选择](../../tool/test/windows_architecture_test.py)、启动偏好、原生捕获、debug ID 及匹配符号 |
| flutter_inappwebview / flutter_inappwebview_platform_interface / flutter_inappwebview_windows | [教程环境](../../lib/xboard/services/tutorial_webview_environment.dart)及正文 | F18/F16；注册、数据目录、WebView2、C++退出资源及原生依赖 |
| desktop_webview_window / crisp_chat | 桌面 WebView 0.4.0；仓内 `crisp_chat` 3.0.0 的 [Android 依赖](../../plugins/crisp_chat/android/build.gradle) 为 `im.crisp:crisp-sdk:2.0.25`，Firebase Messaging 为 `compileOnly` | F17/F19/F22；窗口聚焦/销毁、原生 SDK 和 Android 资源；AppImage 仍用外部浏览器，不能从编译依赖推定推送已接入 |
| xboard_desktop / xboard_android | 品牌仓内 Flutter 插件，分别面向桌面三平台和 Android | F01/F17 核对生成注册、主窗口显窗与客服句柄复用；F16/F19 核对引擎注册、合并后的 Manifest、Provider 和更新文件交接 |
| connectivity_plus | 宿主及品牌网络观察 | F04/F11/F13；宿主网络事件与DNS/本地IP、品牌网络观察和IP路由联动；集合事件、未知/错误、桌面服务及VPN标记 |
| drift / sqlite3 | `drift` 2.35.1 是直接运行依赖；`sqlite3` 3.7.0 在根锁文件标为 `direct dev`，不在品牌 35 个手写导入包内。[主库](../../lib/database/database.dart) 和[品牌 Profile 访问](../../lib/xboard/storage/profile_database_access.dart) 通过 Drift `NativeDatabase` 打开 SQLite | F06/F20/F23；主库 schema 26 与[外挂库](../../lib/xboard/data/xboard_database.dart) schema 2 分别迁移，复查原生库入包、锁、隔离线程及备份格式 |
| cryptography | 品牌密文及存储降级保护 | F02/F05/F06；算法/编码/tag验证和错误处理，不能仅验证能解某个样例 |
| path_provider / shared_preferences / shared_preferences_platform_interface | `dependency_overrides` 将应用与 SDK 的 `shared_preferences` 统一到[仓内 2.5.6 门面](../../plugins/shared_preferences/lib/src/shared_preferences_legacy.dart)；品牌存储、凭据和迁移另有平台接口调用 | F01/F02/F05/F06/F13/F14/F16/F17/F19/F20/F22/F24/F25；检查并发 reload、持久化读回、首次默认及清档后的旧数据隔离 |
| dio | 品牌HTTP、订阅、更新及IP请求 | F02/F03/F06/F11/F14/F15/F16/F18；适配器、超时、证书及取消 |
| url_launcher | 品牌客服/教程/支付等外部跳转 | F07/F15/F16/F17/F18/F25；平台支持、失败回退与进程环境 |
| markdown | 公告 Markdown 转 HTML | F25；HTML 优先、渲染兼容与旧正文 |
| flutter_html_svg / flutter_html_table | [公告详情](../../lib/xboard/widgets/xb_announcement.dart)使用 `SvgHtmlExtension` 和 `_ScrollableNoticeTable`，均锁定 3.0.0 | F25；[公告图文回归](../../test/xboard/golden/notice_content_html_test.dart)核对 SVG、宽表滚动与放大 |
| flutter_html / html | 品牌HTML展示与解析 | F18/F25/F07；链接回调、渲染与输入兼容 |
| emoji_regex | 品牌文字与emoji分段 | F07/F18/F21/F25；Unicode匹配及字体回退 |
| drift_flutter | 品牌外挂数据库接入 | F20；打开路径、迁移与原生依赖，区别底座主库 |
| crypto | 品牌摘要计算 | F05/F06/F17/F20/F24/F25；会话清理、订阅owner/缓存、客服身份及公告Token分区，不等于加密 |
| yaml | 品牌订阅解析 | F06；格式、错误与兼容性 |
| path | 品牌路径处理 | F17/F18/F19/F20；客服/教程资源路径、归属与数据库目录 |
| 上游内置二维码算法 | 旧 `qr` 包退出锁文件；[配置页](../../lib/views/profiles/add.dart) 用 [QrCodeView](../../lib/ui/qr_code.dart) 和 [qr_matrix](../../lib/ui/qr_matrix.dart) 展示二维码，扫码导入另走 [picker](../../lib/common/picker.dart) | F07 [业务适配](../../lib/xboard/sdk/xboard_service_impl.dart) 将 `CheckoutQrCode` 转为 `CheckoutRedirect`，不生成付款码；升级核对[随包许可](../../lib/xboard/licenses/qr.txt) |

## 用户决定的出处

“归类／要求”中的产品决定按下表追溯；维护约束来自[CONVENTIONS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md)及ACCEPTANCE，不伪装成用户逐字指令。日期为归档记录日期；未单列的决定日期明确待确认，只影响溯源精度，不改已有授权范围。

| 来源ID／相关F | 日期与负责出处 | 追溯范围 |
| --- | --- | --- |
| REQ-DELAY / F12 | 2026-12-15，[整组测速入口与冷却](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#整组测速入口与冷却表现)；[固定预算登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#v095-双品牌四端固定-15-秒测速与超时判定) | Core 持续连接时已验证换网终止旧批次，收尾仍进入共享 60 秒冷却；Core 断开取消不启动冷却，单点不受限。与单次探测 15 秒预算分开 |
| REQ-MODE / F09 | 2026-10-28，[PATCHES品牌两模式](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#品牌两模式约束2026-10-28新增运行时接缝) | 仅智能/全局，底座枚举保留，旧direct归一 |
| REQ-IP / F09/F11/F16、U02 | 2026-10-28 [七源恢复](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-28-品牌首页恢复0893七源ip机制源码与回归完成待设备验收)；2026-12-19 [IPv4 优先](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#首页出口ip恢复前台策略)；[UB-GAP-02](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办) | 2026-12-21 移除 ChatGPT 后首页八源，更新地区七源；遵循全局证书策略。最后一次切换模式后品牌自动探测至少等待 1 秒，保留路由复测，不新增配置回执接缝 |
| REQ-THEME / F21 | 2026-10-18 及 2026-11-26 [主题策略修订](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#主题默认-theme-system-2026-10-18) | 底座默认 system；品牌一次性迁移为浅色，此后保留选择 |
| REQ-FONT / F21 | 2026-10-22起，[字体核查记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-22-windows换字体后的文字显示异常用户反馈待复现) | 原版字体继承为历史决定，当前 Windows 品牌正文明确优先 Microsoft YaHei UI；不把最初故障归因当已证事实 |
| REQ-CRISP / F17 | 2026-10-25，[桌面兼容登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#crisp-040-桌面窗口兼容接缝2026-10-25) | 桌面插件升级与AppImage浏览器边界 |
| REQ-UPDATE / F15/F16、U05 | 2026-10-17 [恢复前台更新](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-17-各平台恢复前台的24小时更新检查)；[安装与退出边界及 2026-10-29 摘要决定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#更新安装机制跟随上游)；[更新契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#免登录自更新) | 保留 24 小时策略、下载与 AppImage 自替换，取消客户端安装包下载摘要校验；不引入严格退出握手或全局安装门禁 |
| REQ-NET / F02/F04/F06/F14 | [SECURITY](../../SECURITY.md)与[网络契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#重试和端点切换)，多次决定日期按各来源；单一统一日期不适用 | Xboard代理继承/证书放行、IP与第三方区别；首启TLS默认见PATCHES的v0.9.2记录 |
| REQ-IDENTITY / F19/F20 | 2026-10-23起，[并存隔离记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-23-原版与双品牌并存审计及隔离实施) | 原版/A/B身份、路径、服务与旧数据归属 |
| REQ-API / F03/F07/F26 | 2026-10-26 [交付记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#api恢复与写确认批次交付2026-10-26)及[请求恢复契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#重试和端点切换) | 多候选恢复、写操作不重放、业务拒绝不显示 HTML |
| REQ-REFRESH / F24 | [SubscriptionTriggers](../../lib/xboard/services/subscription_triggers.dart) 记录 2026-06-02 决定；现行计时另见 [D07](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引) | 恢复前台 24 小时窗口由同会话资料成功启动，失败不占窗；不同于[资料保鲜 30 分钟和手动冷却 60 秒](../../lib/xboard/providers/account_refresh.dart)，也不证明订阅已应用 |
| REQ-IPV6 / F13/F28 | 2026-06-09 决定，2026-12-19 修订实现，见 [PATCHES 接缝点 #7](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#接缝点-7patchclashconfigprovider-首次默认开-ipv6用户-2026-06-09-决策) | 首次配置写入 IPv6 开启及覆盖键，存量配置无待办时不因缺标记重置。已撤销强制注入 globalUa |
| REQ-GEO / F13 | [UB-GAP-10](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)与[当前调度](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md#后台服务与资源释放) | 移除品牌 GEO 调度及完成等待，复用上游配置和 Core；缺键默认开启、间隔 24 小时，保留显式关闭或自定义间隔，不改上游事件协议 |
| REQ-SETTINGS / F13/F18/F23 | [当前架构](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md)及本表生产入口；既有用户要求日期待确认 | 复用新版配置/深层设置能力，不等于每个适配方法已接线 |
| REQ-NOTICE / F25 | 2026-10-27，[公告决定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-27-公告入口异步生命周期复核未修复) | 当时只修销毁后 Ref 及重复弹窗；后续单条已读与会话门禁见 F25，实际未验范围见 STATUS |
| REQ-DEFER / U03/U04 | 2026-10-28 [隐藏超时节点范围](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-28-品牌连接动作失败反馈与用户范围决定)；2026-10-27 [恢复与订阅并发复核](https://github.com/wvjh3z/proxy-suite-docs/blob/main/history/status-through-20261029.md#2026-10-27-并发恢复与订阅写入的补充复核) | 不接入隐藏超时节点，暂缓统一备份恢复协调；保留共享过滤和底座恢复的间接影响，见 UB-GAP-04/05 |
| REQ-OTHER / F05/F08/F10/F22 | [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)、[内核配置与节点选择](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md#内核配置与节点选择)及[SECURITY](../../SECURITY.md) | 登录存储/退出、暂停与安全停止、全局分组复用及业务降噪；单项决定日期按各自记录核对 |
