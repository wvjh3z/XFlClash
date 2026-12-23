# 日常维护与交付流程

先完成[HANDOVER](HANDOVER.md)，查[当前基线](UPGRADE_BASELINE.md)。下面的命令按前提选择执行，不把整页顺序粘贴为自动脚本。完整专项操作由Docs/DEVELOPMENT维护，本页负责跨AI任务编排和入口。

## 只读审计或文档任务

**输入**：用户问题、实际仓库/分支、必要截图或运行编号。**动作**：检查三仓Git状态；按功能ID追生产调用和测试，区分源码与成品。**输出**：可证结论、代码位置、影响品牌/平台、未确认及原因。不要为“审核”自动构建、安装、退出客户端或切换VPN。

跨版本文档复核先锁定两品牌旧/新批次、源码与 SDK，再对照 [UPGRADE_BASELINE](UPGRADE_BASELINE.md) 的 F/P 功能与平台表、缺口索引和对应操作手册。主审先核覆盖范围，再分工；最后回到源码核正文、流程图和验收断言是否一致，链接通过不能替代行为核对。

本机允许的基础检查（在客户端根执行）：

```bash
git status --short --branch
git diff --check
git -C ../Docs diff --check
python3 ../Docs/tools/check_docs.py
python3 -m unittest discover -s ../Docs/tools -p test_check_docs.py
```

检查新文档是否会随提交交付：`git ls-files -- docs` 和 `git status --short --untracked-files=all docs`。未跟踪不等于已入Git；被忽略的文件不能靠“本机存在”验收。普通文档任务不执行文档里的联网、恢复或安装代码块。

## 功能变更的文档闭环

功能、调用链或维护流程变化时，收尾前执行以下步骤；这是代码任务的一部分，不等待用户另行提醒。纯格式修改按影响范围精简；用户要求只读时只报告偏差与负责章节，不擅自编辑。

1. **同步正式升级基线**：每次新增、修改或移除品牌业务功能，都在同一任务内对照[升级基线](UPGRADE_BASELINE.md)，更新受影响的行为、源码入口、依赖与接缝、平台差异、回归入口及待验边界。优先沿用既有编号；独立的新行为没有归属时补项。功能迁移或移除要交代旧入口去向、旧数据和仍存在的间接影响。再按 docs/README 的职责表同步契约、架构、回归/操作手册、状态和必要原型。纯内部改动经核对未改变基线事实时，在任务结果中说明依据即可。
2. **搜索被替换的旧说法**：用旧/新符号、字段、文案、默认值、返回值和失败条件检索客户端、SDK及Docs的当前说明；历史/证据单独核对。逐项处理为“当前正文修正”“历史保留并注明时点”“已准确无需修改”或“待确认及影响”。不能只追加新段落而留下相互冲突的当前说明，不改写原始历史证据。
3. **按实际链路核对一致性**：核查代码与契约、架构、测试步骤/入口、适用原型是否对同一行为作出相同说明，包含两品牌/平台条件、正常与失败/取消、超时、旧数据及副作用。测试存在不等于执行；原型模拟不等于成品；未执行和未知分开标注。通过链接检查后仍须做语义核对。
4. **完成前交代闭环结果**：在现有任务证据/STATUS中保留必要的功能ID、受影响文档及章节、旧说法处置和未验边界；已有记录可准确表达时直接更新，不另建同义报告。最终答复简述同步范围与待验事项。仍有影响操作判断的未解释冲突时，不宣称“文档同步完成”。

规则正文只在本节维护；ACCEPTANCE负责通过条件，其他入口及skill引用本节。此次授权不因闭环检查扩大为提交、构建、部署或改变既有产品决定。

## 代码修复与回归

1. 先确定客户端、SDK、插件或底座责任；Xboard主程序只读。若问题是接口/模型在SDK处理，UI行为在客户端，不能通过页面重复解析或修改主程序绕开。
2. 保存已有差异，改动只覆盖本任务。机器生成文件经其生成器更新，不手填临时运行结果。接缝操作执行UPGRADING规则。
3. 按风险选择实际回归：源码/轻量工具测试可在维护机；Flutter、Dart及原生测试使用已授权环境，并确认不会隐式编译不允许的原生资产。不要为了跑测试在本机安装工具链。
4. 在构建机传送冻结的候选源码及必要公开配置，核对摘要/提交；临时副本需包含真实入口的依赖，不能靠宿主未登记缓存补齐。失败时记录是准备失败还是待测行为失败，不把跳过写成通过。
5. 根据[功能对照表](UPGRADE_BASELINE.md)覆盖同类品牌/平台；补失败、取消、迟到结果与旧实现负控，保留主错误。设备/成品不能由替身通过代替。
6. 按[文档闭环](#功能变更的文档闭环)同步受影响资料，并按ACCEPTANCE判断实际完成层级。

当前可选轻量命令：

```bash
# 本机Python工具回归，读取/写入隔离临时夹具，不构建客户端。
python3 -m unittest tool.test.prepare_go_dependencies_test tool.test.native_hook_diagnostics_test
# 仅固定工具已存在时检查；缺失时按DEVELOPMENT准备，不擅装工具链。
python3 tool/check_workflow_lints.py
```

Flutter测试、原生PowerShell/MSVC/ISCC、真实Go预下载等命令见各功能回归入口和DEVELOPMENT，执行前确认主机与授权。`tool/check_release_workflow.py`为矩阵前共享预检；同一源码和环境的已通过检查不机械重跑，新增改变/失败/未解决风险才扩展验证。

## 构建失败处理

**输入**：真实Actions序号或Jenkins批次；先查ACCESS的只读方法。**顺序**：

1. 核对head_sha/head_branch/flavor、产品构建号和目标，不能把#运行号当APK版本码。
2. 收齐失败job首错及前后上下文，分清预检、依赖、编译、制包、验收/符号。不要只看最后退出码；同一次可能有多个独立原因。
3. 查[版本化经验](../build-failures/README.md)，对比本机与干净Runner的命令、环境、依赖、缓存、路径及时序。
4. 已有产物可用于只读复验时优先复用，不为符号工具问题重新编译。负控要命中被测缺陷，不把缺依赖、超时或传输失败当有效负控。
5. 修复后在同一正式入口预检，归档根因/未知、变更、测试及未验证事项；只有用户另行授权才能再构建。多平台构建失败后集中处理，不能逐改逐派发。

诊断目录和收尾规则以DEVELOPMENT为准：GitHub证据artifact、指定主机持久批次报告与原退出码分别核对。采集缺失/部分数据不代表“没有文件变化”；历史草稿资产不代表本轮成功包。

## 提交与跨仓固定引用

仅在用户已授权提交/推送时执行。先检查上游远端变化，再明确暂存本次文件；不整仓回退他人改动，不提交Core临时CA、私有配置、Token、签名或测试输出。

1. SDK有改动时先通过对应检查并提交/推送SDK；无改动就保持pin，不为形式制造提交。
2. Docs有改动时提交/推送当前Docs分支，取得真实commit。文档新路径需在本次客户端暂存中存在；未推送之前的GitHub链接可能404，不能据此删除正确文件。
3. 更新客户端实际消费者：[release-config](../../tool/release-config.json)的sdk_ref、[xboard-ci](../../.github/workflows/xboard-ci.yml)的sdk_ref/docs_ref。核对所有引用，不写不存在的SHA。
4. 客户端暂存前检查内容、忽略规则和接缝登记；运行必要守卫。提交遵守现有`[xfork] type(scope): subject` hook，不用no-verify掩盖失败。
5. 推送本次授权的目标分支（当前默认维护main）并确认远端SHA；未获授权不合并main、不改默认分支、不触发构建。

**复核模块 CI 的 Docs 输入**：本地守卫默认读平级 Docs 工作树，模块 CI 则检出 `xboard-ci.yml` 的 `docs_ref`。两者不一定相同。更新底座登记或复核 CI 时，从客户端根目录用实际拟派发的 Docs 提交分别校验下面两个文件。旧锚点表可能全部命中却没有覆盖新增入口。只有本地已有该提交、Dart 环境已准备且基线为真实上游时才执行。

```bash
(
  set -eu
  : "${DOCS_REF:?填入模块 CI 本次实际使用的 Docs 完整 SHA}"
  : "${UPSTREAM_SHA:?填入与该客户端对应的真实上游提交}"
  check_dir=$(mktemp -d)
  trap 'rm -f "$check_dir/anchors" "$check_dir/patches"; rmdir "$check_dir"' EXIT
  git -C ../Docs show "$DOCS_REF:FLCLASH_ANCHORS.md" > "$check_dir/anchors"
  git -C ../Docs show "$DOCS_REF:PATCHES.md" > "$check_dir/patches"
  dart --packages=.dart_tool/package_config.json tool/check-line-anchors.dart --anchors "$check_dir/anchors"
  dart --packages=.dart_tool/package_config.json tool/check-seam-whitelist.dart --baseline "$UPSTREAM_SHA" --patches "$check_dir/patches"
)
```

可执行的只读交付检查：

```bash
git diff --cached --name-only
git diff --cached --check
git diff --cached --name-only core
git var GIT_AUTHOR_IDENT
```

若`core`出现变更，先判断是明确授权的gitlink还是临时CA，不自动纳入。具体提交文件清单和消息由本次实际修改填写，不提供可误用的`git add .`模板。

## GitHub正式构建（需单独授权）

**先预演**：从客户端根执行下例，版本换成当批公开产品版本。`release_plan.py` 的 `--upload` 只模拟正式编号规则，不发起 Actions、不读取私密 flavor、不写账本。省略 `--version` 会标记示例版本；离线候选号只是下限。已获只读权限且环境已有 `GH_TOKEN` 时，可追加 `--remote --ref refs/heads/main` 查询账本、分支及发行历史，仍不占号。

```bash
python3 -B tool/release_plan.py --flavor brand_a --version 0.0.1 --upload --plugin ../../Xboard/plugins/AppVersion/Controllers/AppVersionController.php
python3 -B tool/release_plan.py --flavor brand_b --version 0.0.1 --upload --plugin ../../Xboard/plugins/AppVersion/Controllers/AppVersionController.php
```

预演应有 7 个目标、11 个文件。单目标可另加 `--target linux-arm64` 等内部名。`--plugin` 在本工作区对照实际控制器映射与拼接模板；CI 无 Xboard 检出时，按已审阅的映射独立检查品牌成品。版本、依赖、密钥名称和执行计划供核对，远端可用性与实际安装另验。

使用仓库 Actions 中的 **多平台正式构建**。用户授权构建后，在 Run workflow 选择本次授权分支并核对远端 SHA。默认选择「全部平台」并勾选发布到草稿。仅验证时取消勾选；限定平台时显式选择对应目标。API 调用应显式填写 `target` 和 `upload`，避免省略参数时按默认值占号和上传。

| 字段 | 含义 / 判断 |
| --- | --- |
| flavor | brand_a或brand_b；缺少品牌且不能从当前授权确定时先确认 |
| target | 网页「全部平台」对应 `release_request.py` 的 `all`，含 Android 和六个桌面目标（含 Windows ARM64），不含 iOS |
| build_number | 上传时留空按品牌账本、分支计数及已用号预留；指定值必须是用户给定/授权且可用的编号，不能用 Actions 序号 |
| upload | true 先预留再建稿，按数字 ID 上传，整批远端回读通过后回写源分支；标签不回写。false 不占正式号、不创建草稿、不回写，但仍执行已配置的符号处理，产物不能混作正式版 |

派发或重跑前按[材料归档](MATERIALS.md#升级证据归档)核对两品牌恢复材料，`upload=false` 的完成事件也可能触发旧草稿清理，确认授权覆盖本轮上传及适用的源分支回写。公开表单与派发 API 使用当时工作流的 `choice` 显示值；归一后的内部 ID 不代表 GitHub 接受该表单输入。

没有网页/gh的工具环境，可在已授权认证下用标准GitHub `workflow_dispatch` API；请求参数以当前workflow为准。派发前列已有运行，成功返回后按新run ID、分支、SHA确认一次；超时结果不明先查是否已创建，不盲重发。后续是否监控听从用户安排。

验收顺序：逐job完成 → 真实目标资产/版本/签名/架构/fallback与资源 → Sentry逐项处理 → 草稿身份与是否混入旧包 → 设备安装和业务。任一层缺证据写待验，不把全绿等同用户能登录/连接/更新。

正式上传后保全 `release-review-<草稿ID>-a<尝试号>`、各平台回执和实际证据，核对源分支计数回写。按[发布手册](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUILD_RELEASE.md#多品牌构建和版本)使用 `tool/release_review.py` 对照独立下载目录和授权取得的 guest 响应。确认可回退、真机覆盖成功及用户批准后才可另行发布。

## 交接完成标准

按[ACCEPTANCE](ACCEPTANCE.md)逐项判断本轮范围，通过层级与待验边界分开表述；测试与必要证据按[MATERIALS](MATERIALS.md)归位。未提交资料只在当前工作区可见，不能称新机器已可取得；提交或正式交接仍需本次授权。

## 专项操作导航

这些链接指向当前main Docs的负责章节。先核对其前提、主机和版本，再执行；章节中的历史验收只证明对应批次。

| 要完成的工作 | 唯一详细步骤 | 完成条件 / 失败时 |
| --- | --- | --- |
| 准备私有SDK认证 | [CI源码认证](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUILD_RELEASE.md#ci-的-sdk-源码认证) | 拉到指定commit；权限失败保留主错误，不改成公共替代依赖 |
| 缺品牌输入或签名 | [配置恢复](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUILD_RELEASE.md#品牌配置遗失与-github-secrets-恢复) | 正式包身份/原签名/fallback实际通过；缺原签名不能生成新签名冒充升级 |
| 选择代码回归 | [按改动选验收](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#按改动选测试和验收) | 记录同源码、正式入口、正负控及跳过；缺平台则保留待验 |
| 核对符号 | [生成匹配上传](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/SENTRY.md#四平台符号生成匹配与自动上传) | 包与debug ID匹配、服务端逐项确认；上传成功与真实崩溃解析分开 |
| 只补传已有符号 | [已有符号补传](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/SENTRY.md#已有符号补传与本地上传凭据) | 必须匹配该成品；没有匹配符号就记录缺口，不重新编译替代 |
| 测试失败后取证 | [指定主机报告留存](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/PLATFORM_REGRESSION.md#指定构建机的诊断收尾与留存) | 原退出码不被收尾覆盖；采集完整/部分/缺失分别报告 |

### 自动化派发的接口契约（只在获准构建后使用）

POST `https://api.github.com/repos/wvjh3z/XFlClash/actions/workflows/release-package.yml/dispatches`。

下列JSON是**品牌 A 全平台草稿的请求示例，不代表当前任务授权**；ref须与实际目标及远端提交核对。品牌B只有在明确授权B时改flavor；构建号留空按[预留规则](https://github.com/wvjh3z/proxy-suite-docs/blob/main/runbooks/BUILD_RELEASE.md#多品牌构建和版本)分配。

```json
{"ref":"main","inputs":{"flavor":"brand_a","target":"全部平台","build_number":"","upload":"true"}}
```

204表示接受派发，不表示构建成功；回到ACCESS的GET方法确认新运行及源码。使用具Actions写权限的认证，但不得将Token写入命令历史、JSON文件或日志。请求超时先查询运行记录，不立即重复POST。

## 回归入口选择

只在具备工具链且已获授权的测试主机执行；本机不恢复工具链。以实际文件内容和正式workflow/preflight为准，不能按扩展名猜测入口。`tool/test/`有独立Dart main脚本，禁止整目录套用flutter test。

| 类型 | 正式入口／前提 |
| --- | --- |
| 客户端Flutter套件 | `python3 tool/flutter_check.py --no-pub <明确测试文件>`；工具临时关闭setup/rust_api原生build_assets并在finally恢复；先准备依赖/codegen，不能把禁用hook的副本用于发布 |
| Linux 内存与资源泄漏专项 | 已准备的隔离客户端根运行 `python3 tool/check_resource_leaks.py --verify-detector`，覆盖启动窗口、锁与偏好、SQLite、回环 HTTP。采样口径及阈值见[开发手册](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#linux-内存与资源泄漏专项)。 |
| 模块CI工具测试 | 文件白名单取`.github/workflows/xboard-ci.yml`，客户端AGENTS同步同一入口，不额外递归执行tool/test |
| AppImage浏览器独立Dart脚本 | Linux上由distributor_preflight.py执行`dart --packages=build/packaging-tools/flutter_distributor/packages/flutter_distributor/.dart_tool/package_config.json tool/test/crisp_appimage_browser_test.dart`，先准备锁定打包工具包图 |
| Gradle/MSVC/ISCC等原生fixture | 正式workflow相应平台步骤；即使入口是.py也需要原生环境，不能视作维护机轻量测试 |
| SDK套件 | 在SDK根、准备其Flutter依赖后执行指定测试；不要套客户端hook修改器到SDK |

## 升级差异采集

正式消费者核对使用Docs的`tools/report_brand_dependencies.py`报告包/相对导入及export/part闭包，再与PATCHES、FLCLASH_ANCHORS和平台入口并集复核。底座文件反向引用品牌、原生通道、资源及构建依赖不由Dart报告穷尽；报告仍是候选，不是使用或验收证明。

历史复验见[品牌底座依赖报告](#品牌底座依赖报告只读)。v0.9.2 报告的 `d119c532` 另含 3 条 `dirty_lib_paths`，仅检出该提交不能重现。以下命令用于**新批次**，先冻结 Git 输入，再分别生成旧品牌和候选的依赖报告。不要把当前检出扫描结果写成旧版本。

### 先核对两品牌发布后的增量

在升级前的客户端根执行。`RELEASE_A`、`RELEASE_B` 分别取自两个品牌成功发布任务的实际构建提交，`OLD_BRAND` 取自开始适配前的品牌提交。缺少某品牌的包与提交绑定时标明缺口和替代参考，不把另一品牌的提交填进去。以下只输出路径和版本信息；差异内容另按[材料归档](MATERIALS.md#升级证据归档)保存，避免真实配置入库。

**不要把两次升级的变量拼在一起。** 本批历史回放 `be847366 → deba70d8` 的 `OLD_BRAND=aa0dd07d` 早于 A62/B63，不能配这两个正式版计算发布后增量。演练下一次升级准备时，A62/B63 分别取 `19b85d38`、`ee74af97`，可用 `29ac7572` 作已提交对照，另记工作区。真正升级要改用届时冻结点。以下快捷命令只用于发布提交已合入冻结点的情况；若发布自独立分支、历史被压缩或检出过浅，先查合并基点、补丁等价性和实际出包树，分别记录分支独有变化，不把全量差异直接命名为“发布后新增”。

```bash
(
  set -e
  : "${RELEASE_A:?需品牌A正式版提交}" "${RELEASE_B:?需品牌B正式版提交}" "${OLD_BRAND:?需旧品牌提交}"
  frozen=$(git rev-parse --verify --end-of-options "$OLD_BRAND^{commit}")
  for ref in "$RELEASE_A" "$RELEASE_B"; do
    released=$(git rev-parse --verify --end-of-options "$ref^{commit}")
    git merge-base --is-ancestor "$released" "$frozen" || {
      echo "未确认发布提交属于冻结点历史：$released → $frozen；先核对批次、分支和历史完整性" >&2
      exit 1
    }
    printf 'release=%s frozen=%s\n' "$released" "$frozen"
    git diff --ignore-submodules=none --no-ext-diff --no-textconv --find-renames=50% -l0 --name-status "$released" "$frozen" --
  done
  for repo in . ../Xboard_sdk ../Docs; do
    printf 'repo=%s\n' "$repo"
    git -C "$repo" rev-parse --verify HEAD
    git -C "$repo" status --porcelain --untracked-files=all --ignore-submodules=none
  done
  git submodule status --recursive
)
```

逐条标注产品行为、构建输入、测试或纯文档；把产品变化归入相应 F/P/S/U 行。当前检出与 `frozen` 不一致时，工作区状态只能说明该检出，需回到真正的旧检出核验。`status` 的两列分别反映索引和工作树；`??` 项要另取内容，子模块按[子仓根与实际提交](HANDOVER.md#1-识别当前目录和git状态)交叉核对。若修复只在工作区，单独记录增加、删除及修改的路径和可恢复来源。既不把它算入正式版，也不允许后续只比较两个干净提交而漏掉它。

### 再比较上游和旧品牌

以下为离线读取 Git 的命令，使用与本文一起交付的 Docs 工具版本（不是旧品牌当时固定的 CI 文档）。**执行命令的客户端 Git 对象库**须能读旧上游、新上游、旧品牌及相关树和文件；独立上游克隆、导出目录或 `CLIENT_SNAPSHOT` 不能替代这些对象。部分克隆先核对象完整性，缺对象时停止，不自动联网补齐。输出写入本次已选证据目录；变量必须由实际固定提交及授权目录提供，不可照抄占位值。`OLD_BRAND`是升级前**已提交**品牌快照；未提交改动另归档差异及摘要，不能把两种口径混成一个重叠数。

```bash
: "${OLD_UPSTREAM:?需实际提交}" "${NEW_UPSTREAM:?需实际提交}"
: "${OLD_BRAND:?需升级前品牌提交}" "${EVIDENCE_DIR:?需本次证据目录}"
python3 -B ../Docs/tools/upgrade_inputs.py "$EVIDENCE_DIR" \
  --create "$OLD_UPSTREAM" "$NEW_UPSTREAM" "$OLD_BRAND"
```

[采集与复算工具](https://github.com/wvjh3z/proxy-suite-docs/blob/main/tools/upgrade_inputs.py)在首次创建时拒绝覆盖。复验根据 `diff-inputs.json` 中的三个完整提交重算四份输出，包括双方改名前后路径、重叠路径、直接导入预览和两份 name-status。工具固定路径转义和无颜色输出，显式 `--ignore-submodules=none` 防止本机配置漏掉 gitlink；子仓内部仍须另查。它证明记录与给定提交一致，不能验证提交选得对不对；先对照本批 README 中独立登记的三个 SHA。不要把 v0.9.5 历史 `baseline.json` 改名冒充新格式。

`diff-inputs.json` 用于查看交集、改名旧路径和直接导入预览；`--changes` 读取 `upstream-paths.json`。从客户端根执行下例，`EVIDENCE_DIR` 沿用上一步的绝对路径。`CLIENT_SNAPSHOT` 指向独立 Git 检出。`STAGE=before` 对应刚冻结的旧品牌，`STAGE=candidate` 另需 `CANDIDATE_SHA` 指明实际候选的完整提交。两个阶段都要求 `lib/` 干净；首次用 `REPORT_MODE=create`（默认），复验同一报告用 `REPORT_MODE=check`。复验不重新执行上方采集块。以下命令使用 Bash。

```bash
(
  set -e
  : "${EVIDENCE_DIR:?需差异采集目录}" "${CLIENT_SNAPSHOT:?需独立检出}" "${STAGE:?需报告阶段}"
  case "$STAGE" in before|candidate) ;; *) exit 2 ;; esac
  expected=$(python3 -B ../Docs/tools/upgrade_inputs.py "$EVIDENCE_DIR" --check)
  if [ "$STAGE" = candidate ]; then expected=${CANDIDATE_SHA:?需已核实的候选完整提交}; fi
  actual=$(git -C "$CLIENT_SNAPSHOT" rev-parse --verify HEAD)
  prefix=$(git -C "$CLIENT_SNAPSHOT" rev-parse --show-prefix)
  if [ -n "$prefix" ] || [ "$actual" != "$expected" ]; then
    echo "检出根目录或提交不符：$actual / $expected" >&2; exit 1
  fi
  dirty=$(git -C "$CLIENT_SNAPSHOT" status --porcelain --untracked-files=all -- lib)
  if [ -n "$dirty" ]; then echo 'lib 有差异或未跟踪文件，不能生成干净快照报告' >&2; exit 1; fi
  flags=$(git -C "$CLIENT_SNAPSHOT" ls-files -v -- lib)
  if grep -qv '^H ' <<<"$flags"; then echo 'lib 存在跳过检查或异常索引项，请另用常规检出' >&2; exit 1; fi
  report="$EVIDENCE_DIR/brand-dependencies-$STAGE.json"
  case "${REPORT_MODE:-create}" in
    create) test ! -e "$report" && test ! -L "$report" || { echo '报告已存在，请改用 check 或另选目录' >&2; exit 1; }
            mode=() ;;
    check)  test -f "$report" || { echo '缺少待复验报告' >&2; exit 1; }
            mode=(--check) ;;
    *) echo 'REPORT_MODE 只能是 create 或 check' >&2; exit 2 ;;
  esac
  python3 -B ../Docs/tools/report_brand_dependencies.py --client "$CLIENT_SNAPSHOT" \
    --changes "$EVIDENCE_DIR/upstream-paths.json" --output "$report" "${mode[@]}"
  python3 -B - "$report" "$EVIDENCE_DIR/diff-inputs.json" "$expected" "$CLIENT_SNAPSHOT" <<'CHECK_REPORT'
import json, pathlib, sys
sys.path.insert(0, '../Docs/tools')
from upgrade_inputs import verify_report
path, inputs = map(pathlib.Path, sys.argv[1:3])
report, frozen = (json.loads(p.read_bytes()) for p in (path, inputs))
print('报告 SHA-256', verify_report(pathlib.Path(sys.argv[4]), frozen, path, sys.argv[3]))
edges = report['direct_dependencies']
missing = {e['target'] for e in edges if not e['target_in_scan']}
missing.update(t['path'] for e in edges for t in e['export_part_candidates'] if not t['in_scan'])
if missing:
    sys.exit('缺少导入或导出目标，确认缺文件或未纳入报告的依赖：' + str(sorted(missing)))
used = {e['target'] for e in edges} | {t['path'] for e in edges for t in e['export_part_candidates']}
print('另查改名前路径命中', sorted(used & {r['from'] for r in frozen['upstream_renames']}))
CHECK_REPORT
)
```

候选仍在适配、尚无提交时，改用[工作区预览](#包含未跟踪文件的工作区预览)。标准报告工具按 `git ls-files lib` 读磁盘内容，未跟踪和被忽略的新文件未必入表；逐个另查，不能仅凭退出码或零诊断认定覆盖完整。不得为凑齐输入擅自提交、暂存、清理或覆盖历史报告。

**改名和子模块另查**：`--find-renames=50% -l0` 下 `overlap_paths` 仍按新路径计数；同时查 `additional_old_path_overlap` 和双方改名表，按新旧名查调用、资源和测试。Git 未识别的迁移还可能是删除加新增。对每个变动的 gitlink，在子模块仓库按主仓两端记录的 SHA 比较，不能以当前子模块 HEAD 或工作树代替。下例对现有两个子模块执行；新增、移除或迁址时先用 `git ls-tree -r` 检查两端 `160000` 条目并按实际路径调整。缺对象记录待验，不把父仓一行变动当作已核完子模块。

```bash
(
  set -e
  : "${OLD_UPSTREAM:?需旧上游完整提交}" "${NEW_UPSTREAM:?需新上游完整提交}"
  for module in core/Clash.Meta plugins/prism_ui; do
    old=$(git rev-parse --verify "$OLD_UPSTREAM:$module")
    new=$(git rev-parse --verify "$NEW_UPSTREAM:$module")
    prefix=$(git -C "$module" rev-parse --show-prefix)
    test -z "$prefix"
    printf '%s %s -> %s\n' "$module" "$old" "$new"
    git -C "$module" diff --no-ext-diff --no-textconv --no-renames --name-status "$old" "$new"
  done
)
```

按[升级证据归档](MATERIALS.md#升级证据归档)把每组路径映射到有依据的编号。归属待确认时填关联编号、状态“待确认”、原因和下一步。找不到合适编号时先在候选基线补登记独立新项和九列记录；归属未定前保持阻塞，不用“未分类”冒充编号。优先看旧名命中、未改消费者、平台原生与新模块；首次扫描未命中也要查生产调用。见[本次跨仓演练](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#改名与子模块反查)。

### 从变化路径反查行为

差异采集回答“改了哪些路径”，[九列记录](UPGRADING.md#逐项登记与漏项检查)回答“品牌行为是否保留”。两者之间要有映射。按[本批实例](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#上游路径反查表)，在本次 `behavior-differences.md` **独立的二级章节**写映射，不混入九列记录。以下只示意格式：

```markdown
## 上游路径反查表

比较输入：`旧上游完整提交 / 新上游完整提交 / 旧品牌完整提交`

| 路径或目录 | 数量 | 反查编号 | 状态 | 复核依据或下一步 |
| --- | ---: | --- | --- | --- |
| `目录/`、`独立文件` | 3 | F01、P01 | 候选 | 说明待查的具体入口 |
| `旧路径 → 新路径` | 1 | F04、S01 | 待确认 | 写明替代入口及缺失证据 |
```

按三个 SHA 和 Git 差异重写示例。目录以 `/` 结尾；精确路径与目录不交叉，规则不能空命中。改名和发生变化的 gitlink 必须单列，不让目录兜底。每个改名对按新路径计一次，旧名仍需查调用。路径多时按同一组核查条件归并，编号用 `、` 分隔；状态限 `候选`、`已审`、`待确认`。若一组中某个分支仍未判断，不把整组写成已审。映射表放在该节末尾，不插入空行或注释。

新升级交付前，先从两个检出各用同一版[编号检查](UPGRADING.md#逐项登记与漏项检查)核对同一个 `RECORD`，交换 `OTHER_BASELINE` 并保存两次结果；再从能读取三个固定 Git 对象、平级 Docs 工具及两份基线的客户端根执行下方路径检查。单份基线只用于历史回放或适配前预览。路径检查不读取九列行为结论，不能单独作为交付门槛。

```bash
# 与上一条编号检查使用同份记录；OTHER_BASELINE 指向另一侧。
index_args=()
if [[ -n ${ENTRY_SECTION:-} ]]; then index_args=(--entry-section "$ENTRY_SECTION"); fi
python3 -B ../Docs/tools/check_upgrade_paths.py \
  "${EVIDENCE_DIR:?需差异采集目录}" "${RECORD:?需本批行为差异记录绝对路径}" \
  --baseline docs/maintainers/UPGRADE_BASELINE.md \
  --baseline "${OTHER_BASELINE:?需另一检出基线绝对路径}" "${index_args[@]}"
```

它核对差异材料、比较提交、路径数量、遗漏与重复、改名两端、gitlink 以及两份基线中的编号。输出按状态统计**路径数**，不是通过数。它不会验证每条调用证据是否充分、子模块内部是否查完或用户是否接受风险。旧上游未动但 SDK、工具链、品牌配置有变化的升级，不造虚假上游差异；该步标明不适用，另列实际变化来源和受影响编号。

**反向核对归组**：路径全覆盖仍可能分错功能。例如 `lib/state.dart` 已归启动组，也要从 `GlobalState.ua` 反查 F28。逐一查旧、新生产入口和改名前路径，补入所在组的候选编号。不要为消除差异把所有编号塞进每组；同名异义或不可达也要留排除证据。再沿未修改的消费者查接口、默认值和副作用。

有[三列索引实例](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#发布后工作区逐项反查)时，在上述 Bash 块前设置 `ENTRY_SECTION='## 发布后工作区逐项反查'`（换成本批实际二级标题）。同份记录内每个并集编号一行，例如 ``| F28 | `lib/state.dart` GlobalState.ua | 另验请求头 |``，第二列只将仓库相对文件路径放入反引号，旧新路径可并列，第三列留给回归。工具检查索引编号与变化路径的交集，改名前路径追至新名；不会发现索引自身漏写的文件，也不核查符号语义。无此索引时不设变量，手工记录交叉核对依据。历史重放用当批基线，不能用日后增删过编号的基线替代。

### 包含未跟踪文件的工作区预览

**用途**：找未提交改动和入口变化，不覆盖干净快照报告。从待扫描的客户端根执行，`EVIDENCE_DIR` 指向已通过上面 `before` 复验的本批绝对目录；命令会再次核对旧品牌报告及其 Git 树。默认只新建 `brand-worktree-preview.json`。要比较两侧 `brand_paths`，分别在旧品牌和候选根运行此块，使用同一批目录，设置不同的 `PREVIEW_NAME`（如 `before-preview.json` 和 `candidate-preview.json`），两侧都须能读取上述对象及平级 Docs 工具。标准依赖报告没有 `brand_paths`。两份预览的 `old_brand` 和 `before_report_sha256` 应相同，`client_head` 各自对应实际检出；不能把工作区结果当干净版本。报告只含路径、摘要和引用位置，不导出源码。确认待扫路径属于这次授权；忽略目录、子模块、其他语言和生成环境仍须另查。

```bash
python3 -B - "${EVIDENCE_DIR:?需差异采集目录}" "${PREVIEW_NAME:-brand-worktree-preview.json}" <<'PREVIEW'
import json, pathlib, subprocess, sys
sys.path.insert(0, '../Docs/tools')
import report_brand_dependencies as deps
from upgrade_inputs import verify, verify_report
root = pathlib.Path.cwd()
out = pathlib.Path(sys.argv[1])
name = sys.argv[2]
if pathlib.Path(name).name != name or not name.endswith('.json'):
    sys.exit('PREVIEW_NAME 只能是本目录的新 JSON 文件名')
frozen = verify(root, out)
before_hash = verify_report(root, frozen, out/'brand-dependencies-before.json', frozen['old_brand'])
def paths(*args):
    raw = subprocess.check_output(['git', *args, '-z', '--', 'lib'])
    return {p for p in raw.decode().split('\0') if p.endswith('.dart')}
if subprocess.check_output(['git','ls-files','--unmerged','-z','--','lib']):
    sys.exit('lib 中仍有未合并条目，不能生成工作区预览')
tracked = paths('ls-files', '--cached')
new = paths('ls-files', '--others', '--exclude-standard')
deleted = paths('ls-files', '--deleted')
files = sorted((tracked - deleted) | new)
sources, errors = deps.read_sources(root, files)
if errors or not files or len(sources) != len(files):
    sys.exit(f'输入不完整：{errors}')
report = deps.analyze(sources, frozen['upstream_paths'])
if report['diagnostics']:
    sys.exit(str(report['diagnostics']))
reverse, graph = [], {}
for p, source in sources.items():
    graph[p] = set()
    for d in deps.directives(source):
        target = deps.resolve(p, d['uri'])
        if target:
            graph[p].add(target)
        if not p.startswith('lib/xboard/') and target and target.startswith('lib/xboard/'):
            reverse.append([p, target])
if 'lib/main.dart' not in graph:
    sys.exit('主入口不存在；先确认该版本真实入口')
seen, queue = set(), ['lib/main.dart']
while queue:
    current = queue.pop()
    if current not in seen:
        seen.add(current)
        queue.extend(graph.get(current, ()))
brand = {p for p in sources if p.startswith('lib/xboard/')}
report['brand_paths'] = sorted(brand)
report['outside_main_graph'] = sorted(brand - seen)
report['missing_local_targets'] = sorted(set().union(*graph.values()) - set(sources))
report['scope'] = 'worktree preview: non-ignored lib Dart plus tracked files still present'
report['inputs'] = {
    'client_head': subprocess.check_output(['git','rev-parse','HEAD'],text=True).strip(),
    'old_brand': frozen['old_brand'], 'before_report_sha256': before_hash,
    'upstreams': [frozen['old_upstream'], frozen['new_upstream']],
    'staged': sorted(paths('diff','--cached','--no-renames','--name-only','HEAD')),
    'unstaged': sorted(paths('diff','--no-renames','--name-only')),
    'untracked': sorted(new), 'missing_from_disk': sorted(deleted),
    'dart_files': len(files), 'source_digest': deps.source_digest(sources)}
report['reverse_directives'] = reverse
with (out/name).open('x',encoding='utf-8') as f:
    json.dump(report, f, ensure_ascii=False, indent=2)
print(report['inputs'], report['summary'], '反向引用', len(reverse))
print('主入口图外', report['outside_main_graph'], '本地目标缺失', report['missing_local_targets'])
PREVIEW
```

先查 `missing_local_targets`。对照两侧 `brand_paths` 的集合差，逐项解释新增、移动、删除；分别从 `outside_main_graph` 找保留实现、测试专用及其他入口。后者从 `lib/main.dart` 递归跟随本包 Dart 指令，包含条件分支，与只沿 export/part 统计底座候选的口径不同。检查 `direct_dependencies` 的 `target_in_scan` 及闭包的 `in_scan`，再对照 `reverse_directives` 和 F 项。即便没有诊断，整文件入图也不能证明其中每个方法都被调用。查 `show/hide`、真实调用者、平台条件及原生注册。见[发布后的依赖复算](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#发布后工作区依赖变化)。

## 合并升级成果到 main

仅在用户明确授权合并、且ACCEPTANCE的合并门槛满足后执行；不自动派发构建。以下步骤不授权清理未知工作区或改变远端默认分支。

1. fetch三仓源/目标，记录HEAD、工作区差异、远端default_branch及分支保护；未知并发提交先核对。default_branch由GitHub仓库API只读确认，不能从origin/HEAD缓存推定。
2. 合并保留两边提交历史及独立变更。每品牌编号文件取两边合法值的较大者，保留用户更大编号；这只避免回退，不代表已实现跨分支唯一预留（REL-01）。
3. SDK/Docs先通过本任务检查并提交推送，客户端再固定真实sdk_ref/docs_ref。当前操作导航改指main，历史批次引用保留原身份；核对链接、引用可取得性及无凭据入Git。远端默认分支若不是main，报告差异并按单独授权处理，不静默更改。
4. 用户允许时推送main，确认远端SHA/祖先关系；不force覆盖已发布历史，不擅删升级分支。合并提交不等于新安装包已验证。
5. 本机active三仓保持唯一开发入口。若旧历史worktree占用main，在确认无其他任务使用且保存HEAD/差异摘要后，仅在原HEAD detach解除占用；比对差异未变，再将active切到main。其他机器没有此占用时跳过，不能机械改所有检出。
6. 按AGENTS各自声明同步安装副本：根工作区与Xboard入口分别对维护源做字节比对，客户端/SDK仓内AGENTS直接随仓维护；不覆盖其他未确认的本地差异。收尾核对三仓分支、pin、两品牌编号、工作区状态、默认分支和同步结果，记录STATUS。

## 发布编号跨分支核对

「多平台正式构建」的 `reserve` 在整个 GitHub 仓库内按品牌预留，失败不回收；同一 run 复用记录。首次启用前确认历史水位、账本分支写权限和禁止删除/强推保护。旧分支工作流、外部 CI、本机构建及被删的历史批次仍须人工协调；以下核查本身不授权取号、写回、构建或改 AppVersion。产品 build 与 Android versionCode 分别记录。

1. 在已授权访问的客户端仓库读取`git branch -r`和远端分支列表，确认是否过期；更新远端跟踪引用须保留本地差异。对各发布分支用`git show <远端引用>:scripts/build_number.brand_a.txt`或brand_b读取计数文件（占位符须替换）；先核对脚本语义，文件是下一编号候选，不是完整使用历史。
2. 按ACCESS的Actions GET入口分页读取相关工作流历史，以真实run_id核对分支、品牌、产品build、源码和发布结果。包含升级分支与main；对取消/失败但已创建Release或Sentry release的批次也记录占用可能，未知则不直接重用。
3. 核对已有 Release/草稿、资产来源和发布报告。新运行的草稿标签含品牌、产品构建号、run ID 和创建时 attempt；历史草稿可能混批，文件名可能不含 build。不能仅看当前列表断言历史编号未使用。结合历史证据、用户交付包、Jenkins 和 Sentry release 身份处理冲突。
4. 在已授权的只读后台访问范围内核对AppVersion发布配置或guest接口结果；guest只暴露当前启用目标，不是完整历史。无访问权时列出缺项，由部署维护者确认，不从客户端缓存替代后台事实。
5. 候选需高于同品牌所有已确认使用编号，且不与其他发布分支同时分配。正式派发前再核对一次；没有全局预留时采用人工串行协调。发现未知历史、并发任务或重复编号则阻止发布结论并记录REL-01；不要自动修改任何分支编号。

#132/#146重复的品牌B/build35是已知历史冲突，不通过文档改名、修改现有包或合并取max消除；后续新包用经确认的唯一编号，旧批次保留真实身份。检查记录只保存品牌、编号、分支/run和来源，不恢复安装包hash记录要求。

## 品牌底座依赖报告（只读）

先查[升级差异采集](#升级差异采集)和[本次升级证据](https://github.com/wvjh3z/proxy-suite-docs/tree/main/evidence/upgrade-v0.9.5)。`brand-dependencies-before.json` 与 `brand-dependencies-candidate.json` 对应不同工作区，两份输入的 `client_head` 都是 `aa0dd07d`，但候选含 298 条 `dirty_lib_paths`。检查时先对照 `inputs`，不能用当前主线替代候选，也不能从 HEAD 单独重建候选树。

候选源码摘要可用 `5b81d4e3` 复算，但干净检出不会带有当时的工作区差异。A62/B63 使用独立的[发行报告和复算命令](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/README.md#升级输入复算与发行对照2026-12-19)。`--check` 忽略 `client_head`，仍比较工作区差异与输入摘要。

以下命令只用于 `../XFlclash` 为干净的 `aa0dd07d` 时，在平级 Docs 根目录执行。新比较必须使用独立输出，不能覆盖冻结报告。导入闭包不证明功能可达，还要查实际调用及平台副作用。

```bash
report_dir=./evidence/upgrade-v0.9.5
python3 tools/report_brand_dependencies.py --client ../XFlclash --changes "$report_dir/upstream-paths.json" --output "$report_dir/brand-dependencies-before.json" --check
```

## 升级守卫执行与资源边界

pre-commit 对非空提交检查索引中的锚点，并核对索引、工作树和未忽略的未跟踪路径。模块 CI 仍需手动触发。升级验收在已授权测试主机完成依赖准备后，从对应候选的**真实 Git 检出根目录**执行。导出快照可能没有 Git 历史或继承外层仓库，不能在那里跑白名单。当前 v0.9.5 固定值见 [CI](../../.github/workflows/xboard-ci.yml)：`deba70d80d2af509171f9c6465de9d14719f0399`；新升级换成当次已核实的上游。

```bash
(
  set -e
  : "${UPSTREAM_BASELINE:?填写已核对的真实上游提交，不得用品牌HEAD}"
  git rev-parse --verify HEAD
  test -z "$(git rev-parse --show-prefix)"
  git rev-parse --verify --end-of-options "$UPSTREAM_BASELINE^{commit}"
  dart --packages=.dart_tool/package_config.json tool/check-line-anchors.dart
  dart --packages=.dart_tool/package_config.json tool/check-seam-whitelist.dart --baseline "$UPSTREAM_BASELINE"
)
```

保存实际源码、Docs引用、基线和退出结果；缺环境明确待验，不在本机恢复工具链。守卫通过只证明其检查范围；最终图标核验见BUILD_RELEASE的资源验收层级，设备效果另验。正式产物格式以tool/release_pipeline.py为准：Linux ARM64 为 DEB 及 AppImage，RPM 仅在 Linux AMD64 发行。
