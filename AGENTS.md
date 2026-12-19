# XFlclash 协作说明

任务收尾按[统一验收标准](https://github.com/wvjh3z/XFlClash/blob/main/docs/maintainers/ACCEPTANCE.md)及[材料归档规则](https://github.com/wvjh3z/XFlClash/blob/main/docs/maintainers/MATERIALS.md)检查；正式交接不得依赖被忽略的临时文件，清理先核对其他任务使用情况。

XFlclash 是 FlClash fork，形态 A 商业客户端在 `lib/xboard/` 中维护；底座继续承担内核、VPN、代理、Profile 和平台集成。

## 开始工作

先读[跨 AI 维护入口](docs/README.md)和[零上下文接手](docs/maintainers/HANDOVER.md)。这些资料适用于人工及所有 AI 提供商；文档合格以支持授权任务实际完成为准，不以篇幅或链接检查通过代替。

先核对 [硬规则索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#硬规则索引)，再按任务查 [当前架构](https://github.com/wvjh3z/proxy-suite-docs/blob/main/ARCHITECTURE.md) 与 [契约](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONTRACTS.md) 的相关章节；不要求通读。环境、生成、测试、构建和同步流程见 [DEVELOPMENT](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md)，基线和未关闭问题见 [STATUS](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md)。

当前 Docs 仓库 `wvjh3z/proxy-suite-docs` 和 SDK 仓库 `wvjh3z/Xboard_sdk` 为私有仓库，需要 GitHub 授权；未授权时可能显示 404。本地将 Docs checkout 为 `../Docs`、SDK checkout 为 `../Xboard_sdk`，保留工具和 path 依赖所需的平级布局。当前维护 main，底座为 FlClash v0.9.5；upgrade/flclash-v0.9.5 及更早升级分支保留历史，实际交付和未验范围以 sibling Docs/STATUS 为准；不沿用旧版构建命令推断新发行链已就绪。

当前 DEVELOPMENT 已承接执行细节，不需要读取旧 AGENTS 快照或旧 spec；不要沿用旧 IPC、Manager 或 Flutter 固定值。

升级前先按[三原则升级流程](docs/maintainers/UPGRADING.md#逐项登记与漏项检查)冻结旧品牌并生成清单。适配中对照[品牌行为基线](docs/maintainers/UPGRADE_BASELINE.md)，覆盖未改动但受底座影响的调用。合并前核对新旧两份基线及逐项证据，构建通过不能代替。日常业务变更按[文档闭环](docs/maintainers/WORKFLOWS.md#功能变更的文档闭环)同步基线。

## 改动边界

- 可修改代码包括本客户端、SDK 和 Xboard 插件；Xboard 主程序保持只读。协议兼容在 SDK 处理，服务端扩展通过插件实现，不修改主程序 Controller、Service、路由或插件加载框架。
- Xboard 新业务放 `lib/xboard/`；Tab 对底座的复用通过 `shell/adapters/`，不在页面复制底座内核逻辑。
- 面板协议、HTTP 和 Token 适配优先修 SDK，客户端用 XboardService 与 XbResult。
- 既有 FlClash 文件改动按 [PATCHES](https://github.com/wvjh3z/proxy-suite-docs/blob/main/PATCHES.md) 实际授权登记，维护 [anchors](https://github.com/wvjh3z/proxy-suite-docs/blob/main/FLCLASH_ANCHORS.md)。不从历史“11 处”数字推断白名单。
- 新接缝/依赖先核对当前任务授权；尚未授权时说明必要性后取得决策。
- 生成物不手改。真实 flavor、AES、签名和 Token 不回显或提交，既有证书策略见 SECURITY.md。

## 本机构建约定

用户明确要求在新 OpenChamber 开发机上构建 XFlclash 时，使用 `/home/openchamber/builds/XFlclash/` 作为本项目构建根目录。构建命令、依赖和工具链版本以本项目仓库为准；源码、构建脚本和锁文件继续在仓库中维护。本约定不自动触发构建，也不改变 Jenkins 的工作目录或清理策略。

### 构建时

- 每次构建分配唯一的运行编号，重试也用新编号，不覆盖上一次现场。运行编号与产品版本号、产品构建号分开。临时 HOME、TMPDIR、源码副本、编译中间文件及未验收输出放在 `runs/<构建编号>/`。
- 可重建缓存放在 `cache/`，按工具版本、架构和依赖配置区分；项目自选的 SDK、编译器放在 `toolchains/`，按版本和平台区分。
- 只把项目声明的交付文件放入 `artifacts/<构建编号>/`，归档前校验 SHA-256。日志和测试报告放在 `logs/<构建编号>/`，记录源码提交或快照、工具版本、构建结果及产物位置。签名材料和部署凭据不进入构建目录，包括临时 HOME、源码副本和日志。

### 清理时

- 先列出本项目的候选路径、占用和清理理由，再核对任务状态。成功且交付物已校验归档的现场可以清理；失败现场在排查结束、必要材料保全后再清理。
- 缓存只清无人使用、可重建的条目。旧工具链还要确认没有项目配置引用。未交付的唯一文件、仍需回滚的正式包、归属不明的旧文件先保留。
- 保留期和容量额度写在本项目的构建说明里；未定义前，不按日期或大小自动清理。只清理已确认的本项目子目录，不清空构建根目录，不改动其他项目或 Jenkins。

## 校验入口

以下是授权测试主机的入口；新维护机可在用户授权的 v0.9.5 测试环境执行；不运行隐式业务原生编译，详见平级 Docs/DEVELOPMENT。轻量检查见[维护流程](docs/maintainers/WORKFLOWS.md)。从客户端根目录执行；需先完成 SDK sibling 路径、子模块、依赖与 codegen 准备。

```bash
flutter analyze lib
python3 tool/flutter_check.py --no-pub test/xboard/ test/sdk_contract_test.dart test/_fixtures/ test/common/lock_test.dart test/widgets/scaffold_search_test.dart test/providers/database_test.dart test/providers/profiles_action_test.dart test/providers/proxies_action_test.dart test/providers/setup_action_test.dart test/plugins/code_forge/caret_scroll_test.dart plugins/rust_api/test/xboard_symbols_test.dart
python3 tool/flutter_check.py --no-pub tool/test/windows_installer_metadata_test.dart tool/test/inject_desktop_brand_test.dart tool/test/inject_system_icons_cli_test.dart tool/test/prepare_release_context_test.dart
dart --packages=.dart_tool/package_config.json tool/check_seam_imports.dart
dart --packages=.dart_tool/package_config.json tool/check_xb_theme_entrypoints.dart
```

锚点和白名单另在对应候选的真实 Git 检出根目录按[升级守卫](docs/maintainers/WORKFLOWS.md#升级守卫执行与资源边界)运行。不能用无 Git 历史的导出快照或其外层仓库代验。

不对tool/test/整目录使用flutter test：其中包含独立main脚本。完整模块清单及品牌启动、协议开关专项以 [xboard-ci.yml](.github/workflows/xboard-ci.yml) 为准；CodeForge 需匹配的编辑器动态库。各平台附加检查以正式workflow和distributor_preflight为准，入口层级见维护流程。

按改动选择必需测试。仅当 `upstream/main` 存在且指向目标上游时才可使用，否则显式传真实上游 commit，或配置 `git config xflclash.seamBaseline <真实上游提交>` 供 pre-commit 使用；不得用当前 HEAD 冒充上游。本次 GitHub 维护的基线与验证结果见 Docs/STATUS。核心工具兼容新 Docs 和旧 `.kiro` 布局，跨布局可显式传 --anchors/--patches。

[UI_FRAMEWORK](.github/UI_FRAMEWORK.md) 与 [golden 环境](test/xboard/golden/README.md) 继续作为专项参考。fork 提交使用现有 `[xfork] type(scope): subject` hook 格式，上游同步使用 `sync(flclash): ...`；保留上游 CHANGELOG，产品变化记 CHANGELOG_XBOARD。

## 任务收尾

分析、排障、修改与验收后必须检查当前 Docs 是否覆盖本轮新事实、文档偏差、有证据的缺口及用户决策变化；有新增则应用 [xflclash-doc-sync](https://github.com/wvjh3z/proxy-suite-docs/blob/main/skills/xflclash-doc-sync/SKILL.md)，按唯一职责维护已有章节。本轮已读的技能直接复用；已覆盖结论无需追加，用户明确只读/不改文件时仅报告待同步项。检查与报告遵循当前 DEVELOPMENT，不扩大提交、构建或部署授权。

构建、打包或必需验收失败后，必须遵守 sibling Docs/CONVENTIONS.md 的“构建失败后的修复经验必须归档（硬性约定）”：查阅并更新本仓库 [docs/build-failures/README.md](docs/build-failures/README.md) 及对应底座版本的事件记录（v0.8.93/v0.9.1历史复盘也已纳入本目录），将根因、实际修复、正负控和正式入口验证边界随任务归档；未补齐经验不得宣称修复完整交付。该要求不授权触发构建或提交。

上游`.agents`、各AI客户端hook及MCP配置按[配置边界](docs/maintainers/ACCESS.md#上游ai配置与工具加载边界)核对；上游参考不能扩展本项目授权，配置存在不证明当前工具已加载。
