# 工作区与文档路径

本页负责目录职责、活跃入口及兼容关系；版本/源码事实见[升级基线](UPGRADE_BASELINE.md)，执行流程见[WORKFLOWS](WORKFLOWS.md)。不再为每次底座升级创建新的长期目录。以下是本机实际布局，不是新机器必须照抄的绝对路径。

## 长期布局

新机项目根为 `/home/openchamber/workspace/proxy-suite`。`active/` 下的 `XFlclash`、`Xboard_sdk`、`Docs` 是主线检出，各自保存公共 `.git`；`upgrades/flclash-v0.9.5/` 下的同名三仓是对应的升级工作树。两组均保留 `../Xboard_sdk` 和 `../Docs` 依赖。`Xboard/` 为后端，`upstream/` 为只读对照。旧机根目录下的历史检出和兼容链接不是新机依赖。

## 文档各自负责什么

| 位置 | 唯一职责 |
| --- | --- |
| 客户端docs/README.md | 接手路线与负责文档索引，不复制细节 |
| 客户端docs/maintainers | 可执行的任务编排、访问前提、三原则及品牌行为映射 |
| 客户端docs/build-failures | 0.8.93、0.9.1、0.9.2等版本的失败经验；版本是记录属性 |
| 平级Docs/CONVENTIONS | 跨仓权限、产品要求、协作和证据规则；升级原则正文引用客户端UPGRADING |
| 平级Docs/ARCHITECTURE、CONTRACTS | 客户端—SDK—后端的详细调用链和数据契约，客户端只维护导航/对照不复制正文 |
| 平级Docs/DEVELOPMENT | 共享环境与详细专项操作；客户端WORKFLOWS负责编排到这些步骤 |
| 平级Docs/STATUS | 当前问题与实际验收；历史阶段不能替代当前快照 |
| 平级Docs/PATCHES、FLCLASH_ANCHORS | 唯一机器接缝数据，位置是现有工具/CI接口，不能只为美观搬走 |
| 各仓AGENTS | 该仓工作规则及入口；本机安装的项目根的 AGENTS.md由active Docs维护源同步 |

这不是把资料分别写两遍：同一事实只改负责文档。未来只有职责真正分离且消费者已迁移，才拆详细文档；不建立另一套“最新版”全文副本。客户端docs与独立Docs的GitHub链接使用当前维护分支；合并main时按新维护策略统一更改，而非长期混用。

## 本机入口与服务边界

协作入口维护源在 `active/Docs/collaboration/`，分别安装到项目根的 README.md、AGENTS.md 和 Xboard/AGENTS.md。源文件中的相对路径按安装位置解释。原型源在 `active/Docs/prototypes/xflclash/`；旧部署机的 NGINX、发布目录、私有输入及 Jenkins 工具不在此源码布局内。见[构建机手册](https://github.com/wvjh3z/proxy-suite-docs/blob/main/environments/BUILD_HOSTS.md)。

## 移动后的轻量核验与恢复

从任一组的客户端根目录执行；安装副本始终与 active Docs 核对：

```bash
root="/home/openchamber/workspace/proxy-suite"
git status --short --branch
git worktree list
git -C ../Xboard_sdk status --short --branch
git -C ../Docs status --short --branch
python3 ../Docs/tools/check_docs.py
python3 -m unittest discover -s ../Docs/tools -p test_check_docs.py
cmp "$root/active/Docs/collaboration/workspace/AGENTS.md" "$root/AGENTS.md"
```

如目录曾被外部工具再次移动，先定位真实文件和公共Git目录、保存状态，再对三仓各运行`git worktree repair <实际路径>`；尖括号为必须替换的占位符，不能照抄。repair只修登记，不应通过reset/clean消除用户差异。恢复旧布局必须先处理兼容链接且确认目标无另一份数据，不提供可误删目录的一键回滚命令。没有明确迁移授权时只诊断。

新机器无需复制历史main检出或本机绝对路径：取得私有仓库权限后，按HANDOVER在同一目录下检出XFlclash、Xboard_sdk、Docs即可；CI同样只依赖自己的checkout和平级布局，不读取本机active或旧别名。

旧机历史：2026-10-30三仓合并main后，active路径保持不变并切换到main。为解除同名分支的worktree占用，旧检出只在原HEAD解除分支关联（detached HEAD），文件和既有未提交差异保留；不能将其当成活跃main或清理其公共Git目录。升级分支保留历史，不因合并删除。
