# XFlclash 构建失败经验（唯一维护入口）

## 构建与验收事件复盘

### v0.9.5 · A70/B70 Android 符号处理失败

**后续统一修订**：以下跨平台复查描述修订前的对照。双品牌七个正式目标现共用同一恢复策略。桌面依据审计后的主程序架构集合，Android 保留双 ARM 限制。`CliMetadataTest.test_desktop_late_processing_requires_fresh_receipt_and_complete_inventory` 覆盖六个桌面目标，修前四个缺口共 12 个子场景失败，修后通过。混合错误实验覆盖网络错误在处理失败之前和之后、前次耗时不累计、连续处理失败只重试一次、剩余预算不足、权限及无效符号优先拒绝。符号专项 153 项通过、4 项条件跳过，正式共享预检 417 项通过。未执行在线上传或构建。

跨平台复查：按正式 `Prepare, audit and upload matching Sentry symbols` 步骤的时间区间过滤日志，排除共享预检模拟输出。B70 Linux AMD64 确实遇到同类错误，重试一次后第 8 轮确认 14/14；上传阶段共 305.654 秒。A70 Linux AMD64 289.661 秒，A/B Linux ARM64 分别 4.686、271.477 秒，三者首次确认均 14/14。两品牌 Windows AMD64 均 16/16，ARM64 均 14/14，上传耗时 4.688–7.359 秒。macOS 未获运行器，没有本轮处理回执。

以当前工作区 `main()` 上传入口模拟七个目标，替换本地审计输入、CLI 和库存响应，分别重放 305 秒通用失败、299 秒快速失败、403 混合失败、明确处理超时和 503。仅 Android 双 ARM、Linux AMD64 和 macOS Intel 在第一类故障下重试；Windows 两架构、Linux ARM64、macOS ARM64 直接失败。其余四种场景各平台表现一致：快速失败和 403 拒绝，明确处理超时进入逐项确认，503 按既有规则重试。没有修改其他平台策略。

2026-12-30，客户端 `1bdc97d7`。[A70 #257](https://github.com/wvjh3z/XFlClash/actions/runs/52624980458/job/162852280771) 与 [B70 #258](https://github.com/wvjh3z/XFlClash/actions/runs/52624980491/job/162852240467) 第一次尝试的证据附件 `18189399198`、`18190647538`：均已审计 ARMv7、ARM64 各 6 个原生伴随文件和 1 个 Dart 文件，共 14 个 ID。CLI 2.58.4 首次上传分别耗时 303.214、306.767 秒后报 `symbol_processing_failed`，退出 1。旧入口仅对 Linux x64 与 macOS Intel 启用迟到回执恢复，Android 直接终止。未取得服务端内部原因，不能由耗时断定符号已处理成功。

`tool/upload_sentry_symbols.py` 对本地审计后架构集合恰为 `arm` 和 `arm64` 的 Android 批次复用一次同批重试，保持 300 秒门槛、900 秒总预算、同一项目、同一 ID 及文件集和逐项确认。`tool.test.sentry_symbols_test.CliMetadataTest` 从主入口重放，修前两品牌和 300 秒边界共三个子场景失败，修后通过；快速失败、403、单架构、额外架构不启用，确认缺项仍失败。用两份真实清单配模拟服务端库存，均 14/14 放行、13/14 拒绝。符号相关 152 项通过、4 项条件跳过，`python3 -B tool/check_release_workflow.py` 416 项通过。

原运行均已失败结束，四个桌面 Windows/Linux 目标成功，两种 macOS 均未获运行器。每份草稿保留 7/11，未发布。按用户要求停止跟踪，不重试。修订未在正式构建上传验证，旧运行重跑仍使用旧源码。

### v0.9.5 · 运行期诊断验证

IPC 附加专项首次使用精简副本，`helper_client_test.dart` 找不到 `services/helper/src/service/peer.rs`，同时缺少 `flavors/brand_a/assets/` 目录。仅从当前提交导出已跟踪的 `services/helper` 与对应资源，未带入私有配置，transport、RPC、launcher、helper、协议共 99 项复跑通过。

客户端 `38f93e14` 后隔离验证：Android 首轮专用缓存缺 Kotlin DSL 6.7.6，改用用户级缓存后仍缺 Flutter 3.50.4 的 `flutter_embedding_debug`。按锁定引擎提交解析依赖后 `:crisp_chat:assembleDebug :crisp_chat:assembleRelease` 成功，未编译品牌客户端。新测试冗余导入移除后分析通过。Linux 首次 Crashpad 夹具可见转储与事件附件，回环 HTTP 接收器只解析 Content-Length，遗漏 chunked 请求。补分块解码再解 gzip 后，开启同步的真实 POST 有新增快照，关闭同步仍有转储但无快照。Android 观察器的 `setContexts` 未覆盖 NDK，改用固定 JSON extra 后真实 Java 观察器转发给测试接口；真机待验。

### v0.9.5 · A70/B70 提交前发行专项

精简测试副本缺少已跟踪的 `flavors/brand_a/windows_installer.yaml`，安装器元数据 2 项、系统图标注入 14 项均因同一路径失败。对照真实检出核验完整隔离副本两品牌的 `windows_installer.yaml` 字节一致，复跑安装器、品牌注入、发行上下文、守卫和动态文案 121 项通过。品牌启动 5 项、协议 44 项通过。以后运行发行专项使用包含已跟踪 `flavors/` 的完整快照，不复制真实凭据。未派发构建。

### v0.9.5 · Windows 提交压力保护验收

加入滚动日限额前完整主回归 6127 项通过、17 项条件跳过。最终专项使用单独的平级副本，首次缺 `arb/` 导致 `flutter pub get` 的本地化步骤失败；补齐同版 `arb/` 后离线锁定解析和静态分析通过。核对 `lib/xboard`、`test/xboard` 共 628 个文件一致，含滚动限额的四文件专项最终 84 项通过，未与主回归重复相加。

旧入口在模拟低余量时仍启动一轮自动 IP 探测；增加门控后，自动为零、手动仍启动，恢复后合并补测。初版只依赖 Riverpod 自动销毁，真实外壳卸载后 10 秒内模拟采样从 5 增到 7。改为最后监听者取消时立即停表、恢复监听重启、销毁再次取消，重复实验读数不再增加。测试外壳安装的 `ErrorWidget.builder` 需在 teardown 复原；静态分析另指出两处条件缺花括号，补齐后复验无问题。Flutter 3.50.4 隔离运行压力、Sentry、外壳和 IP 四个文件 83 项通过。Linux 只验证原生入口的平台保护及模拟 64 位字段布局，Windows 真实取值、生产上报与资源耗尽故障率待验。

### v0.9.5 · Flutter 3.50.4 验收

原生冒烟脚本改读 `tool/native_toolchain.json` 后，临时测试仓缺少该文件，本机 Python 另缺 `cryptography`。用独立版本 `3.50.99` 验证夹具中的 `FLUTTER_ROOT` 和 PATH 确实跟随配置；隔离安装 Python 测试依赖后版本与冒烟脚本检查 7 项通过。首次附加检查与主回归共用副本，因 `flutter_check.py` 已暂时禁用两个原生钩子，第二个进程按预期拒绝启动。等首进程恢复配置后串行复跑品牌启动 5、协议 44、发行与守卫 117 项通过。最终发行预检 415 项通过。主回归 6118 项通过、17 项条件跳过，未运行正式打包或原生整机冒烟。

客服六场景旧实现正常对照通过、五项过期写入失败，补 SDK 实时身份检查后在新旧引擎均通过。新版 Android Maven JAR 的 `.sha1` 返回 404，使用通过官方 SHA-256 的 SDK 归档内同架构库逐字节比对通过。详情见 [工作区补证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/sentry-device-statistics-20261112/ab69-review-20261230.md)。

### v0.9.5 · A69/B69 后完整客户端回归

Linux 隔离环境（`a48f1869` 加工作区差异）首次构建编辑器测试库时，`PKG_CONFIG_LIBDIR` 替换了原有路径，导致 `glib-2.0` 无法定位已有 `libpcre2-8.pc`。只为当前进程设置用户级 GTK 的 `PKG_CONFIG_SYSROOT_DIR` 和 `PKG_CONFIG_PATH`，保留系统 pkg-config 查找路径后，Rust 1.99.0 以 `--offline --locked --lib --target x86_64-unknown-linux-gnu` 编译成功。核对 `ldd` 后显式绑定 `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` 和测试 GTK 库目录，3 个编辑器文件 10 项通过、2 项条件跳过。没有混用旧版库。

真实检出 `material_icons_test`、`superellipse_corners_test`、`typography_test` 分别报告分享链接行 1、1、2 条过期豁免。旧图标、背景装饰、字号与字重写法已移除，先在隔离副本删除这四项做对照，再清退 `test/lint/brand_compatibility.json` 同一组条目，未改规则或扩大豁免。22 个纯 Dart 规范文件复跑通过。另一个隔离客服复现夹具首轮插入 import 在 `library;` 之前，去掉夹具冗余库声明后才触发预期的换号负控，实际缺口见 Docs/STATUS。未打正式包。

### v0.9.5 · Crisp Android 3.0.2 测试入口

Linux 隔离副本基于 `a48f1869` 和工作区差异。首次扩大回归误列不存在的 `test/xboard/providers/user_profile_provider_test.dart`，其余 273 项已通过；改按实际引用使用 `api_retry_budget_test.dart` 和 `offline_account_cache_boundary_test.dart`。`crisp_support_service_test.dart` 原测试替身抛出 `Object` 的分析提示，收窄为实际的 `CrispChatException`。复跑 `python3 -B tool/flutter_check.py --no-pub test/xboard/services/crisp*_test.dart test/xboard/shell/tabs/mine*_test.dart test/xboard/providers/{auth_session_expiry,api_retry_budget,offline_account_cache_boundary}_test.dart test/xboard/bootstrap_{async,sync}_phase_test.dart` 共 276 项通过。覆盖预热失败、点击前不提交、重复点击、关闭、WebView 不可用和重置隔离。全库分析、插件双模式编译、共享发行预检与无品牌资源裁剪夹具通过；正式客户端安装和真实会话未验。

### v0.9.5 · macOS DNS 诊断夹具

Linux 隔离测试副本的首版性能夹具在 `QueueList` 子类中将未限定的 `isNotEmpty` 解析为测试匹配器，编译报 `Matcher` 不能作为 `bool`。改用 `length > 0` 后通过，正式适配器沿用该判断。`python3 -B tool/flutter_check.py --no-pub test/xboard/shell/adapters/xb_macos_dns_queries_test.dart` 覆盖满载、清空、倒序索引和通知次数；无 macOS 真机或正式打包结果。

### v0.9.5 · A69/B69 后 Sentry 延迟上报测试

在 Linux 隔离副本（客户端 `a48f1869` 加本次差异、SDK `9f5e41bc`）新增 Windows 恢复结果测试时，`testWidgets` 中启动序列未完成，首个 `optOut=false` 场景等待超过 120 秒后终止。中止后测试工具清理临时监听目录报 `PathNotFoundException`。测试不需控件树，改用普通异步 `test`、模拟偏好存储和 Sentry 运行时，在同一异步环境中等事件队列推进；未证实某一条生产 Future 卡死。首版和新增测试的静态分析提示已修正。

通过 `python3 -B tool/flutter_check.py --no-pub test/xboard/services/sentry_bootstrap_test.dart test/xboard/providers/auth_session_expiry_test.dart test/xboard/sdk/official_site_test.dart` 复验。正控：原握手事件收到恢复结果，重复同因不增发。负控：等待期间关闭再开启上报丢弃旧结果，Helper 未知值不带原文。扩大 16 文件 588 项通过，9 个改动 Dart 文件分析通过。未向生产 Sentry 写入；未在 Windows 真机启动或正式打包。

### v0.9.5 · A68 #254：macOS Intel 符号处理等待后失败

- [A68 #254 attempt 1 / Intel](https://github.com/wvjh3z/XFlClash/actions/runs/51444156049/job/158973136420) 使用客户端 `2bfd7d1dcc40ef53cacf70b262397df20ce7b6a4`、SDK `9f5e41bc8daad917436c4d739f4f0a21fd8d3535`，模块 CI 固定 Docs `6ba9c9b`（打包不检出 Docs）。首个失败步骤 `Prepare, audit and upload matching Sentry symbols`。附件 `17713868365`：运行清单 10/10，7 个原生符号和 1 个 Dart 伴随文件，本地审计完成；CLI 2.58.4 运行 305.637 秒后报 `symbol_processing_failed`，退出 1，仅一次调用，没有进入逐项确认。同次 ARM64 未分配运行器，另案。对照 [B68 #253 attempt 4](https://github.com/wvjh3z/XFlClash/actions/runs/51444155800/job/159033022220) 附件 `17721946060`：同版工具和架构，CLI 5.874 秒，确认 8/8。
- 已确认的客户端缺口：已有等待满 300 秒后再取一次回执的策略只覆盖 Linux x64；macOS runner 实际架构字段为 `x86_64`。仅凭通用错误和耗时无法区分服务端延迟和真实处理错误。此前共享预检只测重试开关本身，没有从上传入口验证 macOS 架构选择。工作区在 `tool/upload_sentry_symbols.py` 仅为单架构 Intel runner 启用相同策略，不根据通用依赖的切片推断平台，其他失败仍按原规则执行。
- `tool.test.sentry_symbols_test.CliMetadataTest` 用生产入口重放失败，修前 3 个子场景失败；修后覆盖 300 秒边界、快速失败、连续失败、ARM64 不启用、重试后库存不足。A68 八项元数据配模拟 CLI 与服务端回执，8/8 放行、7/8 拒绝，权限拒绝不重试。原始符号未重新上传。`python3 -B tool/check_release_workflow.py` 使用已有 CMake 4.1.3 后 413 项通过；扩大专项 251 项中 183 项通过，68 项缺 LLVM、Apple 原生工具或固定 CLI 跳过。
- 正式边界：未在真实 macOS runner 上传复验，A68 仍缺两个 DMG。原运行重试仍用旧源码；须从含修订的新提交重新派发并核对 CLI 终态、逐 ID 服务端确认、草稿库存和编号。公共预检不占用 Mac，正式 Intel 打包使用 `macos-15-intel`。

### v0.9.5 · 打开官网检测与登录态回环

补充回归首轮 307 文件中 `during signing` 在 HTTPS 回调调用 `expect` 时与 `WidgetTester.pump` 重叠，Flutter 报 `Guarded function conflict`。将回调改为仅记录请求头和签发正文，由测试主流程在帧结束后按路径断言；保留认证头、Cookie 和请求参数检查，加验失效后显示失败提示。官网专项 116 项与 307 文件并发清单复跑通过。此结果限本地回环与模拟启动器。

首轮页面检查误向无参品牌颜色函数传入上下文；改用 `xbBrandColor()` 与已有 `ActivityIndicator`。SDK 测试夹具修正匿名函数与级联赋值的绑定和非 const 配置构造。登录态「我的」会独立读取返佣比例，不能把整页除快捷登录外的访问都断言为匿名。`mine_tab_test.dart` 按完整请求路径区分原有账户读取和签发 POST，并对官网列表、公共配置和站点探针分别断言无认证头、无 Cookie。补充 TLS 受信、拒绝无效证书、HTTP 和重定向负控。回环检查到浏览器启动调用为止，未在生产系统兑换临时码。

### v0.9.5 · 官网邀请复制按钮圆角检查

新增官网邀请按钮首轮使用 `RoundedRectangleBorder`，`superellipse_corners_test.dart` 命中 `xb_copy_action.dart`。改用现有 `AppShape.sm`，未新增豁免。真实检出 22 个纯 Dart 规范文件和隔离客户端 Flutter 规范测试通过，邀请组件覆盖双端复制、失败回退及窄屏双倍字号。SDK 首轮严格分析另报正则字符串、异常捕获和测试级联写法，改为预检路径转义并校验 URI 路径段，修正测试写法后严格分析及离线回归通过。本地验证不含正式打包。

### v0.9.5 · 品牌后台负载复核：旧版界面检查已修正，编辑器环境待验

补查 `34eced1a` 的完整规范测试：设置页搜索移除后，`sheet_scroll_controller` 仍登记了一条已删除的控制器；`internal_marks` 在签名复盘和依赖复算命令中命中四处独立的内部路径前缀。删除该过期登记，签名复盘改链正式索引，复算命令显式使用 Docs 根相对路径和 `report_dir`。未修改检查器或放宽豁免。在真实 Git 根用隔离环境的 package_config 运行 `sheet_scroll_controller_test.dart` 和 `internal_marks_test.dart`，分别 1、3 项通过。无 Git 的导出副本会因 `git ls-files` 退出 128 而遮住真实命中；使用 [DEVELOPMENT 的规范测试入口](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#选择验证)，不将导出副本内的历史实验文件计入正式测试。

隔离导出 `34eced1a` 的 `lib` 与 `test/lint` 复现：节点页 4 处、登录进度 3 处 Material 图标未登记；设置页撤掉搜索后残留图标 2 条、字号 1 条。工作区改用已有 `AppGlyphs`，移除被替换图标及设置搜索的过期登记，未改扫描器、未扩大豁免。`material_icons_test.dart`、`typography_test.dart`、登记正负控及登录与节点组件回归通过。`editor_shortcuts_test.dart` 初始化缺 `librust_api.so`，本机已有旧夹具的 Rust 和 Dart 桥接均有差异，未混用或触发编译；按 DEVELOPMENT 使用匹配的编辑器库后另验。本次未打包。

### v0.9.5 · #247 / #248：Windows 误调用 WSL、Android 连续 429

`7c75be6f` 的 [A65](https://github.com/wvjh3z/XFlClash/actions/runs/51154144623) 已失败结束，[B65](https://github.com/wvjh3z/XFlClash/actions/runs/51154170470) 在收尾时按要求取消。分别保留 6、8 份草稿资产。两品牌 macOS ARM64 均未获托管机（零步骤、`runner_id=0`，有容量注释）；实际执行失败与未接单并存，自动恢复检查没有重跑整批。新源码重新派发，不复用旧号。

- **Windows**：两个品牌的两个架构都在 `Check release workflow structure` 的十个目标用例失败。Python 以裸 `bash` 启动子进程会先命中 Windows 系统目录的 WSL 启动器；AMD64 提示未安装发行版，ARM64 提示需要更新 WSL。外层 Git Bash 正常不能证明 Python 子进程也使用它。`release_host.resolve_bash` 查找 Git/MSYS 的绝对路径并要求相邻的 `msys-2.0.dll`，宿主探测、矩阵和架构测试共用。模拟 System32 优先、带空格路径、缺少运行库或可执行文件；占号前增加实际宿主结构检查和 Windows 架构用例，保留正式阶段复查。
- **Android**：A65 的发行依赖解析每次只暴露一个新 429，依次为 `org.jetbrains.kotlin` 下 `kotlin-gradle-plugins-bom` 2.2.20 和 2.4.10、`kotlin-gradle-plugin-api` 2.4.10、`kotlin-stdlib` 2.4.10。旧三轮恢复在第四个坐标停止。仅对独立解析任务在原 600 秒内最多追加八轮，要求每次都有新的精确坐标；其余夹具仍最多一次。原日志提取四个坐标与清单一致；模拟第四次恢复、轮数上限、重复、校验错误和余额不足，另跑离线 AGP 夹具。未放宽仓库和版本范围。
- **边界**：本机夹具与日志回放不证明托管 Windows 实际执行、在线依赖解析或 Apple Silicon 接单；按新运行的预检、打包、验包与草稿文件分别判断。

### v0.9.5 · 上游工具测试与品牌发行入口的差异

提交前通过 `python3 -B tool/flutter_check.py --no-pub test/tool/` 对照独立检出的 `bd02f855` 和本轮发行候选，均为 124 过、11 败，失败用例名称逐一相同。8 项依赖当前品牌仓未保留的上游 `.github/workflows/build.yaml` 或 `.github/release_template.md`，另 3 项为下文已记录的 Inno 模板和 DEB/RPM 服务删除断言。未恢复上游发布入口或改写测试；品牌发行共享门禁单独核验，不能将这组上游测试记为全过。

### v0.9.5 · Jenkins 三仓检出后 Android 与 Linux 同报 ValueError

品牌 B 测试号 65，`android-arm64` #32、`linux-amd64` #8 的 `source` 阶段均在三次 Git 检出成功后报 `Build adapter failed: ValueError`，没有进入编译。首轮 `c8e46740850f` 对 SDK 的原始文件树另建了快照提交 `37ca9ab5`。上传入口验证清单和 bundle 通过，Windows #9 的预检也通过，但 Linux/Android v2 驱动在 `source` 中另要求客户端 `tool/release-config.json` 的 `sdk_ref` 与 `source-manifest.json` 的 `repos.sdk.revision` 完全相同。

第二轮 `737713afa7a4` 直接打包原始 SDK 提交 `4b01633a46b789e7bea512416ccbaed0cafc7ee3`。独立克隆回读三仓树与首轮逐一相同。冻结时先比对 SDK 的完整提交号，再核对树和 bundle 摘要；不修改客户端锁定值，不用 Windows 预检代替其他平台验收。

第二轮 Android #33、Linux #9 在首次拉取时提前失败：`fatal: couldn't find remote ref HEAD`。`git bundle list-heads` 仅列出 `refs/heads/snapshot-b65`，本地裸克隆后按 SHA 读树不能发现此问题。第三轮 `381c219cfcd1` 显式打包分支和 `HEAD`，分别在空仓从三个 bundle 拉取 `HEAD:refs/heads/frozen/source`、分离检出并回读提交号和树，再从实际检出的客户端复核 SDK。三轮文件树完全一致，上传 #145 后 Android #34、Linux #10 均通过预检，已核验两项 `preflight.json` 的品牌、目标和 Flutter 修订。

<a id="historical-inno-67"></a>

### v0.9.5 · 历史安装包验收：Inno 6.7 与 Windows PowerShell

- **最终实测**：临时运行 `51139727634`，提交 `366102d9f7a312faba362e566eabe5a206a94600`，Windows 2022 与 Windows 11 ARM 作业 `157931929913`、`157931932660` 均通过。两台各自核实 A62/B63 两品牌 AMD64（各 79 文件）、ARM64（各 77 文件），每台共 312 文件，官方和自建工具各拒绝一次损坏载荷。自建工具 SHA-256 均为 `fb708bf5b2478622cdaf3c24383d9328768298716a620eb77320d1ef95b30029`。两端隔离环境缺少机器数据目录时 `vswhere` 返回 0 个实例，仅恢复 `ProgramData` 即找到 1 个实例，与系统环境一致。保留系统模块路径、机器数据目录和严格 ARM64X 检查。此次未执行安装器、未重新打包，也未验证新包与本次编译目录的一致性。
- **先区分下载和验包**：临时只读 `contents: read` 在读取私有草稿资产时收到 403，未进入读取器。获授权的临时作业只按固定 ID 发 GET，在隔离目录逐个核对归档大小及 SHA-256。不要把临时作业的访问权限、历史包或解包目录带进正式工作流和公开附件。
- **版本资源**：A62 与 B63 各两种架构的 EXE 都在 `ProductVersion` 显示文本后补了 34 个 ASCII 空格，总长 50 个 UTF-16 单元，数值版本正确。原合成样本只覆盖紧接 NUL 的情况。保留精确原值及定长空格填充两种形式，错误编号、前导空白、额外内容、非 ASCII 空白、缺少终止符与错误数值版本都必须失败。`ProductName` 不放宽。
- **读取器停滞**：两台 Windows 首次真实验包在 300 秒超时。版本和清单读取均不到 0.1 秒，UCRT64、CLANG64 两种签名发行版本单独 `--test` 都约 3 秒通过，`--extract` 和关闭时间戳的组合都停在首个 18863624 字节的 VC 载荷。四份原始 VC 数据均与微软包的固定摘要一致，另一个 LZMA 数据流均可读到 EOF。`innoextract` PR 210 固定提交 `376a13e7` 的 `file.cpp` 给 `FileVerificationNone` 也设置额外校验，但普通文件的多段大小仍为零；`extract.cpp` 会试图回读只写流且只判断 EOF。CI 自建副本仅接受无额外验证策略的普通条目，回读无进度即失败。仍要求官方签名版先独立校验数据，修正版再解包并校验，正式入口还要核对原始 bundle 与每个附加文件。两个工具均不随客户端发布。
- **分层定位**：真实运行 `51136955067` 两台 Windows 均已通过 A62 AMD64 的 79 个文件，随后 ARM64X CRT 的 `Get-AuthenticodeSignature` 模块加载失败。检查 `pwsh` 传给 Windows PowerShell 的模块路径，不能因此忽略签名、文件名或 dumpbin 重定向表。首个失败会阻断后面的包，必须分别确认每个包的 `REPLAY_OK` 和损坏字节负控。
- **Windows 环境对照**：`51138452388` 的两个宿主均在继承 `pwsh` 的模块路径时退出 1，改用系统 Windows PowerShell 5.1 的 `Modules` 后退出 0。官方与自建读取器分别拒绝被改动一个载荷字节的历史包。A62 AMD64 通过，ARM64 的签名检查随后越过模块加载阶段，报 `Cannot inspect ARM64X: dumpbin not found`。`verify_arm64x_crt.ps1` 在验签与文件名核对之后才使用 `vswhere` 查找工具。应分别检查机器级 VS 实例数据路径、宿主工具路径和二进制检查结果；不要把宿主诊断当成 CRT 不符合要求。

<a id="release-246"></a>

### v0.9.5 · A64 #246 安装工具和冷启动夹具（2026-12-23）

[正式运行 #246](https://github.com/wvjh3z/XFlClash/actions/runs/51118560442) 第一次尝试使用 `d546076e`。共享检查、预留、建稿成功；5 个平台失败、2 个未接单取消，回写跳过。草稿 `493223920` 当次 0 包。新派发不复用 A64，重跑旧提交也不能验证新代码。

- **Android**：作业 `157859268763` 第 63 步，附件 `17572594197` 中 `cold-android-arguments.log` 报 `test_workflow_preserves_the_complete_android_flutter_argv` 退出 1。参数测试先写了精简 pubspec，公共夹具只在文件不存在时提供完整声明。用固定分发器实际激活后复现 `Release pipeline failed: ValueError`，单独调用 `require_native_builds` 确认缺两项声明。在该精简输入中明确启用 setup 和 rust_api，保留原始名称与版本；参数测试 3 项（含错误参数和旧注入负控）和实际 maker 6 项通过，不改业务打包开关。
- **Linux AMD64 / ARM64**：附件 `17571174885` / `17573736543` 中 `cold-linux-maker.log` 的唯一失败为 `test_formal_normalize_verify_and_upload_stop_with_diagnostic`。`normalize` 进入 DEB `package_selection` 时读不到 `make_config.yaml`。用真实 dpkg-deb、mksquashfs、unsquashfs 复现相同 `FileNotFoundError`。为该 CLI 夹具补 DEB、AppImage 的 `display_name`，逐一改错名称确认验包失败且清单失效；本机 9 项通过。负控中预期出现的错误行不能当成额外失败。
- **Windows AMD64 / ARM64**：作业 `157859269320` / `157859268944` 第 14 步，固定归档 SHA-256 已通过，`pacman-key --verify` 报 `You do not have sufficient permissions to run this command`。改为在临时 pacman 配置的 `[options]` 中强制 `LocalFileSigLevel = Required TrustedOnly`，由 `pacman -U` 安装时校验同名 `.sig`。继续核对签名文件非空、包摘要、安装记录中的 `pgp`、EXE 摘要与启动。不得放宽密钥环权限、关闭签名校验或跳过读取器。
- **macOS**：两项 `runner_id=0`、无步骤，注释明确未获 hosted runner；本次混合失败不能自动补跑。未取得 macOS 制包或 DMG 验收证据。

**复验**：共享预检 400 项全部通过。临时运行 `51123825307`（`0f4c195d`）五个作业均成功。Android 3+6 项、Ubuntu 22.04 AMD64 和 24.04 ARM64 各 9 项通过；Windows Server 2022 AMD64 和 Windows 11 ARM64 均先拒绝损坏的 PGP 签名，再通过正版包安装和 `--check-tool`。已逐项比对正式候选与临时入口，Windows 仅额外注入负控。临时运行及分支按授权清理，保留了脱敏结果和日志摘要。这些测试没有执行正式客户端制包、签名、上传或真实 EXE 解包。

<a id="release-review-v095"></a>

### v0.9.5 · 构建预演与模块验收（2026-12-23）

- 后续 Linux 原生实测 `native-test-8fI9UMii`：Go 快照需包含 `lib/models/config.dart`，旧版转发探针的 `ForwardingHost` 需和当前 `ServiceStateHost` 一致。原探针在独立 Kotlin 编译和 `:app:compileBrand_aDebugUnitTestKotlin` 均失败；仅补 `updateMitm(Boolean)` 和 `notifyStopped(StartFailure?)` 测试替身并格式化 Go 测试。真实 ARM64 AAR、common/service 和两品牌 JVM 共 202 项通过，无 APK。带四条实际转发记录后 Go 352 项通过，无记录的独立任务 347 过、1 跳过。ARM32 在 `CGO_ENABLED=0` 下要求外部链接，改为单独使用 NDK r28c 的 ARMv7 Clang、项目 minSdk、CGO 和 GOARM=7；保持原有标签、检查目录及 ARM64/Linux 的无 CGO 设置，三目标 vet 复验通过。
- 新增 `build_assets` 检查后，首轮共享门禁 384 项中两个品牌的 Android 正向脚本夹具失败。原夹具只复制了身份文件，没有 pubspec。现从当前源码复制真实声明，再以关掉首个 hook 为负控，要求在调用打包器前拒绝。正式入口仍要求 setup 和 rust_api 两项都启用。
- Android JVM 任务图首次缺 `:flutter_inappwebview_android` 使用的 SDK 34，锁定的 JNI 还需要 35。隔离 SDK 仅补平台 34/35，沿用既有 36/37 和 NDK；CI 确认锁定插件声明的平台。`check_native_tests.py android-plan` 的离线 Gradle 任务图包含 common、service、A/B 四个单测和单 ABI bindCore；无应用编译、签名、APK 打包。dry-run 的 SKIPPED 不是单测通过。
- Flutter 模块首次 5813 通过、15 跳过、6 失败：隔离检出漏了平级 Docs 导致两项锚点失败，三项编辑器初始化缺用户级 GTK，补库后查出旧桥 `2057839429` 与当前 `279494019` 不一致。改用有当前绑定的已生成测试库并设置它的 GTK 加载路径。保留真实入口，不关闭 FRB 哈希检查。
- 强制更新截图在 `8ed37007` 不带覆盖率时和本轮带覆盖率时均差 24388 像素（7.41%），两张实测图字节相同。`6694b8f7` 已把提示从按钮区移出，旧图仍为 `25f0ca3a`。用户仅批准同步 `update_dialog_force.png`；限定单条用例重新生成并与实测摘要比对，不改 UI、容差和其他图片。
- 上游 `test/tool/package_test.dart`、`packaging_config_test.dart` 在品牌 HEAD 为 24 过、3 败：DEB/RPM 已先核对服务归属才按 `$unit` 删除，旧断言匹配固定删除命令；原版 Windows 包器读取品牌 distributor 模板不存在的 `app_name`。仅在隔离对照中换回 `deba70d8` 的对应模板即 27/27。品牌链按自己的安装器、卸载保护和成品检查验收，不能用上游对照代替。Linux Helper 的安装副本会被 `--strip-debug`，故对照 ELF 架构、build ID、代码段及展开信息；真实测试 ELF 剥离后通过，换其他 ELF 失败。

<a id="release-244-245"></a>

### v0.9.5 · B64 #244 与 A63 #245 首轮失败（2026-12-22，本地修订，正式重建待验）

`8ed37007` 的 [#244](https://github.com/wvjh3z/XFlClash/actions/runs/51070590393) 和 [#245](https://github.com/wvjh3z/XFlClash/actions/runs/51070619996) 首次尝试均失败，编号回写跳过。Windows 两架构和 Linux ARM64 两批成功，Android 仅 B 成功。以下仅诊断，不代表已出完整包。

1. **Linux AMD64**：[B](https://github.com/wvjh3z/XFlClash/actions/runs/51070590393/job/157691064299)、[A](https://github.com/wvjh3z/XFlClash/actions/runs/51070619996/job/157691085452) 的 `distributor_preflight.py cold --platform linux` 停于 `linux-maker`，尚未进入产品打包。附件 17553283282 / 17552019466 内 `distributor-preflight/cold-linux-maker.log` 同报 74 项中 3 个子场景失败。`appimage_restart_test.py:60,63` 的 `/bin/bash` 截断目标返回 126、缺文件返回 127（预期恢复后为 0）、目录阻断未写失败日志。ARM64 两批同组 74 项通过。
2. **隔离复现**：同一 Linux x64 主机用 Ubuntu Jammy `bash_5.1-6ubuntu1.1_amd64` 替换测试调用的 `/bin/bash`，5.1.16 重现全部三项；Noble 5.2.21 和本机 5.2.37 通过。将 `xbAppImageRestartScript` 用 `bash` 和 `sh` 两种 argv[0] 执行，第六参绑定已安装文件，5.1.16 截断目标均为 126 且旧程序未启动，5.2 两版均成功恢复。各版本已启动再退出 127 均保留新版。旧 `execfail` 加 EXIT 陷阱方案未覆盖 5.1；正式使用 `/bin/sh`，只有指向受影响实现时才可外推该风险。不可据此指称 Ubuntu 默认 sh 或所有 AMD64 用户均失败。修订需保留文件归属及正常退出 126/127 负控，勿跳用例或换掉 RPM 所需的 22.04。
3. **[A Android](https://github.com/wvjh3z/XFlClash/actions/runs/51070619996/job/157691085332)**：`android_version_gradle_test.py:98` 首个正常夹具 build 38 退出 1。日志 2208–2236：镜像重试后插件门户仍重定向至 Maven Central，Gson 2.11.0 POM 返回 429；尚未核对版本值。隐式插件仓库镜像仅含 Kotlin 和 annotations。当前备用镜像同一 POM 只读检查返回 200，待验证增加 `com.google.code.gson:gson` 后真实 Gradle 解析。B 同夹具成功，不能归因品牌身份。
4. **macOS**：两批各两个任务约 15 分钟未获 hosted runner，零步骤、无主机，检查注释 `The job was not acquired by Runner of type hosted even after multiple attempts`。两批还含已执行的失败任务，均不满足 `release_runner_recovery.py` 的纯调度失败条件。未改 macOS 或自动补跑策略。

**后续修订与复验**：

- Bash 5.1.16 启用 `execfail` 后，执行失败会返回但 EXIT 陷阱已被清掉；5.2.21 和 5.2.37 仍保留。等待器改为 `exec` 返回即直接调用 `recover_launch`，Dash 继续通过 EXIT 进入同一函数，入口先取原退出码并撤销陷阱。`XFLCLASH_TEST_BASH` 指向上述三个版本分别运行 `python3 -B -m unittest tool.test.appimage_restart_test`，每版 7 项通过，包含 `/bin/sh` 和 Dash。六参用例同时模拟撤销陷阱，截断和缺解释器时恢复；新旧都不能执行只恢复一次；执行成功后退出 126/127 不恢复。Dart 负控同时关闭两条恢复路径，`dart --packages=.dart_tool/package_config.json tool/test/update_handoff_test.dart` 38 项通过。
- `maven_central_mirror.init.gradle` 为隐式插件仓库回退精确放行 `com.google.code.gson:gson`、`gson-parent` 及 `com.google.errorprone:error_prone_annotations`、`error_prone_parent`。单加 Gson 时真实 2.11.0 POM 仍报找不到父 POM；补齐后用本地只读缓存中的原始 POM/JAR 构成隔离文件仓库，空 Gradle 用户缓存解析出 Gson 2.11.0 和注解 2.27.0。`android_brand_identity_gradle_test.py` 的隐式插件仓库用例旧规则失败、新规则通过；依次去掉父 POM 或注解三个必要项，以及放宽两个组的五个负控均命中预期错误。原 429 触发条件、一次重试及超时不变。依赖回退与 distributor 预检单测合计 17 项通过。
- Android `tool/test/android_version_gradle_test.py` 先按原入口通过，再向同一夹具的 Gradle 命令显式传 `-I tool/test/maven_central_mirror.init.gradle`（使用绝对路径），8 个场景通过。普通及分 ABI 模式均观测到 A/B `1000038`，无双重保护、故意错误策略和非法编号负控仍拒绝。强制镜像验证覆盖解析与版本行为，未重现真实网络 429。
- `python3 -B tool/test/android_brand_identity_gradle_test.py` 完整 5 项通过，含前述隐式插件仓库夹具。另以三版 Bash 和 Dash 各用两种调用名复查无备份、目标文件身份不符、已取消三种边界，24 组均保留目标且未触发恢复。
- 新增 `python3 -B tool/android_release_dependencies.py --flavor brand_a`（另跑 `brand_b`），在隔离 Android 工程中两品牌各解析 48 个编译、180 个运行依赖，未触发业务编译或签名。`tool/test/android_release_dependencies_test.py` 六项通过，含传递 JAR 缺失、精确限流坐标累积与校验错误禁止重试。混合失败仅允许人工指定本轮未接单 job，默认预览；已执行的 Linux、Android 失败不重放。
- 只读复验发现 A62、B63 的原运行查询已返回 404；保留草稿并告警，继续保护 A63 的 4 包及 B64 的 6 包。旧工作流仍可能清理非空稿；新版只自动处理超过 31 天保护期并通过归属复查的空稿。
- 本机无完整 RPM、SquashFS、固定 appimagetool 与 distributor 冷启动依赖图。未以普通客户端 Dart 包图冒充冷启动图，未触发 GitHub Actions。后续须用包含修订的新提交构建，不能通过重跑旧提交验证修复。

### v0.9.5 · 发行复核：证书、镜像和首错（2026-12-22）

- **签名**：APK 和本次密钥库一起换错时，两者互比仍可能通过。以 [Docs 历史 APK 索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/release-a62-b63.json) 已登记的四份历史 APK 为独立证据，核大小、摘要、包名、安装编号和 `apksigner` 验签。CI 与本地 release 均要求密钥库 DER 证书匹配对应品牌历史指纹，再比对最终 APK。首次专项 125 项中 3 项失败：独立协调器子进程未继承测试证书替身，另有负控先于成功报告断言执行。仅在测试子进程注入合成基准，先读成功记录，再证明同换密钥与 APK 会拒绝并清除成功标志；复跑 125 项通过。不可从当前 keystore 自动生成信任基准。
- **镜像**：旧 init 脚本会把整个显式 Central 地址替换掉，隐式插件仓库另有宽泛放行。现保留原地址，只对 429 明确命中的完整版本做排除与镜像包含。前文 Gson 固定名单是首轮排障历史，已移除；父 POM 或传递依赖若再限流，保留失败，不推定其也有镜像权限。用 `android_brand_identity_gradle_test.py` 对照显式 Central 与隐式插件门户，`release_dependency_recovery_test.py` 检查二次失败仍返回首次退出码、保留两次诊断，启动异常不泄露路径。
- **DMG**：原 `finally` 的卸载错误会遮蔽验包错误。`verify_macos_dmg_test.py` 用内容变化与卸载失败叠加，要求主错误与清理错误分别写入报告、只卸载一次；单独卸载失败同样拦截。合成挂载不能替代真实 macOS 环境验证。上述修订未触发正式构建、签名或上传。

### v0.9.5 · 桌面验包顺序与跨平台夹具（2026-12-22）

新增本地 DMG 顺序断言后，共享预检 380 项中 1 项失败。首次匹配 `run_sentry_postbuild` 命中了打包前的 `--preflight`。分别定位该参数和实际处理的 `--architecture`，要求归一化后、符号处理前验 DMG。另在源码复核中发现 macOS 会执行 Android 参数夹具，GNU `sed -i` 语法不兼容 BSD sed。改用 Python 按行删除精确 `XB_TARGET_ABI=` 键，双品牌四平台检查保留其他键和原换行，非 Android 原字节不变。Linux 夹具只能验证命令与顺序，仍需 macOS 原生验收。

### v0.9.5 · Windows 教程迟回与输入框剪切（2026-12-22）

只测窗口正常关闭不能发现迟回误投。`tool/test/windows_webview_shutdown_test.py` 从插件原版和实际构建副本提取成功、错误回调，在同一内存地址重建视图。补丁前两者都报 74；补入每视图弱标记并在析构起点撤销后，原版仍报 74，修订版返回 0，独立窗口与新视图均能正常回包。CMake 校验两对头/实现，测试源包含对应上游文件；不能仅更新摘要或修改本机缓存。Linux C++ 夹具未覆盖真实 WebView2。

`xb_text_input_test.dart` 的 Windows 平台覆盖须在组件用例内设置并通过 `addTearDown` 还原。即时通道替身不等待空 Future，菜单回调另推进测试时钟，迟回专用例用 Completer 控制，避免把测试尚未完成当作剪切失败。键盘与菜单都验证系统拒绝后原文保留及解除后可用。检查入口与真机边界见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#最新版本sentry错误只读核对)。

### v0.9.5 · Windows 网络订阅激活失败复验

插件激活错误走 `FlutterError.reportError`，初始反例推进 65 秒仍只有一次查询和一次订阅。首次修改等待取消 Future 完成后再安排重试，模拟时钟下只见 cancel，未再订阅。改为解除监听后直接安排退避，复核平台通道顺序和最后一次订阅的迟到首报。临时探针曾在假时钟内等待容器调度而停滞，终止后两个隔离副本原生构建钩子仍为 false；核对无残留进程且仅这两行不同，恢复原文件再由 `tool/flutter_check.py` 接管。生命周期测试从 `dart:ui` 引入 `AppLifecycleState`。正式入口 `test/xboard/services/xboard_network_observer_test.dart` 覆盖首次失败、静默重试上限、前台补查、迟到结果与销毁。Windows 原生监听仍待验。

### v0.9.5 · 订阅写满与断核恢复复验

`6694b8f7` 上组合 COMMIT 13 和二次回滚错误时，两品牌仅返回通用失败；Windows 断核的节点页也没有提示所指的重启入口。按原始错误码分类、复用底座重启后，以 SDK 已换号但客户端尚未收到事件为负控，首次仍启动一次，改用 `isSessionCurrent` 后拒绝派发。无运行意图、恢复意图被拒和旧会话迟回分别验，不能用替换整个 `restartCore` 的测试证明底座不会恢复连接。

登录提示首轮全局查找同时匹配弹窗与背景卡片，改为只验弹窗。测试夹具清理由其 `close` 执行；重开测试补 `library` 修正分析器的孤立文档注释。正式组件入口、限页数据库结果与设备边界见 [Sentry 复验](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#最新版本sentry错误只读核对)。临时突发消息实验不作为 macOS 成品验收。

### v0.9.5 · 路径齐全但遗漏品牌消费者（2026-12-19）

第四批升级参考复验时，904 条变化均有归组，但按 78 项索引的生产列回查，42 个交集文件中有 33 个缺少部分候选编号，共 51 对。例如 `lib/state.dart` 已列入启动组，仍漏查 F28 的 UA。原检查只判文件有主、编号合法，不能判断两者配对。补齐 14 组的候选范围并加入[生产入口交叉检查](../maintainers/WORKFLOWS.md#从变化路径反查行为)。逐组回退时普通覆盖检查仍通过，交叉检查各自拒绝；修正后 42 个文件、77 对关联齐全。只查明列路径，真实调用、间接依赖和执行结果另验；未触发构建。

### v0.9.5 · 第三批文档复验的加载停滞与路径漏项（2026-12-19）

**测试加载**：Linux x64 隔离副本一次运行 30 个 Flutter 文件时，机器报告在第 34.702 秒后不再新增事件。已有 561 项成功，22 个文件注册，其中 10 个仍停在加载入口。超过 180 秒后检查本次进程树，仅余包装器、Flutter 调度与编译服务，无活跃测试工作进程。限定本次命令和日志归属后只终止 Flutter 调度进程，包装器恢复两处临时关闭的原生钩子，逐字节比对 `pubspec.yaml`。原因未定位，既不判定产品失败，也不把部分结果算通过。

**复验**：按原 30 个文件、每 6 个一批串行调用 `tool/flutter_check.py --no-pub --machine --timeout 60s --concurrency=2`，逐批核对 `done.success`、非隐藏任务、文件归属及钩子恢复。五批 415、146、118、180、254 项通过，合计 1113，零跳过；这是绕开加载停滞，不证明原并发问题已修复。另有发布技能格式工具缺 PyYAML，改用已装依赖环境复验通过，不改系统 Python。完整范围见[第三批复核](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#升级参考第三批十轮复核)。

**路径漏项**：按目录复核时，`plugins/rust_api/rust/src/` 不含上一级 Cargo 清单和锁文件。首次路径表实报两条漏项，补列后主仓 904 项有归属。逐组删行与篡改改名前路径均应失败。此检查不验证业务正确性，候选与已审结论须分开。

### v0.9.5 · 升级清单误读导航和占位内容（2026-12-19）

在功能目录之外新增首列为功能编号链接的对照表后，原检查把普通链接也计入目录，拒绝生成清单。另一方面，记录中仅有 HTML 注释或省略号的格子能通过非空判断。[登记命令](../maintainers/UPGRADING.md#逐项登记与漏项检查)已限制目录提取范围、拒绝隐藏和常见占位值，双边复验时核对两份基线并集。复现时以旧版和新增一个编号的候选为输入：候选独有编号必须保留，两边均不存在的错号必须报错；拆成多条平台记录仍应通过。结果见[接手演练](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#发布后修订的接手演练2026-12-19)。格式通过不能证明内容真实。

**同日十轮复核补充**：P/S/U/UB-GAP 曾跨章节扫描，历史行可顶替正式表，单独 S 补充行也能让已删除的主行继续计数。另有 Markdown 包裹占位、零宽字符及整行重复被接受。现限定责任章节和列数，S 补充行须有主行；双边校验须覆盖两侧并集。复验不要只看退出码，还要核对缺项和具体报错。另修复[差异采集](../maintainers/WORKFLOWS.md#升级差异采集)中“加 `--check` 却先拒绝已存在文件”的冲突：先区分 create/check，再核报告提交。发布后增量先核祖先关系；错用上一次冻结点会把整个升级混入。正反控见[本批十轮复核](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#升级参考十轮复核)。

**第二批十轮复核**：从实际差异采集结果复制临时样本，单独清空改名、重叠、导入预览或两份 `name-status` 时，原有报告复验只核对上游路径，对十种破坏仅拒绝一种。现由 [upgrade_inputs.py](https://github.com/wvjh3z/proxy-suite-docs/blob/main/tools/upgrade_inputs.py) 共用采集和复算逻辑，逐字节复算四份输入，逐一改坏十种内容均被拒绝。模板另验新增及退役、空正文、锚点错位和重复定位；`S03 / F12` 两行对应不同定位，不能只按首列去重。详见[第二批结果](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#升级参考第二批十轮复核)。

### v0.9.5 · 网络监听恢复后分组测速用例无法结束（2026-12-19）

客户端 `29ac7572` 工作区、SDK `ac37daec`。修复流错误时，中间实现用 `async*` / `yield*` 转发平台事件。最后一个消费者离开时，暂停向下传递，模拟平台流的关闭事件无法送达。组合回归在 610 项后超过 300 秒。单独对 Android、Windows、macOS、Linux 四个模拟变体给 `hardware.close()` 加两秒期限，均在测速与界面断言完成后超时。不要只加长超时或交换销毁顺序。

[网络 Provider](../../lib/xboard/providers/xboard_connectivity_provider.dart) 独立持有平台订阅，释放时取消订阅及重连计时器。[观察器回归](../../test/xboard/services/xboard_network_observer_test.dart)覆盖读者先离开、流错误后恢复、重复关闭退避和销毁；[分组测速原用例](../../test/xboard/shell/adapters/group_delay_retry_test.dart)原顺序通过。重新生成后，在隔离副本用 `tool/flutter_check.py --no-pub` 运行 32 个专项文件，628 项通过。未验证设备原生事件。

主检出直接分析时包图缺 `xboard_desktop`，SDK 未生成 Freezed 文件。按维护环境准备同级 SDK 和客户端后，隔离副本的 `lib` 与本轮 8 个测试及夹具文件分析通过；客户端及 SDK 跟踪的 `lib`、清单和锁文件逐字节一致。不要据缺生成文件的报错误改订单模型。

<a id="appimage-exec-recovery"></a>
<a id="v095--appimage-启动失败回退依赖宿主-shell2026-12-19未修复"></a>

### v0.9.5 · AppImage 启动失败回退依赖宿主 shell（2026-12-19，源码已修，成品待验）

本地复核 `29ac7572`，SDK `ac37daec`，Linux x64；两品牌共用的 [重启脚本](../../lib/xboard/services/xb_appimage_restart.dart) 与 [交接夹具](../../tool/test/update_handoff_test.dart) 在 A62/B63 与本次源码之间未变。未触发打包或运行真实用户镜像。本次用客户端已有包图单独跑纯 Dart 夹具，未使用发行预检的 distributor 包图。

```bash
readlink -f /bin/sh
dart --packages=.dart_tool/package_config.json tool/test/update_handoff_test.dart
```

`/bin/sh` 指向 Bash 5.2.37，退出码 1，22 项通过、6 项失败。每品牌各三项：父进程实际退出后旧镜像未启动；`recover` 预期 0、实际 1；`restore-fails` 未生成 `previous.AppImage.restart.log`。保留了原测试断言。Python 等待器测试不传备份路径，不能以其通过关闭本项。

**定位与对照**：生产代码在已提交、旧 PID 退出后由 `/bin/sh` 执行 `trap recover_launch 0` 再 `exec`。取未修改的 `xbAppImageRestartScript`，使用夹具同样的已退出父 PID、提交标记、合成目标和可执行备份，仅替换解释器。以下结果限定本机版本：

| 合成目标 | `/bin/sh` 与 `/usr/bin/bash` | `/usr/bin/dash` 0.5.12 |
|---|---|---|
| 不可执行的截断 ELF | 返回 1，未进入恢复，旧文件未复位也未启动，无恢复日志 | 恢复并启动旧文件，返回 0，记录 `previous_image_restored` |
| 同名目录阻止替换 | 返回 126，无恢复日志 | 返回 126，记录 `restore_failed` |
| 正常启动后返回 0 或 127 | 均按实际退出码返回，不回滚 | 同左 |

所有对照均保留备份。最小 `trap` + 失败 `exec` 也能复现本机 Bash 未调用退出处理器。截断 ELF 直接注入交接阶段，不证明它能通过下载容器检查。

**后续镜像归属修订**：上表是加入文件身份检查前的结果。当前 `xbInstallAppImage` 传给脚本第六参 `replacement`；五参的目录阻断用例不能证明六参路径一定写日志。第二批复核使用当前生产脚本、已提交标记和不匹配的旧 PID 启动时间，在临时目录给 `/bin/sh`、Bash、Dash 各传六参。四个条件分别是：目标目录、目标为另一文件（均返回 125，不启动、不写恢复日志）；与 replacement 同一 inode 的截断 ELF（恢复并启动备份副本）；同一 inode 的程序执行后返回 127（不回滚）。12 个组合均符合预期，备份原件保留。使用同文件系统硬链接模拟替换后的文件身份，不代表真实 FUSE、并发替换或发行包验收。

**修订与复验**：在 `29ac7572` 工作区的 `xb_appimage_restart.dart` 中，仅在完成交接、即将启动新镜像时为 Bash 打开 `execfail` 并关闭 `errexit`，使失败的 `exec` 能返回并按原状态退出。仅改变其中一项仍有漏恢复场景。恢复函数先移除陷阱再恢复 `errexit`，避免旧版也无法执行时递归恢复。成功 `exec` 会替换等待器，不能通过应用退出码猜测执行是否成功。

- 原命令重跑 28/28，含两品牌真实父进程退出、恢复失败保留备份、启动后退出 127 和禁用陷阱负控。`python3 -B -m unittest tool.test.appimage_restart_test` 6/6；新增用例在旧实现 Bash 下复现三种失败，修订后 `/bin/sh`、Bash 5.2.37、Dash 0.5.12 各五种场景通过，包括已启动程序主动返回 126/127。未改系统 shell。
- 隔离 Flutter 3.50.1、SDK `ac37daec`：`python3 tool/flutter_check.py --no-pub test/xboard/services/{xb_apk_downloader_routing,xb_update_package,xb_update_source_download}_test.dart` 共 49 项通过。下载测试不能代替实际交接。
- 复核时另将同一生产脚本交给 Bash、Dash（均以 `sh` 名义调用），等待真实父进程退出，分别验证截断目标、缺失解释器、已启动后返回 127、旧文件也无法执行。8 组均符合预期，最后一组仅尝试恢复一次。`flutter analyze --no-pub lib` 与修改文件的 `dart analyze` 均通过。
- `python3 -B tool/check_release_workflow.py` 首次在前置检查报告缺 `cmake`。为预检进程加载已有 CMake 3.31.6 及对应动态库后复跑，299 项通过，失败、错误和跳过均为零。这是本地共享预检，未派发构建。
- 等待器由旧版本启动。旧包到修复版只验证旧脚本；正式验收须从含修订的两品牌 AppImage 再发起下一次受控更新，分别覆盖 AMD64/ARM64。正式 distributor 入口及成品待验，见 STATUS UB-GAP-28。

### v0.9.5 · 升级文档离线校验拒绝新内核引用（2026-12-19）

本地文档验收，客户端 `29ac7572`、Docs `67795f8` 加本次工作区修订，两品牌共用，未派发构建。将延迟调用链的 `URLTest` 链接从旧提交更新到当前 gitlink 后，`python3 -B ../Docs/tools/check_docs.py` 报 `unsupported project source ref`。核对 `git ls-tree HEAD core/Clash.Meta` 和 `git -C core/Clash.Meta show HEAD:adapter/adapter.go`：目标存在，但 Docs 离线校验器只登记了旧提交。

在 Docs `tools/check_docs.py` 保留旧引用并登记实际完整 SHA `fea29264f541cba170bb8b7dda84697aa1dbcc3b`。原入口及 52 项工具回归通过；新旧完整 SHA 可解析，错误 SHA、短 SHA 和 `main` 仍被拒绝。后续换内核时先核对 gitlink 与对应提交的文件，再更新引用。离线检查按本地路径解析，不验证远端可访问性或网络测速效果。

### v0.9.5 · 模块 CI 默认 Docs 输入落后（2026-12-17，本地复现）

复核客户端 `29ac7572`（两品牌共用，SDK `ac37daec`）时，按 [CI 固定输入检查](../maintainers/WORKFLOWS.md#提交与跨仓固定引用) 指定上游 `deba70d8`。`xboard-ci.yml` 默认 Docs `0e082874` 的 122 个锚点全部命中，但白名单退出 1：缺草稿清理及托管机补跑两个工作流、`core/profile_base.go`、`core/xboard_global.go`、对应测试及模板。仅检查旧锚点或本地最新 Docs 都发现不了这项偏差。

同一客户端以已推送 Docs `67795f8` 复查，125 个锚点命中，210 条登记路径匹配，未登记 0。应使用含完整登记的 Docs SHA 并同步模块 CI 默认值，不修改上游基线或放宽白名单。这是文档核查时的本地负控和正控，不是新的 Actions 失败运行，也不是正式打包故障。

### v0.9.5 · 品牌 B #233：Android 版本夹具的 annotations 依赖限流（2026-12-17）

**后续正式入口（2026-12-17）**：`4557b637` 已进入 [B #238 Android](https://github.com/wvjh3z/XFlClash/actions/runs/49863558575/job/153655360343) 和 [A #243 Android](https://github.com/wvjh3z/XFlClash/actions/runs/49883117923/job/153890265899)，两次 `Check Android brand identity and task title` 和打包均成功。没有据此认定托管机再次出现同一 429 或实际走过镜像。

[运行 #233](https://github.com/wvjh3z/XFlClash/actions/runs/49843217252) 第一次尝试，产品 build 63，客户端 `a8fecf5d`、SDK `ac37daec`，未确认 Docs 引用。整次运行最终取消，六个桌面任务及递增构建号任务取消；[Android 任务](https://github.com/wvjh3z/XFlClash/actions/runs/49843217252/job/153583251042) 在取消前已失败，尚未进入按 ABI 打包。

`Check Android brand identity and task title` 中 `android_version_gradle_test.py:98` 首个正常对照（夹具 build 38，非产品版本）未能配置 Flutter 子构建。日志 2195–2196、2213–2224：429 已触发镜像回退，但 Gradle 插件门户仍将 `org.jetbrains:annotations:13.0` 的 POM HEAD 重定向至 Maven Central，返回 429。未执行版本值断言。前次修复只覆盖 `org.jetbrains.kotlin`，原离线测试只检查仓库顺序，无法查出内容过滤遗漏。

修复：`tool/test/maven_central_mirror.init.gradle` 仅在隐式插件仓库回退时增加 `includeModule('org.jetbrains', 'annotations')`。两品牌 Android 共用；不扩大到整个组，不改变重试次数、超时或桌面流程。`android_brand_identity_gradle_test.py` 用两个离线仓库核对实际 classpath 解析。夹具初版误用 `build.rootDir`，改用 `build.settings.settingsDir`；无效 XML 不能可靠阻止解析，改用缺失的传递依赖作负控。Gradle 9.8.0 下旧规则只查门户而失败，过宽规则误取 `fixture:wrong-repository:1` 而失败，精确规则通过。依赖回退边界 4 项通过，镜像 POM HEAD 返回 200。显式加载修复脚本运行 Flutter 3.50.1 / AGP 9.4.1 版本夹具，8 个正负场景符合预期。修复时未复现托管机实时限流；后续正式验收结果见本节开头。

### v0.9.5 · 品牌订阅 GLOBAL（2026-12-16）

2026-12-17 分组显示回归：自动组追加在运行配置末尾，界面只选中了 GLOBAL，没有调整位置。`XbNodesAdapter.nodesView` 仅在全局模式把界面副本中的 GLOBAL 移到首位。首次回归 107/108，`xb_nodes_selection_test.dart` 仍断言末位；更新为首位并保留其余顺序断言后，相关 108 项及静态分析通过。覆盖两品牌四端组件的模式切换和刷新，未出包实测。

范围收敛：用户确认自有静态订阅不使用覆写脚本、动态代理提供者及重复节点名，不要求升级后第一次打开前的快捷启动保护。早期实验曾复现跨来源同名导致测速与选择对象不同、实验别名被新增节点占用、共享 YAML 列表串改、超大脚本超过 IPC 上限，以及旧配置快启问题。原实验的查询索引、临时文件与版本标记已撤回，不能用早期验证结果承诺这些场景。若业务范围扩大，先重做反例。

静态节点名为 GLOBAL 时追加同名组会产生自环，现仅改运行副本，同步组引用和拨号引用。`TestXboardGlobalStaticReservedName` 用已有同名候选、共享列表及落盘重载检查；`TestXboardGlobalRuntimeProfile` 以自带 GLOBAL 和无模板为对照。Go 测试样本 `core/testdata/xboard_global.yaml` 与 Dart 模板比对，避免手写简化正则丢失生产规则。

回归应同时检查手工隐藏且仅含 REJECT 的组和自动生成的空组，不能仅按成员形状判断。已连接而 `now` 为空或失效时不展示历史或候选；断开预览仍保留。真实内核测试未启动系统代理或 VPN。

原内建 GLOBAL 首项是 DIRECT，单改显示顺序不改选路。未发布的客户端补选试验在同配置复用、旧请求回读和最后一次重试更新节点时仍有遗漏，用户决定取消该实现。现按托管身份生成 GLOBAL，Go 保留源顺序，Mihomo 自行选首项。反例覆盖旧 DIRECT、REJECT、已移除节点、信息项、无节点及自带 GLOBAL；空组须显式拒绝，默认 COMPATIBLE 是直连。真实 Dart 生成的 overlay 在隔离 Core 加载并重读运行文件，顺序 Z、A 未被按名称排序。

测试环境：主工作区包图不保证 SDK 模型已生成，先在隔离副本完整生成 SDK。扩展回归 1004 项通过，`editor_shortcuts_test.dart` 初始化先缺 `librust_api.so`，旧桥 `2057839429` 与当前 `279494019` 不匹配；指定匹配库目录和 GTK 依赖后另 5 项通过，未绕过哈希校验。原型外部字体加载曾超时，测试浏览器屏蔽外部字体后在本地、线上各验证 36 个场景；线上仅更新分组脚本。未做正式包及设备出口验证。

### v0.9.5 · 发布 #227：Windows AMD64 上传重试自检（2026-12-16）

后续 [#229 Windows AMD64](https://github.com/wvjh3z/XFlClash/actions/runs/49787227556/job/153386048234) 已通过。下文中的等待复验指修复当时，不是当前状态。

`70cabf93` 的 [A build 61](https://github.com/wvjh3z/XFlClash/actions/runs/49779176935/job/153358417055) 在 `sentry_symbols_test.py:427` 的 `test_upload_transient_failure_retries_same_command` 失败，73 项中失败 1 项、跳过 35 项。该测试模拟 CLI 与等待，不访问 Sentry。`run_cli` 已在调用前拒绝非正剩余时间，测试要求每次 `timeout <= 900`。把 `time.monotonic()` 固定为 `400.0000027`，原计算 `(t + 900) - t` 得 `900.0000000000001`，原测试同一断言失败；固定 `400.0` 则通过。日志没有记录现场具体读数。

`tool/upload_sentry_symbols.py` 先求单调时钟的已用时间，再从 900 秒中扣除，上传和重试前检查共享预算。固定上述边界起点，每次模拟调用耗时 10 秒，重试等待 2、5 秒；旧实现违反严格上限，修正后三次超时值分别为 900、888、873 秒。Linux 符号测试 72 项通过、1 项 Windows MSVC/PDB 专属测试跳过；共享发布预检 290 项通过。Windows AMD64 正式入口待新运行验证。

### v0.9.5 · 发布 #221 / #222：依赖下载与托管机分配（2026-12-16）

**#209–#222 后续对应平台验证**：[B #224](https://github.com/wvjh3z/XFlClash/actions/runs/49769331100) 和 [A #229](https://github.com/wvjh3z/XFlClash/actions/runs/49787227556) 七个目标均成功，包括两种 macOS 架构。成功不证明重新遇到了同一限流或网络故障；Android 后续缺少 annotations 镜像规则的独立事件见本页 #233。

`a9907df3` 的 [A Intel](https://github.com/wvjh3z/XFlClash/actions/runs/49755822102/job/153279131685) 在 SwiftPM 解析时首次无法解析 `github.com`，自动重试一次后检出 `sentry-cocoa` 8.58.4，但 4 个 Sentry 二进制目标下载超时。`sentry-package-resolution.json` 记录两次分别用时 146.28 秒、187.49 秒，`build_performed=false`，不是 600 秒阶段超时。A ARM64 已上传 DMG。

[B Android](https://github.com/wvjh3z/XFlClash/actions/runs/49755822148/job/153279083689) 日志 2212–2268：前 31 项及切换镜像后的品牌 Gradle 4 项通过。随后 `android_version_gradle_test.py` 也触发 429 回退，重试仍有 Kotlin BOM 2.2.20 请求返回 429，导致 AGP 9.4.1 依赖解析失败；没有版本值不符的证据。[B ARM64 macOS](https://github.com/wvjh3z/XFlClash/actions/runs/49755822148/job/153279083742) 无执行步骤，注释确认托管机多次未接单。上述失败尚未重跑验证；先区分下载失败和断言失败，不据步骤标题修改品牌配置。

修复与验证：

- SwiftPM 原来把 `downloadError("The request timed out.")` 分为未知错误，且 DNS 首次重试已用尽次数。现仅对明确的临时网络非零退出复用缓存，等待 1、5 秒后最多重试两次，共享原 600 秒。37 项离线测试通过，含 DNS → 二进制超时 → 恢复、预算耗尽、持续失败及混入 403、校验或配置错误时停止。
- Android 日志显示插件门户转向 Maven Central 后被限流。用 Gradle 9.8.0 复现：原脚本替换主项目的 Central，Flutter 子构建却仍依赖隐式插件门户。镜像模式下仅为未声明插件仓库的构建优先提供 `org.jetbrains.kotlin` 镜像并保留门户。镜像可读取上述 BOM；离线复合构建仓库顺序检查通过，显式加载恢复脚本后真实 Flutter/AGP 版本测试 8 个正负场景通过。未模拟托管机实时限流。
- 共享发布预检 286 项通过。B Intel 已上传 DMG；未接单无法在作业内恢复。上述修复仍待新源码的 GitHub 正式任务验证。

### v0.9.5 · 发布 #219 / #220：macOS 目录别名与协调器测试超时（2026-12-16）

`25f0ca3a` 的 [A #219](https://github.com/wvjh3z/XFlClash/actions/runs/49720211009) ARM64 和 [B #220](https://github.com/wvjh3z/XFlClash/actions/runs/49720211037) 两个 macOS 架构均在 `native_hook_environment_test.py` 的 `record_go` 缺少 `main.go`，每个任务 10 次失败。Linux 用软链接模拟 `/var` → `/private/var`，旧版普通目录通过、别名目录失败，清单仅有兜底的 `go.mod`，没有任何 `.go`。`go list` 返回物理路径，原代码按工作区别名过滤掉源码。`_resolveGoInputs` 现在把物理 core 下的文件映射回工作区路径，仍排除外部依赖。新增 POSIX 测试从真实目录修改源码，要求别名下缓存失效、重建后再次稳定。

[A Intel](https://github.com/wvjh3z/XFlClash/actions/runs/49720211009/job/153162296447) 已装好 Sentry CLI；`python_text_encoding_test.py` 在 cp1252 下重跑真实协调器桩，成功和上传失败两条分支都超出整条流程的 20 秒限制。仅将 `run_stub_processes` 的上限改为 120 秒。模拟 `flutter clean` 延迟 20.3 秒，修改前 20 秒终止，修改后成功分支约 22.5 秒完成。未确认托管机变慢的具体原因。旧任务重跑仍使用旧源码，需新运行验证双架构和 DMG 上传。

同样延迟下，上传失败分支约 22.2 秒按预期退出，保留旧编号和已验证的 APK，不生成发布成功报告。Linux 别名临时目录下 `dart_package_test.py` 3 项、`native_hook_environment_test.py` 16 项通过；隔离 `setup_hooks` 50 项、发布自动化 73 项、编码 4 项、共享预检 286 项通过（覆盖有重叠）。隔离分析需保留根 `lint_options.yaml`；若 CMake 缺 `libarchive.so.13`，使用具备完整运行库的同版本 3.31.6。

### v0.9.5 · 模式填充与全局排序验收（2026-12-16）

模式控件替换细框后，13 张截图的像素差异仅限原模式区域，逐张比对后更新基线。智能与全局同时含内置项时，旧切组夹具会对同一节点名和测速 URL 重复覆盖 `delayProvider`，导致 8 组测试在容器初始化时失败；按 `(name, testUrl)` 去重夹具后，两品牌四平台验证切换往返、智能原序与全局置底。相关组合 264 项通过，不代表真机安装或默认选路改变。

### v0.9.5 · 发布 #209 / #210：Go 文件选择、托管机与草稿隔离（2026-12-16）

`8332427d` 的 [#210 Windows ARM64](https://github.com/wvjh3z/XFlClash/actions/runs/49622529852/job/152822413185) 在 `test_go_outer_cache_tracks_in_place_build_constraint_changes` 预期重建却返回 false。原测试在 Linux 偶尔无法暴露；把 `main.go` 和 `optional.go` 都设置成旧时间戳，保持文件大小和 mtime，把 windows 构建标签换成 linux，即复现相同断言。Go 1.27.1 `modindex.dirHash` 对旧包目录只看名称、大小和 mtime；最近写入文件会跳过索引。新时间戳、改变大小或只关目录索引均能选到新文件。使用同一 `GODEBUG=goindex=0` 子进程参数覆盖 `go list` 和 `go build`，保留其余调试参数与编译缓存。同步升级 Go 时复查此选项和同统计量反例。

[B #209](https://github.com/wvjh3z/XFlClash/actions/runs/49622493317) 和 A #210 的四个 macOS job 没有执行步骤，注释均为 hosted Runner 多次未接单，不以修改客户端或延长编译超时处理。两次未回写编号；成功平台按版本找草稿造成分散与混批。改为矩阵前只创建一次，按 ID、运行标签、来源提交和草稿状态校验，拒绝旧版本标签、错误来源、非草稿和重建后的不同 ID。核对 Jenkins 独立编号后用 A 61 / B 58 为下一批默认值。

本地 `tool/test/native_hook_environment_test.py` 15 项、`dart_package_test.py` 3 项、`tool/check_release_workflow.py` 286 项通过。隔离 `setup_hooks` 测试须保留 `../../../tool/native_toolchain.json`，传入已安装的 `SENTRY_CLI` 供离线 debug-files check；补齐后 50 项通过。发布预检复用 CMake 3.31.6。真实 Actions、macOS 容量与跨平台草稿汇合需从新提交手动运行验证。

### v0.9.5 · 首页账号刷新位置与时钟验收（2026-12-16）

过期补读的零延时 Timer 测试必须推进虚拟时钟；暂停和恢复按框架 `inactive → hidden → paused → hidden → inactive → resumed` 驱动，不能直接 `paused → resumed`。切走后验证无请求，回到可见页面后仅一次。使用已有字形、字号和转圈组件。按球心对齐的初版移到双胶囊上方，窄屏正常字号改为横排，按钮热区保持 48 dp；对比旧图，仅 10 张图的刷新文字和图标区域变化。相关回归 1781 项通过；按钮禁用水波纹后另验手机浅深色及桌面，61 项通过。

<a id="构建失败经验索引"></a>

### v0.9.5 · 云雾白主题截图验收（2026-12-16）

补查编辑工具栏时，两种工具栏的构造断言会读取子项列表长度，整个控件使用 `const` 触发 `const_eval_property_access`。保留常量坐标与子项列表，改为运行时构造工具栏。`prism_material_host_test.dart` 72 项通过，Android 与桌面工具栏实际物理面均为白色，静态分析通过。客服专页按用户要求保留原样，涉及内嵌 CSS 的 `length_unit` 登记也已恢复原文。

浅色主题替换后，33 张旧截图报像素差异。逐页对照发现节点无线路、过期、用尽和我的游客、失败共 5 个样例仍露出默认 Material 淡紫底：夹具只给正文注入主题，外层 `Scaffold` 未继承。`nodes_golden_test.dart`、`pages_golden_test.dart` 将品牌主题放到脚手架外，再核对 5 个状态及其余浅色截图；仅替换实际变化的 33 张基线，深色基线不动。`prism_material_host_test.dart` 需用真实旧 Material 类型验证桥接，不能把两个包别名指到同一实现。验收同时覆盖根宿主、主题切换和截图，不能用批量重录代替差异审阅。

### v0.9.5 · build 56 后紧凑卡验收（2026-12-16）

首页代理模式 C 版：旧灰槽和浮层阴影改为同色卡面与选中细框，初验 13 张旧截图不匹配。按实际像素差异边界逐张核对，所有变化均落在模式控件内，含重置、更新和公告弹窗后方可见部分。仅更新这 13 张基线，补充浅深色及两侧选中边框断言后，相关组合 196 项通过。

节点复核补充：旧验证固定点第二行，在前序测试已锁定该行的自动组会触发解锁，导致品牌 A 手机跨组断言误报。改选未选行，分别验证全新和已有选择页面；另测双击解锁和第三击重新锁定。模拟内核在组件测试的计时回调中用 `expect` 会与 `pump` 的异步保护冲突，改为检查非法入参时抛错、在 `pump` 后断言实际请求序列。修前双品牌先选 B 后选 A、A 先失败时，B 晚成功后内核 B 而界面仍 A；修后补读，覆盖换配置及后续选择，专项组合 509 项通过。范围为模拟内核与浏览器原型。

初验 194 通过、7 失败：默认测试字体把到期日期折行，360/390 宽卡高 138，另有 5 张旧版个人卡截图不匹配。相同数据加载项目固定中英文字体后为 128；长邮箱、完整到期和重置日期在 320/360/390 宽为 128、1100 宽为 136。`mine_tab_test.dart` 从套件初始化加载固定字体，保留精确尺寸断言，逐张复核后更新手机登录、游客、失败和桌面登录、游客基线。不要用固定高度裁剪大字号内容。错误态 `Wrap` 补 `const` 后静态分析通过。隔离 `tool/flutter_check.py` 组合 5809 通过、17 跳过、0 失败；不代表真机安装或新包验收。

### v0.9.5 · build 55 后本地组合验收（2026-12-16）

基线：Android/Windows `f9cebd2d463a`，Linux `f849e0a063ea` 另含两个打包测试权限修正。使用用户级 Flutter 3.50.1、固定字体和编辑器测试库，隔离副本按 `xboard-ci.yml` 的 `Test (xboard + contract)` 清单追加 `test/lint/`、`test/core/protocol_contract_test.dart`、`test/models/core_test.dart` 及锚点和白名单反例。使用 `python3 tool/flutter_check.py --no-pub --reporter expanded`；不启动业务原生编译或远端打包。

1. 修前组合 5770 通过、17 跳过、4 失败。原版相同专项 13 通过、2 跳过；只带入超时常量和双胶囊布局即复现。`popup_owner_validation_test.dart` 在路由挂载前丢失了自动释放的测试设置；改为每次创建时注入初值，不修改上游菜单。`update_dialog_normal`、`update_dialog_force` 各差 196 像素，`notice_sheet_light` 差 614 像素，均在弹窗背后的首页余量／到期行。核对差分后同步三张基线，不放宽阈值。手机及桌面游客卡等高后另审阅 `page_mine_guest` 和 `desktop_guest_mine` 两张截图。原有上游诊断跳过项保留。
2. 负控：占满 32 个槽后换网、真实 SDK 内存换会话的 4 个用例修前均失败。增加出队和回执校验，合并无归属事件后，初版刷新再次触发全局 600 ms 计时器，6 项退出检查失败；改由动作持有可取消的 5 秒计时器，513 项通过。两品牌三种分组遇到“旧锁已删除且无回读”的 6 个断言仍期待候选勾选；改测候选可见、无勾、回读后恢复且不改原存储。首轮全组合 5794 通过、17 跳过、0 失败。
3. 复审增加直接节点与嵌套组同目标、不同 URL 两个反例，修前均见重复测速。按单次刷新中的叶子和 URL 共享 Future，进度仍按列表成员计。并分离 30/35 秒传输保护，按原始回读统一首页和节点页。相关 310 项通过；最终全组合结果见 Docs/STATUS。Go 只跑了隔离标准库协议、计时及回调夹具，未验证正式原生包和设备网络。

### v0.9.5 · Jenkins Linux AMD64 #3–#7：品牌 B build 55（2026-12-15）

- [#3](https://jenkins.daishu.icu/job/xflclash/job/linux-amd64/3/) 检出 `f9cebd2d463a`，旧 `v091/run` 在 preflight 报 ValueError，未提供具体版本错误。经授权仅替换任务 RUNNER，同快照 [#4](https://jenkins.daishu.icu/job/xflclash/job/linux-amd64/4/) 预检通过，Flutter `ae9b586f`。配置及恢复见构建机手册。
- [#5](https://jenkins.daishu.icu/job/xflclash/job/linux-amd64/5/) 失败于 linux-maker，未归档内层日志。[#6](https://jenkins.daishu.icu/job/xflclash/job/linux-amd64/6/) 临时诊断 `4d0333360a33`：73 项中 18 失败、4 错误，回读因清单权限先于预期的负控失败。两套测试手工组装 AppDir 时绕过正式打包器的权限规范化。真实 SquashFS 夹具在 umask 077 下复现 10 失败、4 错误，022 通过。只改 AppDir 仍有 DEB 共享夹具失败；改为复制前固定共享清单 0644，另一套固定手工 AppDir 清单 0644，两个掩码各 9 项通过。未调整系统掩码或放宽验收。
- [#7](https://jenkins.daishu.icu/job/xflclash/job/linux-amd64/7/) 使用 `f849e0a063ea`，相对 B55 安卓、Windows 快照仅改两份 Linux 测试，已去除临时诊断。正式预检和打包通过，AppImage、DEB、RPM 各 17 模块验收，符号处理完成，三包下载后大小及 SHA-256 匹配发行清单；未实际安装。

### v0.9.5 · Jenkins Android ARM64 #24–#27：品牌 B build 55 安装器验收（2026-12-15）

SDK `ac37dae`、Docs `76122d9`。前三次均未归档 APK，产品号 55 不变，逐次更换快照和运行号。

- [#24](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/24/) `267f624047aa`：flutter-apk 退出 0，验收报 Dart installer literal missing。B54 实包复现：`.rodata` 的通道和方法名前为 `bc`、`94`，即短单字节串的长度编码，不是零。按长度及宽度识别，保留原对齐格式。错长度、错宽度及前后缀反例拒绝。B54 仍是旧 Provider，不能作新版完整合同正控。
- [#25](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/25/) `4b56f92c276d`：AOT 通过，DEX 安装器联合条件失败。[#26](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/26/) `bce12e1141c1` 临时诊断确认注册、绑定和分派成立，启动检查未识别 R8 提取的异常分支。两个错误路径调用同一个静态方法后接 return，正常路径有 startActivity。只认可同一 DEX 方法标识下直接构造、初始化、抛出同一 IllegalStateException 的三条指令，不按混淆名放行。正常返回、抛错寄存器不符、非静态或缺失方法均拒绝。
- [#27](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/27/) `f9cebd2d463aec82b502b36c69e4fa29b136b8b2`：基于 `267f6240` 仅带验收脚本和测试修正，无临时诊断。合同 31 项、本地发行自动化 73 项通过。正式 Jenkins 成功，成品回读 SHA-256、B54/B55 独立验签比对、完整安装器合同与 1295 项资源通过。未做真机安装或发布。

### v0.9.5 · Xboard CI #8 生成后白名单（2026-12-15）

**远端复验通过**：[常规 CI #9](https://github.com/wvjh3z/XFlClash/actions/runs/49512438102) 使用客户端 `267f6240`、Docs `76122d9`、SDK `ac37dae`。Ubuntu 完整生成后的白名单及后续客户端分析、lint、模块与安装器测试通过，Windows 任务通过。未执行正式打包。

[运行 49509496715](https://github.com/wvjh3z/XFlClash/actions/runs/49509496715) 是 `main` 普通模块 CI（客户端 `c8d6c10a`、SDK `ac37dae`、Docs `81dd6ad`），无产品编号、未打包。[Windows 任务](https://github.com/wvjh3z/XFlClash/actions/runs/49509496715/job/152420225096) 的计数与输出流检查、跨安装目录双进程验证均通过。[Ubuntu 任务](https://github.com/wvjh3z/XFlClash/actions/runs/49509496715/job/152420224206) 已通过共享预检、SDK 检出/生成/分析/测试、客户端依赖与生成及锚点检查，首个失败步骤为 `Check seam whitelist`。其后的客户端检查尚未在本次运行中验收。

**第 1 次运行首错**：[步骤 18](https://github.com/wvjh3z/XFlClash/actions/runs/49509496715/job/152420224206#step:18:1) 报 `lib/providers/generated/database.g.dart` 和 `state.g.dart` 两个未登记的 M。旧工作树未重跑生成，差异仅 1190 项；GitHub 完整生成后为 1192 项，原 194 个登记匹配、6 个 pub-get 衍生、990 个自有新增、2 个未登记。提交钩子验证现有差异，不负责刷新生成物。

**本地复现与修正**：在固定的三仓隔离副本按 SDK → 客户端顺序执行 `tool/dart_package.py build_runner build`，分别写出 73、2859 个输出，复现同样两项。对比五份已跟踪的变化：`action.g.dart` 两行，`database.g.dart`、`state.g.dart`、`auth_state_provider.g.dart`、`xboard_providers.g.dart` 各一行，均为源码哈希。复制生成器原始输出，按 R96 和 R68 的输入只补两条对应登记。今后按完整生成后的工作树核对真实上游白名单；不通过跳过生成、手填哈希、忽略所有生成物或扩大匹配范围解决。

**正负控**：再次完整生成，五份文件逐字节稳定。`81dd6ad` 的旧登记稳定报未登记 2 项；只追加登记会与 v0.9.2 的 `state.g.dart` 历史机器标记冲突，保留其历史描述并采用唯一现行登记后，`deba70d8` 对照为 196 个登记路径、6 个依赖衍生、990 个自有新增、未登记 0。110 个锚点精确命中，生成后的全 `lib` 分析无问题，lint 及锚点、白名单正负控 61 项通过。

### v0.9.5 · Xboard CI #7 共享发行预检（2026-12-15）

**后续验证**：修复提交 `c8d6c10a`，配套 Docs `81dd6ad`。上方 #8 使用新提交，Ubuntu 3.14 共享预检及 Windows 3.12 计数与关闭流用例均通过；#8 后续的白名单失败单独记录。

[运行 49505590992](https://github.com/wvjh3z/XFlClash/actions/runs/49505590992) 为 `main` 常规 CI，不是某品牌的产品构建号。客户端 `3e9bc59e`，指定 SDK `ac37dae`、Docs `255f221`。[Windows 双进程激活](https://github.com/wvjh3z/XFlClash/actions/runs/49505590992/job/152406811335) 通过；[Ubuntu 模块任务](https://github.com/wvjh3z/XFlClash/actions/runs/49505590992/job/152406811948#step:5:1) 通过工作流静态检查、准备固定 distributor 后，在 `Check shared release contracts` 失败，未到 SDK/Docs 检出、生成、分析及 Flutter 测试。`release-package.yml` 的矩阵前 `setup` 也执行 `python3 tool/check_release_workflow.py`，但先固定 Python 3.12，不能直接断定会复现本次 3.14 故障。本次未派发打包。

**第 1 次运行首错**：Ubuntu 使用默认 Python 3.14。`python_text_encoding_test.py:110` 报 285 项中 1 项失败；内层 90 项中唯一错误出在 `local_release_automation_test.py:581` 关闭两个输出流后调用 `build_android_local.py:649`。`argparse.ArgumentParser` 构造期间探测颜色，`_colorize.py:315` 对已关闭流执行 `file.isatty()` 抛出 `ValueError: I/O operation on closed file.`。外层 cp1252 只是用例入口，不是编码器故障。Python 3.13.5 同一关闭流对照能构造解析器。

对照：同一提交 Linux x64 干净检出，固定 actionlint 1.7.12 / ShellCheck 0.11.0、distributor `cdeeef2d` 和共享预检 285 项通过。另在已准备的 Linux 隔离环境按模块测试清单执行，分析无问题，5581 通过、17 跳过；该结果不替代 GitHub Runner。

**独立的 Windows 发行风险**：`release-package.yml` 的各平台任务会执行 `tool/test/local_release_automation_test.py`。`build_android_local.py` 以默认文本换行写入计数，多处测试按 LF 原始字节比较。仅在合成夹具中切换计数临时文件的换行模式，39 个用例在 LF 下全部通过，CRLF 下 7 个方法共 14 次断言失败，显式 LF 对照全部通过。不是本次 Ubuntu 失败原因，未在 Windows 打包任务实测。

**修复与对照**：原提交在隔离 Python 3.12.16 可通过，3.14.11 复现；仅给解析器传 `color=False` 仍失败，因为 `HelpFormatter` 在解析器应用颜色设置前已自行探测。3.14 起为两者同时关闭颜色，不替换输出流或跳过断言。编号写入临时文件时固定 LF，仍可读取旧 CRLF 文件，不重写原迁移种子。新增 `LocalCounterTests.test_counter_reads_legacy_crlf_and_always_writes_lf` 改前得到 `21\r\n`、修后得到 `21\n`。两套解释器的计数及本地发行合成用例各 48 项通过。常规 CI 在 Ubuntu 固定 3.14 执行共享预检，Windows 3.12 直接执行换行与输出异常四例；正式打包仍固定 3.12。新提交需另行验证，重跑 #7 不会使用新源码。

**修后正式入口（本地）**：Linux x64 分别从 `3e9bc59e` 干净检出并覆盖本次脚本与模块工作流，使用已验证的工具缓存。Python 3.12.16 和 3.14.11 各执行 `python3 tool/check_workflow_lints.py --prepare`、`python3 tool/checkout_distributor.py`、`python3 tool/check_release_workflow.py`，各 285 项通过、0 失败、0 错误、0 跳过。3.12 的 `prepare_linux_packager.py` 通过。Windows 步骤的四项用例已在两套 Linux 解释器验证，实际 Windows 运行另验。

### v0.9.5 · R96 双向写入及 SDK 联合验收（2026-12-15）

- **提交与回读**：单用局部 UPSERT 可保留先写入的选择，仍不能阻止随后按旧内存整行写回标签和时间。`riverpod_profile_sync_port_selection_test.dart` 暂停有序列表回读，复现同名、改名两例；队列内合并提交元数据后，关库重开仍是新时间和手选 B。SQL 拦截器内只发起乐观手选，放行后再等待写库，避免在同一队列内互等。读取自动释放的测试流前需先建立监听。
- **SDK 选址**：`panel_envelope_test.dart` 使用主地址 503、备用地址 200，资料及邀请接口的无标记、空数据、错误类型共六例曾先选址再拒绝；改为恢复回调内校验后均不切换。正常对照仍切换，版本与教程解码在选址前只执行一次。固定 SHA 必须包含客户端调用的 `PaymentMethodModel.calculateFeeCents`，本地检出和本地提交通过不代表 GitHub 已能拉取。

### v0.9.5 · R92–R123 自有代码复核（2026-12-15）

- **本地发行提交点**：`build_android_local.py` 在 APK、编号和 `completed` 都已确认后打印带中文的批次路径，ASCII 输出异常曾令命令返回 1，诊断却为 0。状态输出现在按流编码降级，断管或关闭流也不改变业务结果。`local_release_automation_test.py` 用合成 APK 比较正常输出、受限编码、流故障和同批重试；未实际打包或上传。
- **桌面时序**：用 `setup_action_test.dart` 覆盖排除网络内的快速停启、迟到成功和显式停止打断守卫，区分仍在等待归属与已派发监听器。`proxies_action_test.dart` 要让重启复用同一控制器，再延迟新配置；只替换控制器实例会掩盖旧读取发布空组。
- **验收夹具**：替单回环在页面离开时返回 401，原先错误要求仍已登录。契约是当前凭据条件失效、已离开的调用者不显示回执，只有换号对照保留新登录。验证 `confirmed_order_coupon_http_test.dart` 及 `order_write_envelope_http_test.dart`。教程页的原生图标守卫按整行匹配；保持原有空态与豁免范围，未改 PNG 或放宽守卫。

### v0.9.5 · R67–R91 自有代码复核（2026-12-15）

- **SSID 恢复**：`setup_action_test.dart` 先复现品牌端 4 个场景在守卫批准前即发布代理开启，无注入对照正常。修复后须等队列排空再统计：显式启动等待时切网曾校验两次，现只校验一次；旧网络的通过、拒绝及监听器迟到成功都不能代替当前决定。受控 Core 和状态发布检查不等同真实系统代理验收。

- **组件与截图**：SDK 读取增加 `extra` 后，更新测试替身只匹配无参数调用，合法 `data:null` 对照也无法清提示；修正替身并增加冲突与裸清单负控。教程多例组件测试改用每例独立的 `FakeTokenStorage`，避免静态 ready 跨虚拟时钟挂起。共享外壳夹具原先只有节点、没有归属证据，导致节点结构缺失，首页 `12 ms` 变成 `--`，更新弹窗背景也受影响。只为已登录且存在选择的截图夹具注入已确认归属，不更新 PNG。

- **本地发行**：曾在编号 19 写入失败后留下新 APK 和 `completed`、计数仍为 18。`tool/test/local_release_automation_test.py` 用合成包注入编号/报告错误、替换后 SIGTERM 和 `fsync` 期间的外部写入。先登记可逆替换，最后发布报告；验证失败保留旧状态、可重试、成功后推进编号。非合作写入与断电不具备跨文件原子性。
- **草稿上传**：验包前一次检查无法排除草稿在验包期间公开或被同标签替换。`tool/test/sentry_release_workflow_test.py` 用离线 `gh` 替身复放，配合 `tool/test/release_pipeline_test.py` 验证按数字 ID 写入、每次写前复核及正常重跑；`python3 tool/check_release_workflow.py` 是组合入口。未执行在线发布。
- **隔离验收**：`setup_action_test.dart` 在守卫等待期间先读运行态，批准后等待 Riverpod 通知再断言；`group_delay_retry_test.dart` 先等池派发第一项，再做 A→B→A，否则未发出请求的空列表不能证明停止补位。改动 `SetupAction` 后同步定位并重新准备隔离副本；同一测试目录的 `qa.lock` 超时且无日志不算测试失败或通过。

### v0.9.5 · R49–R66 五十轮复核（2026-12-15）

- **状态确认**：启动尚未到达平台、断开已排队时，两层本地标记可能都为空，平台也可能确实尚未启动。以 `riverpod_profile_sync_port_cleanup_test.dart` 挂起启动、排队断开、清理、再释放并拒绝停止；原来丢失文件、行和索引，现在三者保留。`setup_action_test.dart` 另核对超时、快速切换排除 Wi-Fi、启动被拒仍保留配置应用。测试容器要注入 `TestCommonAction`，否则流量计时器会误触发原生路径插件。弱监听可能让 `ref.exists` 为真，检测是否发起资料请求应直接统计读取次数。
- **登录及订阅**：连续运行两个真实 SDK 冷恢复组件用例曾停在第二次初始化。内存存储静态 `ready` 绑定首例的虚拟时钟；`xb_login_progress_test.dart` 改为每例独立的 `FakeTokenStorage`，保留真实 SDK 及修订号变化。相同 YAML 的复用分支不会重发配置，必须从文件端口提交触发复验；`riverpod_profile_sync_port_busy_test.dart` 区分空组、已有组、错误 ID、会话失效。
- **支付**：`order_payment_page_test.dart` 先复现第二次返回被第一次慢查询吞掉；补查后旧断言曾在结果渲染前检查「订单仍待支付」。在不推进轮询时钟的情况下补绘制帧，并断言同次恢复没有多发请求。分别覆盖首次加载、外层弹窗和真正二次后台恢复。`order_write_envelope_http_test.dart` 同时测 401 引发客户端清理、主动换号、取消与新建 429 的提示。
- **构建与验收负控**：`native_hook_environment_test.py` 用真实 `go list` 和外层哈希器改变已忽略文件的标签，内层编译用合成工具；`--scenario network` 删除主动取消后原先仍可等到超时通过，现须在传输超时前失败。`linux_release_packages_test.py`、`linux_appimage_readback_test.py` 须分别从成品读取品牌资源，验证缺失、错品牌、混入、链接、权限和字节。合成 DEB 正控要先满足 Helper、父目录属主与权限，避免更早的失败掩盖资源断言。

### v0.9.5 · R30–R48 十轮复核（2026-12-15）

客户端 `bda8f5b6`、SDK `ec88efd` 后的工作区，Linux x64 / Flutter 3.50.1。以下是可复用的验收故障和复验入口，真实发行边界见 Docs/STATUS。

- **应用快照**：真实 `test/providers/setup_action_test.dart` 在模式热更新后复现 `inputsApplied()` 为 false，原因是它有意比较完整设置。登录单独比较当前 Profile 的应用快照，不改编辑器判据。更新时间变化但 YAML 摘要相同的配置不会触发新分组请求，必须在复用后通知等待者，另用错 ID、变更内容和监听已释放作对照。
- **发行预检**：`python3 -B tool/check_release_workflow.py` 需要 PATH 中有 CMake 及对应动态库。补齐环境后首次在 `python_text_encoding_test.py` 失败，定位到 Android 双 ABI 夹具写配置和读报告时三处依赖系统编码。显式使用 UTF-8 后原入口 283 项全过，无跳过。不能只用 Android 分项成功代替共享入口。
- **失效与发布**：`test/providers/proxies_action_test.dart` 先复现同配置倒序及配置往返两次 `fresh` 被 `old` 覆盖。发布前检查请求号与选择代次，失效后停止重试。更换 Core 的测试须保留容器原有全部 override。`xb_login_progress_test.dart` 曾四次发现手工配置可通过归属检查但连接球仍禁用，须实际点击并验证只启动一次、不冒充订阅就绪。`riverpod_profile_sync_port_cleanup_test.dart` 使用真实动作、临时文件与两库，验证手动断开回滚、拒停、原生未确认和成功后清理。
- **写入**：`order_write_envelope_http_test.dart` 以 `422` 畸形校验字段复现二次创建，保留合法字段错误和限流对照。SDK 严格分析要求空映射、空列表夹具显式标注类型。`order_payment_page_test.dart`、`order_list_force_refresh_test.dart` 要分别控制根弹窗、网络恢复、详情返回和列表请求完成顺序。
- **发行与增量构建**：`android_release_contract_test.py` 用不可达注册和初始化完成前解绑区分“存在调用”与“实际完成绑定”。`linux_release_packages_test.py` 同时核对 Helper 文件和父目录；RPM 的安装属主来自包头。`xb_update_package_test.dart` 核对截断至超级块、少一字节、完整及带填充。`native_hook_environment_test.py` 用真实外层哈希器复核新增 Go/Rust 文件，另测自定义 Cargo 目标目录不会导致无修改也重编。
- **探针与隔离**：仅预热首个启动会话泄漏时，原探针自检报 `undetected: ['retained launch']`。保留该批弱引用供后续逐批复查，增长指标仍排除预热。隔离 Flutter 副本在 `flutter_check.py` 恢复 pubspec 前不可被另一个准备步骤同步；即使断言全部通过，包装器报 `Pubspec changed during checks` 仍须核对文件并串行复跑。Windows 双进程验收必须使用 `--require-native`，避免条件不符时跳过并返回成功。

### v0.9.5 · R13–R29 修复后的独立复核（2026-12-15）

客户端 `bda8f5b6`、SDK `ec88efd` 后的工作区。Linux x64 / Flutter 3.50.1，非正式打包。编号对应本次五轮审查，不沿用旧版 UI 审计编号。

**前台更新检查**：首轮完整组合 5147 通过、17 跳过、1 失败，`bootstrap_async_phase_test.dart` 单跑复现。原夹具让所有探测立即成功，又在一次事件循环后断言 API 未就绪；R24 复用已完成的 ABI 探测后，更新请求已经发生。改为阻塞实际 resumed 发起的出厂 API 探测，明确验证探测中无请求、成功后一次请求，并结束启动阶段后再次恢复，防止启动缓存掩盖节流失效。生产门禁未放宽。

- **交易和生命周期**：`order_write_envelope_http_test.dart` 使用真实 SDK 和回环 HTTP。不要在已安装 Flutter 默认 HTTP 替身的 Widget 进程统计 POST；先确认服务端确实收到首个请求。原 `status:null` 替单两次提交出现两次 save；修复后仅首个 save，未确认阶段只读。`order_payment_page_test.dart` 中根导航确认框下的内层路由仍可报告当前，最初单层通过、双层五项失败。显式跟踪取消框，核对返回、保留、确认、已付款和查单失败。
- **写入取消**：R16 将即时停用结论移入数据库持有的队列。严格禁止在失效 Ref 上推定已停用后，`riverpod_profile_sync_port_busy_test.dart` 两品牌的 `dispose` 用例发现新建行未提交也被当成已有配置。仅对新分配、非服务预留且主库无行的写入回滚自身文件；已有配置仍须有同 ID 的停用确认。与 `riverpod_profile_sync_port_cleanup_test.dart` 和 `xboard_subscription_service_test.dart` 合跑，核对跨实例、转属、旧写入、释放 Ref 与清理队列不互等。
- **原生替身**：`brand_paths_test.dart` 使用内存偏好分别模拟 clear 拒绝和返回成功但重读仍有值。最初不完整的抽象替身缺 remove/setValue，已换为真正的内存实现。`windows_data_activation_test.dart` 把缺插件（抛 MissingPluginException）与平台不回复分开，后者需显式推进测试时钟。移除消息处理器可能挂起测试引擎，不能替代缺插件响应。ABI 缓存使检查版本接口更早返回，`xb_update_service_test.dart` 要用同一 `runAsync` 时钟创建和完成请求闸门，不能依赖 uname 执行耗时。
- **发行工具**：`android_release_contract_test.py` 分别变异 ABI 标签、四个必需库、注册类型、通道绑定及条件分派；真实 Kotlin 最小替身经 SDK 36/37 D8、R8 验证。`linux_release_packages_test.py`、`linux_appimage_readback_test.py` 检查清单与读取权限、运行文件执行位及格式架构。`native_hook_environment_test.py` 必须对真实 Flutter 哈希器验证配置新增/删除、同长度同时间戳变更、非法清单恢复。配置缺失且不能建链接时直接跟踪缺失路径，允许保守重查；已确认产物不因此重编。真实成品、权限和设备边界见 Docs/STATUS。

### v0.9.5 · R1–R12 三日复核：恢复、协议和平台夹具（2026-12-14 起）

客户端 `bda8f5b6`、SDK `ec88efd` 后工作区。Linux x64 / Flutter 3.50.1，非正式出包。以下验证复用隔离生成物；SDK 依赖须同步本次改动，旧发行锁不包含此次修复。

**复核发现的二次缺口**：停用失败碰上文件已替换、主库尚未提交时，原取消路径会放弃恢复并清理备份。`riverpod_profile_sync_port_cleanup_test.dart` 现在以真实文件和主库写入屏障核对提交成功、失败及外部变动，原记录无法确认时不覆盖，保留恢复材料。启动平台信号首次接入后，通道有回复两组均无残留，但挂起回执的每批 4 个会话均残留。平台回调改持弱引用桥接器，资源探针在 GC 后才答复，原反例残留回到零。`python3 tool/check_resource_leaks.py --verify-detector` 仍须先检出四种刻意泄漏。

**安装检查负控**：只找注册和字符串会误放行未绑定 `setMethodCallHandler` 的插件，纯 ARM 检查也会误拒本地 x64。使用 `tool/test/android_release_contract_test.py` 分别验证 ABI、注册实例、处理器绑定、方法比较、合并权限和 XML 限定范围。合成 R8 若以恒为 null 的注册表充当正控，优化会删除有效注册路径；应传入运行时注册表与方法名，再核对真实 DEX 指令。不能据此放宽对正式文件的检查。

- **偏好与锁**：`xb_corrupt_preferences_test.dart` 先阻断原子替换。旧回调成功返回但删除了数据库和 Profile，损坏 JSON 仍导致下一次迁移失败。确认清理现先走存储队列，阻断写入须失败并保留原数据；移除阻断后用全新偏好实例验证。另用同品牌旧密文验证，重置需原子保留禁止再次导入的标记，否则旧账号会在下一次迁移时恢复。Linux 的 `XB_NATIVE_ID` 会让路径绕过 `AppPath.supportDirectory` 替身；旧锁夹具在断言前就创建了 `FlClash.lock` 目录。故障用例必须先核对临时根，带品牌 ID 时跳过这两份路径替身测试。验证真实品牌分流只能在单独的临时 XDG 根进行。
- **协议与支付**：`write_recovery_http_test.dart` 中无状态字段的 `{data:{type,data}}` 比直接 mock 多一层 SDK 通用包装，初次严格校验误判为未确认；进一步验证 `status/success` 矛盾和分页包裹的冲突类型后，结算改为直接核验解混淆后的原始封套，避免通用归一化吞掉信息。明确类型 0/1 的合法地址可用，缺失类型必须一次 POST 后只读核对。`order_payment_page_test.dart` 分别在联网前后盖住订单：前台遮挡仅记录补查意图，后台回前台由生命周期处理。曾在后台也更新意图导致状态反馈回归，已恢复共用监听的前台过滤。
- **静态检查**：SDK 原基线严格分析 7 条，新增测试另有 1 条空列表类型推断告警；显式类型、移除默认参数及补齐花括号后 `dart analyze --fatal-infos lib test` 无问题，非集成组通过。客户端图标、圆角和排版登记只按同一职责替换行、删除旧项，未扩大豁免或更新截图。
- **桌面与安装**：客服测试原先只识别单行 Dart 调用，改为核对同一方法名、参数与可选尾逗号，补验早期信号常量；Windows 测试替身同步补消息委托注册及注销。白名单不能把 Windows 同一路径同时列为历史和活动文件。Android 必须使用匹配 Build Tools 的 `aapt` 与 `dexdump`；合成 DEX、资源及 ELF 正负控不能替代真实混淆 APK、双 ABI 和设备安装。

### v0.9.5 · 桌面恢复与符号缓存复核（2026-12-14）

`3083c52d` 后工作区，Linux x64 / Flutter 3.50.1，非出包任务。

反向验证时不能只看退出码。Windows 注册替身最初因缺少返回值报错，补上成功返回值，再确认 `verifyZeroInteractions` 检出注册实参。窗口取消最初只断言没有迟到写入，移除 `getBounds` 后的提前返回仍可通过：后一道保护阻止写入却没有阻止多余查询。现额外断言未启动 `getDisplays`，单独去除任一处保护都应失败。

- 错误页首次原生插件返回 false 后，晚到绑定虽然成功，重试却因 `retries != 0` 跳过底座。现自动重试复用绑定，显式激活仍先试插件。另在 `setPreventClose`、`getBounds` 和光标查询处挂起，超时或退出后再放行，原实现会追加标题栏或位置变更。在异步结果写回前核验阶段和时限。`xb_launch_recovery_test.dart` 覆盖晚绑定与三处各两种取消情形。已交给系统的请求不能由 Dart 追溯撤回。
- 用目录占用测试锁路径，打开失败后旧错误页清理回调仍成功。`xb_unlocked_recovery_test.dart` 使用隔离目录、模拟偏好和缓存路径，校验无锁拒绝、数据保留、取锁后允许清理且不删除锁文件。只改入口回调，保留原确认、失败提示与退出流程。
- `tool/test/native_hook_environment_test.py` 用真实钩子哈希验证：新增嵌套 dSYM 文件原来不触发失效，两个品牌变更 `owned_process_cleanup.py` 也未重建。Rust 逐层登记发布目录与文件；Go 纳入提取器直接导入的本地模块。对四个 Python 输入逐项改动，要求重建一次后恢复命中；向 DWARF 目录注入多余文件，要求哈希失效、重跑后移除。环境组 10 项、独立包 50 项通过。Linux Release/Profile 使用小型 ELF 夹具；Windows 配置清单不等同于原生 PDB，macOS 夹具不等同于签名包。

### v0.9.5 · CodeForge 长行宽度与测试帧数（2026-12-14）

**后续修复**：仅调整 `test/plugins/code_forge/caret_scroll_test.dart`，按原下限等待实际宽度，最多六帧。禁止记录宽度后仍在 0 对 1257.6 的断言失败。恢复后编辑器、CodeForge 及符号组合 279 通过、2 跳过；以下为修复前证据。

Linux x64 / Flutter 3.50.1，`3083c52d` 后桌面策略工作区。`python3 tool/flutter_check.py --no-pub test/plugins/code_forge/caret_scroll_test.dart` 最后一项在 `settle(tester, 2)` 后要求横向范围 ≥1257.6，实际为 0。合跑和单跑均复现。该测试用 `pumpEditor` 直接创建插件，不经过品牌编辑器。隔离副本要保留 `core/` 等仓库结构，否则即使关闭业务编译，setup 也会先拒绝不完整的仓库。

对照：分别使用 `3083c52d` 的插件和编辑器、恢复到 `deba70d8` 的插件和新编辑器。两组原断言都失败；在临时副本把跳转后的等待拆成逐帧 `settle(tester, 1)`，记录纵向偏移 2800、视口 300，横向范围均为 0、0、1276.8，直到第 8 帧保持 1276.8。`renderer_layout.dart` 的 `_recordExtent` 在绘制发现长行后通过帧末回调请求重新布局。当前证据说明本机两帧不足，未证明其他平台固定需要三帧。未改插件渲染、原测试或阈值，原用例仍失败；后续核对上游测试时应以有界等待实际布局结果和原宽度下限作对照。

同批 `setup_hooks` 离线锁校验缺 `_fe_analyzer_shared 108.0.0` 与 `analyzer 14.4.0`，在隔离包执行 `dart pub get --enforce-lockfile` 补齐，保留原锁，50 项通过。生产窗口接线源码检查会归一化尾逗号，断言需包含完整调用的右括号，避免仅匹配逗号结尾的前缀。

首次品牌全量回归使用更新前复制的 101 个定位，`reuse_anchors_test.dart` 报 5 漂移、5 丢失。同步配套 Docs 后 100 项精确命中，原全量入口重跑 4568 通过、17 跳过。退役插件补丁还需同步交付索引，否则白名单会从旧索引读到两个已退役路径；不要扩大锚点窗口或重新授权旧路径。

### v0.9.5 · 资源探针时间戳和测试服务自身滞留（2026-12-14）

Linux x64 / Flutter 3.50.1，`3083c52d` 后工作区、Docs `a24e1da` 后，本地专项，无出包。首次 VM 采样把 `dateLastServiceGC` 直接转为 `int`，但协议返回十进制字符串，导致类型错误。改为解析数值并要求回收时间戳更新；无 VM 服务或无新样本时不能给出通过结论。使用正式 `openProfileDatabase` 连接工厂，避免工具目录调用限测试使用的构造器。

盯住 RSS 和系统 FD 仍可能漏掉托管对象。初次分组实验中，反复绑定和关闭回环 HTTP 服务，即使不执行应用请求，仍每次增加一个 `_HttpServer` 及关联的 `_NativeSocket`；系统 Socket 计数不变。当前 Dart SDK `_HttpServer._maybePerformCleanup` 仅在会话管理器已初始化时移除 `_servers` 登记。给测试服务显式设置 `sessionTimeout` 并追踪其弱引用；不能仅靠关服成功或延长等待判定对象已回收。这是测试环境现象，不能据此认定品牌网络客户端泄漏。复核入口为 `python3 tool/check_resource_leaks.py --verify-detector`，四项受控滞留必须先被检出，正常运行再独立验收；原生进程不在范围内。

### v0.9.5 · 迟到绑定与显窗测试的可见性反馈（2026-12-14）

客户端 `3083c52d` 后 S1–S5 工作区，Docs `a24e1da` 后，本地 Linux x64 / Flutter 3.50.1，非出包任务。首轮形态 A 窗口组 86 通过、1 跳过、1 失败：`explicit activation can reveal a silent placeholder` 在卸载后留下 2 秒通道超时定时器。原假窗只记录 `show` 和 `focus`，之后仍报不可见，因而生产代码正确进入了备用路径。成功夹具现让 `show` 更新可见性，另测不可见、拒绝、丢失回执及 Win32 首次绑定 `SW_HIDE`，不通过延长 `pump` 掩盖失败。格式化启动页还触发字号与字重登记过期，保留原渲染表达式后真实 Git 根 lint 39 项通过，未改免检范围。

复查请按启动维护指南执行 `test/xboard/startup/`、`xb_startup_*` 与底座 `test/common/window*_test.dart`，特别是用显式形态 A 和非形态 A 分别运行 `xb_startup_silent_entry_test.dart`。除调用次数外，须验证交接后的实际可见性、退出监听和后续显隐队列。受控窗口替身不能衡量平台是否准许抢前台或撤销已提交的原生请求。

### v0.9.5 · 启动显窗回执与 Flutter 测试时钟（2026-12-14）

Linux x64 / Flutter 3.50.1，客户端 `3083c52d` 后 B+ 工作区，Docs `a24e1da` 后，非发行任务。`xb_launch_recovery_test.dart` 首轮与旧窗口组合跑 71 通过、1 跳过、3 失败：失败页仅收到一次请求，激活用例未收到首条回执。旧用例只覆盖首次成功；新增用例在通用 `setUp` 注册异步通道并在通道内断言，不能可靠地用 `testWidgets` 虚拟时钟推进。改为在各用例内安装通道、记录参数并在 `pump` 后断言，未延长业务超时。原 9 项恢复测试均通过；R1–R5 负控须分别检出取消重试、重新阻塞激活、取消队列判断、提前释放首帧和丢失 Rust 原始错误。入口为 `python3 tool/flutter_check.py --no-pub test/xboard/startup/`，显式品牌开关和设备验证边界见维护指南。模拟时钟和窗口替身不能替代三桌面实机行为。

补测 Rust 正常、窗口绑定持续拒绝时，`unawaited_return_in_try_block` 拦下两处直接返回备用 Future 的写法；改为在 `try` 内 `await`，使异步异常进入同一层重试处理。定向分析通过，形态 A 启动会话、窗口和锁组 80 通过、1 跳过，五项隔离负控均命中。完整的跨平台验收仍需真实主窗、焦点和进程退出验证。

### v0.9.5 · 启动锁异常夹具的类型检查（2026-12-14）

将 `test/xboard/storage/single_instance_lock_test.dart` 纳入定向分析时，`StateError` 与 `FileSystemException` 混合列表中的元素被推断为 `Object`，原 `async => throw error` 命中 `only_throw_errors`。路径回调改为返回 `Future<String>.error(error)`，仍要求两种错误原样传出；另用跨进程竞争验证锁占用返回 false。用 `flutter analyze --no-pub test/xboard/storage/single_instance_lock_test.dart` 和 `python3 tool/flutter_check.py --no-pub test/xboard/storage/single_instance_lock_test.dart` 分别验证类型和行为。

本地 B+ 工作区（客户端 `3083c52d` 后、Docs `a24e1da` 后，Linux x64 / Flutter 3.50.1），无发行编号。原模块 CI 仅分析 `lib/xboard`，运行测试不等于检查测试文件的 lint。修正后将该夹具与其他启动改动一并分析，无问题；含锁测试的品牌与契约组 4488 通过、17 跳过、0 失败。后续修改夹具须将测试文件纳入定向分析。该问题无原生构建步骤，不代表在 Windows/macOS 上实际执行过锁竞争。

### v0.9.5 · Xboard CI 私有 SDK 认证恢复与 Linux GTK 开发包缺失（2026-12-14）

客户端 `5a5c641f`、Docs `6386b26` 已分别推送并回读。[模块检查](https://github.com/wvjh3z/XFlClash/actions/runs/49282772396) 通过工作流静态检查、distributor 准备和发行契约检查，在 SDK clone 阶段退出 128。[同提交的 SDK 专项诊断](https://github.com/wvjh3z/XFlClash/actions/runs/49283069309) 产物 `sdk-access-diagnostic`：`repository_access` 返回 401 `authentication_rejected`，`checkout_attempted=false`。不能由此判断具体失效原因或固定提交不存在。IDE 推送成功不验证 Actions 认证。

管理员更新 `SIBLING_SDK_TOKEN` 后，[诊断第 2 次](https://github.com/wvjh3z/XFlClash/actions/runs/49283069309/attempts/2) 验证 SDK 仓库、固定提交 `bcc015ede7e9a726f328d8cca4c7598fe48399d4` 和检出身份通过。[模块检查第 2 次](https://github.com/wvjh3z/XFlClash/actions/runs/49282772396/attempts/2) 已通过 SDK、Docs 检出及品牌分析，证明认证恢复。

随后 `Prepare the Linux editor test library` 的 Cargo 退出 101，`glib-sys` 调用 `pkg-config` 找不到 `glib-2.0.pc`，未进入品牌测试。仅在模块 CI 的 Ubuntu 运行器上先安装 `libgtk-3-dev` 和 `pkg-config`，预检 GLib ≥ 2.56、GdkPixbuf、GDK 3 和 GTK 3，再按原锁定工具链构建测试库。SDK 诊断任务不安装这些包。缺少开发文件时预检必须失败；正式验收看新提交的 `Xboard CI` 能否通过测试库编译及后续测试，不能用已有本地库代替。

### v0.9.5 · 桌面插件迁移：延迟绑定的通道断言

2026-12-14，Linux x64 / Flutter 3.50.1。启用 `XB_FORM_A=true` 时，`xb_startup_late_window_binding_test.dart` 在第 7 秒检查可见性得到 false，启动组 2 通过、1 失败。原测试在受保护的启动区间内执行通道回调断言，异常可被平台通道转成启动重试，掩盖实际调用。改为回调只记录 `MethodCall` 并模拟显窗，在测试区间断言方法名、非激活参数、绑定前后可见性和调用次数；未调整生产超时或放宽断言。相同入口 3/3 通过，覆盖 Rust 未就绪、失败和迟到后首次隐藏再显窗。通道缺失、原生拒绝和错误句柄另见 `desktop_window_bridge_test.dart`。这不是 Windows 实机验收。

```bash
python3 tool/flutter_check.py --no-pub --dart-define=XB_FORM_A=true test/xboard/widgets/xb_startup_window_entry_test.dart test/xboard/widgets/xb_startup_runner_fallback_test.dart test/xboard/widgets/xb_startup_late_window_binding_test.dart
```

使用同一隔离副本时，准备、分析和测试串行执行；本轮并行尝试在等待独占锁时退出，未进入测试。恢复上游窗口 API 后，编辑器测试库须与 Dart 桥哈希 `279494019` 匹配，不能沿用迁移前的 `2057839429` 或跳过加载校验。

**隔离资产前置**：品牌 B 托盘测试在 `tool/system_icon_assets.dart` 的 `_safeFile` 失败。隔离目录已有 `system_icons`，但漏了 `flavors/brand_b/assets/icons/brand_b.png`。补齐跟踪的原图后双品牌密度与状态检查通过。扩展执行 `tool/test/inject_system_icons_cli_test.dart` 时若在 `setUp` 复制文件失败，还要从仓库提供两品牌公开的 `windows_installer.yaml`。CLI 自行生成合成 `flavor.yaml`，勿拷入真实配置；不要通过跳过路径、哈希检查或重新生成图标来处理副本缺件。

补齐后用 `python3 tool/flutter_check.py --no-pub test/xboard/config/xb_macos_tray_assets_test.dart test/common/tray_menu_test.dart tool/test/inject_system_icons_cli_test.dart` 复验，40/40 通过，含错误输入拒绝和 A/B/A 重注入。

### v0.9.5 · 接缝复核：文件库日志模式与 AppImage 入口（源码已处理，成品待验）

复核后，`openProfileDatabase` 先设 1000ms 再启 WAL。上游原断言保留，新旧库、并发写锁及含 WAL 已提交数据的备份恢复通过；受锁的旧 DELETE 库可能先返回 BUSY，释放后可重新打开。AppRun 改为使用 CMake 识别的实际程序名，双品牌模拟 AppDir 通过，回退短名均 127。完整矩阵及设备边界见下方审计。以下为修复前证据。

2026-12-14，`4f0c74a7` 含工作区。`test/database/read_apart_test.dart:59` 在新库要求 `wal`，品牌主库默认得到 `delete`。与品牌数据库访问和迁移测试合跑 20 通过、1 失败。临时库新建、预设 DELETE、预设 WAL 三组分别得到 delete/delete/wal，均为 1000ms，读、监听和快照回读通过。当前 `openProfileDatabase` 只设忙等待，主库备份已用 `VACUUM INTO`。未调整策略，不能用对照结果掩盖原断言失败。

固定 distributor 的 AppRun 模板使用包短名，Linux CMake 安装名为 `FlClash`。用无业务逻辑的模拟 AppDir 检验两品牌：仅有安装名时均退出 127，加入匹配别名后均为 0。未运行正式打包器或成品；须以真实解包布局、启动及参数传递复核。详见[接缝审计](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/seam-review-20261214/README.md)。

**测试环境复盘**：首次合跑隔离副本缺 Android `Components.kt`、独立 Dart 进程的 SQLite 临时动态库路径也不可用。补齐四个原生通道源和 Components，数据库进程与会启动 Dart 的工具夹具分批，原等待预算和重试断言未改弱。原版发布契约还需要站点脚本、Homebrew 模板及五份平台配置；在准备好的无 Git 副本补齐后 26 项通过。Linux 默认 `/bin/sh` 为 Bash 时可原地执行最后一条命令，测试仅检查父进程名会在新旧补丁都失败；现在同时核验执行器代码及 Bash 写入的命令路径，直接执行反例仍失败。

**移除 qr 依赖**：初次直接移除导致 Flutter 收集结果丢失上游内置编码器对应的 Dart QR 许可。使用 `flutter.licenses` 和仅该声明文件的 LF 规则补齐后，旧版与当前收集内容一致，独立 `LicenseRegistry` 断言仅一份。首次隔离二维码测试漏带 Prism 锁定版本的 `models.freezed.dart`，补齐后通过。直接用缺少 SDK 生成文件的工作树分析会报 ConfigModel 等属性不存在；应在完成双仓生成的隔离副本核验，勿按缺失的生成字段改写协议。

### v0.9.5 · 上游 lint 与品牌兼容边界

返佣页切换原始整数分后，`typography_test.dart` 同时报合计行新增命中和旧 `xbYuan(cents / 100)` 行过期。确认 `amount.copyWith(fontSize: 24)` 未变，仅在 `brand_compatibility.json` 同一规则和文件下替换该行，次数不变。复验需同时跑 `brand_compatibility_test.dart` 和 `typography_test.dart`，不扩大字号豁免。

2026-12-14，Linux x64 / Flutter 3.50.1，`6802b8a3` 含工作区。最初 14 类失败中，`internal_marks` 在无 Git 的导出目录退出 128，并未扫描实际内容。使用隔离依赖、在真实 Git 根复核后，发现资料目录写法及坐标变量被误识别；文档改为已核实的链接或明确的相对地址，图标夹具按几何含义重命名。迁移测试 `show rsFeature` 和直接在断言里使用该开关均不属于裁剪器支持的形式，改用受支持条件并保留关闭前提。输入法、分层、导入、过期断点按源码修复，不修改对应检查条件。

八项品牌兼容检查按规则、文件、原命中行及次数复核，清单与检查工具必须一起提供。独立反例首次漏带上游已有白名单的三个文件，原有字段有效性检查如期失败；补齐原始文件后 9 个对照通过。副本重复命中与新增代码分别触发全部八类失败，移除已登记声明也触发过期错误。真实 Git 检出纯 Dart 39 通过，动态本地化在授权隔离副本 4 通过。完整范围及后续升级要求见 [Docs 登记](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md#v095-品牌-lint-兼容登记2026-12-14)。不将目录排除或重新采集全部失败作为修复方式。

### v0.9.5 · 逐屏复查后的交易和大字回归

2026-12-14 对 `4f0c74a7` 再审，原组件与截图回归 4281 通过、12 跳过，新增隔离探针 33 通过、36 失败。历史查单用例没有覆盖断网后二维码仍在前台，也没有覆盖首卡已移出列表缓存；过期拦截用例没有从“我的”真实刷新回调进入资料错误态。两宽对照分别显示正常联网会查单、明确同步拒绝仍能拦截。另有发码提交竞态、嵌套返回双退、长套餐名溢出等。详见平级 Docs `../Docs/evidence/brand-ui-20261214/screen-audit.md` 的 R1–R12，内含输入、正负控与适用范围。

后续工作区修复：前台扫码遮罩使常规路由恢复被跳过，改为核对活动码的只读恢复；手查直接跳顶后，8/24 渠道首卡重建会使滚动位置再偏移 181 个逻辑像素，下一帧按状态键二次校正，单渠道和后台轮询为对照。仅在请求函数内缓存限制时，直接替换资料来源的 6 例仍失败；现按会话观察已验证的资料成功结果，刷新失败保留拒绝，展示缓存不参与。发码请求号延后到实际提交，进度窗与内层导航分开处理返回。测试需等待导航退场、按 inactive→hidden→inactive→resumed 模拟前后台，宽窗设置入口需限定侧栏和我的区域，不把保活页标题算作入口。复测 69 个探针全部通过。游客桌面新增协议入口造成 999 像素差异，最终按用户批准的单张实际候选及摘要更新；其他基线未改。均为隔离检查，未打包或验证真实业务。

2026-12-14，Linux x64 / Flutter 3.50.1，`6802b8a3` 含工作区。标准截图未覆盖 640×320 横屏及两倍字号：首启和普通更新原先只有中段能滚或内容固定，按钮落出视口；连接球、底栏固定空间与双列返佣标题也会溢出。改成整窗可滚、操作区可增长、球内大字紧凑排布、标题可换行。用实际拖动和命中检查按钮，不只判断存在。复用旧登录截图夹具时曾因新 `pumpShell` 已支持字号和亮度而重复注入 `brightness`；移除临时重复参数后登录及账户 32 例、交易 41 例通过。

旧支付用例手动关闭二维码，掩盖收款后仍有付款入口的问题；补挂起 checkout、轮询先返回开通中、确认后移除本单路由、换号时保留覆盖弹窗等用例。完成订单文案变更后仅两张亮暗 PNG 各差 190 像素，用户批准后仅回写与候选图匹配的两张，普通模式重跑。新增代码静态检查的 4 处多行判断缺花括号已修正。最终含 golden 的品牌回归 4252 通过、12 跳过；上游 lint 独立 26 通过、14 失败，未作为通过项。详见 [Docs 复查材料](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/brand-ui-20261214/screen-audit.md)。未触发打包或真实交易。

### v0.9.5 · 双端品牌界面实施与隔离回归

2026-12-14，Linux x64 / Flutter 3.50.1，`6802b8a3` 含工作区。首页组合测试首次有三个文件编译失败：登录提示构造器使用了包语言版本未开启的私有命名参数。改成公开参数、初始化列表赋私有字段，不提升语言版本。手机大字和桌面侧栏对照另暴露固定时钟与系统时钟混用、320×640 首屏模式栏底部被遮挡。改为共享 `subscriptionExpiryProvider` 到期计时并收紧短屏间距，复核同步跨 7 天及过期边界、首屏模式和下滚 IP 均可达。

首次非截图全回归 4083 通过、12 跳过、32 失败。隔离导出只取常用扩展名，漏掉两品牌 `system_icons/`、桌面协议配置、公开 localhost 测试证书及 21 处平台源文件，产生 13 个夹具失败。补齐可追踪文件，测试证书只取 `test/_fixtures/update_routing/localhost.{crt,key}`，不放宽签名或凭据范围。另 19 项为旧按钮类型、旧复制／收起提示和验证码夹具未设置启动就绪；同步断言，保留弹窗取消零写入、等宽、未就绪禁用与就绪后发送及 59/60 秒边界。独立复核了低于 90% 不提示、手动 IP 复核保留历史而切网清空、查询失败不恢复付款等负控。

隔离副本按 `tool/flutter_check.py --no-pub` 串行复测，复用前述编辑器原生测试夹具。旧图对比 30 项差异中，游客我的夹具未传登录回调，导致按钮误拍为禁用；补回调并实际点击。过期未连接仍提示点击连接与自动优选，改为复用到期时钟；完成订单常驻提示不再宣称持续刷新。对照旧图的 30 项均为像素差异，用户批准后只替换核对通过的 30 张，关闭更新后重跑 57/57 通过。结果与材料见 [Docs 双端视觉记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/brand-ui-20261214/README.md)。不是正式编译或上架验收。

### v0.9.5 · 登录与代理修复复核的 SDK 生成前置

`xf-veln-fix-XRldYuud`，Linux x86_64，两品牌共用，客户端 `6802b8a3` 含工作区修复。直接在 `active/XFlclash` 运行 `flutter analyze --no-pub lib` 报 `SubscriptionModel.planId` 等 `undefined_getter`。该目录的包配置指向 `active/Xboard_sdk`，其 `lib/src/api/models` 无 Freezed 生成文件。按 DEVELOPMENT 使用准备好的隔离副本（SDK `bcc015ed`，同目录有 11 个 `.freezed.dart`），核对工作区变更文件后同命令通过。测试时要核对分析和组件验证使用的包配置，不在业务树手改生成物。非正式打包。

同批补充凭据删除失败反馈后，首次完整回归 4109 通过、12 跳过、1 失败：`test/xboard/providers/logout_test.dart` 的持久化删除失败用例要求旧 `XboardServiceImpl.logout()` 仍报告已退出，实际返回失败。最初专项只覆盖新生命周期路径。保留旧入口对凭据删除失败的容错及记录，认证编排直接调用 `endSession` 时仍收到失败，两种入口均尝试清理展示缓存。未改旧断言，补测凭据失败、停用失败、延迟删除与重新登录。相同入口 `python3 tool/flutter_check.py --no-pub --reporter expanded test/common/proxy_test.dart test/xboard/ test/sdk_contract_test.dart test/_fixtures/` 最终 4110 通过、12 跳过。额外 `test/lint/` 仍为 26 通过、14 失败，与修复前相同，按路径去行号比较的 948 条诊断无变化。

### v0.9.5 · 登录读取复核：桌面到期行与检查互斥

Linux x86_64 隔离测试 `xf-load-xihqGkk6`，客户端 `6802b8a3` 加工作区改动、SDK `bcc015ed`、Docs `fa343ea` 加工作区改动。两品牌共用侧栏。首轮 `mine_tab_test.dart` 两个侧栏重试用例（有/无缓存）在显示套餐后触发 `_ChipExpiry` 横向溢出 6.8 逻辑像素。原测试取已过期的短文案，不覆盖较长剩余天数。默认 200 宽时，日期与剩余文案均未约束，Spacer 无法吸收负空间。改为保留日期，在其余宽度内只按需缩小剩余文案。回归保留默认栏宽，不放宽截图阈值。

同一隔离副本完整回归进行中另启 `tool/flutter_check.py` 运行 `test/lint/`，脚本在测试前报 `Expected two enabled native build hooks`。脚本要求进入前两个钩子均开启，执行时临时关闭、退出时恢复。应在同一副本串行运行并核对 `pubspec.yaml` 恢复，不能手动打开正在测试的副本的钩子。此处为本地检查，不是正式打包。

原入口复验：完整品牌回归 4067 通过、12 跳过；将到期日固定为测试时刻后 366 天以持续覆盖长文案，补验账号会话和我的两文件 82 项通过。额外 `test/lint/` 为 26 通过、14 失败；隔离副本仅还原本轮十个文件中的新增改动后同样为 26/14，失败测试集合一致，按路径去行号比较的 948 条诊断无增减。包括既有圆角、字体、图标和分层规则等，未将该套件记为通过。对照结束恢复本轮源码。

### v0.9.5 · 完整品牌测试缺编辑器 Rust 动态库

Linux 隔离副本关闭两个 Flutter 原生构建钩子后，`editor_save_owner_validation_test.dart` 的 `initEditorNative` 找不到 `librust_api.so`。这是测试前置失败，不是编辑器保存失败。按授权仅用 `plugins/rust_api/rust` 的锁定工具链和 `Cargo.lock` 编译测试库。宿主缺 GTK 开发文件时，将匹配发行版的 GTK 开发包及依赖解到用户测试目录，通过 `PKG_CONFIG_PATH`、`PKG_CONFIG_SYSROOT_DIR` 定位；不能仅确认 pkg-config 成功。私有目录若只有 `libatk-1.0.so` 开发链接而没有其 `.so.0` 目标，会链接失败；GLib/GIO/GObject 动态链接缺失可导致退选静态库并在加载时报告 `undefined symbol: sysprof_clock`。核对链接目标与宿主同架构运行库，补齐私有链接后重新链接，使用 `ldd -r` 检查动态依赖。

通过 `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` 指向本次测试库目录、`LD_LIBRARY_PATH` 指向私有运行库目录，再走 `tool/flutter_check.py --no-pub`。单次保存实测通过，其余两个上游诊断按原开关跳过。正式 CI 使用 `.github/workflows/xboard-ci.yml` 的 Linux editor test library 步骤；不提交或发布本机库，不修改客户端原生构建开关。

### v0.9.5 · 公告主题与 Windows 代理验证夹具

公告改走品牌弹窗时，通用入口额外指定 `Colors.black54`，浅/深截图分别偏差 71.40%/61.83%。同环境还原旧入口，公告截图文件 8 项全部通过。使用 `customLayout` 保留路由默认遮罩及内容自有约束，仍在统一入口注入品牌主题；未更新基准图，公告截图与打开生命周期共 46 项通过。不要把普通对话框的宽度限制套到图片查看器。

`win11-build` 的 `test_partial_proxy_failure_and_stop_retry` 首轮编译报 `E0308`：测试替身用结构体模拟 `PWSTR`，实际调用传入 `*mut u16`。改为指针别名后，Rust 1.99.0 编译并通过手动代理/PAC 的写入与通知正反例、关闭失败再试以及端口释放策略正负控。只替换系统边界，未写入 WinINet；不证明真实网络环境的流量路径。

### v0.9.5 · Windows VC 原生快速检测误回退

`win11-build` x64（Inno Setup 6.7.1）首次对照，`XbVcNativeReady=False`、`Test-XbRuntimeReady=True`。两个注册表视图均为 `Installed=1`、`Version=v14.52.37029.00`，三个系统 DLL 的文件版本均为 `14.52.37029.0`。原生代码对 `VersionToStr` 回写文本做相等判断，末段 `00` 格式化为 `0` 后被误拒；完整检查仍会正确跳过安装。

`vc_runtime.iss` 改为验证四段十进制和每段 0–65535，再按打包数值比较。复验同机两路均为 True。`tool/test/windows_vc_diagnostics_native_test.py` 用可控输入覆盖 `.00`、最低版本、备用注册表视图、未安装、旧版、缺段、溢出、缺 DLL、异常和跨架构回退；静默夹具验证直接跳过和完整检查的 0/3010/1641/失败。该次为独立脚本和安装向导夹具，未走完整品牌 maker、真实 VC 安装或 ARM64 设备。

### v0.9.5 · Jenkins 品牌 B Windows AMD64 build 53：CMake 找不到 NuGet 和 JNI

[首次构建](https://jenkins.daishu.icu/job/xflclash/job/brand-b-windows-amd64-e6b8c9fc6145/1/console) 已完成品牌注入及打包器预检，`flutter build windows` 配置插件时报告 NuGet 不在 PATH、`FindJNI` 缺 `JAVA_INCLUDE_PATH/JAVA_INCLUDE_PATH2/JVM`，未归档 EXE。包工具预检不验证这两项。按既有 Windows 候选经验，在本任务准备阶段检查完整 JDK 的两个头文件和 `lib/jvm.lib`，需要时下载并验官方摘要；校验 NuGet 6.14.0 的 Microsoft Authenticode 签名，将两者注入打包进程，并运行 VC payload `DownloadOnly`。不修改机器级 PATH。[第二次构建](https://jenkins.daishu.icu/job/xflclash/job/brand-b-windows-amd64-e6b8c9fc6145/2/console) 使用同一源码快照和产品编号；以实际 CMake 配置通过、正式 EXE 归档及摘要核对为验收边界。

第二次构建下载的 JDK ZIP 已通过官方 SHA-256 校验；当前 Git Bash 环境选中的 `tar.exe` 报 `This does not look like a tar archive`，退出 2，未进入打包。仅将该 ZIP 的解包步骤换成 PowerShell `Expand-Archive -LiteralPath`，保留解包前校验和解包后 JNI 头文件/JVM 库检查；[第三次构建](https://jenkins.daishu.icu/job/xflclash/job/brand-b-windows-amd64-e6b8c9fc6145/3/console) 沿用同一快照。

第三次通过 ZIP 校验及解包，但 VC 预热的 `-File` 被 Windows 脚本执行策略拒绝（`UnauthorizedAccess`），未归档 EXE。后续迁往固定 [windows-amd64](https://jenkins.daishu.icu/job/xflclash/job/windows-amd64/)：任务级 RemoteSigned、真实 CMake x64 JNI/ATL 编译和下载校验前置；不更改主机级策略。[固定任务 #2](https://jenkins.daishu.icu/job/xflclash/job/windows-amd64/2/) 通过预检和正式打包，品牌 B build 53 的 EXE 已按 SHA256SUMS 回读。未做 Windows 安装验收。

后续固定任务 #3 在服务账户长路径下解压 Dart SDK 的 DevTools 深层文件失败。改用 `C:/xb/f/<Flutter 完整修订>`，保留修订、引擎标记、Dart 文件摘要校验。独立工作区 [#4](https://jenkins.daishu.icu/job/xflclash/job/windows-amd64/4/) 冷准备 116 秒、[#5](https://jenkins.daishu.icu/job/xflclash/job/windows-amd64/5/) 命中 8 秒。两次只预检，不代表全量编译提速 108 秒。

### v0.9.5 · Jenkins Android ARM64 #20：品牌 B build 52 预检失败

[上传 #18](https://jenkins.daishu.icu/job/xflclash/job/upload-source-snapshot/18/) 已确认 `SNAPSHOT_READY 9be435b7f048`；[构建 #20](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/20/) 的 `reports/jenkins-source.json` 也记录了同一快照。三仓检出命令均成功。`preflight` 实际通过 `/var/lib/jenkins-agent/tools/v091/run` 执行，返回 `Build adapter failed: ValueError`，没有异常详情，也没有 APK。安装任务未能回读 `TOOLCHAIN_READY`。已确认的配置偏差是 ARM64 任务仍固定使用旧启动器；这不能单独证明哪项预检抛出了异常。后续安装 #7 已返回 `TOOLCHAIN_READY`；#21 仍使用旧入口并在同一步骤失败。仅将 ARM64 任务的 RUNNER 改为 `.toolchains/run-xflclash-android` 后，[#22](https://jenkins.daishu.icu/job/xflclash/job/android-arm64/22/) 用同一快照和产品编号通过预检、签名与 APK 校验。不能外推 ARM32。

[后续安装任务 #4](https://jenkins.daishu.icu/job/xflclash/job/install-flutter-sdk/4/console) 在下载 Flutter 3.50.1 时失败：900 秒收到 437,761,889 / 1,518,418,752 字节，curl 报 28；外层 Python 随后触发 `TimeoutExpired`。当时安装器的 curl 单次上限为 900 秒，外层总上限为 940 秒，不能容纳第二次完整尝试。未产生安装成功回执，未触发后续签名构建；这是安装任务自身的失败原因，不是 #20 的异常详情。调整为每次 90 分钟、最多 3 次、外层 272 分钟。#5 是节点连接断开，#6 由用户要求停止；调整节点 IP 偏好后 [#7](https://jenkins.daishu.icu/job/xflclash/job/install-flutter-sdk/7/) 成功，日志未记录实际 IP 协议，不能单独归因。

### v0.9.5 · 品牌 B build 51：Windows AMD64 准备 Flutter 失败

[Actions 48508221431](https://github.com/wvjh3z/XFlClash/actions/runs/48508221431) 第一次运行使用 `main` 的 `fea14b87`。Windows AMD64 在 `Setup Flutter (pinned)` 下载完 SDK 后，`subosito/flutter-action@v2/setup.sh: line 54: unzip: command not found`，退出码 127，尚未开始应用打包。只能确认该步骤调用不到 `unzip`，未核实是 runner 未安装还是 PATH 不可见。其余六个目标成功，构建号回写跳过。旧 run 的 Re-run 使用原工作流，不包含下面的修复。

冷缓存对照：[B50 Windows AMD64](https://github.com/wvjh3z/XFlClash/actions/runs/48446398170/job/148811572436) 和 [B51 Windows AMD64](https://github.com/wvjh3z/XFlClash/actions/runs/48508221431/job/149020081795) 均未命中同一 SDK 缓存，均执行 `subosito/flutter-action` 提交 `1a449444c387b1966244ae4d4f8c696479add0b2`；发行 workflow、矩阵请求脚本和工具链锁在两次源码间无差异。[安装脚本第 54 行](https://github.com/subosito/flutter-action/blob/1a449444c387b1966244ae4d4f8c696479add0b2/setup.sh#L52-L57) 对 ZIP 直接调用 `unzip -q -o`。两批 runner 都标为 `windows-2022`，但实际镜像由 `20261129.381.1` 变为 `20261207.389.1`。两版镜像清单均列 7zip 26.06，不能据此推断存在同名 `unzip` 命令。[B51 Windows ARM64](https://github.com/wvjh3z/XFlClash/actions/runs/48508221431/job/149020081877) 缓存也未命中，但走固定提交的 Git 源码安装，不经过 ZIP 分支。修复应在 AMD64 安装步骤前明确准备并用同一 Bash 验证解压工具；正式复验须覆盖 SDK 缓存未命中的路径。

工作区修复：仅 Windows AMD64 在 Flutter 安装前用 Git Bash 查找 `unzip`，缺失时从 Chocolatey 社区源安装固定包 `unzip 6.0.0.20250209`，再以 `unzip -q -o ... -d ...` 对有空格的 ZIP 和目标目录实际解压并校验文件内容。失败即停止，不以 7zip 版本或缓存命中替代。POSIX 缩小 PATH 的夹具执行工作流原命令，模拟 Chocolatey 补装，覆盖已有、缺失、安装失败和解压器返回 0 却不产出文件。共享门禁 269 项通过，actionlint / shellcheck 通过。正式 Windows 的实际补装和 Flutter 冷缓存解压尚未复验。

本目录随客户端代码和分支维护，适用于两个品牌、GitHub Actions、Jenkins及指定构建机。排障及修复交付必须读取和更新，见客户端[AGENTS](../../AGENTS.md)。main当前底座及后续版本的失败事件在此维护；历史记录保留在 [v0.8.93 复盘](v0.8.93.md) 和 [v0.9.1 Jenkins/Actions 复盘](v0.9.1.md)，不复制其正文。当前操作步骤以 [DEVELOPMENT](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md) 为准，归档硬性要求见 [CONVENTIONS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#构建失败后的修复经验必须归档硬性约定)。

记录区分“失败已确认”“修复待实施”“受控验证通过”“正式构建复验通过”，不能由后续不相关改动或一次本机成功替代。每次修复更新原事件，记录实际提交/工作区状态、正负控、正式入口及未验证边界，不另建重复事件。

### v0.9.5 · Release Package #208：Android Gradle 依赖解析被限流

[品牌 B #208](https://github.com/wvjh3z/XFlClash/actions/runs/48524483406) 是 Actions 序号，产品构建号为 46，客户端 `f06ef78c`，发行 SDK 固定 `bcc015e`，该步骤不使用 Docs。[Android 作业](https://github.com/wvjh3z/XFlClash/actions/runs/48524483406/job/149076284020) 首个失败步骤为 `Check Android brand identity and task title`。三个真实 AGP 夹具均在解析插件依赖时失败：对 `repo.maven.apache.org/maven2/` 的 GET 返回 `429 Too Many Requests`，包括 ASM、Kotlin 和 protobuf；这不是资源名、版本号或 Java 兼容断言不匹配。旧夹具只执行一次；本机依赖缓存也不能模拟 runner 出口被限流。同源码的品牌 A #207 Android 成功，仅为对照。#208 Windows AMD64 已通过，macOS ARM64 的检查注释是托管 runner 容量不足、未领取 job，不属于 Maven 限流。

工作区修复：Gradle 夹具仅在中央仓 GET/HEAD 和 429 原因相邻、无永久错误且原时限有余量时，用 Google 托管的 Maven Central HTTPS 镜像再执行一次。插件、依赖和 buildscript 的中央仓槽位原位替换，不把 Google Maven、插件门户或私仓改向。恢复成功才在该 Actions Android 作业私有 Gradle home 中为后续命令保留镜像。负控仅接受最终一次输出，不用失败下载冒充预期的 AGP 错误。其他平台按下载环节处理：npm 注册表请求、Rust SDK/target、Windows 工具包获取和 macOS 预缓存／SwiftPM；Linux 已有签名 APT 备源，安装阶段不重放。

验证边界：真实 Gradle 9.8.0 在受控 429 下完成镜像切换并检查四类仓库位置；实际 Google 镜像可读取本次失败的 ASM POM。本机 Android 身份及版本夹具通过；离线负控覆盖持久限流、错误来源、权限/完整性、超时预算和取消。未运行修后 Windows/macOS 或正式发行；不能从本地测试推断下一次全平台出包或 macOS runner 分配成功。固定版本、校验和、签名门禁不放宽。


### v0.9.5 候选 · 节点改版后的截图与编辑器测试

`7b52971a` 的本地品牌套件有 14 张截图不匹配。桌面侧栏及关于页仍以旧底座文字为基线，测试也未注入安装版本，实际渲染为 `内核 —`。两组截图现注入 `PackageInfo` 并在截图前断言 `内核 0.9.5`。节点页按 `2930ac9c` 的横向分组、操作区、专线标记和空态布局逐图对照。仅替换这 14 张图；不带更新开关复跑三个测试文件，18 项通过。

同次运行的编辑器 `setUpAll` 缺少 `librust_api.so`，随后清理未初始化目录又报错。现仅在临时目录创建成功后注册清理。缺库仍应报告初始化失败；保存行为的正控需要与当前 Rust/Dart 桥匹配的 Linux 库。正式入口为 `xboard-ci.yml` 的 `Prepare the Linux editor test library` 和 `Test (xboard + contract)`。

本机复验：不传库时只报初始化失败；用 Rust 1.99.0、当前源码和锁文件编译 Linux 测试库后，`single-save` 通过，SQLite 实际写入 1 行。两个已知上游场景默认跳过。用户目录解包 GTK 开发依赖时，若 `libglib-2.0.so` 的目标只在系统运行库目录，链接器可能退回静态库，直到加载时才报 `undefined symbol: sysprof_clock`。在私有目录补齐对已安装同版共享库的链接并使用 `-Wl,-z,defs` 重新链接即可；不要跳过编辑器初始化。

带该测试库复跑 `test/xboard/`、`test/sdk_contract_test.dart` 与 `test/_fixtures/`：3882 项通过，12 项跳过，0 项失败。

### v0.9.5 候选 · 品牌 B build 46 的三个发行门禁

[Release Package 48337780910](https://github.com/wvjh3z/XFlClash/actions/runs/48337780910) 基线为 `2930ac9c`。Linux ARM64 成功，macOS ARM64 取消；以下是其他五个目标的阻断，非同一编译错误。

- Windows 双架构、macOS AMD64：`require_native_content_checks` 对比真实记录路径和未解析别名的包路径，抛 `unexpected_native_cache_path`。仅规范化受信任的工作根并校验记录的完整路径；根目录别名为正控，槽位或记录重定向至外部为负控。
- Android：实测移除 `force-version-code-ignoring-abi` 后，应用的 `onVariants` 仍最后写入 `1000038`，旧负控误把成功判成失败。Flutter 3.50.1 的夹具保留该成功对照；同时移除应用策略和 offset 开关才应观察到 `1038`、`2038` 并拒绝。正式生产版本号策略未改。
- Linux AMD64：已更新的 Jammy 索引引用了返回 404 的 dbus `.deb`。仅下载阶段明确命中 `pool/*.deb` 的 404，才在既有总预算内转到另一签名源重新取索引，最多一次；签名、完整性、Release 索引错误及安装失败仍停止。此修复不保证两个源一定有该包。

本地复核为离线 Python 门禁；真实 Windows/macOS 路径、Android Gradle 输出及 Ubuntu 下载源需用修后提交执行正式 workflow 确认。不能将离线通过视为新版安装包已生成。

[品牌 B build 49](https://github.com/wvjh3z/XFlClash/actions/runs/48385091600) 使用 `7b52971a`：Android 和 Linux 双架构成功，全平台结果仍为失败。Windows 双架构在 `Check brand resource checkout` 各有 91 项通过、1 项失败，期望 LF，实际 YAML 为 CRLF。macOS AMD64 在解析 Swift 包时遇到 Git 克隆 `early EOF` 和 `Could not resolve host: github.com`；macOS ARM64 取消。以上为该次日志结论，截图及编辑器测试修复不处理这些发行失败。

**B49 漏检与修复范围**：Windows 旧夹具直接复制当前 checkout 的模板。在 LF 主机上它只测到了 LF 输入，没有复现 Windows 日志中的 CRLF。macOS 的首个失败步骤为 `Resolve macOS packages with bounded diagnostics`；旧脚本能记录 DNS 故障，却在 resolve 非零退出后立即结束，没有验证“一次断线后恢复”的路径。日志能确认克隆中断、域名解析失败，不能据此判定是 GitHub 还是 runner 的网络故障。修复随本节和回归测试一同提交；B49 运行的 SDK 实际 SHA、Docs 引用未核实。

B49 后续修复：`prepare_release_context.dart` 在改写打包 YAML 前统一 CRLF 为 LF，避免追加 Linux 版本字段时混用换行。真实 CLI 夹具显式输入 CRLF，连续执行 Windows、Linux 两次和 Android，严格核对输出及旧字段清理。本机运行该 Windows 门禁的四份测试共 92 项通过。

`resolve_macos_packages.py` 对 SwiftPM resolve 阶段明确的网络非零退出等待一秒，在原超时预算内沿用原缓存和参数最多重试一次。按每行脱敏诊断累计错误类别，即使完整性、权限或配置错误落在首尾摘要之外，后续网络错误也不会触发重试。等待后仍有预算才记录并发起第二次解析。离线解析器测试 37 项通过，覆盖瞬时恢复、持续失败、长日志混合错误和等待期间预算耗尽。网络持续不可用仍报错；Linux 夹具不替代 Windows 双架构和 macOS 的正式发行复验。 随后[品牌 B build 50](https://github.com/wvjh3z/XFlClash/actions/runs/48446398170) 在 `2d9e0f7e` 上七个目标全部成功，B49 的 Windows 和 macOS 失败步骤已通过正式复验。

### v0.9.5 候选 · 节点原型落地的组件验收

桌面改用固定分组工具栏后，旧模式用例仍要求桌面没有 `XbGroupTabs`。更新的是布局断言；两品牌对 GLOBAL 的可见性、切换和刷新后回退的断言保留。商店节点标签原有用例位于 `test/xboard/widgets/xb_plan_device_help_test.dart`，不要把弹窗源码文件名当作测试入口。桌面行高最初误传给 `Ink.constraints`，静态分析和组件测试编译都报该参数不存在；最小高度应设在外层 `Container`，保留内部墨水反馈。

菜单展开时将窗口加宽到能容纳全部分组，箭头先退出布局，旧实现仍通过其 `BuildContext` 查找 RenderObject，触发 `Cannot get renderObject of inactive element`。修复在打开时取得锚点和浮层的 RenderBox，重排时检查是否仍附着；锚点退出后只关闭当前菜单。

在指定 Linux 测试机使用 `tool/flutter_check.py --no-pub`，节点、分组、商店、版本与首页／我的相关套件最终 157 项通过。正负控覆盖含／不含「专线」的节点、能放下／需滚动的分组菜单、窗口缩放、菜单末项选择及双端固定操作。组件结果不替代发行包和真机验收。

后续复核另复现两种「组正确、选中胶囊不在视口」：菜单重选当前组不触发控制器索引变化；桌面工具栏变窄也不触发选组通知。前者显式定位，后者仅在可用宽度变化后按新布局定位。不要对所有滚动度量通知无条件定位，否则手动横滚会被拉回。两条复现纳入 `xb_group_tabs_test.dart`，同时断言不重复发出选组回调；同批扩充至 159 项通过。

### v0.9.5 候选 · 客服绑定与安装器守卫

**晚绑定与品牌符号收集复验：**Windows 首次 Rust 绑定隐藏 HWND 是上游行为；品牌等待页先通过 runner 显窗后，需要等待原绑定完成，再检查是否仍在等待以及窗口是否可见。旧品牌适配在受控晚绑定后 40 秒内无 Rust show，修订后只恢复一次；不改上游 Win32 绑定。三个品牌启动入口用例 3/3（Flutter 替身，非 Win32 实窗）。Helper 符号收集从实际平台/架构的 setup_build_cache 成功记录定位私有输出，验证大小、SHA-256 及既有 PE/PDB 或 ELF 匹配；没有历史记录时才使用 Cargo 目标目录惯例。默认/自定义路径与篡改负控包含在 Linux 机符号套件 35 通过、1 跳过中。

升级冒烟夹具改用无参生产 `main()` 和 Profile 显式 `tun.dns-mode: disabled`，自有 fake 补齐 SDK 服务接口；integration_test 目标分析无编译错误，未执行真实安装/连通冒烟。托盘品牌回调夹具改为发送新 TrayHost 的 itemSelected，模式测试显式隔离 Core 插件，两个文件合计 110/110。旧 macOS `autoSetSystemDns` 的移除与 `native` 默认合成已对照上游 v0.9.5，本项目不额外迁移或覆写用户 Profile；上游行为变化继续列为旧用户升级边界。

**提交 `5b81d4e3` 的发行入口初次复核（以下是修前结果）：**品牌模块回归不执行发布工作流的全部准备步骤。指定 Linux 机、Flutter 3.50.1 上另查出三个阻断：

- 工作流无条件以 `--align-package-name` 调 `tool/prepare_release_context.dart`。候选相对旧品牌删除了根 `distribute_options.yaml`；用临时合成品牌输入跑实际 Dart CLI 返回 1，仅补入旧品牌的两行模板后同一命令返回 0。已有 CLI 测试自行创建模板，不能证明干净 checkout 含它。
- `plugins/setup/setup_hooks` 的锁校验通过，`dart test` 49 通过、1 失败。`cargo_target_test.dart` 的临时工程没有品牌 `RustBuilder` 必读的 `tool/native_toolchain.json`。这是必经测试夹具阻断，不是已证实的真实 Helper 编译失败。
- `tool/test/native_hook_environment_test.py` 在正式仓库命令下运行了 10 个测试方法，含子场景共 17 次失败。至少两条独立链：目标 Flutter 的过滤结果仍含测试注入的 `RUSTUP_TOOLCHAIN`；路径映射探测直接运行 `rustc -vV`，在错误父工具链下失败。符号缓存的 invalidation 断言也失败，不能把每条都归为同一根因或仅删除旧断言。修复验收须原样重跑正式测试入口，覆盖错误工具链、符号变更、无变化二次执行三个方向。

另在有目标 Flutter 和固定 distributor 源码/已准备依赖图的隔离环境复跑双品牌桌面注入与 Windows 运行库契约 19 项通过。以上只证明相应准备入口；未运行正式发行矩阵，未提交修复。

品牌模块首次整跑：SDK 非集成测试 746/746；客户端 3845 通过、10 跳过、31 失败。失败并非全是像素变化。隔离目录缺 sibling Docs，补入候选机器资料；迁移旧启动顺序、SQLite schema 23 和 Windows 默认字体的过时预期。保留启动锁先于数据初始化、真实 worker 的 busy timeout/rollback journal、品牌雅黑字体及缩放断言。公告读取门控在容器先销毁、页面随后退出时仍会通知监听器；现结束门控生命周期并忽略迟到读者通知。复跑截图套件不再报此异常，但仍有 19 个像素差异与 2 个可读性断言失败。SQLite 并行复跑另出现一次临时 `libsqlite3.so` 解析失败，单独实跑 15/15；不能将单跑成功当作并发失败已关闭。初次排查未更新基准 PNG。随后在固定旧品牌环境做三方对照，修正遮罩及说明胶囊对比度；19 张图逐组获批后按摘要复制。完整品牌回归 3876 通过、10 跳过、0 失败，未构建成品。

**工作区修订与原入口复验：**恢复 `distribute_options.yaml`，CLI 测试改为拷贝仓库模板再连续切换 Windows/Linux/Android，5/5。Helper 夹具补入实际工具链清单；Helper 和 rust_api 的路径映射探测用 `rustup run <固定版本> rustc`，不再听任父进程选择。setup_hooks 锁校验与 50/50 测试通过。Flutter 3.50.1 既转发 `CARGO_*` / `RUSTUP_*`，又按大小与 mtime 对缓存走快路径。两个正式打包入口在启动编译前，只对本项目 setup/rust_api 的外层缓存记录移除可选 stat 提示，保留原哈希和编译产物。原生 hook 测试 10/10：真实 runner 对同 stat 改写的原始记录负控漏检，应用正式准备逻辑后正确失效，恢复后再次执行不重建；错误父工具链及错误版本负控保留。全部为准备/回归测试，不等于正式包或符号上传成功。

Flutter 3.50.1 的首次候选生成在 sibling SDK 的 `flutter pub get --enforce-lockfile` 返回 65，尚未进入客户端 codegen。原 SDK `2cb06d2` 的锁是旧工具链产物，新环境需要改变 6 个依赖；这与 #200/#201 引用缺 API 的旧 SDK 不是同一错误。SDK 的升级锁须在隔离分支用目标工具链生成，再按原命令强制复验；正式发行仍需能取到对应的固定 SDK 提交。不能以取消 CI 的 `--enforce-lockfile` 替代修复。

隔离分支重生成 SDK 锁后，两仓强制锁校验和 codegen 均通过。生成成功并未发现 `_PatchClashConfig.value` 的重复定义或品牌请求页的旧构造参数；目标 Dart 分析另行发现并修订。客服会话夹具此前仍模拟旧 `window` 通道，真实驱动已改走 FRB，五个复用窗口用例因此报 bridge 未初始化。改在 RustLibApi 边界验证原窗口句柄及等待语义后，相关六文件 244 项通过、1 项按 define 跳过。未重新打包或实机验证全部平台。

FRB 2.13.0 的 Linux `cargo expand` 展开 `std::pin::pin!` 后产生 `super let mut pinned`，生成器的 syn 解析在此报 `unexpected token, expected ';'`，不是客服 API 声明有语法错误。指定 Linux 机使用锁定生成器、Android NDK 28.2 的 clang/ar、NDK sysroot 及目标头文件运行 Android target 的展开，成功生成同一公开 API；不手改生成物。实际 Linux 桌面源码与新绑定组合 `cargo check --locked` 通过，Xvfb 下生产 GTK 聚焦实现覆盖有效、无效、已销毁句柄。Windows/macOS 原生仍待验。

Windows 安装器源码夹具首次因仍查找 v0.9.3 C++ `ProxyPluginClearStaleProxy()` 失败。v0.9.5 runner 在创建窗口前调用 `flclash_clear_stale_proxy`，端口监听查询改在 Rust；夹具改检查 runner 错误退出及真实 Rust 逻辑的正负控。安装/用户数据两组源码检查在 Linux 7 项通过；Windows Rust 原生探针未执行，未正式打包。

### v0.9.3 · 启动页与跨会话清理验收

接缝守卫夹具复核：旧锚点测试把 `lib/main.dart:33` 当正控，在当前源码实际命中 44/93/106，CLI 正确返回漂移；旧白名单负控会改写已登记的 `lib/common/constant.dart`，无法证明未登记路径被阻断。两组测试改为稳定的临时源码和已提交基线的临时 Git 库，不依赖调用者 checkout。指定 Linux 机构建环境运行两个测试文件 9/9 通过，覆盖 0/1/2 退出码；真实品牌树仍分别跑正式两项守卫。模块 CI 已增加同一夹具入口，未触发远端 Actions。

十轮启动修订的首次组合验收在隔离目录缺少 `test/xboard/services/sentry_attach_window_test.dart`，加载失败；同步同一工作区测试源码后重跑，实入口、attach 和 Sentry 组合 9/9 通过，品牌启动页单独 6/6，通过十轮回归 365 项。此前的永久未返回就绪探针零次 show；现有实入口用例覆盖回复丢失仍能显示、迟到回复不额外显示。此处是 Linux 方法通道受控验证，不是原生实窗或正式构建。

首帧门槛改用每个容器的 Notifier 时，旧用例的 `overrideWithValue` 不适用于所锁定 API，改用生产注入方法。真实偏好文件 widget 夹具最初跨 fake-async 区域构造存储串行队列，引入测试自身的超时；把路径、存储和迁移启动放入 `runAsync` 后，能在文件路径仍未返回时验证等待页/退出，再释放并确认原文件未改写。旧注销夹具等待“新写入先排进旧队列”与新契约冲突；改为断言先得到 `refreshQueued`、旧锁未释放，再观察真实回放写入成功。Linux 独立节点相关模块回归共 392 项通过（13 个文件），另跑品牌 define 启动页 3/3、11 文件静态分析通过。未打包或复验各桌面 runner 实窗。

### v0.9.3 · Windows 安装器收尾原生夹具（2026-12-05）

新夹具首次在中文 Windows 构建机运行时使用默认 GBK 读取 UTF-8 ISS 导致解码失败，改为显式 `utf-8-sig`。预置旧版文件使 Inno 弹出已有目录确认而阻塞自动化，仅测试模板禁用 DirExistsWarning；真实 Retry 用例初版在安装目录尚未确定的页面读取 `{app}`，现改为 Ready 页传递专属夹具 PID，在该进程窗口中实际点击重试。修订后 7 个收尾用例全部通过，正式产品模板不关闭目录提示，不以无害夹具替代正式出包/重启验收。详见 [Windows VC 收尾验证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/windows-vc-finish-20261205/result.json)。

## 按底座版本查阅

### v0.9.3 · Actions [#200](https://github.com/wvjh3z/XFlClash/actions/runs/48244501479) / [#201](https://github.com/wvjh3z/XFlClash/actions/runs/48244522601)：发行 SDK 滞后

品牌 A59、B46 各 7 个打包作业均失败，编号回写跳过。两次 run 的客户端提交是 `3bdb8f48`，14 份失败日志均出现固定 SDK `3eb13230` 以及 Dart 编译错误：`tutorial_download_dialog.dart:18` 调用的 `AppUpdateApi.getDownloadManifest`、`xboard_service_impl.dart:751` 调用的 `PlanApi.getPlanNodes` 在该 SDK 都不存在。Windows 的 CMake warning、Android 的 Kotlin 提示不解释这两个错误。

正负对照：在旧 SDK 的两个公开接口中查不到上述方法，新 SDK `2cb06d2` 均已声明；客户端 `aa0dd07d` 的 `tool/release-config.json` 已固定新 SDK。正式验收需从新客户端 SHA **新建**发布工作流，旧 run 的 Re-run 仍复用旧输入。本轮只核对日志和源码，未启动新构建，不能据此宣称全平台出包通过。

### v0.9.3 · [Actions #194](https://github.com/wvjh3z/XFlClash/actions/runs/46941359641) 品牌 B build 45

`6ae83f9b` attempt 1 总状态 cancelled，但有两个独立失败。Android `:core:bindCore` 把 x/sys 复制到 `build/core/tmp/bindCore/android-sys` 时写 `plan9/asm_plan9_386.s` 遇到 Permission denied；这是 DAISHU-2N 私有构建副本的准备阶段。应对照只读模块源和普通用户目标目录权限，不改共享 module cache。Linux AMD64 已完成打包和原生符号准备，但符号证据 JSON 记录 `upload.phase=upload`、`symbol_processing_failed`、退出码 1、一次 302.5 秒；未标明失败文件，不据耗时判为超时。Windows AMD64、Linux ARM64、macOS AMD64 成功；另两项 ARM64（Windows、macOS）及编号回写取消。本次工作区修复如下，正式构建未重跑。

- Android：Gradle Sync 将只读源目录模式带入目标，普通用户向目标子目录复制时收到 Permission denied。新任务副本设置目录 0700、文件 0600，使用新的临时目录名避开旧任务残留；不改共享 Go 模块。指定主机非 root + 只读源负控复现，修订后连续两次同步、目标写入与源权限核对通过；另以真实 Android ARM64 gomobile/JNI 夹具验证符号正负控。
- Linux AMD64：事后使用 #194 本批库存逐项 GET，18/18 的 debug ID、格式、架构和 features 匹配。不能回推失败当时状态，也不能仅凭用时称为超时。修订只在 Linux x64 的通用 processing failure 单次 CLI 用时达 300 秒时追加至多一次相同命令重试，沿用 900 秒总预算及总尝试上限；不将该错误直接转为 GET 放行。继续失败仍阻断，重试成功走原有完成回执和逐项确认门禁。受控验证覆盖晚失败再成功、连续失败、早失败、缺失服务端库存、认证及权限失败；未上传真实符号。

### v0.9.3 · [Actions #190](https://github.com/wvjh3z/XFlClash/actions/runs/46722237714) 品牌 B build 45

`d297e24b` 的 macOS Intel 在符号工具自检中失败：`sentry_macos_spm_inventory_test.py` 用 Python 子进程模拟 Swift manifest 错误退出（预期退出码 7），实际先被测试设置的 0.2 秒时限判为超时。同一用例在本机 Linux 单独运行通过；没有证据确定 runner 当时的具体延迟来源。Android、两种 Windows 和两种 Linux 成功，macOS ARM 作业取消。工作区修复：非超时样例使用 10 秒，故意休眠的超时负控仍使用 0.2 秒；耗时断言允许各自时限加 3 秒清理余量，生产策略不变。Linux 受控验证：对子进程额外延迟 0.5 秒，旧版三个非超时样例均失败，修订后四种结果及脱敏断言均通过；无延迟时也通过。正式 macOS 作业待复验。

| 底座版本 | 经验记录 | 适用范围 |
| --- | --- | --- |
| v0.8.93 | [完整历史复盘](v0.8.93.md) | 历史事件及跨平台教训；不是当前工具链指南 |
| v0.9.1 | [Jenkins与Actions复盘](v0.9.1.md) | 原生资产、平台打包、符号和远端构建经验 |
| v0.9.2 | [#140及后续修复](#actions-140v092首次全平台构建) | 已合入main；已实施与待复验分别记录 |
| v0.9.3 | [升级候选验证](#v093升级候选验证2026-11-08) | 源码交付状态见Docs/STATUS；各批受控/原生夹具与设备验收分开，旧“未提交”描述保留当时语境 |

跨版本排障先按错误阶段搜索三个文件，再核对该事件源码、版本、架构和验证边界；不要把旧配置直接应用到新底座。新版本增加版本项，每个事故在对应记录维护，不丢弃旧经验、不复制同一事实到两处。

## 事件索引

| 事件 | 品牌 / 目标 | 首个失败阶段 | 当前状态 |
| --- | --- | --- | --- |
| [双端商店与交易回归](#双端商店与交易回归) | A/B 共用 Flutter 源码，vds-linux-android | 分析发现两处类型错误，另有测试夹具参数及节点可访问性断言问题 | 见下方逐轮证据，非安装包构建 |
| [B42节点投影探针准备](#b42节点投影探针准备2026-11-18) | A/B共享节点UI；Linux JIT诊断 | 隔离准备树缺发行依赖；探针虚拟时钟未推进 | 均非生产修复；逐轮结果与恢复见专项报告，macOS真机待验 |
| [Actions #173/#174 Linux APT](#actions-173174-linux-apt依赖失败2026-11-12) | A/build54、B/build42；Linux AMD64/ARM64 | Ubuntu归档DNS失败，update软失败后继续install，15分钟超时 | 严格索引/有界下载备源/离线安装已接线；定向66项通过，历史本机缺 CMake；后续 #175 及 #176 attempt 3 正式 CI 通过 |
| [Linux build54节点断连](#linux-build54节点断连2026-11-11) | A Android ARM64 / Jenkins #6 | 首个远端sh前Remoting/WebSocket ClosedChannelException | 原 #6 无工作区或 APK，断连根因未确认；同输入重试 #7 已成功并核验 APK 与符号 |
| [Linux build53调度准备](#linux-build53调度准备2026-11-11) | A Android ARM64 / Linux节点 | 维护机缺Paramiko；SSH信任文件相对路径未解析 | 改用现有OpenSSH并按运维仓库根解析原信任文件，未绕过验证；正式构建结果另记 |
| [套餐右上价格基线](#套餐右上价格基线回归2026-11-11) | 两品牌共享UI；Windows测试宿主 | 测试在布局/绘制阶段之外调用getDistanceToBaseline触发Flutter断言 | 改用dry baseline查询，保留几何断言；16项及两文件分析通过 |
| [浅色表面与测速入口](#浅色表面与测速入口回归2026-11-11) | 两品牌共享UI；Windows隔离宿主 | 残留导入、夹具漏等菜单动画、点击已移出视口的标签 | 修正导入及测试交互前提，45项通过；既有弃用info、golden/设备边界保留 |
| [套餐列表四行布局](#套餐列表四行布局回归2026-11-11) | 两品牌共享UI；Windows测试宿主 | 夹具把第4个逻辑段误当第4个显示行 | 改为实际可见行盒断言，16项通过；golden/设备待验 |
| [Windows ARM64恢复](#windows-arm64-恢复准备2026-11-11) | A/B共享源码；A原生ARM构建 | #161–#167：请求/前置、路径、bootstrap、架构及教程插件STL1011 | 逐次索引及红绿证据见专项；#167 窄作用域兼容已补；后续 A/B 正式 ARM 作业通过，见本页 #188/#189 核验 |
| [品牌分组菜单回归](#品牌分组菜单回归2026-11-11) | A/B共享UI，Windows隔离宿主 | 重复激活错误pop内容页；测试准备/旧断言失败 | 稳定Page身份保护；17文件分两批186项通过，golden/设备待验 |
| [VC诊断编译与复核](#vc诊断编译与来源分类2026-11-11) | A/B Windows共同安装器 | Inno预处理换行、PS_MINIVCL接口；协议丢失来源误判 | 原生四组中英/剪贴板正负控通过；完整maker/正式失败页/真实redist恢复待验 |
| [#150 SDK访问](#actions-150-sdk认证2026-11-10) | B 全六目标 | 私有SDK clone退出128 | 诊断证实原Secret401；授权同步后#151越过检出，不把128直接当过期 |
| [#151 Android协议夹具](#actions-151-android协议夹具2026-11-10) | B/build37 Android；五桌面成功 | 引用旧CoreMethod加载失败，无该批APK | 新接口/响应/wireName修正受控通过；后续B39/40成功归属见STATUS，设备另验 |
| [Windows build45制包/采集](#windows-build45原生制包与普通用户采集) | A Windows AMD64 | NuGet/JDK、ATL、安装前缀，随后普通用户Sentry数据库 | 分阶段保留失败，build46/48限定原生结果见候选证据，不外推其他目标 |
| [GET采样/浏览器回归](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/update-get-probe-20261110/review-fix.json) | A/B共享业务 | Dio提前缓冲、取消异常、字号溢出 | 74/74受控通过；B40含修复，真实浏览器/设备仍待验 |
| [v0.9.3候选验证](#v093升级候选验证2026-11-08) | A/B共用源码；Linux与Windows夹具 | 接口/测试宿主、golden环境及测试传输准备 | golden经论证、原型/配色修复和分批批准后最终55/55；原生缺口另记 |
| [偏好提交失败候选夹带](#偏好提交失败候选夹带2026-11-08) | A/B Windows/Linux适配器 | 失败候选被后续写入夹带 | 旧25例20失败→188通过；后续Windows适配器40/40及6负控已有，后续门面/完整原生恢复边界见STATUS G05 |
| [Jenkins本地工作区快照准备](#jenkins本地工作区快照准备2026-11-08) | Linux / 最新未提交工作区回归 | 源码一致性守卫发现准备步骤改写build_config | 核实为名称补引号后恢复快照原字节；89例通过，3503项前后一致 |
| [Jenkins测试采集器时区缺失](#jenkins测试采集器时区缺失2026-11-08) | Linux / 偏好存储实文件验收 | 测试前ZoneInfoNotFoundError | 采集器使用明确北京时间UTC+8；测试随后14/14通过，非业务修复 |
| [Jenkins Gradle计时无报告](#jenkins-gradle计时无报告2026-11-08) | 两品牌共用驱动 / Android；夹具为离线Gradle9.8.0 | init设置profile后任务成功，但报告缺失 | 改用任务完成事件；真实成功/失败夹具通过，完整新包未验 |
| [Jenkins Android #2内存压力](#jenkins-android-2内存压力2026-11-08) | A / Android ARM64 / 产品build44 | flutter-apk：Gradle/Kotlin持续内存回收 | #2中止；降低节点Android预算后#3正式入口及APK/原证书/Sentry7/7通过，设备待验 |
| [Actions #140](#actions-140v092首次全平台构建) | A / Windows AMD64 | Windows runtime prerequisite rules：identity竞态夹具 | 首修3b6a5fbb后#141仍失败；9c136383补修，#143正式新批次通过（历史失败保留） |
| [Actions #140](#actions-140v092首次全平台构建) | A / Linux AMD64 | Package：Native Assets Go依赖获取 | 3b6a5fbb修复后#143全六目标通过；#140原始变化文件/写入者仍未查明 |
| [Actions #141](#141windows夹具文件占用与macos符号传输失败) | A / Windows、macOS AMD64 | 夹具占用、符号传输及证据上传网络失败 | 9c136383修复，#143源码a3152f5b正式复验通过；非设备业务验收 |

**当前结论**：以下“未提交/待修/待复验”是各历史阶段当时状态，不是当前main状态。首轮修复提交3b6a5fbb，#141暴露剩余问题，9c136383补修，#143（a3152f5b）全六目标成功；已合入main。正式证据见[run143](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run143/README.md)。不能由新批次成功反推#140具体文件变化原因已经找到。后续按新失败证据另评估，不覆盖历史。

## v0.9.3升级候选验证（2026-11-08）

### B42节点投影探针准备（2026-11-18）

限定调查 B42 macOS hang 节点候选，没有安装包构建或生产代码修改。指定 Linux 准备工作区首轮 `flutter_check.py --no-pub` 退出1、测试未加载：临时载入 B42 节点页时，原准备树缺 `xb_group_tabs.dart`、`xb_tab_refresh_indicator.dart`、`xb_group_delay_action.dart`。只补入同一发行提交的真实依赖闭包，不用 stub；finally 恢复既有文件，删除本轮新增文件，Git status 与执行前一致。第二轮投影计数通过，但五个页级夹具均在冷却 tick 断言失败：等待真实 Stopwatch 后未推进 Flutter FakeAsync 定时器，预期一次投影、实为零；属于测试时钟前提，不是页面无定时器。修正为等待真实时间并 pump 一秒虚拟时间；计数正控、单 delay/纯 now 变化负控、最终结果和每轮恢复证据统一见 [节点探针报告](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/sentry-device-statistics-20261112/node-projection-probe-20261118.md)。Linux Debug/JIT 不代替 macOS AOT/真机根因验收。

### 品牌 B build 42 Windows 登录及双品牌身份预检（2026-11）

以下保留早期失败与环境准备经过。后续 [Windows 双架构实测](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/sentry-device-statistics-20261112/windows-install-smoke.md) 已确认 AMD64 与 ARM64 登录通过，不能据此推断其他版本的覆盖安装结果。

ARM64 GUI验收环境经验：GitHub windows-11-arm初始隐私向导遮挡导致foreground保护停止输入；禁用隐私体验策略/停止OOBE进程不能解除当轮界面。完成已观察的向导后又有WSL更新提示抢前台；将向导操作收敛为两次Next、终止一次性VM中无需的wsl提示进程，并点击客户端标题栏后确认foreground，run43426536361虚构文字正确进入登录框。流程绿但仍在欢迎页的run43426131426不算通过。最终run43426951257真实凭据登录提交、安装/卸载通过，临时Secrets删除；networkTimeout标记true但未阻止最终成功，原日志未导出，不能定因或宣称网络无异常。详见Docs/evidence/sentry-device-statistics-20261112/b42-arm64-login-result.json。

现有B42 GUI登录验证经验：run43422448745安装/卸载成功但未提交登录记录；run43423244705账号框sentinel回读失败后停止，不能当密码错误。run43423625385虚构输入仍空，说明SendKeys/剪贴板与发给主窗口的WM_CHAR不可靠；run43423985648以原生SendInput Unicode成功显示虚构账号后，run43424403938才用同路径真实登录并确认auth记录引用存在，安装/登录/卸载通过。后两次非空输入不导出真实凭据、输入后不截图、客户端原日志仅临时读取固定错误标记再删除；GitHub临时Secrets均已删除。ARM64登录受系统隐私界面遮挡仍未验，禁止由workflow绿推断UI或业务成功。证据Docs/evidence/sentry-device-statistics-20261112/b42-login-result.json；不涉及客户端代码修复。

上述Windows身份注入准备问题最终正控：显式UTF-8和完整夹具后，同一正式命令python -m unittest -v tool.test.brand_identity_cli_test在win11-build独立目录3项全通过，真实注入CLI覆盖A/B/A及三平台重复切换，退出0；不是修改解释器全局编码或跳过测试。Docs/evidence/sentry-device-statistics-20261112/windows-identity-result.json保存最终日志及源码摘要；原生出包不在本轮验证内。

Windows品牌注入回归准备（2026-11-13）：既有win11-build在独立C:/xb/protocol-validation-20261113复制已准备工具源码并dart pub get --offline成功，补齐Linux验证机缺失的distributor依赖图。首轮3项中2项error：新增Android结构测试read_text漏encoding导致中文Windows以GBK解码UTF-8失败；隔离快照漏传services/helper/src/service三份Rust源，CLI夹具创建时FileNotFoundError。分别显式UTF-8、补齐同版本源文件；不通过全局改Python编码掩盖缺陷、不恢复工具链或编译Helper。本轮失败发生在注入前，后续真实CLI结果另记。

2026-11-13品牌外部协议退役验证：指定Linux测试工作区缺build/packaging-tools/flutter_distributor/packages/flutter_distributor/.dart_tool/package_config.json，真实brand_identity_cli_test的CLI项退出254（args/path/yaml等无法解析），属于准备图缺项，未进入注入断言。未用替身冒充完整CLI成功；改以真实injectStableIdentity函数执行A/B/A三平台配置转换验证通过，Android XML/配置结构2项、品牌运行时4项、默认协议5项、原版链接14项，共26项定向通过，分析无问题。完整CLI门禁及原生出包待在具有已激活工具图的正式环境执行。旧源码负控2项预期失败证明注册/监听路径会被测试捕获，不是待修代码失败。

### 品牌 B #176 macOS ARM64 未接单（2026-11-12）

后续独立调度故障：品牌B #176第二次运行的macOS ARM64 job130704141214取消。GitHub check annotations明确报告`The job was not acquired by Runner of type hosted even after multiple attempts`并三次提示macOS arm64容量限制。任务北京时间2026-11-12 01:54:15 CST至02:09:17 CST，约15分2秒；runner_id=0、runner_name为空、steps为空，未执行checkout或编译。属于GitHub托管Runner调度容量问题，不是APT或客户端代码失败；未改代码/Runner标签，也未在本次查询中重跑。A #175七平台成功，B该attempt其余六平台成功；完整证据见Docs/evidence/actions-173-174-20261112/runner-capacity.json。后续重试需授权，不能承诺资源已恢复。

### Actions #173/#174 Linux APT依赖失败（2026-11-12）

两批均固定源码07fd0f45261aeb5d68f9de7e223463aee06835c9。A [#173](https://github.com/wvjh3z/XFlClash/actions/runs/43050035131)为build54，B [#174](https://github.com/wvjh3z/XFlClash/actions/runs/43050085572)为build42；两品牌均仅Linux AMD64/ARM64失败，Android、Windows双架构及macOS双架构五任务成功，bump跳过。四份失败日志均指向Install Linux package deps：AMD64的azure.archive.ubuntu.com、ARM64的ports.ubuntu.com暂时无法解析。apt-get update警告后返回并沿旧索引继续install，随后步骤15分钟超时。源码中该APT步骤与上次成功#172相同；底层Runner DNS故障原因未知，不认定为UI/SDK编译回归，也不把pub缓存miss当失败。

复现：以冻结workflow的原Linux步骤运行实际Bash、仅替换sudo/apt-get为受控命令；update模拟日志中的“failed indexes + exit0”，旧步骤确实到达install。修复限定自有CI准备工具：amd64仍Ubuntu22.04/jammy、arm64仍Ubuntu24.04/noble，使用临时架构限定.sources和新索引目录，Canonical HTTPS主源/对应Azure备源；Signed-By保留Ubuntu原keyring，不改系统sources或resolver。update强制Error-Mode=any，并拒绝兼容情况下的exit0失败索引警告；下载完成后--no-download安装，安装阶段不重试。签名/证书/完整性/认证/包缺失/配置/锁错误优先失败，只有索引/下载网络错误或依赖阶段超时允许一次备源恢复。总预算840秒，update120/download240/install240秒单阶段上限，共享总预算，保留workflow15分钟外限。

报告先写RUNNER_TEMP/linux-package-deps.json（root产生但0644供runner读取），always再复制到build/dependency-retries/linux-apt.json；首传/上传重试均沿既有目录归档，避免改artifact根布局或被flutter clean丢掉。保留xvfb/dbus、WebKit4.1/libsoup3、curl/secret/jsoncpp、AppImage等依赖，FUSE按发行版明确选libfuse2或libfuse2t64，rpm仅amd64，取消用任意安装失败触发换包名的旧`||`路径。

经验复核：v0.8.93 E2及v0.9.2 #140/#141要求按工具/阶段分类、有界重试、永久错误优先、取消清理和证据首传/重试一致；本次分别落入APT下载层和always归档，没有整套编译重试、关闭签名、升级amd64 Runner或延长步骤超时。旧workflow接线负控1项预期失败；最新APT/依赖契约26项、发行workflow契约40项均通过，actionlint/ShellCheck通过；四组真实APT只读indextargets解析与16个公开InRelease HTTPS读取通过（读取不替代APT GPG验签）。完整tool/check_release_workflow.py本机退出2：缺cmake，未恢复退役工具链，未以替身冒充完整门禁成功；该时点尚待正式 CI；据当时留存的 STATUS 记录，后续 #175 和 #176 attempt 3 已成功，不等同设备验收。原始四job日志、复现、正负控及缺项见Docs/evidence/actions-173-174-20261112。

### Linux build55状态回收停滞（2026-11-11）

Jenkins Android ARM64 #8在Starting flutter-apk后停止编译进度输出，反复“节点offline、等待5分钟”，超过30分钟仍building，但节点API已online。用户要求核验后通过原严格SSH检查发现release全部步骤退出0、verification completed、Sentry7/7及out APK已存在，durable-db81e208/jenkins-result.txt为0；flutter-apk实际472.9秒，不是持续编译半小时。

处理限于只读取证和直接取回APK/符号，未重启服务、重发构建或篡改Jenkins终态。APK67552482字节/versionCode1000055/原签名/AOT/fallback/仅ARM64与12模块CRC核验通过，符号107887074字节已取回。根因仅定位到节点通信/编排收尾，不宣称底层已修复。记录见Docs/evidence/android-arm64-a55-20261111/direct-result.json；最终Jenkins状态需另补，不能用未来编排失败覆盖已核验的产物事实。

用户后续主动停止等待器，Shell.NotFoundError为取消回执，不是新增构建失败；不据此重启等待或重发。已另获明确授权发布build55到HTTPS8081，页面与全包回读通过，发布与编排终态分开记录。

### 胶囊按压像素夹具帧时序（2026-11-11）

build54后胶囊/列表简价候选10文件分析通过。`test-20261111-222210`前48项通过，新像素用例却在“左侧必须有反馈”断言得到0：单次pump到达手势确认时启动ink ticker，该帧仍是动画起点，尚未画出按压反馈。不是右侧隔离失效，也不能通过删除左侧正控来通过。补手势后的首帧和后续200ms绘制，保留左右两个真实像素差断言；`test-20261111-222433`两文件18项全通过，实际左侧变化>0、右侧=0，刷新倒计时/忙态/共享手势及测速冷却同时通过。最终夹具分析无问题。原失败报告及后续正控分别保留于Docs/evidence/capsule-price-refinement-20261111/results.json，未构建新包或声明设备通过。

### Linux build54节点断连（2026-11-11）

用户授权同输入重试后的#7已SUCCESS（810579ms），build54原签名/仅ARM64/AOT/fallback/Sentry7/7通过，APK与匹配符号已取回，本机ZIP CRC及12个AArch64模块复验通过。没有改变源码、驱动、服务或网络；本次成功不证明#6底层断连原因已修复，原失败记录保留。正式正控摘要见Docs/evidence/android-arm64-a54-20261111/success.json，设备未验。

Jenkins android-arm64 #6（A/build54，冻结源04ca3d59d1f6）181149ms后FAILURE，无artifact。Frozen source and toolchain首个sh未输出实际命令，Remoting/WebSocket ClosedChannelException及RequestAbortedException；post always也因DumbSlave offline失败。没有执行APK编译，不归因于本轮Flutter改动或build53已修的编号初始化。

用户要求核验后，API返回同一Linux节点online、temporaryOffline=false、两执行器空闲；原SSH严格信任通道可用，目标android-arm64-6工作区不存在，无checkout/release-batch/reports/APK。仅确认断连机制，不把当前在线当作底层原因已修复；没有重启服务、调整网络或自动重发。待用户确认同冻结输入/build54重试；完整私密日志与公开摘要归Docs/evidence/android-arm64-a54-20261111/failure.json，正式重试结果需另补。

### 应用内模式滑块分析失败（2026-11-11）

本轮Android胶囊尺寸、套餐底行价格及模式动画的首次分析`analyze-20261111-211543`退出1，xb_mode_segment.dart新增AnimatedPositionedDirectional后漏闭合构造器，Row被解析为其位置参数，报extra_positional_arguments_could_be_named/expected_token。补齐括号后`analyze-20261111-211725`八文件无问题，正式受控入口`test-20261111-211837`六文件48项通过，包括实际动画中间位移、快速反向与减少动画，不以只检查duration字段替代动画行为。未启动应用构建；原红绿日志/源摘要见Docs/evidence/ui-polish-20261111/results.json。

### Linux build53调度准备（2026-11-11）

正式复验已完成：Jenkins Android ARM64 #5 SUCCESS，554681ms；counter-seed记录起点52/请求53，原签名、仅ARM64、AOT/fallback和Sentry7/7通过，APK与匹配符号已取回。此前#4前置失败与预期红控不改写，具体材料见Docs/evidence/android-arm64-a53-20261111/success.json。产物采集脚本曾将Sentry的字符串build_number直接与整数53比较而断言，规范化比较后回读通过；属采集类型假设错误，不是APK/Sentry失败。未验设备、不做公开发布结论。

用户随后授权修复并重试。Jenkins v2适配器新增仅新workspace的requested-1初始化，已有计数不降低、已绑定批次缺计数及符号链接拒绝；正式CLI仍执行原门控和成功回写。4项新回归先红，随后全7项通过；真实CLI的受控正控确认53越过编号门控并写入53输入，无原生调用。节点空闲时原子部署并校验，已派发#5同源码/build53；正式结果待回报。补丁/部署摘要见Docs/evidence/android-arm64-a53-20261111，#4失败不改写。

正式Jenkins Android ARM64 #4随后FAILURE：代码生成完成后，本地release门控拒绝显式53。远端新workspace的Git下一编号53被首次迁移成本地起点53，而本地release要求严格大于current；实际无build-inputs/verification，不存在该workspace的成功build53。维护机用临时公开夹具调用真实main并mock工具探测复现相同拒绝，无原生调用。需修正Jenkins显式编号初始化适配，保留已有成功计数不可倒退和重复编号门控；当前未修复/重试，不能用改号54替代用户明确要求53。原始273448ms批次日志和阶段timings已归档至本批archive，见Docs/evidence/android-arm64-a53-20261111/result.json。

本轮首次只读节点检查因维护机未安装Paramiko失败，尚未派发应用构建；改用已有OpenSSH与受限记录驱动的SSH_ASKPASS，不安装额外库、不把密码写入命令行或项目。随后StrictHostKeyChecking拒绝连接，因为运维记录的known_hosts_file为相对运维仓库根的路径，错误地从客户端cwd解析后找不到。按记录所属运维仓库根解析成绝对路径，继续使用原known_hosts并保持严格校验，连接及四份v2驱动摘要正控通过；没有接受新主机密钥、修改known_hosts或绕过信任检查。

源码bundle随后传入独立目录并校验通过，用户明确要求与GitHub同源码build53同号，Jenkins Android ARM64 #4才正式派发。上述环境失败不得记成Gradle/编译失败或出包结论；原受限SSH诊断位于任务目录，公开范围与结果见Docs/evidence/android-arm64-a53-20261111。构建完成/失败后按原阶段继续补充，不改写这两个准备失败。

### 浅色表面与测速入口回归（2026-11-11）

后续用户最终采用标题栏双图标胶囊、测速中仅转圈。`analyze-20261111-200129`因两处prefer_const_constructors退出1（一处由背景改透明产生，一处是本次触及的旧恢复夹具）；补const后`analyze-20261111-200448`十文件无问题。`test-20261111-200324`八文件55项通过，包含刷新按钮/手势/防重/冷却、账号切换和胶囊尺寸。没有关闭info门槛消红，原始退出码与最终十文件摘要见Docs/evidence/surface-delay-20261111/capsule.json。下文为此前分组栏版本的历史失败与修复。

本轮为main上未提交候选，主题浅色层级与Android工具栏测速入口重构；Windows隔离测试目录复用已结束的plan-list批次，不是出包。首轮`analyze-20261111-192843`退出1：节点控件移除测速状态后残留xb_feedback导入，同时出现原有MaterialUiCompatibilityBridge弃用info。删除无用导入；后续7文件分析使用`--no-fatal-infos`退出0，info仍完整保留，未以忽略warning宣称无问题。

`test-20261111-192950`退出1：新增工具栏用例在菜单tap后立即读取目标标签，未等待Prism返回动画。按同文件原有交互用例等待pumpAndSettle，再检查目标分组，随后29项通过。`test-20261111-193604`退出1：工具栏预留44px入口后，模式切换夹具仍假设此前分组文本中心在视口内，tap命中点为负X，业务选择保持GLOBAL。先ensureVisible并等待滚动稳定再tap；保留模式切换/分组归属断言，并增加Android圆形/桌面文字入口接线断言，随后16项通过。不扩大页面宽度、不关闭warnIfMissed、不删行为断言消红。

原红日志是失败前提证据，修正后的相同入口为正控；没有把夹具问题当成生产测速失败或触发应用构建。受测8份源码摘要、全部命令/退出码与21份日志索引保存在[测速验证报告](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/surface-delay-20261111/results.json)。真实倒计时到期、golden、Android/桌面设备视觉和新包仍待验。

### 套餐右上价格基线回归（2026-11-11）

用户在已交付三行居中布局后要求右上价格与名称平齐。生产布局采用Row的alphabetic baseline；新增基线几何断言首轮`test-20261111-200838`退出1，因为直接调用RenderBox.getDistanceToBaseline时不处于其父级layout/paint阶段，触发Flutter debug断言，并非生产布局溢出。改用同约束下的getDryBaseline读取；仍验证全局文字基线相同、名称/价格横向隔离、介绍位于标题行下方且最多三行，没有把基线断言删掉或改成仅检查配置。

`test-20261111-201041`两品牌四平台配置×360/1000宽度×1.0/1.4字号的布局和字体16项通过；`analyze-20261111-201115`两文件无问题，pubspec/lock身份保留，源摘要与本地一致。原失败日志为负控证据，修正后的同一几何断言为正控；因fail-fast取消的字体文件不记为字体缺陷。红绿记录见Docs/evidence/plan-list-layout-20261111/top-right.json，原四行/三行居中证据不改写。未构建、部署、更新golden或做设备验收。

### 套餐列表四行布局回归（2026-11-11）

新增布局测试首轮在WIN11-BUILD失败：断言“第4个逻辑段必须可见”，但360宽度/大字号下前几个段落已自动换行，正确的四个显示行预算可能在第4段前耗尽。属于测试假设错误，不能通过把生产限制扩成更多行来消红。改按RenderParagraph实际可见行盒计数恰好4行，并保留第五段/长段尾部无绘制、介绍不覆盖价格、价格中心几何、无注入流量行及字体继承断言。并发字体测试因fail-fast取消，不算产品字体失败。随后两个文件16项通过，覆盖两品牌四平台配置及窄/宽/字号；格式化后分析通过，golden/设备/新包未验。完整红绿结果见Docs/evidence/plan-list-layout-20261111，不把原型静态预览当客户端验收。

以下按事件留存历史，不同采集批次的未提交/候选/新包待验仅指当时。当前包归属查Docs/STATUS，不相加测试数或把后续制包倒填成早期设备通过。

### Windows ARM64 恢复准备（2026-11-11）

#### 逐次运行索引

同一错误在多个翻译单元重复出现，不计为多项产品缺陷；主动取消与取消前已发生的失败分别保留。

| Actions / run ID | 源码 | 结束阶段与实际结果 | 修复与后续证据 |
| --- | --- | --- | --- |
| #161 / 42955930995 | a46c9942 | 主动取消；取消前共享243项已有1项失败：首次/重试证据路径不一致。未到客户端编译 | 因远端A下一编号已为51停止旧分支默认编号尝试；重试路径遗漏随39b34efe修正 |
| #162 / 42956120276 | a46c9942 | failure；显式A51，仍在同一证据路径断言失败 | 保留断言补齐路径，#163共享前置通过 |
| #163 / 42956349173 | 39b34efe | failure；共享通过，ARM Runner WebView夹具11项6处失败，CMake4短/长路径误判越界 | WIN11同版真实红1→12绿；最终统一源目录及文件REALPATH后另2绿，#164原生前置通过 |
| #164 / 42958398408 | 9fd439eb | failure；原生前置通过，源码安装的Flutter未bootstrap，Dart ABI检查WinError2 | ea34df55先官方flutter --version再查真实ABI，后续完整入口继续验证 |
| #165 / 42960144515 | ea34df55 | 主动取消于符号工具预检；历史复查已发现后段生产准备器硬限x64。不是客户端编译失败 | 两品牌ARM符号旧代码红2，03263609按真实架构匹配；Windows16项通过 |
| #166 / 42962421116 | 03263609 | failure；共享通过，本地入口夹具4项中1项失败：auto实际选择amd64，未保留父进程注入的架构环境 | 不放宽预期，改由实际Dart SDK ABI选择Windows auto目标；保留显式目标ABI检查，本机10项及Windows正式Bash入口4项通过，ARM正式入口待复验 |
| [#167](https://github.com/wvjh3z/XFlClash/actions/runs/42963464788) / 42963464788 | 084c56ce | failure；首次进入实际ARM64 Package，教程插件使用experimental coroutine，被MSVC19.51的STL1011拒绝，退出255 | 插件PRIVATE兼容补修、Windows10项及82锚点通过；#168实际ARM64 Package成功，旧编译阻断已越过，设备另验 |
| [#168](https://github.com/wvjh3z/XFlClash/actions/runs/42972258074) / 42972258074 | 9d285ba7 | failure；Package与命名通过，最终PE检查拒绝vcruntime140_1.dll，Machine=0x8664；符号处理未执行 | 原版同名签名有效ARM64X样本可复现旧守卫误拒；仅增加已验证精确指纹识别，未知x64仍拒绝；#168本体未留存，新批次需核对 |

#### #168 原版运行库与架构校验

用户要求查询后取得完整日志，确认Package与Normalize均success，失败位于Verify final Windows PE architectures，明确报`vcruntime140_1.dll machine=0x8664`。这仅证明现有PE Machine守卫拒绝该文件；尚未取得该DLL本体及完整PE元数据，不能直接判定错误x64库混入，也不能推定它就是合法ARM64X双架构运行库。需核对实际复制来源、微软运行库版本/签名、CHPE/ARM64X元数据及目标加载契约，再决定修复构建输入或校验器。此前STL1011不再阻断本轮编译，但没有执行后续Sentry处理或设备安装；原包是否可取得/复用须先核归档，不因步骤success承诺可直接续跑。

后续按用户建议对照固定FlClash v0.9.3：windows/CMakeLists的InstallRequiredSystemLibraries块与品牌完全相同。下载原版ARM64 ZIP后，发现其同名DLL也为0x8664；Windows微软dumpbin明确显示“machine (x64) (ARM64X)”及混合arm64ec/x64代码范围，Authenticode为Valid/Microsoft Corporation，FileVersion14.51.36247.0。由此证明Machine字段不足以判断该运行库；不把PDB中的arm64ec文本或文件名单独当作兼容证明。官方语义见[Arm64X PE](https://learn.microsoft.com/en-us/windows/arm/arm64x-pe)。

修复只在自有windows_architecture检查器中加入该已验证DLL的精确SHA256识别，限制为ARM64目标、根目录vcruntime140_1.dll及0x8664，报告明确记为pinned-microsoft-arm64x-crt。不是按文件名跳过，不放行其他x64插件、不修改原版复制规则，也不是恢复客户端安装包下载hash校验。旧守卫在真实原版包上红于同一DLL；新守卫27个模块记录通过，实际DLL追加字节后准确拒绝并恢复原字节；普通同名x64、修改字节、改名插件负控继续拒绝。Python36项、Windows正式Bash5项通过。未来CRT更新需重新核对签名、格式和来源再更新指纹，不能添加通配豁免。

#168 artifact仅有报告，未保存其DLL/安装包本体，无法把原版样本当作#168原件，也不能复用已不存在的包只补跑审计。后续新构建只有产物字节确实匹配才会通过；Sentry和设备层仍待。证据统一见Docs/evidence/windows-arm64-v093-20261111/run168-fix.json及受限archive中的原版样本、dumpbin/签名回执；未执行下载的客户端。

<a id="windows-arm64-coroutine-167"></a>
#### #167 教程插件旧协程接口

Package日志的有效阻断均为同一STL1011/C2338，在多个翻译单元重复；CMP0175、C4244、C4458及Breakpad类型转换属于同时出现的warning，不把它们当作此次首错。锁定flutter_inappwebview_windows0.6.0用C++17和/await，经C++/WinRT进入experimental/coroutine；VS2026开始拒绝旧接口，错误本身给出专用兼容宏。微软[/await说明](https://learn.microsoft.com/en-us/cpp/build/reference/await-enable-coroutine-support?view=msvc-170)同时明确弃用和/await:strict的协程状态对象不兼容，因此未未经验证切换语言标准或协程ABI。

既有windows/CMakeLists.txt教程插件兼容块PRIVATE增加`_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`，不加全局屏蔽、/WX-或修改Pub缓存。将来锁定插件改为标准协程后应连同此定义复核退役。既有Loader安装夹具扩展为两项兼容定义的作用域断言，并在MSVC下实际包含experimental/coroutine、使用/await编译；旧CMake绑定下因缺定义红1，修后WIN11-BUILD/MSVC19.44完整10项通过（两品牌、Debug/Release、默认/显式目录、MSVC/非MSVC分支与缺插件），82锚点命中。该红测证明缺少目标定义，并非在19.44上重现19.51原生STL1011；后者的失败证据来自#167，最终修复仍需新ARM Runner验证。

脚本复查覆盖release-package、release_request、prepare_release_context、release_pipeline、指定主机入口、windows_architecture、VC准备/运行时及Windows符号准备：沿实际归一目标和native ABI、包名、PE/ELF、PDB身份与上传阶段核对；原有x64/ARM64隔离及错误拒绝保持。#167已越过先前所有前置阻断，不能继续记为bootstrap失败，也不能因前置绿而宣称包已生成。正式复验从main最新固定源码派发，未沿用旧失败源码重跑。

#### 早期失败与修复沿革（#161–#166）

#166复现通过给shell环境保留AMD64、给受控SDK返回ARM64，旧auto规则稳定失败；这是环境/SDK架构混用，不能以放宽测试到任意目标解决。自动目标现在调用同一windows_architecture工具的--print-target，解析实际Dart版本ABI；未知、非Windows或多个ABI仍拒绝。显式windows-arm64仍校验真实SDK，不伪造硬件或允许x64包改名。普通Windows构建机实际--print-target返回amd64，显式amd64验证通过。

按用户提醒对照v0.9.1的Windows符号根目录/架构经验后，提前发现prepare_sentry_windows_assets仍只接受x64 hook及x86_64 runner。新增两品牌ARM64回归在旧生产准备器均失败于明确x64限制；改按实际hook架构映射runner并继续逐PE/PDB匹配ID及架构后通过，错架构PDB、错hook标签仍拒绝。WIN11-BUILD符号/架构16项通过，包含旧x64、路径别名及真实CMake清单夹具，未上传符号。同步发现指定主机脚本漏显式windows-arm64参数及Git Bash模拟架构误判，补目标解析、真实Dart ABI门禁和最终PE/ELF检查；14项本机定向通过。#165在发现这项必然阻断后主动取消于符号工具前置阶段，不记为ARM编译失败。

#164已通过共享前置、原生WebView、安装器与VC检查，停在新增Dart宿主检查WinError2：flutter-action源码安装分支仅检出固定Flutter，未运行bootstrap，bin/cache/dart-sdk/bin/dart.exe尚不存在。增加有界`flutter --version`先走官方初始化，再检查真实Dart ABI；不把missing executable当成ARM组件404，也不取消拒绝x64回退的断言。没有改SDK版本、共享缓存或生成工具文件，正式入口继续复验。

原生Runner #163通过共享前置后，WebView既有CMake夹具11项出现6处失败。Runner实际为windows-11-vs2026-arm64/20261101.203.1、CMake4.4.5、MSVC19.51。CMake4保留SOURCE_DIR的8.3短路径，get_filename_component(ABSOLUTE)却展开为长路径，RELATIVE_PATH因此将正常main.cpp误判越界。WIN11-BUILD隔离安装经官方SHA256验证的便携CMake4.4.5后准确复现；旧CMake对照正常。新增短路径/别名回归在旧helper下红1，源目录先REALPATH统一后完整12项通过，原工具链另2项通过；保留真实外部源拒绝、原版静态析构负控及源文件不变检查。该修改仅调整既有windows/xboard_webview_shutdown.cmake路径比较，不改COM所有权策略。

ARM Runner已切VS2026，不能沿用x64的MSVC19.44/CRT14.44最低要求。在同一固定离线payload策略中增加ARM64的MSVC19.51/CRT14.51.36247目标要求，按实际runner选择；x64原要求保持。选择、错编译器及不降级40项策略通过，实际ARM构建仍须核对其CRT文件版本，不能仅据Runner标签放行。

首次任务分支a46c9942的#161/#162在共享前置243项中出现1项失败：新增windows-architecture.json仅进入首次证据上传路径，重试路径漏项。保留EvidenceRetryContractTest的路径集合相等断言，补齐重试清单后定向通过，再用正式入口复验；未进入ARM64编译，不记为原生依赖失败。#161另因远端A下一编号已由50推进至51而取消，#162显式使用51且upload=false；不以隔离分支旧计数替代派发前远端核号，不改main计数或沿用旧包身份。

固定Flutter3.47.6的BuildWindowsCommand没有目标切换参数，按宿主选择x64/ARM64；因此不能用在x64主机安装ARM64 MSVC来证明正式Flutter整包可交叉构建。用户选择windows-11-arm原生Runner，WIN11-BUILD做既有x64/原生夹具检查。旧QuickJS x64 DLL与客服旧Loader阻塞已随依赖演进改变，不能照旧版失败禁用新目标，也不能由上游出包宣称品牌安装器/更新通过。

前置检查首次缺固定distributor源码，按checkout_distributor准备后通过。新宿主检查用未解析的dart批处理名触发WinError2，改为FLUTTER_ROOT内真实dart.exe后正控0、错误目标负控1。Windows app.so由AotElfRelease生成，成品守卫必须区分PE原生模块与ELF AOT；已复用现有ELF解析器，并覆盖两品牌的错DLL/错AOT负控。VC配置必须按实际runner生成，ARM64策略查ARM64注册表/编译器/CRT，而不是仅允许发行名称。40策略、9子进程、两品牌×两架构20项真实Inno编译及Dart4项通过；正式ARM64整包与设备结果见[Windows ARM64 验证目录](https://github.com/wvjh3z/proxy-suite-docs/tree/main/evidence/windows-arm64-v093-20261111)（[初始证据提交](https://github.com/wvjh3z/proxy-suite-docs/commit/815464ee13d5f3bc5b3a4995720a1ccbd5ced7f4)，后续沿任务分支维护），本段不代替实际构建回执。

### 品牌分组菜单回归（2026-11-11）

本轮未提交分组/刷新适配在授权WIN11-BUILD隔离副本验证，Flutter3.47.6/Dart3.13.5。双次语义激活负控实测菜单和下方pager均消失，回调丢失；单次激活正常。Navigator在调用didPop前已改变entry状态，因此isFirst不能可靠识别不可弹出的根内容页。改为`settings is _GroupRootPage`后12项菜单回归通过，后续17文件分两批138+48项全部通过。仅保护品牌本地菜单Navigator，不能据此关闭原版全局P1。

测试准备失败分别处理：原版7.5行菜单末行半露且有弹性回弹，需真实滚动、ensureVisible并等待结束后再点，保留命中警告fatal；SemanticsHandle须在finally释放；新增内层PageView后旧全局Finder不唯一，改从页面标题真实拖动外层；漏import与桌面旧÷2断言属于编译/预期准备，不算产品负控。初始分析另纠正GlyphIcon导入、根路由父类调用及大括号；完整26文件分析通过，4个新文件格式化后再次分析/17项复验通过，最后一处仅大括号整理未重复行为回归。pubspec/lock已恢复、本机远端摘要一致；完整命令、红绿报告及归档索引见[本轮证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/node-group-client-20261111/README.md)。没有出包、安装或更新golden，设备视觉与正式交付仍待验。

### VC诊断编译与来源分类（2026-11-11）

2026-11-11 Windows VC诊断增强：固定Inno6.7.1真实编译揭示16项静态检查漏掉两处问题。错误兜底字符串换行以`#13#10`开头，被ISPP当作未知预处理指令；移到上一行后，编译继续暴露`TNewMemo.CopyToClipboard`未知标识符。PascalScript源码里的该注册受`IFNDEF PS_MINIVCL`控制，不能仅搜索到注册语句就认为Inno实际暴露接口。已改用原生编辑框`WM_COPY`及`GetClipboardSequenceNumber`核对复制是否发生。原始红编译退出2；修正后完整生产诊断Code/中英CustomMessages的无害夹具经Inno6.7.1编译成功，并以普通用户实际执行中英两种语言，覆盖UTF-8、中文/空格/单引号路径、入口/解析失败、原始退出1、协议分类、日志不可写及复制回读。38项策略和9项真实子进程另行通过，未安装VC或构建客户端。此夹具不含正式maker/Files/ISPP准备入口，不能替代双品牌完整预检。可复用夹具为`tool/test/windows_vc_diagnostics_native_test.py`；证据见Docs/evidence/vc-diagnostics-20261111。MCP首次超长内联传输触发WinError206，改分块传输；首次夹具收尾外层退出1，修正空剪贴板恢复及子进程清理后复验退出0，两者均非安装器缺陷。

同轮复核补修：先按数字分类再用协议覆盖，会在标记丢失时把VC退出1误判检查器错误，也会把VC退出4004误判内部超时。新增生产XbVcError调用回归，修复前四组均在missing protocol exit1 neutral红测；改为已确认本地来源优先、协议结果/kind/子进程码匹配才分类，否则中性提示后通过。原生Python入口原先只编译，现在连接版本化PowerShell驱动，英/中×复制正常/真实剪贴板占用四组最终均退出0，失败和清理异常非零，报告可重放。占用负控首轮确实显示错误但驱动误用IDOK导致超时，改为仅关闭已识别的Inno自定义错误窗WM_CLOSE后通过。清理不能靠进程名及启动前PID快照：现用私有Windows Job在恢复挂起loader前接管全部后代，kill-on-close防驱动异常遗留，核对ActiveCount=0；实测同名无关ping进程不受影响。保留完整maker、正式失败页布局/点击及真实redist安装恢复待验。最新证据为Docs/evidence/vc-diagnostics-20261111/review-fix.json；本轮静态检查另有一条旧case语法断言失败，按新的来源/kind约束更新后16项通过，并有上述原生红绿作为行为依据。

更新GET/浏览器后续复核补修：67项中7条目标失败定位到固定118底栏在1.4/1.5/2.0字号溢出，以及async*采样在取消/SocketException交错时未捕获异常。底栏/按钮改最小高度并允许短窗口滚动；采样桥显式持有上游订阅、传播暂停/恢复、幂等取消，正常流错误仍作为未确认源，不靠吞所有业务错误转绿。先用无配合close替身暴露等待，再用故障流与直接Dio对照、真实IO关闭区分边界；补修还覆盖无配合close及正常流错误。分析器对别名cancel未识别，改为直接调用subscription.cancel使真实收尾可追踪，未屏蔽cancel_subscriptions。最终74/74（含4既有golden）和分析通过，未改golden基线；证据见Docs/evidence/update-get-probe-20261110/review-fix.json，新包/设备仍待验。

更新GET轻量探测验证：仅在ResponseBody消费者累积样本后break不能保证有界，Dio5.11.1的响应处理器可能已提前订阅并缓冲原流。快速8MiB响应负控实测读完整流，改为在本轮HttpClientAdapter返回响应、交给Dio之前包采样上限，再由消费者读取并取消；原Dio/全局代理实现未改。用户随后指定每源100KiB（Range bytes=0-102399）。真实回环HTTP还验证重定向/忽略Range，服务端flush在客户端提前关闭后可能不完成，测试生产者独立限时收尾，不把服务端夹具等待当客户端探测超时。新增Widget夹具首轮遗漏XboardConfig.debug属加载失败，Dio异步派发的FakeAsync等待改为受控Completer握手；这些与业务断言分开。最终54项选源/浏览器/取消测试及4项既有更新弹窗golden通过，分析无问题，未更新golden基线；原生浏览器与新包仍待验。

品牌B build39派发准备：维护机执行共享预检因缺cmake在前置检查退出2，未安装工具链；授权Linux测试副本直接运行该入口时，固定flutter_distributor源码目录缺失，出现1个setUpClass及9个cold-start setUp错误（232项、0断言失败/10错误），不属于产品或GitHub Runner构建失败。必须按正式release setup既有顺序先checkout_distributor.py、prepare_linux_packager.py，再运行check_release_workflow.py；不能将此前Dart回归副本等同完整发行预检环境，也不能跳过准备夹具。原失败与完整准备后的结果由Docs/STATUS对应build39记录维护，本轮未修改发行脚本。

2026-11-10再次复核补修：此前319/25绿色没有覆盖传递重叠、真实HTTP归一化及双登录/退出动画；新增定向45项中5个目标失败对应四类业务缺陷，未弱化或跳过。SDK完整管线夹具首轮因import置于声明后而加载失败，与业务失败区分；修正位置后HTTP/panel366/366、客户端329/329通过，另窄/宽路由与旧接口15/15通过（部分重叠）。复核Token清理必须持有save返回的精确revision，不能在建立失败后凭Token文本重新寻找当前凭据，否则同值新登录会被误清。新增作用域API保持可选，旧login实现与测试替身仍能工作。规范/行为独立复核及最终校验见[补修证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/review-followup-fix-20261110.json)，不是正式构建或设备通过。

2026-11-10复查修复测试准备：SdkResult.success是非const工厂，错误const导致新增登录用例加载失败，不能计为业务红测。弹窗pop后需先pump启动退出动画，再推进时间并pump完成销毁；仅推进一帧时页面仍在，不能据此前置失败声称迟到认证已复现。修正夹具后登录/注册二步登录均实测停在authenticating，修复后完成认证；Core选择与嵌套测速保留真实动作链，仅控制Core I/O。Jenkins通道曾中断；在同一授权节点恢复后读取已落盘SDK报告，区分测试exit1与传输异常，再运行未完成客户端测试，不重启节点或扩大主机范围。最终相关回归319/319、SDK版本响应25/25；修改测试文件的既有悬空library doc注释被fatal-infos拒绝，补library声明后另行分析。源码/测试身份、正负控与未出包边界见[本轮证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/review-fixes-20261110.json)。

### Actions #151 Android协议夹具（2026-11-10）

发行#151（run42730612787，cb6e1e02，品牌B/build37）已越过私有SDK检出，五个桌面目标成功；Android品牌通道测试仍引用已移除的CoreMethod.getIsInit而加载失败，未执行测试/生成APK。修为coreInitialized后，还需将mock的null答复改为新版Uint8List JSON响应，并断言实际wireName为core.initialized及结果可解码，不能只换枚举后吞no_response。A/B生产define各4项、相关平台/协议94项通过；最后去掉冗余typed_data导入，分析无问题。全仓149处CoreMethod引用没有其他无效成员。五桌面8产物的清单大小与GitHub自动digest一致，符号macOS各8/8、Linux各18/18、Windows21/21；这是流水线证据，不代替设备验收。草稿保留的两个APK早于本轮，不能随草稿标题误称build37；bump因Android失败跳过，37已有桌面成品占用，下一批重新核号。未自动删草稿或重跑，见[本批回执](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/ci151-platform-check/result.json)。

### Actions #150 SDK认证（2026-11-10）

GitHub发行#150（run42686858157，53feef32，品牌B/build37）六个平台都在Checkout Xboard_sdk的clone阶段退出128，尚未进入应用编译。原助手按凭据隔离要求丢弃Git输出，不能仅凭128断言Token过期；同助手在维护机使用有效root凭据可检出211c6be，固定对象不存在不是当前证据支持的结论。新增手动xboard-ci SDK-only诊断使用CI实际Secret做仓库/commit API检查与真实检出，输出固定状态分类，不反射API正文或Git原始错误；默认模块CI行为保持。用户只授权一次轻量诊断，不能自动重跑发行矩阵；源代码修复需新构建输入，重跑#150仍使用旧53feef32。后续实际诊断与修复回执由Docs/STATUS维护。

后续诊断及授权同步后，#151六目标越过SDK检出，见[认证回执](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/ci150-sdk-access/initial-result.json)；保留以上原失败时点，不用后批成功改写#150。

build47/48交付与设备阶段：增量Git对象包必须包含提交的根tree（`ls-tree -r -t`仅列其后代），遗漏会在checkout报Could not read tree；补齐根tree后检出真实原提交，不以重建临时提交冒充原源码。Windows Java ProcessBuilder的`python -c`内联引号曾破坏安装驱动，改为base64源码解码执行，避免多层命令行重解释。Linux干净组合使用固定Python3.12.15解包；主机默认旧Python不支持extractall(filter=...)。这三项均为准备失败，不算产品缺陷。IP恢复测试需真实ProviderScope/XbIpCard调度监听；独立容器夹具的失败重试计数误差排除后，最终红17通过/1目标失败、绿32/32。build48设备稳定恢复/手动正控、账号清理及Sentry有独立证据，初轮额外IP查询仍未归因，详见[候选边界](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/windows-candidate-acceptance.md#build48验收与边界)。启动性能专项已由用户停止，不因此修改产品或继续采样。

剩余P1验证的准备失败：Core事件测试的受控Completer须在真实派发Zone创建，并同时排空真实微任务与FakeAsync帧；否则成功对照失败，不能算业务错误。Editor必须等待真实controller和保存按钮可用；真实SQLite单次写入后，若Provider在FakeAsync内销毁、数据库关闭在runAsync内等待，可卡在清理阶段。将销毁/关闭置于同一runAsync并加5秒超时后有效轮次完成。外层600秒超时曾杀掉flutter_check包装器，使pubspec两个build_assets=false未恢复；核对无遗留进程且恢复候选与来源副本逐字节相同后才重跑，不盲覆盖其他变更。再次误传字符串给testWidgets.skip导致三文件加载失败；修正为bool后默认3通过/5跳过，显式XB_VERIFY_UPSTREAM_P1为3通过/5失败，分析无问题。包装采集器把skip计入passed，正式摘要必须按testDone.skipped排除。用户决定上游问题等待上游修复，以上五个红色断言保留；[本批证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/remaining-p1-result.json)不代表成品或设备验收。

Prism语义补丁后经用户决定撤回：原版0.9.3同有该缺口，本轮保留固定上游，不为其fork。历史287绿测/84锚点不再描述当前全部状态，当前82锚点；三个语义期望用例默认明确skip、可用`XB_VERIFY_UPSTREAM_PRISM_SEMANTICS=true`显式复现。断言保留，不改成“缺动作也通过”，skip不计通过。回退准备中发现testWidgets.skip仅接受bool，原因改记测试名/注释，不把参数类型错误算成缺陷复现。当前结果见[处置记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/prism-upstream-decision.md)。

用户随后批准三项审计风险修复：回滚归属、旧setup载荷兼容和Prism语义动作。原6个红色断言已转绿，最终Dart287/287、Go协议22/22与相关6/6、4个JVM转交通过，84锚点/白名单/import/theme守卫通过；边界和来源见[修复验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/audit-risk-fixes.md)。新增测试首轮缺FunctionTag导入和错误const构造只是加载失败，修正后才计业务结果。Prism的源码dirty需保存固定基底可重放patch，不能把根gitlink未变当正式checkout已包含修复；当前尚未提交或出包。

最终覆盖审计后的风险验证只新增测试/探针。Profile真实notifier测试需订阅Profiles后再await自动释放的profilesStream.future；缺导入或provider提前dispose是准备失败，不能当作归属缺陷复现。语义handle要在测试体finally释放，不能等addTearDown越过框架不变量检查。Go缓存缺锁定依赖时尚未进入测试；同一授权节点补齐后核go.mod/go.sum未变。最终旧Android载荷、Profile迟到回滚、两处Prism语义tap共6个安全断言失败，6个对照通过，详见[风险验证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/audit-risk-validation.md)。这些是已复现未修复，不是构建/设备通过；采集器退出0不覆盖底层测试退出1。

golden后续处理：先完成37张三方像素论证，再统一固定字体/环境夹具，先批准35张，套餐HTML两张经原型确认和公共配色修复后另行获批。Flutter内建对比度检查不覆盖任意RichText，须另验实际span；移除扩展的四项负控全部在颜色门槛失败，源码恢复后最终golden目录加配色测试55/55、分析零问题。新增链接点击测试需命中文字字形，不能点击占满宽度的RichText中心后误报回调丢失。临时审阅脚本循环变量曾覆盖批次标签为`font-prepare-*`，已按内容/摘要核实并修正变量；不得仅据预期文件名推断证据缺失。批准、复跑及归档统一见[golden论证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/golden-adjudication.md)，没有触发正式CI或出包。

2026-11-09已复现缺口修复的最终回归：品牌3140例3103通过/37既有golden名称失败；存储184、SDK生命周期66、测速组合18项专项通过。SharedPreferences先以整表revision阻旧回包，新增权威键/无关键交错负控发现会丢整表刷新，改为逐键合并后通过；Token清理必须先确认新key未被权威记录引用，读取失败时保留而非盲删。取消保护后13项断言再次失败，已恢复源码并核验摘要。SDK不能把旧初始化失败的completer清理作用于新一轮；Riverpod容器存活使用捕获Ref.mounted，不使用内部disposed扩展。完整首轮的两个锚点失败是隔离副本缺sibling Docs输入，补齐并重跑后消除；Groovy驱动过长和Dart/Flutter分析参数差异另记准备问题。详见[修复证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/gap-fixes.md)，不宣称设备或发布通过。

2026-11-09后续缺口验证保留真实页面/provider/SDK调用，用受控I/O复现D04、G18、UB-GAP-22/27；没有修改生产实现，目标失败断言不是打包失败。五批86个用例中78通过、8个目标失败，另有ABI方法探针；逐项含义见[受控验证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/gap-validation.md)。夹具首次失败须分开：RichText未匹配导致前置断言失败、WidgetTester虚拟时间不能推进真实Stopwatch、测试遗漏ProfileRecoveryOwner导入导致0业务执行。修正测试夹具后才计业务证据；手动恢复对照只清节流计时，不清业务结果。不得覆写testNode后用离页测试代替生产链，也不得用“特征断言通过”宣称缺陷修复。

剩余52项验证的初轮准备错误另记：选择线路spinner仍在运行时pumpAndSettle不会稳定，改为有限帧检查返回门禁，再解除受控等待；新增D07/G01夹具的const工厂/构造参数错误属于加载失败，修正后只重跑相关文件。最终去重784例中778通过、4个既知离页失败及2个门面reload交错失败，47项Python检查通过；[逐项证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/remaining-validation.md)明确模拟平台、helper/协议夹具与原生设备的界限。不得因为Tools导航测试吞渲染异常而宣称全部原生页面已验。

### Windows build45原生制包与普通用户采集

2026-11-09品牌A Windows候选build45首轮实际制包在CMake配置失败：WebView插件缺NuGet，jni0.14.2 FindJNI缺JDK头文件与JVM；已有Jenkins JRE不等于完整客户端构建工具链。CMP0175只是并行出现的警告。保持产品源码，补齐固定工具、官方摘要/签名和任务级JAVA_HOME/PATH后从package阶段续跑；结果与安装/运行边界见[候选原生验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/windows-candidate-acceptance.md)。首轮退出255、没有候选包，不能依据此前flutter doctor/工具版本检查声明制包通过。

第二轮已通过NuGet签名、VC下载和FindJNI配置，进入编译后flutter_secure_storage_windows报C1083缺atlstr.h。VS C++桌面基础工作负载不保证已装ATL；应核对`Microsoft.VisualStudio.Component.VC.ATL`及对应MSVC的atlmfc/include，不通过删除include、替换插件或复制不匹配头文件绕过。补组件前后核实际VS版本，继续同批增量构建，保留前轮失败记录。

ATL安装器退出8006时本次日志为VSProcessesRunning，不是组件下载失败。失败Flutter构建可能留下/nodeReuse:true的MSBuild及PDB服务；须核PID+启动时间+父进程退出+路径归属，再通过已核对的进程句柄清理，不按MSBuild名称全杀。本批仅清理7个复用节点和1个PDB服务，续跑进程关闭MSBuild节点复用。安装路径使用vswhere原生反斜杠字符串；本地化JSON需正确处理代码页，或仅读取安装路径/版本属性。

第三轮编译/打包退出0仍被fallback门禁拒绝：ZIP只有exe和WebView2Loader两文件。首轮CMake在FindJNI失败前缓存了默认Program Files/FlClash安装前缀，未到设置bundle前缀的语句；续跑时INITIALIZED_TO_DEFAULT已为false，完整资源安装到了错误目录。依据CMakeCache和install_manifest确认后，仅对临时构建缓存使用`cmake -U CMAKE_INSTALL_PREFIX -S windows -B build/windows/x64`，核前缀回到目标exe目录，再重打包并保留资源/符号门禁。不能只验证打包器退出码或直接补拷文件掩盖错误；无效包与错误安装清单保留，不作为候选验收输入。

build45最终制包/21项符号通过后，普通用户默认安装目录的原生崩溃验收仍失败：未设置nativeDatabasePath，Sentry Native的相对`.sentry-native`不可写。相同安装包/用户仅换可写cwd后出现Crashpad和原生dump，服务端事件`c149ea71668749a0aae9fb926ba1dae8`确认异常0xE0450045、release45、sdk=sentry.native.flutter；它与受控地址解析探针是两项证据。品牌自有初始化显式用用户cache路径，62项相关回归通过，修正包使用build46保持release可区分。标记存在、Dart SDK启用、符号上传及SYSTEM下成功均不能替代普通用户原生采集验收。

输入为旧品牌5ad809b2与目标上游be847366的未提交合并工作树，保留SDK4837b823；不是正式发行包。实际摘要和逐功能结论见[升级核查](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/README.md)。

- 依赖准备首轮遗漏pub_get_retry必需的`--report`，codegen首轮因新兼容桥漏闭合括号失败；修正后远端重生并校验导回48份生成/锁文件。两次均是实现/准备错误，不作业务负控。
- 17处分析错误来自测试接口迁移：AppleOptions、CoreOptions与testDelay。修正接线后analyze-r2零错误零警告。UI矩阵64例最初在测试框架不变量检查前未还原平台override，改为测试体finally后65/65通过；断开无应答测试改void+TimeoutException，设置页用真实Prism宿主及品牌桥，保留业务断言。
- 完整品牌第二轮3050例中3013通过、37项golden失败。补齐历史相同SHA256的Noto CJK字体后，以同Flutter3.47.6对照冻结旧品牌；720个旧源码/资源/测试/锁文件一致，旧新37张失败PNG逐字节相同。没有更新Flutter3.44.0历史golden基线来消红，真实生产宿主/设备视觉仍待验。
- Linux权限夹具先因受限TMPDIR祖先/umask077使nobody读不到probe而失败。使用本次进程可遍历TMPDIR与umask022后，uid65534的两品牌22场景及14次恢复通过；不修改生产权限。Windows上传只包含首入口而遗漏race脚本、VC JSON时失败；补齐依赖后37基础+14竞争+8进程边界通过，没有安装VC或修改实际用户数据。
- 身份CLI默认依赖未准备的distributor package_config导致解析失败；受控复验显式使用候选已解析的客户端package_config后通过，不能称正式打包环境已验。WebKit测试须用`python3 -m unittest tool.test.linux_webview_identity_test`保留仓库导入根；直接脚本启动的ModuleNotFoundError不是WebKit业务失败。
- 远端源码传输并不等于Git索引同步。首次白名单把已存在但未索引的上游新增文件当成删除，报71项；核对后只在临时验证仓将102个已传输上游文件纳入索引，再对真实be847366运行，未登记0项；未通过扩大白名单掩盖差异。76锚点全命中，seam-imports/theme-entrypoints通过。Groovy大文件传输需分段拼接，不能放入单个超过65535的字符串常量。
- Windows偏好专项首次已完成锁定pub解析和SDK codegen、2630文件前后摘要一致，但测试资源打包因缺`core/Clash.Meta/component/ca/ca-certificates.crt`退出1，实际0例执行。关闭native build hooks并不关闭Flutter测试资产打包；只排除Core源码仍需传输pubspec声明的CA资产。补入文件须与锁定Core024245dc原字节核对，不取active中历史CA脏副本；这次准备失败不是偏好业务失败，也不是负控。复验结果见升级证据。
- 新Windows偏好故障夹具首轮40例中36例通过、4例失败。阶段观测证明真实占用已使生产rename返回拒绝，超时发生在PowerShell标准输入释放握手；改为就绪/释放文件信号并消费输出。文件级deny Delete未形成有效故障（写入成功），改为目录deny CreateFiles并独立预检实际创建失败，保留缓存与落盘断言。PowerShell中文诊断可能不是UTF-8，诊断流容忍不可解码字节，仍严格检查进程退出码；未通过忽略生产异常或放宽提交断言消红。锁定Core中的CA文件是空占位，满足单元测试资产声明不等于正式包CA准备已验收。

Windows最终四文件40/40通过、0跳过；将临时验证工作区的偏好实现替换为未修复上游be847366原文件后，新增6例全部准确失败于缓存返回rejected值，负控退出1。finally恢复候选原文件，2630项初始快照摘要保持一致，新增测试有独立摘要，诊断输出已移除；本机未改生产偏好代码。真实故障与正负控摘要见[Windows偏好专项](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.3/windows-preferences-result.json)。安全存储/Sentry业务测试仍为替身，不宣称系统插件或完整应用重启通过。

上述修复未触发正式出包；真实AppImage/setup/APK/DMG安装、原生VPN、Keychain和候选Sentry符号不由夹具通过替代。Windows SYSTEM测试不代表普通用户交互。

## 偏好提交失败候选夹带（2026-11-08）

原版v0.9.2/v0.9.3及修复前品牌适配器先改Map再排队写盘；失败返回false却保留候选，后续无关键写入会把失败变更一起保存。真实SharedPreferences门面和文件故障证明该行为，不能因原9例通过就认为已有失败恢复覆盖。

按用户授权仅修改lib/common/preferences_store.dart：完整操作串行、候选副本、写成功后提交缓存、列表输入/输出隔离；不改getAll为每次读盘，不改Token补偿或业务退出策略。相同新目标用例先在旧实现25例中20失败，再在新实现九文件188/188通过；去掉测试冗余import后最终13例业务组合复验，定向analyze无问题。系统安全存储和原生Sentry仍为受控替身；Windows原生、真实进程重启、全局门面reload竞态及后置核验未知状态不由此关闭。

首轮白名单检查报12份既有自有文档未登记，核对它们不在固定上游且已有文档治理授权后补机器路径，保持守卫规则；最终74锚点、真实上游白名单通过，移除新存储登记的负控准确失败。源码、测试、差异、原始失败与复验归档见[提交修复证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/preferences-store-recovery-20261106/README.md#提交语义修复与验收2026-11-08)。未提交、未出包，不用源码修复替代设备验收。

## Jenkins本地工作区快照准备（2026-11-08）

测试最新未提交工作区时，依赖准备调用prepare_native_build.py的prepare_android_names，把build_config.yaml中core_name/helper_name的相同值加了双引号；全源摘要守卫因此在测试前拒绝继续。保存准备后的文件和失败回执，核对只有这两处格式变化，恢复已校验快照原字节后仅继续测试，不重跑会再次改写的准备步骤。最终四文件89例通过，测试前后3503项文件内容/链接/可执行标记一致。不能为通过而直接忽略全部build_config差异，也不能将依赖准备成功视为源快照始终未变化。

同次传输曾因Groovy单字符串常量超过65535限制失败；改为小段编码在运行时拼接，写入后校验完整摘要。传输/准备失败均未进入业务测试，不作为故障行为负控。快照、准备回执和结果见[最新工作区实测](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/preferences-store-recovery-20261106/README.md#最新工作区复验2026-11-08)。

## Jenkins测试采集器时区缺失（2026-11-08）

在既有Ubuntu22.04隔离环境中，测试采集器调用Python ZoneInfo('Asia/Shanghai')抛ZoneInfoNotFoundError，尚未进入源码准备和Flutter测试。采集器改用当前北京时间明确UTC+8偏移，核对失败只留下空任务目录后重新执行；实际14例测试通过，生产源码和断言未改。经验：预编译Python及隔离工具环境不保证IANA时区数据库可用，采集器元数据失败不能当业务负控或业务失败；时间必须带明确时区，不能回退为未知本地时间。原始失败回执、真实测试和后续待验层级见[偏好存储实测](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/preferences-store-recovery-20261106/README.md)。

## Jenkins Gradle计时无报告（2026-11-08）

缓存优化验证中，真实离线Gradle9.8.0任务成功，但通过init脚本设置`gradle.startParameter.profile=true`没有生成HTML，报告断言失败。不能由参数赋值或解析器单测通过推断已启用采集，也不能将缺报告归因于应用编译失败。

修正在外部维护源`infra/jenkins/project-builds/gradle_timings.py`及`gradle_task_timings.gradle`：临时init只对指定项目注册共享BuildService，以OperationCompletionListener接收任务完成事件；导出任务路径、数字耗时和结果枚举，finally删除init。真实成功任务和故意失败任务分别保持0/1退出码并产生对应耗时；本机损坏报告负控确认不覆盖原始构建错误。13项本机回归通过，三个任务v2配置linter/逐字回读通过。未重新编译完整APK，品牌/平台发行验收仍待后续获准完整构建。详细实测与恢复索引见[缓存优化证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/jenkins-codegen-cache-20261108/README.md)。

## Jenkins Android #2内存压力（2026-11-08）

品牌A build44、源码d119c532e813、新transit-linux-android节点。依赖/codegen完成后，Gradle与两个Kotlin JVM各允许4GiB堆，agent仅11GiB高水位/12GiB硬上限；实测内存约11.2GiB、PSI full约97%，长时间回收但未发生OOM kill。日志无进展不能据此直接判断网络或编译死锁，CPU忙也不证明编译有效推进。

#2由维护者中止，Jenkins ABORTED后仍有本任务JVM残留；必须核对任务环境标识和进程启动身份，定向清理，不能按java名称全杀。清理后内存约0.5GiB。当前节点Gradle用户配置改为4 worker、非并行、Gradle堆3GiB、Kotlin堆1GiB，保持12GiB硬上限与冻结源码；#3正式重编约11分46秒完成，APK身份/原证书/AOT及Sentry7/7通过。该成功证明本次资源预算可完成构建，不承诺其他缓存/负载条件的峰值；两次缓存热度不同，不将耗时差当严格单变量性能试验。设备仍待验。

唯一批次结果、配置恢复材料与独立File modified提示边界见[本次试编证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/jenkins-brand-a-build44-20261107/README.md#首次试编内存压力与恢复)。该修正为远端环境配置，不增加客户端接缝，也不据此提高用户授权的内存限额。

## Actions #140：v0.9.2首次全平台构建

### 运行身份与结果

- [运行链接](https://github.com/wvjh3z/XFlClash/actions/runs/40758021423)，run ID `40758021423`，Actions序号140，产品构建号39，品牌A。
- 分支 `upgrade/flclash-v0.9.2`，源码 `7dbd91bbc92325a6e7ef20692cbc5460e4e29d9e`。源码固定的SDK为`0ae4732249fce585525e548236ec4124d31fb2f0`；共享CI默认Docs固定引用`e46558b5c27c1744f5fdabe6175d8545894ad8a1`，不混同本地未提交文档。
- Android、Linux ARM64、macOS AMD64/ARM64任务成功；Windows AMD64、Linux AMD64任务失败；编号回写任务skipped。这里只确认任务结论，不新增逐项Sentry验收声明。
- 下载日志与Linux失败诊断附件存于本机`maintenance/run140`，日志可能含环境信息，不把原始日志整体提交。时间按北京时间：失败日志对应2026-10-29。

### Windows：身份竞态测试中的共享冲突

[失败任务](https://github.com/wvjh3z/XFlClash/actions/runs/40758021423/job/123062823574)。先通过37项基础清理检查；随后竞态测试10项通过、2项失败，分别为`omofly identity`、`daishu identity`，错误均为`The process cannot access the file because it is being used by another process.`。未进入客户端编译，也不能误归为VC运行库版本/下载或安装器ISPP问题。

源码路径为`tool/test/windows_brand_data_cleanup_race_test.ps1::ReplacedIdentity`：先枚举文件ID、打开再关闭子句柄，再移动旧文件、创建同名替代文件，最后确认旧ID被拒绝。现有顶层日志只给案例与异常message，没有分阶段位置/调用栈/原生错误码；因此能确认共享访问冲突，却不能据此断言某一个File.Move/File.WriteAllText/读取调用、Defender或某个生产句柄就是根因。Windows文件共享冲突依据见[Microsoft文件打开规则](https://learn.microsoft.com/en-us/windows/win32/fileio/creating-and-opening-files)。

待实施方向：先补夹具阶段、原生错误码及句柄释放诊断；必要时仅对夹具布置阶段的已确认暂时共享冲突做有限等待，并确认实际替换完成、对象ID确实不同，再进入生产拒绝断言。保留“移除身份检查就必须失败”的负控；不得用吞IOException、跳过案例、延长所有超时或放宽生产删除规则让CI变绿。需要原生Windows正式同入口及干净临时目录复验。

**后续改动是否覆盖**：当前停止脚本已退役，但该失败来自保留的安全用户数据删除竞态测试，不是停止脚本。`windows_brand_data_cleanup_race_test.ps1`及生产`remove_brand_user_data.ps1`相对#140源码无差异；因此仍未修复。此前自有Windows主机通过不能证明GitHub Runner同一竞态稳定。

### Linux AMD64：Go模块下载失败与独立待核诊断

[失败任务](https://github.com/wvjh3z/XFlClash/actions/runs/40758021423/job/123062823530)。Package期间`github.com/metacubex/bbolt`固定版本ZIP经`proxy.golang.org`下载报`stream error: stream ID 181; INTERNAL_ERROR; received from peer`，随后Native Assets/build_hooks失败、打包命令退出255。日志中的Sentry Clang警告不是已证根因；本次也没有证据说明是Linux AMD64业务代码编译不兼容。

同段还出现`File modified during build. Build must be rerun.`。目前工作流日志与已有附件未提供足够信息定位具体变化文件/写入者；不能把该诊断静默归并为网络错误，也不能据此宣称盲重跑必定成功。

代码核对：GoBuilder的依赖解析/构建仍直接调用Go命令；已有Pub依赖有限重试不覆盖Go模块获取。当前GoBuilder及prepare_native_build相对#140无差异。后续Windows安装器整理、取消客户端更新SHA256以及AppImage启动恢复均不处理此构建期路径。

待实施方向：依照[Go模块下载机制](https://go.dev/ref/mod#go-mod-download)，在原生hook执行前为固定模块依赖补受控预下载及有总预算的网络错误重试，覆盖实际平台/标签所需依赖，不更新go.mod/go.sum或关闭校验来绕过失败。非网络错误、摘要冲突及配置错误须立即失败。另补hook完整命令/输入变化诊断以定位File modified；不得将Native Assets编译整体循环重跑视为依赖重试。预检需覆盖空模块缓存、首次下载失败后成功、持续网络失败耗尽预算、非网络错误不重试，并与正式入口接线对照。

### 可复用经验与验收状态

1. 先区分测试夹具失败、依赖网络失败、编译失败、符号/打包验收失败；按最早有效错误定位，不能只看最后一个退出码。
2. 同一任务同时有多种诊断时分别登记证据与未知，不能用一种常见原因解释全部。
3. 已有“网络重试”必须核对具体覆盖的工具和生产入口；Pub的重试不等于Go、Rust或原生hook已覆盖。
4. 竞态夹具要区分布置失败和安全断言失败；自有主机通过不等于干净Runner共享访问条件相同。
5. 修复经验包含未覆盖的边界，不因后续改了其他代码将原故障标为关闭。

以上为初次审计状态；后续修复及当前验收见下节，不能继续将其理解为当前未实施。


### #140后续修复与预检（2026-10-29，未提交）

**Windows已实施**：只修改测试夹具，不改生产安全删除逻辑。ReplacedIdentity的原文件创建/正常打开、改名、创建替代文件及读回有明确阶段诊断；只对原生错误32/33做最多40次、每次间隔50ms的布置重试，其他错误立即失败。确认子句柄已关闭、替代文件ID不同，再执行不重试的生产旧ID拒绝断言，且必须命中明确的身份变化异常。真实共享句柄的释放后成功、持续占用耗尽上限、非共享错误立即失败均进入正式Windows入口。不能断言已找到#140当时的占用进程；这修复已证的夹具缺少暂时冲突处理/阶段诊断问题，仍需同一GitHub环境复验。

**Go已实施**：新增自有prepare_go_dependencies，经prepare_native_build --prepare-go接入GitHub、桌面指定主机和Android协调器。运行`go mod download`下载当前go.mod明确require的固定模块（含indirect），不执行编译，不修改版本、不关闭生产摘要验证。复用已有子进程清理/脱敏输出/取消及总预算执行器：最多3次、单次300秒、总预算720秒；HTTP/2 INTERNAL_ERROR/REFUSED_STREAM及Go HTTP临时服务错误可重试，checksum/security、版本/配置、认证等永久错误优先阻断。保留go.mod/go.sum及本地替换模块的前后摘要，变化即失败；每次先覆盖旧成功报告，结果写build/dependency-retries/go.json。Go准备与Rust既有两条各600秒命令合并的CI步骤上限改为35分钟，避免外层20分钟提前截断已声明预算。

**预检中发现并纠正的方案问题**：最初`go mod download all`在真实清单上增加51行go.sum（含依赖测试图），被新摘要守卫拦截；最终改用无all的固定require集合，真实正式准备入口通过且模块输入不变。这是依赖准备方案的预检发现，不将它冒充#140文件变化的已证根因。经验：新增预下载必须检查源码清单是否被工具改写，不能在测试空项目通过后直接推到正式构建。

**文件变化诊断进展**：已只读核对构建机锁定hooks_runner 1.5.0源码。DependenciesHashFile.updateHashes会将截止时间之后修改的依赖记为hash=1，并返回路径；调用处输出File modified提示，但日志未附路径。当前#140附件没有其依赖hash记录，不能恢复当时的具体文件或写入者，也不能判定与Go下载必然同因。新增自有native_hook_diagnostics只读取这些缓存中的file_system/hash=1条目，输出脱敏路径、记录数和解析异常计数；不导出environment或完整hook输出。CI always阶段采集build/native-hook-diagnostics.json并随既有证据附件保留。缺文件、解析失败和零标记不能被解释为已经证明没有变化。未修改或绕过上游hooks_runner/GoBuilder缓存语义。

**验证**：Windows构建机PowerShell5.1的正式用户数据清理入口37项基础+14项竞态通过；三组退回旧行为/移除身份保护负控命中预期失败，恢复后通过。Windows和VDS均执行真实Go、隔离空模块缓存、回环模块代理先503后成功、中文/空格路径验证；不用公网假包或生产凭据，也不编译Go代码。VDS正式python tool/prepare_native_build.py --platform linux --prepare-go通过，固定输入未变。Python离线正负控覆盖网络耗尽、永久错误、输入变化、取消、旧报告恢复与hook诊断过滤；共享工作流预检218项通过（随后追加取消回归单项及相关套件通过）；actionlint/ShellCheck与github-actions-validator静态检查通过。证据maintenance/run140-fix及windows-uninstall-race-fix-20261029的本轮输出；受控网络故障不等于复现公网HTTP/2连接本身。

该预检阶段仅工作区修复、尚无提交/新运行；后续提交及正式复验以本页事件索引的当前结论为准。没有新增/调整客户端底座接缝或新依赖，改动位于自有tool、已有构建脚本/工作流及文档；实施前已告知范围。

### #140修复再次审核：仍需补齐的两项边界（2026-10-29）

本轮只审核及受控复现，未改产品/工具代码。Windows生产remove_brand_user_data无差异；FixtureIo仅处理布置中的32/33共享错误，真实旧ID拒绝断言独立且要求明确异常，未发现放宽安全保护。Go固定命令、三次/总预算、永久错误优先及取消清理仍在；GitHub/桌面/Android准备入口均已接线。

确认两项P2遗漏，不能以此前预检通过关闭：

- prepare_go_dependencies直接在真实core目录执行，结束后才检查摘要。受控runner将go.sum改写后返回0，报告正确为passed=false/inputs_changed，但文件仍保留改写内容。因此当前只保证发现改写后阻断，不保证“不会改写源码”；已有回归仅检查报告，没有断言源码字节保持。建议在隔离模块清单中准备依赖，限制影响外部输入的配置，不盲目回写/覆盖可能同时被维护者修改的源码；覆盖失败、取消和恢复后的字节不变。
- native_hook_diagnostics的os.walk缺少onerror，受控目录枚举PermissionError后报告collected=true、files_scanned=0、changed_inputs空、read_errors=0。未读到数据与没有变化无法区分。建议记录遍历异常并明确完整/部分/缺失采集状态，同时补目录不可读与正常空结果的对照，不把零标记当构建无变化证明。

复现位于maintenance/run140-review/check.py与results.json，均只用临时目录和受控边界，没有操作真实Go模块、安装数据或触发构建。两项待修，原#140具体占用者和变化文件仍待GitHub证据。已有正负控和成功准备结果保持其原验证范围，不由本轮发现倒推它们未执行。

## 跨版本排障入口

| 错误类别 | 已有经验 |
| --- | --- |
| 编码、换行、中文路径 | v0.8.93 E4/E5/E6；v0.9.1 #133/#137：必须覆盖原生窄代码页与正式入口 |
| 短真实时钟与子进程清理 | v0.8.93 T3；v0.9.1 #129/#138：就绪确认、受控时间、真实回收分别验证 |
| 依赖网络与缓存 | v0.8.93 E2；v0.9.1 #124/#126；v0.9.2 #140：按工具和阶段限定重试，不能整体循环编译 |
| 夹具和成品不一致 | v0.9.1 #120/#136：真实容器、真实插件、单/双架构及最终成品契约 |
| Windows安全清理竞态 | v0.9.2 #140：布置重试与安全拒绝断言分离，不为测试通过放宽生产保护 |

## v0.9.2 #140：隔离下载及诊断状态补修（2026-10-29，未提交）

此前“下载后检测到源文件改写”和“遍历失败却报告空成功”两项遗漏已在工作区修复。本节取代上方再次审核的待实施状态，仍不等于GitHub正式构建复验完成。

- Go仅复制已登记的core与Clash.Meta模块清单到源码目录外的临时目录，下载命令在副本执行；完成、失败、取消后清理副本，不把生成的go.sum写回源码。副本go.sum生成/变化单独报告，副本go.mod变化仍阻断，原始摘要做防御性核对，不回滚覆盖维护者的并发编辑。忽略持久GOENV/GOFLAGS重定向，禁用workspace/工具链自动切换；保留显式环境中的代理/校验配置，拒绝指向源码检出的缓存路径。以真实Go解析副本replace元数据，只接受登记的./Clash.Meta本地映射，未知/绝对/上跳本地替换拒绝，避免副本仍指向外部源码。
- hook诊断schema2：至少读到一个合法记录且无错误为complete（合法空file_system也是完整）；目录/记录不存在为missing；遍历、链接、读取或结构错误为partial。collected仅对complete为true；部分结果仍保留已读到的有效变化条目。记录明确错误类别，不记录原始异常/环境内容。os.walk接入onerror，缺失file_system和无效条目不再当正常空结果。
- 回归覆盖隔离副本被改写后的成功/失败/取消、原始字节不变、危险替换/缓存/参数重定向拒绝；诊断遍历拒绝、合法空记录、缺失、部分记录及失败后恢复。Windows和VDS均预检真实Go回环代理/空缓存/中文路径，VDS正式prepare_native_build --platform linux --prepare-go通过，未编译客户端。后续正式GitHub结果待用户授权，不补造#140的原始变化文件。

本次不调整客户端底座接缝。构建失败经验的唯一维护源已按用户要求迁入客户端docs/build-failures，v0.8.93与v0.9.1原文保留并增加上述后续事件索引；外部Docs仅保留兼容导航。后续每次失败/修复按底座版本及运行编号更新对应记录。

本轮最终验证：Windows专项13项通过（含真实Go、空缓存、中文路径、原始摘要缺失时仅在副本生成、真实摘要冲突不重试）；VDS同一真实Go夹具及正式原生准备入口通过。共享矩阵前223项通过，随后新增的隔离go.mod改写阻断专项及相关套件通过；文档检查18项回归与27范围链接检查通过。证据maintenance/run140-fix/windows-go-results.log、vds-go-results.json及run140-review/final_native.py。本轮无提交/构建，CI的远端固定Docs SHA未伪造更新，待提交授权后同步跨仓引用。

## v0.9.2 #140：隔离修复后的再次审核（2026-10-29）

本轮只复核及受控验证，没有改实现。确认原始模块文件仍与隔离副本分离，固定命令/本地替换门禁有效；文档完整历史、客户端AGENTS与构建入口导航链接检查通过。发现两项P2遗漏：

1. **晚到取消被写为成功**：prepare的SIGTERM处理器只置位cancelled，execute返回0后，在临时副本清理/最终快照阶段不再检查该位。受控夹具在真实TemporaryDirectory清理完成时发送SIGTERM，结果passed=true、stage=complete，源码字节不变。说明源文件保护成立，但取消结果不应被宣称全部正确。建议把取消判定覆盖到完成与报告阶段，记录取消并阻止后续原生准备，而不只由下载runner负责；补下载成功后、清理时取消的正负控。
2. **指定主机的报告留存/采集接线不完整**：package_desktop_local.sh先执行prepare_native_build --prepare-go，后flutter clean；build_android_local的普通新构建也在native-inputs之后clean。go.json位于build/dependency-retries，会被清理；两入口没有native_hook_diagnostics的失败收尾调用（当前仅GitHub always采集）。建议将清理顺序与准备顺序对齐，或将本批报告保存在不会被clean删除的批次目录，并在成功/失败/取消收尾采集hook诊断，保持主命令退出码不被覆盖。新增回归应验证正式调用顺序与报告留存，而不只搜索--prepare-go存在。

受控证据maintenance/run140-isolation-review/check.py、result.json；未调用Go下载、Flutter clean、客户端构建或真实安装，没有修改源码清单。成功/失败/下载阶段取消的前序测试结论保留，但不覆盖上述晚到取消窗口。两项待修；GitHub #140的具体原始文件变化仍没有新增现场证据。

## v0.9.2 #140：晚到取消与指定主机诊断收尾补修（2026-10-29，未提交）

本节补齐上一轮审核的两项遗漏。Go隔离目录清理后、生成完成结果前再次检查取消；报告发布期间收到信号时改写为cancelled并返回128+信号（SIGTERM为143），原始模块输入不回写。报告写入失败不会遮盖已发生的失败/取消。仍不重试整个客户端编译。

指定主机通过XFLCLASH_DIAGNOSTICS_DIR将Go报告直接写入本次运行的持久诊断目录：桌面为.local-build/desktop-diagnostics/run-*，Android为批次diagnostics；GitHub未设置时继续原build/dependency-retries/go.json和always附件。桌面在必备工具检查通过后、实际准备操作前注册共享EXIT/INT/TERM收尾，捕获原退出码再调用诊断，成功、失败、取消都会尝试采集；Python路径输出固定UTF-8/LF，避免Windows Bash命令替换留下CR或中文编码失败。Android在原finally调用同一诊断器，锁/steps报告/诊断收尾错误只记录警告，不覆盖原协调器结果（仍为既有0/1语义，不冒充子命令的退出码）。

诊断器在指定目录写native-hook-diagnostics.json及finalization.json，后者记录main_exit_code与诊断完整性；缺失/部分记录仍按既有schema2明确标记。采集/写报告失败不替换原构建退出状态。报告路径独立于build，flutter clean不会清除本批Go证据；旧运行使用独立目录，Android续跑仍按原批次规则管理。

回归覆盖：下载成功后临时目录清理、报告发布时的晚到取消；成功、失败及诊断器自身失败的退出码；真实桌面脚本通过准备→clean→失败收尾（构建命令是无害替身）、正常EXIT和真实TERM；Android完整协调器替身验证clean后报告存在、失败与诊断异常不更改结果。VDS最终49项通过；本机Android协调器31项通过、共享预检231项通过、工作流/ShellCheck通过。Windows原生Python/Git Bash最终49项运行，47项通过、2项POSIX专属Android进程替身按条件跳过；两项在VDS均通过。Windows实际执行了桌面正式脚本替身、EXIT/TERM和UTF-8/LF路径检查，不将VDS测试冒充Windows验收。没有调用Flutter构建、Go编译或安装器执行。

改动只涉及自有构建工具、既有桌面/Android入口及测试，无新增底座接缝或运行依赖。维护经验：报告留存必须跨实际clean步骤验证；取消保护必须覆盖到清理及报告阶段；诊断属于收尾信息，不得变成覆盖主错误的新失败源。

本轮证据：maintenance/run140-finalization/vds-results.log、windows-results-final.log。Windows首轮隔离副本漏带公开JSON契约，补齐后重跑；随后发现Git Bash未在SSH默认PATH导致桌面测试跳过，显式使用既有工具后再次运行，最终只剩两项已明确的POSIX专属跳过。未为通过测试修改生产安全边界或安装新工具链。诊断是收尾时现存hook缓存的观测，若失败发生在hook执行前，不应据此断言标记来自本轮。

## #141：Windows夹具文件占用与macOS符号传输失败

2026-10-29只读核对，源码3b6a5fbb、品牌A/build39。Windows两品牌identity夹具rename-original native32/40次失败，不能认为#140测试修复已被正式Runner验收；macOS AMD64符号上传transport_error，随后GitHub CreateArtifact五次超时，不能据旧草稿DMG宣布成功。四目标成功及成品兼容缺口见[本轮证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run141/README.md)。本轮只定位、归档和更新说明，尚未修复或重建。后续正负控应分别覆盖Windows真实共享访问/重命名阶段、上传网络错误与诊断留存，保持生产安全保护和原退出码。

### #141工作区修复与原版支持基线核对（未提交、未构建）

Windows夹具不再带着整条锚定目录句柄执行路径File.Move：记录旧child和parent身份，确认所有句柄关闭，替换文件后重开同一parent并核对volume/low/high一致，再检查新child与旧ID不同、执行原生产拒绝断言。保留40次布置重试边界、junction等保护，生产删除脚本字节未改。原生PowerShell5.1的37项基础与14项竞态通过；新增LegacyIdentityNegative省略expected，两品牌必须命中REPLACED_IDENTITY_ACCEPTED，不能把夹具布置失败算作安全负控成功。此修复消除夹具自己持有的目录句柄这一干扰，不声称已经确定#141的具体外部占用进程。

符号CLI仅明确transport_error/server_error最多3次尝试，等待2/5秒，共享原900秒总预算；认证、权限、输入、未知错误、429和单次超时不新增重试，最终仍需原有成功终态与逐ID确认。CI证据上传首次失败仅再传一次，使用同名overwrite避免半完成artifact冲突；取消不重试，第二次失败保持失败，不掩盖原制包/符号错误。新增回归进入既有测试入口，52项选定离线回归通过，VDS运行github-actions-validator原脚本lint-only通过。真实网络故障恢复和新GitHub构建待验，未宣称#141历史运行恢复成功。

用户最终要求系统版本跟随原版0.9.2，因此未修改macOS12工程/Podfile或Linux依赖/Runner。原版官方ARM64 DMG亦含三个minOS13文件；本项目不自行提高支持下限。证据、当前边界及后续设备要求见[修复验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run141-fix/README.md)。

#143正式复验：2026-10-29，源码a3152f5b、品牌A/build40，Windows及macOS AMD64正式入口、出包与符号处理成功；全部六目标成功，证据留存及10个草稿资产核对通过。此结果提供新批次正式复验，不改写#141失败，不代替两品牌设备验收，详见[本批证据](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/run143/README.md)。

## v0.9.2：隔离 Widget 预检的包图与着色器（2026-10-29）

出口IP定向回归首次仅复制package_config.json，Flutter在加载测试前因缺package_graph.json退出；改为在隔离副本对SDK/client执行缓存离线pub get。随后`--no-test-assets`下首个Android水波纹加载material_ui/ink_sparkle.frag失败，84项通过、1项为资源异常；IP时序测试不验水波纹，使用NoSplash测试主题，生产主题不改。需要验证字体/着色器/金图的任务应准备真实测试资产，不能套用此省略选项。测试副本按CI机制关闭setup/rust_api的build_assets，不能把该副本用于制包。静态检查使用Flutter analyze入口；Dart CLI不接受`--no-fatal-infos`，不得把命令用法错误当作源码分析结果。最终预检证据与未出包边界见当前Docs/STATUS。


## v0.9.2订阅恢复预检：Windows占用错误码（2026-11-01）

这是修复预检失败经验，不是新增Actions构建失败。Dart3.13.5真实Windows占用文件的rename可返回5，初版仅重试32/33的正控不能恢复；先排除只读/目录后纳入5有限重试，持续占用仍停止并保留旧文件。不能把旧File.copy的183当成单一占用证据。两品牌共享实现的原生正负控与VDS结果见[正式预检记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/subscription-recovery-fix-20261101/README.md)，仓库入口为[windows_profile_file_write_test.ps1](../../tool/test/windows_profile_file_write_test.ps1)。无构建/发布复验，不替代用户Windows10现场和Android真机验收。

同日复核发现只包rename的重试漏掉FileShare.None独占读取锁，原生两品牌参数均读取失败32且等待0次。补修后首次读取及目标复查/rename共享三次重试预算，永久只读仍立即拒绝；22组Windows原生与133项VDS回归通过。旧失败对照和最新结果均保留在上述证据记录，不以允许读取的句柄测试替代独占读取负控。

恢复标记隔离预检补充：初版在Object?经Map检查后将变量捕获到any回调，Dart未保留该处类型收窄，VDS/Windows两入口均编译拒绝。改为在已收窄作用域取出字段值，再在回调校验值类型；不通过强制动态访问放宽schema/身份检查。复验与归档见订阅恢复记录的后续标记隔离章节。此为未发布修正的测试编译失败，不是GitHub构建失败。

权限专项预检补充：真实nobody负控揭示Dart文件删除也可将受限查询表现为ENOENT，不能只按错误码忽略；增加独立存在性确认。Windows ACL夹具恢复旧FileSecurity对象可能不写回未标记变更的Access段，需显式重建/设置Access段并验证恢复。对应拒绝与恢复证据在订阅恢复记录“路径查询与删除缺失确认补修”，不通过改全局权限或safe.directory绕过。

Windows测试控制器长时间无返回时，先检查是否已创建本批隔离目录及是否有Dart进程，区分启动前传输和用例执行。此次大JSON夹具传输阶段未进入测试，改压缩文件传输后沿原入口复验；不要一再增加产品或用例超时来掩盖控制器问题，底层传输原因未定则保留该边界。

暂存清理专项：不能用“整个目录权限被拒绝”的负控替代部分删除失败。递归清理可能先删owner.json再在previous.yaml占用处失败；应让本次和历史清理共用明文→标记→空目录的非递归顺序，并用真实publish/commit＋备份句柄占用＋释放后重入验证。归属标记保证持续到明文已删；最后只剩空目录的删除失败单独记录。证据见订阅恢复记录“本次与历史恢复的统一有序清理”。

### 双端商店与交易回归

2026-11-22 在 vds-linux-android 独立工作区 `.shop-validation-20261122-161810` 验证客户端 `39d8c95b` 的未提交候选和同批 SDK。1,963 个文件核对哈希；SDK、客户端依赖和完整 codegen 均成功。首轮 `flutter analyze --no-pub lib` 两处编译错误：`ResetTrafficPage` 将确定为领域错误的字段声明为 `Object?`；确认订单能力检查后仍通过 `XboardService` 静态类型调用 `confirmOrder`。定向 `flutter_check.py --no-pub` 首轮 234 通过、12 失败（包含文件加载失败，不能解释成 12 个业务缺陷）；提现矩阵夹具漏传品牌，节点用 Tooltip 查找器代替显式定义的可访问动作。改为领域错误类型、在能力检查后显式转型、传入当前品牌并检查带组名的语义操作；保留旧服务不支持时拒绝写入和双品牌分别执行。编译与运行失败不能由源码扫描或原型验证替代。首轮日志和精确输入清单在同名维护任务目录，后续结果按实际运行补记。

第二轮无编译错误，1080 通过、16 失败；其中 12 个导航用例因全局 ErrorWidget.builder 在框架检查之后才还原。另有 SemanticsHandle 释放时序、已定义语义改用对应查找器、不同 Navigator 共享节流时间戳的问题。测试在 finally 还原测试状态，导航节流改为按 Navigator 隔离。第三轮同一批 25 文件共 1096 项全部通过。分析默认退出 1，剩余 6 条 info 的对应源码在 HEAD 已存在。只比较三份 golden 测试文件，2 项通过、13 张均实际进入像素比较后不一致；未覆盖基线。机器摘要见 [Docs 验收记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/shop-validation-20261122/result.json)，第四轮仅纳入用户逐图批准的 10 张后重比：12 通过、3 张暂缓仍失败（节点游客、套餐 HTML 浅／深），无正式包或真机验收。

后续用户指定第 6、46 屏为设计依据，并纠正第 53 屏须取真实首页重置弹窗。旧重置 fixture 直接构造页，不能证明入口；改为点击真实首页通知、比对整个窗口并取消。结算修复卡内折扣大字号行高、短说明与完整富文本分工、小字对比度；浅深及游客节点使用实际 Flutter 候选。按对应四张重新校准后相关测试 255/255。结果见 Docs 同批 `prototype-aligned.json`，未重跑全平台或出包。

2026-11-23 · v0.9.3 客户端双端样式复验：商店拆出周期配色后，标题聚焦态残留对局部 `scheme` 的引用，授权主机编译 `shop_tab_test.dart` 报未定义。改用当前 `theme.colorScheme.primary`；同一 Flutter 测试入口在最终候选 10 文件 764/764 通过。另由截图发现短目录被居中，目录填满可用区域后增加双端顶部间距回归，重新渲染两张候选截图核对。仅 Flutter 测试引擎，不代表平台出包或真机验收。

2026-11-23 · A56→当前工作区复核（未修复）：授权主机运行 `python3 tool/flutter_check.py --no-pub --plain-name 订单列表页 test/xboard/golden/pages_golden_test.dart`，第192行按 `OutlinedButton` 查找「继续支付」为0，实际控件为 `FilledButton`，未进入图片比较。另以当前 `a11y_golden_test.dart` 原字节在同目录隔离复跑（四张基线摘要与当前仓一致），4通过、4像素失败：套餐浅/深 99.87%/40.55%，支付浅/深 99.54%/5.08%。根因中已明确按钮断言过时；像素原因未逐图裁定，不能由功能用例通过替代，也不得直接覆盖基线。修复后须分别复跑两入口。

续验：订单列表改按实心按钮检查后，真正进入图片比较，旧图仍保留重复历史图标与行内文字按钮（36.31%差异）。用同套固定环境逐图复核四张浅深套餐／支付图及订单列表图：套餐资料上移、提交在优惠码上方、订单金额已还原余额且不重复扣减、列表按钮层级符合既定设计。仅采纳这五张实际候选图，不批量生成；按原入口复跑全部通过，详见 [逐图对照与验证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/shop-validation-20261122/client-parity-1123/README.md)。新增商店禁续测试首次未识别 `XbEmojiText`，改定位实际富文本标签再检查祖先按钮 disabled；非通过跳过断言修复。

2026-11-23 · 交易弹窗验收：新增“替换已有待付”分支测试时，确认框下的结算页仍显示有意保留的提交中转圈，`pumpAndSettle` 不会收敛。改为推进弹窗入场帧并断言真实两行内容、取消无写入；弹窗关闭后仍等待 settle。SDK 隔离目录初次缺少既有 panel 测试文件，并非接口失败；同步同版夹具及 helper 后复跑。最终 SDK 两文件 48/48，Flutter 五文件 188/188；不代表安装包验收。

2026-11-23 · 会话订单列表专项：初次并行执行早于完整 codegen 结束，旧 Freezed 构造仍要求非空状态与周期，导致测试编译失败。待完整生成成功再同步对应产物并复跑。登录过期用例另硬编码商店加入前的“我的”索引 2；保留返回游客页与登录入口的行为断言，按现布局改为 3。最终七文件 157/157、订单列表 golden 1/1，图片未改，未打包。

2026-11-23 · SDK HTTP 终态日志回归：损坏 JSON 的 HTTP 400 同时走解析 warning 和最终请求 warning，受控用例期望一次、实得两次。请求层负责记录终态时不再额外记录错误响应的解析 warning；正常响应及直接 Dio 消费者保留原诊断。SDK 日志、支付与面板契约 98/98；不代表原生出包验收。

2026-11-23 · ca2a1824 远端干净验收不放行（未打包）：CI 固定 Docs 白名单缺 4 项；发布预检 5 个桌面场景复现同一缺失 Info.plist 夹具，临时补足后对应测试通过。客户端全量 3458 通过、66 失败、6 跳过，24 张截图差异尚待逐图核查，没有更新基线。各套件范围、对照与材料见[干净验收报告](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/clean-ca2a1824-20261123/README.md)，尚未修复或复验放行。

后续修订：Docs 机器登记已独立提交 `75995a3` 并验证 86/86、无未登记文件；发布测试夹具补最小合法 Info.plist 后正式共享预检 263/263。35 项主题失败由旧浅色常量导致，换为业务已批准值后该文件 68/68。复核 24 张图时发现桌面“我的”需等待动画完成再断言夹具用量，不能从正在过渡的帧更新基线。逐组处置见 [Docs 修订说明](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/clean-ca2a1824-20261123/remediation.md)；其余截图及编辑器 native 环境不由专项通过自动关闭。

编辑器夹具后续：按同一提交和锁文件生成 Rust FFI 测试库后，仅复制到 Flutter `build/native_assets/linux` 不足以供关闭 native hook 的测试持续加载；在独立 Cargo target 保留文件，并在测试进程设置 `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR`。实际单次保存 SQLite 1 行、1通过／2项既有诊断跳过。已在模块 CI 本地候选接入独立准备，不启用 App 打包。

24 项原型对齐后的候选：真实外壳夹具挂载时会安装全局 `ErrorWidget.builder`，应在同一挂载调用的 finally 还原，不能把首次触发的测试结束时断言误判为图片差异。更新弹窗按已选原型调整视觉不代表改变 D11 返回策略；保留初始和失败态返回的既有回归。修复这两处后 3523/0/8（通过/失败/跳过），发布预检 263/263；没有安装包结果。详见 [候选图和测试摘要](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/clean-ca2a1824-20261123/remediation.md)。

### v0.9.3：移动弹窗截图夹具与最终源码复验

2026-11-23 七组弹窗修订的临时截图夹具曾把字体 import 注入在 `library;` 前，测试文件编译失败；改为合法指令顺序后重新打开退出登录和佣金划转并截图。最后一次样式缩进整理还误将同一行外层 `Expanded(` 复制到更新按钮命名参数前，分析器报告缺参和不匹配括号；移除多余前缀后以实际工作区文件重跑。负控为上述编译／静态分析错误，正控为授权机最终 `flutter analyze --no-pub lib/xboard` 无问题、相关 262 项通过及九张状态图。未触发 APK 构建或发布，证据见[移动弹窗验收记录](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/mobile-dialog-parity-20261123/README.md)。

第二轮将公告确认按钮从 52dp 收至 50dp 后，底部弹层整体位置随高度改变，旧亮／暗截图分别有 6.81%／5.07% 像素差异。隔离测试机仅回置该高度为 52dp，原四项公告测试全部恢复通过；再恢复 50dp 候选、采用对应 Flutter 实际渲染，相关 207 项全通过。此负正控针对截图差异，不代表 Android 真机或发布验收。

第三轮移动原型修订：全量测试首个候选出现 10 个预期像素差异和 24 个同根断言失败。十图分别是订单紧凑卡、套餐标题、节点空态和游客协议入口，比对新旧图与差异区域后更新。重置弹窗夹具固定为七天一小时：应仍显示整天数七天，但首页不能提前显示到期卡；改正断言，保留等于七天和超出七天的独立边界测试。最终同一工作区全量 3541 通过、8 跳过，无失败。守卫显式使用当前固定 Docs 的 anchors/patches（86/86、未登记 0），不要使用旧隔离目录默认副本。此为受控验收，未生成 APK。

Flash 复核修订：我的页比例精度／游客样式、订单券额明细、强制更新提示样式变化导致七份旧截图不符；逐一对照差异区域和修后渲染后采纳候选。全量快照 3546 通过、8 跳过。截图另发现禁用过渡首帧白字与窄屏验证码省略，显式指定禁用文字颜色并对窄屏输入／发送分行；最终相关 140 项和渲染 17 项通过，非 APK 真机验收。

移动修订跟进：`e3f61677` 全量 3565 通过、8 失败、8 跳过；其中 7 项是连接球边缘和公告文本呈现引起的截图基线差异（两张更新截图变化也在底层首页），逐张检查差异范围后更新。剩余一项在测试夹具 `addAll` 时因 Map 泛型不匹配而中断，尚未执行订单解析；改用 `Map<String, Object?>` 让缺省、零、合法及非法返还金额都走到断言。授权机针对本批跑 56 项回归、另 17 项实际渲染，均通过；无产品逻辑改动。

移动节点刷新与首页测速修订：较早工作区回归 3568 通过、22 失败、8 跳过。其中九份既有截图的差异定位于未连接光晕或新测得的延迟值（含更新弹窗背后的首页），逐区比对后更新基线。其余 13 项经堆栈查到服务替换测试改变了 Riverpod override 数量、桌面布局测试误调真实 IPC，以及首页测试没有推进延迟写回的批处理窗口。修订使用同一容器替换服务、受控 Core 和有界推进，保留拒绝、迟到结果和重连测量次数的断言；修掉分析器提示后，最终源码 analyze lib 无问题、此前受影响的五文件 86 项全过。未以替身验证真实 VPN 或实际设备功耗。

切网页面恢复批次：中间快照 3557 通过、60 失败、8 跳过；旧断言将并发重试按多笔 GET 计数，另有首页夹具未区分公告失败与成功空列表、连接类型标签与真实可达被混用。以单飞、同一账号/服务、离页后旧值失效和断网后恢复只读为新的正负控，不用重写健康状态截图掩盖夹具错误。随后快照分析无问题，3630 通过、1 失败、8 跳过；剩余邮箱后缀测试等待与 fail-open 契约不符，读取在测试容器释放时报错。最终版本用独立失败状态区分异常与合法空白名单，并检查可信恢复后恰好再读一次。以该版本复验回执为准，不能把中间快照与资金专项合并计数。

订单与商店双端同步（v0.9.3，2026-11-24，工作区）：支付专项此前 66 通过、4 失败。自动查单确认终态缺少反馈；另有手动检查完成后未绘制提示帧、用 RichText 查找器强转 Text 的夹具错误。修订后支付专项不再失败；同组确认下单延时两项另行复现：在异步 SDK 模拟回调中调用 widget test 的 guarded expect 导致提前失败返回，并非创建订单只需 100ms。改用同步作用域／阶段检查后保留原读写数与受控耗时断言，空快照及换单两项通过。商店首页定位测试另证实目录晚到时意图被提前消耗，修到目录成功到达才消费，Android 受控首页续费定位通过。此记录不代表正式包、生产交易或全量回归已通过。

同批全量负控：3659 通过、8 跳过、17 失败。浅色订单完成标签在真实背景的对比度为 4.13:1，调深仅限浅色成功文字后达到 Flutter 4.5:1 门槛；另三项更新检测的首个用例把 Future 闸门建在 fakeAsync 区却在 real runAsync 等待，后继出现重入报错，改为在实际异步区创建闸门并限制等待时间。节点夹具等待异步回调绘制后才读取恢复的延迟值。上述四项行为和亮暗订单对比度专项已通过。13 份实际渲染按订单详情／套餐说明／节点操作／账号同步／订单列表逐张对照后定向更新，不批量重录其他基线；最终同快照 `flutter analyze lib` 无问题，全量 3676 通过、0 失败、8 跳过；未重新打包。

结算四项补差：旧套餐页四张截图分别在周期卡及其后继区域产生 4.35% 至 25.43% 差异；完整介绍所在区域不变。逐图核对两列等宽、居中价格与右上节省角标后定向更新，授权机两组 golden 入口重新通过。长券码收缩高度对照须在相同焦点下测量，避免聚焦描边变化引入 2dp 假差异。未触发打包。

结算三列轻描边验收：1.5 倍字号出现选中与未选卡高度差 1dp（两侧描边分别为 1.5/1dp）。统一描边宽度，以颜色表达选中，六卡等宽等高断言通过。四张截图差异只从周期卡开始，核对三列、金额居中、压线折扣及下方上移后定向更新；相关 117 项与截图／无障碍 12 项通过，未出包。

账户页官网入口：新增末行后，游客、已登录和账号刷新失败三张旧基线分别出现约 15.7% 差异，核对区域限于新增行与后续分组下移；游客订单仍置灰，官网正常。仅采纳对应三张受控渲染；此回归不代替与生产官网联调。

### Release Package #177：Android 品牌图标目标目录与 Windows ARM64 VC 运行库

品牌 B build 43，源码 `5a06b3a3`，[失败运行](https://github.com/wvjh3z/XFlClash/actions/runs/45694668616)。Android 失败在真实 `prepare_flavor.dart --android-identity` 夹具：源品牌图标已创建，隔离目录缺少 `assets/images`，复制失败。工具改为先建目标父目录，测试分别提供 A/B 不同内容，核对每次选中品牌的最终 PNG 字节。授权 Linux/Android 机复跑 #177 原失败方法 `AndroidIdentityGradleTests.test_real_prepare_cli_and_actual_gradle_identity_and_flavor_dsl`，真实 Dart CLI 和 Gradle DSL 验证通过（86 秒）。

Windows ARM64 在安装器 ISPP 预处理时触发 compiler family 守卫。该任务 `toolchain-versions.json` 记录 `windows-11-arm` 镜像 `20261115.219.1`、MSVC `19.52.37029.0`，原策略只接受 `19.51`。固定微软发布的 `14.52.37029.0` redistributable（固定下载 URL、字节数、SHA-256）；ARM64 门槛改为该版本和实测编译器系列，x64 的最低版本与允许编译器系列不变。Windows PowerShell 40 项正负控通过（含错误架构与未审核编译器拒绝），Windows 原生 DownloadOnly 校验通过（固定大小、摘要、微软 Authenticode 签名和文件版本）；Python 18 项安装器契约通过。未用 x64 主机代替 GitHub ARM64 正式出包，未放宽 DLL/AOT 架构与 ARM64X 字节指纹守卫。macOS ARM64 在本批仅显示取消，没有已证实的代码故障。需新源码上的正式 workflow 复验，重跑原 #177 不会取得这些修订。

### Release Package #180 / #181：两品牌 Windows ARM64 最终 PE 校验拒绝相同 CRT

源码 `7e72e9e6`。[品牌 B build 43](https://github.com/wvjh3z/XFlClash/actions/runs/45717612348/job/139568093047) 与[品牌 A build 55](https://github.com/wvjh3z/XFlClash/actions/runs/45717645249/job/139568229662) 均在 `Verify final Windows PE architectures` 拒绝 `vcruntime140_1.dll`，machine `0x8664`、SHA-256 `8aff83cdb6989d2ab849429c9b08d9af0623d7c403149a7d4393ac559a4d741e`。两批 Android 及其他五个桌面目标通过，编号回写跳过。当前例外只接受此前已验证的微软 ARM64X DLL 精确指纹；PE 头和新摘要不足以判定此文件是 ARM64X 或误打包的纯 x64。待取得同摘要样本核验签名、ARM64X 信息和来源，再决定更新精确指纹或修正运行库复制来源；未修复、未重跑。

**#180/#181 同摘要样本复核**：从与 `tool/windows/vc_runtime.json` 固定 SHA-256 一致的微软 `VC_redist.x64.exe` 解包，分别取 ARM64 与 AMD64 载荷的 `vcruntime140_1.dll`。ARM64 文件 SHA-256 与两次作业打印的 `8aff83cd…4d741e` 完全一致；Windows `Get-AuthenticodeSignature` 状态 Valid、签名 Microsoft Corporation、文件版本 14.52.37029.0。微软 `dumpbin /headers /loadconfig` 给出 `8664 machine (x64) (ARM64X)` 以及 ARM64X dispatch、redirection metadata 和 x64 code ranges。AMD64 对照文件同版本、摘要 `a14b4a42a2c6df04d6d53a8340816023d953406f7f3d94996c7cab30c414ff63`，只显示 `8664 machine (x64)`。确认此处是已验证新版本 ARM64X 被旧精确指纹守卫拒绝。应用目录由 `windows/CMakeLists.txt` 安装 CMake `InstallRequiredSystemLibraries` 文件列表，区别于 ISPP 内嵌 prerequisite 安装器；同摘要证明文件内容，不证明 runner 当时复制的绝对路径。尚未更新守卫、重跑或在 ARM64 设备安装。

随后以 Windows 原生签名/格式验证替换应用目录 ARM64X CRT 固定摘要白名单：仅 ARM64 包根目录指定 CRT、AMD64 PE 头触发，检查有效微软签名、原始文件名、dumpbin ARM64X 标志和非零重定向元数据；缺工具或验证失败不放行。14.52 两份官方 DLL 实测 ARM64X 通过、普通 x64 拒绝，Python 架构专项 5 项通过。报告中的摘要仅用于诊断，不作为此 DLL 准入条件。待新提交正式 ARM64 构建验证。

### #182 / #183：同源码 Windows ARM64 发布上下文测试超时

`cd0af1c9` 的[品牌 A #182](https://github.com/wvjh3z/XFlClash/actions/runs/45726809515)全平台成功；[品牌 B #183 Windows ARM64](https://github.com/wvjh3z/XFlClash/actions/runs/45726835611/job/139599258045) 在 `Check brand resource checkout` 的 91 项测试中有一项超过 30 秒：`prepare_release_context_test.dart` 的 `real CLI parses YAML quotes/comments and preserves source counter`。随后 teardown 删除子进程工作目录报 Windows errno 32。该用例在两品牌作业均使用自建 brand_b fixture，连续调用真实 Dart CLI；#182 对应用例通过。不是 YAML 断言不匹配，也未到包内 CRT 验证。实际哪次子进程耗时及主机负载未确认；尚无本轮修复或 #183 重跑结果。

#183 针对性修订：仅四次顺序调用真实 Dart CLI 的集成用例设 5 分钟总预算，每次调用限 60 秒并记录目标和耗时；超时终止子进程并等待退出与输出管道关闭后再清理工作目录，不自动重试或吞掉失败。受控挂起进程（2 秒预算）在 Windows AMD64 构建机约 2.09 秒超时并成功删除夹具，原 CLI 与其余专项共 5 项通过（复用本机已有 package config 执行；`dart run test` 的外层控制请求曾超时，未作为通过证据）。授权 Linux 主机以 CI 同组四文件验证 92 项通过。此验证不等于 GitHub Windows ARM64 runner 已验收，需从包含修订的新提交复验。

### #188/#189：对 #177、#180/#181 和 #183 的正式构建复验

两个品牌分别来自同一源 `c91b4834`。Android 品牌标识步骤与 Windows ARM64 安装器流程均已通过。直接核对 [A57 Windows ARM64 日志](https://github.com/wvjh3z/XFlClash/actions/runs/45914705232/job/140231400439) 和 [B44 Windows ARM64 日志](https://github.com/wvjh3z/XFlClash/actions/runs/45914729105/job/140231410380)：两批 `Check brand resource checkout` 和 `Verify final Windows PE architectures` 均成功。#183 出问题的四次 CLI 调用分别耗时 A 4603/4113/3972/3983 ms、B 4575/3870/3986/3938 ms；挂起负控分别在 2030/2032 ms 超时，两轮均完成清理和后续校验。两批 `sentry-symbol-evidence-…-windows-arm64` 归档内 `windows-architecture.json` 对 `vcruntime140_1.dll` 都报告 `0x8664`、`verified-microsoft-arm64x-crt` 及与 #180/#181 相同的摘要。至此上述故障的正式构建复验已通过，前文“待复验”为修订当时状态，不证明真机安装、系统加载或长期稳定性。

中间批次：[B44 #186](https://github.com/wvjh3z/XFlClash/actions/runs/45831605052) 整体 failure，macOS ARM64 作业 cancelled（其余六个平台成功）；[#187](https://github.com/wvjh3z/XFlClash/actions/runs/45912623544) 为 cancelled。仅据这些状态不推定代码错误、取消人或 runner 容量原因。
