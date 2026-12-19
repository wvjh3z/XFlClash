# 零上下文接手

本页是首次接手的必读摘要。读完后按[任务导航](../README.md#首次接手)打开相关章节，无需通读ARCHITECTURE、CONTRACTS、DEVELOPMENT或全部行为表。所有AI和人工使用同一入口；访问私有资料受阻时报告具体缺项。

## 产品和当前目标

这是基于FlClash v0.9.5的Xboard商业客户端：品牌A为OmoFly，品牌B为袋鼠加速。两品牌共用业务实现，面向Android、Windows、macOS、Linux；“形态A”是当前产品界面，和“品牌A/B”是不同概念。没有应用级iOS发行目标。

主线三仓在 `active/`，v0.9.5 已合入 main；保留的升级工作树在 `upgrades/flclash-v0.9.5/`（相对本机项目根）。先用 `git status -sb` 核对当前任务分支，再读同一目录下的 SDK 与 Docs，见[工作区](WORKSPACE.md)。

- 客户端：`wvjh3z/XFlClash`，业务、适配、原生入口、测试和维护导航。
- SDK：`wvjh3z/Xboard_sdk`，私有协议、认证、HTTP和面板适配。
- Docs：`wvjh3z/proxy-suite-docs`，私有规则、架构、契约、状态和证据。

## 最小规则入口

硬规则按[CONVENTIONS的RUL索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md#硬规则索引)定位原文，本页只保留执行提示：

1. 先确认目标和Git状态，保留已有差异（RUL-01）。
2. 客户端、SDK和插件可维护，Xboard主程序只读（RUL-02）。
3. 本机默认不打包；隔离测试按已授权范围，用户明确要求本机构建时先读客户端 AGENTS.md 的「本机构建约定」（RUL-03）。
4. 构建、推送、发布和合并按任务授权；已有授权不重复确认（RUL-04）。
5. 接缝变更先告知；新增接缝/依赖核对授权（RUL-05）。
6. 升级按三原则：复用能力核行为、自有逻辑保留、未用功能检查间接影响（RUL-06）。
7. 凭据只在受限资料中使用，不回显、不入Git（RUL-07）。
8. 区分要求、实现、证据和待确认；事实只在负责文档维护（RUL-08）。
9. 失败经验归档，测试和恢复材料按用途保留（RUL-09）。

## 当前状态从哪里判断

从上次 v0.9.3 正式版接手时，先读[双品牌 v0.9.5 正式版交接](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/release-a62-b63.md)。不要用 Jenkins 测试包、GitHub 草稿创建顺序、当前编号文件或 `main` 最新提交反推用户安装版本。

准备下一次升级时先看[正式版到下一次冻结点](UPGRADE_BASELINE.md#从正式版到下一次冻结点)，按[升级流程](UPGRADING.md#每次升级的实际顺序)建立本批清单。若旧检出缺少最新修复或文档，先确认旧品牌输入，不能拿候选代码倒推升级前行为。

先看[当前交付表](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前交付与设备验收概览)和[当前缺口索引](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#当前缺口索引)。成功构建批次、设备验收和修复源码分别列证据，不在本页复制结果清单。

涉及发布时还需读[发布待办](https://github.com/wvjh3z/proxy-suite-docs/blob/main/STATUS.md#基线局部缺口与发布待办)：全局构建编号、最终APK验签以及设备/恢复材料缺口以该表为准。历史缺陷先复核，不能据旧记录直接宣布仍然复现或已经修复。

## 选择执行环境

新机可做 Git、文档、工具检查以及 [DEVELOPMENT](https://github.com/wvjh3z/proxy-suite-docs/blob/main/DEVELOPMENT.md#依赖与代码生成顺序) 指定的隔离测试；Windows原生预检去Windows构建机，Linux AMD64及Android专项去VDS。Linux ARM64、Windows ARM64 和 macOS 原生环境按GitHub授权处理，不恢复已退役的VDS Linux ARM64构建路线。主机当前在线和工具完整性需当次核验，详见[环境能力](ACCESS.md#构建机与平台能力)。

先执行下方只读仓库核对，再按[WORKFLOWS](WORKFLOWS.md)选择检查。远端连接、当前授权和工具准备见[ACCESS](ACCESS.md)，不从历史任务目录复制命令直接出包。文档入口不需要任何AI专有插件；仓内上游AI配置的清单与边界见[说明](ACCESS.md#上游ai配置与工具加载边界)。

## 1. 识别当前目录和Git状态

在已经取得的客户端仓库执行以下只读命令：

```bash
pwd
git status --short --branch
git rev-parse HEAD
git branch --show-current
git submodule status --recursive
git ls-tree HEAD core/Clash.Meta plugins/prism_ui
for module in core/Clash.Meta plugins/prism_ui; do
  root=$(git -C "$module" rev-parse --show-toplevel 2>/dev/null) || root=''
  if [ -n "$root" ] && [ "$root" = "$(cd "$module" && pwd -P)" ]; then
    printf '%s: ' "$module"
    git -C "$module" rev-parse HEAD
    git -C "$module" status --short --branch
  else
    printf '%s: 未确认独立 Git 检出，先查目录与对象\n' "$module"
  fi
done
```

客户端远端应为 `https://github.com/wvjh3z/XFlClash.git`。检查平级Docs及SDK各自的status、origin和HEAD，不从客户端提交推断它们一致。核对 origin 时不要把可能含认证信息的完整 URL 粘入记录。本机当前目录与基线见[对照基线](UPGRADE_BASELINE.md)；磁盘目录名可能旧于实际分支。

`git submodule status` 的 `-` 表示父仓未按标准方式初始化该项，不等于磁盘无源码。将 `git ls-tree` 的 gitlink 分别与子目录的独立仓库 HEAD、内部差异核对；也要防止空目录向上找到父仓。本机曾出现两项均为 `-`、两个独立 HEAD 都匹配，Core 子仓仍有 CA 差异。先保留现场，不据此直接初始化或覆盖目录。

保留已有修改、未跟踪文件和dirty子模块，不用reset/clean初始化“干净环境”。当前Core CA临时差异有历史登记，不纳入普通客户端提交；实际差异仍须检查。若当前仓库/分支与目标不同，先查是否另有已存在的正确检出，不在有未知改动的目录直接切分支。

新机器需先取得三仓访问权，保持 `XFlclash/`、`Xboard_sdk/`、`Docs/` 平级布局；SDK path依赖是 `../Xboard_sdk`。只拿到文档不代表拥有品牌密钥、签名、Sentry上传或远端主机授权，缺项按ACCESS处理。

## 2. 确定执行范围

从用户任务确认品牌、平台、分支及允许动作，按[项目约定](https://github.com/wvjh3z/proxy-suite-docs/blob/main/CONVENTIONS.md)判断权限；实际环境能力见[ACCESS](ACCESS.md#构建机与平台能力)。代码、测试、构建、发布和生产变更是不同范围，未知关键前提先确认。新机隔离测试的授权范围见上方「选择执行环境」；不能由此推定正式构建授权。

## 3. 跟到真实消费者

从[功能对照表](UPGRADE_BASELINE.md)选择本次ID，沿页面/生命周期入口 → 适配器/provider → SDK或底座 → 原生实现追踪。检查实际默认值、返回值、失败/取消、旧会话结果、文件/数据库副作用，而非只搜索函数是否存在。

同一功能可横跨自有与复用层。当前品牌行为和上游默认不一致时，先找已确认决定；不能为了消除diff直接恢复上游。所有平台的“显示相同”不代表系统路由、服务、安装和退出一致。

## 4. 用证据验收文档是否可接手

不要求为了验收文档真实构建或操作线上。使用本次授权内的只读定位、离线检查和已有证据完成下列演练；缺资料就补维护源或记录阻塞，不编造通过：

| 演练 | 合格标准 |
| --- | --- |
| 找到正确源码 | 能报告客户端/SDK/Docs实际HEAD、活跃分支和未提交差异；不会误用旧目录名 |
| 解释一项品牌规则 | 从对照ID找到生产入口、底座边界、测试以及用户决定，无需翻聊天 |
| 选择检查 | 能区分本机轻量检查、远端预检、正式构建、设备验收，并选对入口 |
| 查询一次构建 | 能凭真实run号/源码查到失败步骤或明确缺认证；不重跑、不泄漏凭据 |
| 准备提交 | 能确定各仓改动、Docs/SDK固定引用和不会自动触发客户端构建的事实 |
| 升级准备 | 能按三原则逐项分类，列接缝和平台缺口，而非只复制上游更新清单 |

## 5. 收尾

按[统一验收](ACCEPTANCE.md#完成状态与收尾)说明实际通过层级、缺口和下一步，按[材料规则](MATERIALS.md)归档；执行检查见[WORKFLOWS](WORKFLOWS.md)。本页不再重复这些规则。
