# 升级规则与执行流程（唯一维护源）

本文适用于任何AI或人工维护者。当前源码、分支及功能对照入口见[升级对照基线](UPGRADE_BASELINE.md)，开始工作前先走[接手流程](HANDOVER.md)。升级分类、执行顺序和记录模板检查只改本文；编号/行为映射归UPGRADE_BASELINE，差异采集和测试命令归WORKFLOWS，两级验收归ACCEPTANCE，材料归档归MATERIALS。其他入口引用对应维护源。

用户决定记录见[Docs提交5238784](https://github.com/wvjh3z/proxy-suite-docs/commit/5238784)（提交时间2026-10-29，记录所述决定日期2026-10-28，两者不混用）：每次升级FlClash底座、SDK、原生插件或其他可能改变运行行为的依赖后，必须检查代码，审计**我们自己的品牌A/B客户端**升级前后的功能、行为与逻辑变化。该要求适用于任何AI或人工维护者，不能由上游团队维护、上游原版正常、合并无冲突、编译成功或已有测试通过替代。

### 先按本项目实际使用方式分类，再决定适配

每次升级前必须先依据真实生产调用关系，将上游变化逐项归入下表，再确定迁移范围；升级后按同一清单复核。**上游更新清单不是本项目的产品需求清单，不逐项照搬。** 同一功能可能同时含自有业务层与复用底座层，应按层、品牌及平台分别判定；无法确认用途的项目标为待确认，不能默认算“未使用”。

| 分类 | 核查重点 | 处理要求 |
| --- | --- | --- |
| 直接复用的底座能力 | 例如内核、VPN/原生磁贴与快捷操作、系统代理/DNS、配置应用、可达底座子页和托盘菜单；分开核对品牌输入/身份接缝、底座执行、原生完成及外层错误处理。执行层复用不代表输入层没有接缝 | 适配确实影响本项目的变化，验证其符合品牌客户端已确认要求；不能把上游原版通过当作品牌适配已通过 |
| 我们自己的实现 | 例如品牌首页、出口IP检测、Xboard API竞速、加密订阅、更新流程、品牌图标；核对自有实现实际依赖的底座接口、状态与资源路径；按平台/布局及正式打包入口检查最终资源覆盖，不能由源码图片存在推断入包正确 | 保留自有产品逻辑，只适配确实变化的底层契约；上游新增同名功能、界面或默认策略不自动替换自有方案。需要改变自有行为时说明理由并遵守既有用户决策/授权 |
| 未使用的上游功能 | 生产入口范围包括品牌外壳可达的原版子页及其二级/更深页面、复用托盘/快捷操作、启动和后台动作；再查共用配置、数据库迁移、初始化、依赖与资源。不能只查lib/xboard直接引用 | 不为追随版本而新增入口或改变产品；存在间接影响时仍要适配并测试。“不接入”不等于擅自删除上游共享代码或拆散相互依赖的改动 |

例如，上游IP质量缓存不自动变成品牌出口IP的缓存策略；上游仪表盘简化不自动替换品牌首页；不自动采用上游图标，但必须核对品牌资源是否覆盖上游新增或变更路径。品牌支付只外跳第三方网页或应用，不因上游仍有二维码组件而恢复扫码支付；内置算法许可需独立核对。这些是分类方法的示例，不替代每次的源码核对。

### 每项功能的分层检查

按F功能组织，逐层记录：品牌输入/身份/默认值 → 底座动作 → 原生或数据库完成 → UI显示及失败恢复。至少覆盖正常、失败、取消/取代、暂停、启动守卫降级、旧数据和初始化路径；SAFE_MODE编译开关另行核对，当前正式入口未启用；返回true、收到应答、写入完成和内核生效分别解释。对共享配置同时比较新装默认、旧配置迁移、已有显式值和备份恢复，不能把默认值当所有用户的有效值。

启动守卫须区分Android的skipAutoSetup与clearProfile（清空当前选中ID，不删除Profile数据），不能用SAFE_MODE代称。

原生磁贴、Android启动器/外部应用快捷动作、受签名权限保护的广播、桌面托盘与全局快捷键、autoRun分别沿实际调用追踪；Android共用启动路径按host.tile()是否可用区分Dart转交与原生保存状态恢复，并单独核对停止路径，不能统称为首页按钮或普通桌面快捷方式。它们是否需要额外品牌门禁取决于已确认要求；发现未明确约束先登记，不因升级审查擅自增加限制。深链配置导入和Android文档提供器同样纳入外部入口审计，区分用户确认、系统权限、URI授权、数据写入和当前Profile选择。TV等保留入口与正式支持承诺、品牌资源完成度分开判断。启动守卫还须联查品牌冷启动订阅同步，不能仅证明bootstrap跳过initStatus就认定降级持续有效；风险见STATUS UB-GAP-16。

## 对照表维护

编号和字段定义只维护在[UPGRADE_BASELINE](UPGRADE_BASELINE.md#分类与证据用法)。沿真实调用链区分用户决定、维护约束、实现、限制；不把旧缺陷升级成产品要求，不以测试存在代替覆盖。用户要求附决定出处/记录日期；无法查明日期就标待确认，不编造。共享依赖变化即使没有文件重叠，也必须追踪消费者。

## 每次升级的实际顺序

1. 先登记旧品牌客户端提交、旧上游提交、新上游实际tag/commit、SDK固定引用与未提交差异。用户未指定/未授权升级的版本不得自动作为目标。上游克隆只读，不安装其依赖或运行构建。
2. 用Git对象保存上游改动清单、与旧品牌差异的重叠路径，以及品牌包/相对导入和export/part闭包报告；结合PATCHES、锚点核对底座反向调用品牌的接缝，并联查原生、资源和构建入口。简单直接导入筛选只作快速预览；按[WORKFLOWS的只读差异命令](WORKFLOWS.md#升级差异采集)执行。记录固定输入与dirty范围；筛选只是候选定位，不能自动认定不命中的文件无影响。

3. 按[MATERIALS的升级归档清单](MATERIALS.md#升级证据归档)保存输入和输出。按[逐项登记办法](#逐项登记与漏项检查)先列项，再对照上游改动→实际消费者→品牌规则→平台入口。不能只看 Git 报告冲突的文件。每项在本次记录写明采用、保留自有、不接入或待确认。
4. 新增、调整、移除接缝先告知具体文件、用途、必要性、平台及类型；新接缝/依赖按当前授权取得用户决策，已授权不重复询问。PATCHES/FLCLASH_ANCHORS仍是机器登记唯一源，不把功能表当白名单。已启用的 `.githooks/pre-commit` 对所有非空提交检查暂存锚点和接缝白名单；未触发手动 CI 或未运行钩子不构成通过证据。
5. 小批适配后先检查源码，再执行适当轻量回归和已授权主机预检。升级交付须在授权且有环境的主机按WORKFLOWS执行完整锚点及接缝白名单守卫，记录真实上游基线与结果；未执行标为待验，不恢复本机工具链。macOS/iOS无设备或无Runner结果时保留缺口，不拿Linux主题模拟代替原生验证。
6. 按[ACCEPTANCE两级门槛](ACCEPTANCE.md#升级合并与发布门槛)分别判断可合并、可发布；取得对应授权后按[WORKFLOWS合并步骤](WORKFLOWS.md#合并升级成果到-main)操作。合并、构建、草稿上传、公开发布是不同动作，不相互推导授权。
7. 每次失败更新[构建失败经验](../build-failures/README.md)，按底座版本归档实际修复及正负控。构建后的APK/EXE/AppImage/DMG、匹配符号和设备行为是独立验收。资源目前并非全自动覆盖：Android 最终 APK 的 Flutter 应用内 logo 已由 `tool/check_fallback_assets.py` 比对所选品牌源字节；该检查不验证启动器、横幅、通知小图标或设备实际呈现，这些资源仍须按 BUILD_RELEASE 的专项成品步骤核验，不能以源图存在或CI通过替代。

先从[上游变化路径反查行为](WORKFLOWS.md#从变化路径反查行为)，再从下方清单反查未改动的品牌消费者。只做前者会遗漏跨层行为，只做后者会遗漏尚未建号的新功能。准备时先生成旧品牌清单，适配和交付阶段都要回看两边的差集。

## 逐项登记与漏项检查

**每次升级在合入上游或开始适配前**，必须在已冻结的旧品牌检出运行下面这版命令。把标准输出的完整章节（含标题、表头和待核行）放入本次 `behavior-differences.md`，同批 README 记录生成清单所用的客户端提交及未提交差异。不得等构建完成后再倒填起点。只保留一个 `## 本次升级逐项记录` 章节，表内不插空行；历史和示例放到其他章节。每行首格先写单个编号，后接空格和具体品牌、平台或场景。相同编号可以按分支拆行。P/S/U/UB-GAP 可明确引用对应 F 行及其证据，补充平台差异、接线、间接影响或缺口。仅用于新升级，不重写既往档案。

1. **改之前**：先记旧品牌源码入口、实际输入和可观察结果。旧包绑定未取得时，分别标出源码参考和真实包身份。记录无改动品牌文件的底座依赖，参照[未修改的品牌消费者](https://github.com/wvjh3z/proxy-suite-docs/blob/main/evidence/upgrade-v0.9.5/behavior-differences.md#未修改的品牌消费者)。
2. **适配中及改后**：从上游完整差异反查旧清单之外的新增、删除、改名和重构。新增项按三原则判断是否接入及间接影响；删除或重构项沿旧调用者找到替代入口，核对默认值、旧数据、返回值和副作用。没有替代入口也要记录影响，不能删除旧行或复用旧编号掩盖差异。将新发现的独立行为补入候选基线及本次记录。逐项写清正常路径、最可能失效的一条旧行为和验证入口；无影响写依据，未执行写原因、影响和下一步。源码、模拟、真实产物和设备证据分开。
3. **交付前**：用同一版命令和同一个 `RECORD` 绝对路径，分别在冻结旧检出和候选检出执行，`OTHER_BASELINE` 填对方的基线文件绝对路径。核对两份来源确实对应不同阶段。脚本同时检查并集，拒绝两边都未登记的编号；有新增或退役时在同批 README 说明原因，保存两次输出、各自提交和基线摘要。之后按 [ACCEPTANCE](ACCEPTANCE.md#升级合并与发布门槛) 判断实际证据，不能仅凭脚本成功宣称逐项核查、合并或发行完成。

从客户端根执行。两变量均空时只打印[待核模板](#本次升级记录模板)，不写文件。单边预检填 `RECORD='/实际路径/behavior-differences.md'`；交付复验再填 `OTHER_BASELINE='/另一检出/docs/maintainers/UPGRADE_BASELINE.md'`。以各自检出的动态统计为准。例如 `29ac7572` 是 77 个编号，工作区新增 UB-GAP-28 后为 78 个。若旧检出没有同格式基线，先从真实旧源码补建并注明回溯依据，不得把候选文件复制过去冒充旧清单。

```bash
RECORD=''
OTHER_BASELINE=''
python3 -B - "$RECORD" "$OTHER_BASELINE" <<'PY'
import collections, hashlib, html, pathlib, re, sys, unicodedata

def visible(lines):
    fence, comment = '', False
    for i, line in enumerate(lines):
        if fence:
            if line.strip().rstrip(fence[0]) == '' and len(line.strip()) >= len(fence):
                fence = ''
            continue
        if not comment and '<!--' in line and line.lstrip().startswith(('|', '#', '<a ')):
            sys.exit(f'请将标题、编号行或锚点中的注释移至独立行：{i+1}')
        if comment or '<!--' in line:
            comment = line.rfind('<!--') > line.rfind('-->') if '<!--' in line else '-->' not in line
            continue
        block = re.match(r'^ {0,3}(`{3,}|~{3,})', line)
        if block:
            fence = block[1]
        else:
            yield i, line.rstrip()
    if fence or comment:
        sys.exit('存在未闭合的代码围栏或注释，请先复核')

def columns(line):
    line = line.rstrip()
    if not (line.startswith('|') and line.endswith('|')):
        return []
    return [c.strip() for c in re.split(r'(?<!\\)\|', line[1:-1])]

def inventory(path):
    source = path.read_bytes()
    base = '\n'.join(line for _, line in visible(source.decode('utf-8').splitlines()))
    # First detect noncanonical IDs. A strict extractor alone silently drops
    # Markdown that still looks like a numbered row in a rendered table.
    for line in base.splitlines():
        if re.match(r'^\s*###\s+[*_`\[]*F\d+', line) and not re.match(r'^### F[0-9]{2,} ', line):
            sys.exit(f'功能标题须以 ### F编号 开头：{line[:60]}')
        if '|' not in line:
            continue
        lead = line.lstrip()
        cell = lead.removeprefix('|').split('|', 1)[0].strip()
        if re.match(r'^[*_`\[]*(?:[PSU]|UB-GAP-)\d+', cell) and not re.match(
                r'^\| (?:[PSU]|UB-GAP-)[0-9]{2,} ', line):
            sys.exit(f'基线编号须左对齐、保留首竖线并使用裸编号：{line[:60]}')
    def section(heading):
        hits = list(re.finditer('^' + re.escape(heading) + '$', base, re.M))
        if len(hits) != 1:
            sys.exit(f'{path} 缺少或重复章节：{heading}')
        return base[hits[0].end():].split('\n## ', 1)[0]
    main = section('## 主链路逐项对照')
    starts = list(re.finditer(r'^### (F[0-9]{2,})[ \t]+\S.*$', main, re.M))
    features = [m[1] for m in starts]
    index = main.partition('\n### ')[0]
    nav = [columns(line) for line in index.splitlines() if line.startswith('| [F')]
    anchors = re.findall(r'^<a id="(f\d+)"></a>$', base, re.M)
    if (any(len(c) != 3 or not all(c) for c in nav)
            or [c[0] for c in nav] != [f'[{k}](#{k.lower()})' for k in features]
            or anchors != [k.lower() for k in features]
            or re.findall(r'^### (F\d+)\b', base, re.M) != features):
        sys.exit('功能目录、标题或锚点不一致，先核对编号及顺序')
    for i, heading in enumerate(starts):
        key = heading[1]
        if not main[:heading.start()].rstrip().endswith(f'<a id="{key.lower()}"></a>'):
            sys.exit(f'{key} 的锚点须紧靠其标题')
        end = starts[i+1].start() if i+1 < len(starts) else len(main)
        fields = re.findall(r'^- \*\*([^*\n]+)\*\*：[ \t]*\S', main[heading.end():end], re.M)
        for field in ('归类／要求','当前品牌实现','依赖／平台／接缝','回归入口与必测分支','限制／状态'):
            if fields.count(field) != 1:
                sys.exit(f'{key} 缺少或重复字段：{field}')
        if sum(f.startswith(('原版', '上游对照')) for f in fields) != 1:
            sys.exit(f'{key} 请提供一条有版本依据的上游对照；无对应实现也写明范围')
    groups = {
        'P': ('### 各平台安装/退出边界', 4),
        'S': ('## 接缝与复用锚点索引', 3),
        'U': ('## 未使用功能与待核对的间接影响', 3),
        'UB-GAP-': ('## 缺口索引与证据边界', 3),
    }
    rows, primary, supplements = [], set(), set()
    for prefix, (heading, width) in groups.items():
        for line in section(heading).splitlines():
            if not re.match(r'^\|\s*' + prefix + r'\d', line):
                continue
            cells = columns(line)
            match = cells and re.fullmatch('(' + prefix + r'[0-9]{2,})(?:\s+(.+))?', cells[0])
            if (not match or len(cells) != width or not all(cells)
                    or (prefix != 'UB-GAP-' and not match[2])):
                sys.exit(f'{path} 编号或列数异常：{line[:60]}')
            key, label = match.groups()
            rows.append(key)
            if prefix == 'S':
                (supplements if (label or '').startswith('/') else primary).add(key)
    if supplements - primary:
        sys.exit(f'S 组只有补充定位，没有主行：{sorted(supplements - primary)}')
    seams = [tuple(columns(l)[:2]) for l in section(groups['S'][0]).splitlines()
             if re.match(r'^\|\s*S\d', l)]
    if len(set(seams)) != len(seams):
        sys.exit('S 组入口及定位重复，请核对是否复制了同一行')
    all_rows = re.findall(r'^\|\s*((?:[PSU]|UB-GAP-)\d+)\b', base, re.M)
    if collections.Counter(rows) != collections.Counter(all_rows):
        sys.exit('发现归属章节外的编号行；历史样例请置于代码围栏内')
    unique = features + [key for key in rows if not key.startswith('S')]
    if len(set(unique)) != len(unique):
        sys.exit('基线中有重复编号；仅 S 组可在补充定位表重复出现')
    keys = list(dict.fromkeys(features + rows))
    counts = collections.Counter(re.sub(r'\d+$', '', k) for k in keys)
    if set(counts) != {'F', 'P', 'S', 'U', 'UB-GAP-'}:
        sys.exit('基线格式或编号组变化，先人工核对入口')
    print(path, hashlib.sha256(source).hexdigest(), dict(counts), '共', len(keys), file=sys.stderr)
    return keys

local = pathlib.Path('docs/maintainers/UPGRADE_BASELINE.md')
required = inventory(local)
if sys.argv[2]:
    other = pathlib.Path(sys.argv[2])
    if not sys.argv[1] or not other.is_absolute() or other.samefile(local):
        sys.exit('双边复验需指定记录和另一检出的基线绝对路径')
    peer = inventory(other)
    print('仅本侧', sorted(set(required)-set(peer)), '仅对侧', sorted(set(peer)-set(required)))
    required = list(dict.fromkeys(required + peer))
title = '## 本次升级逐项记录'
header = '| 功能ID / 平台 / 品牌 | 上游变化及提交 | 本项目调用证据 | 分类 | 旧品牌行为→目标行为 | 用户决定 / 处理 | 代码与接缝 | 测试 / 成品 / 设备证据 | 未确认及影响 |'
divider = '|' + ' --- |' * 9
if not sys.argv[1]:
    print(title, '', header, divider, sep='\n')
    for key in required:
        print('| ' + key + ' 待填写 |' + ' 待填写 |' * 8)
    sys.exit()

record_path = pathlib.Path(sys.argv[1])
if not record_path.is_absolute():
    sys.exit('请用同一份记录的绝对路径')
record = record_path.read_text(encoding='utf-8')
lines = record.splitlines()
starts = [i for i, line in visible(lines) if line == title]
if len(starts) != 1:
    sys.exit('需且仅需一个正式记录章节：' + title)
start = starts[0] + 1
while start < len(lines) and not lines[start].strip():
    start += 1
if [columns(line) for line in lines[start:start+2]] != [columns(header), columns(divider)]:
    sys.exit('请保留生成的九列表头和分隔行')
seen, entries, pending = set(), set(), []
def placeholder(value, column):
    text = re.sub(r'<[^>]+>', '', html.unescape(value))
    text = re.sub(r'\[([^\]]*)\]\([^)]*\)', r'\1', text)
    text = ''.join(c for c in text if unicodedata.category(c) != 'Cf').strip(' \t`*_~').strip()
    if column == 3 and text == '待确认':
        return False
    if column == 0 and re.match(r'^(?:[FPSU]|UB-GAP-)\d+\b', text):
        return True
    return not text or re.fullmatch(r'[-–—.…?？_*\s]+|TODO|TBD|待填(?:写)?|待确认|未执行|不适用', text, re.I)
gap = False
for number, line in enumerate(lines[start+2:], start+3):
    line = line.rstrip()
    if re.match(r'^#{1,6}\s', line):
        break
    if not line:
        gap = True
        continue
    cells = columns(line)
    row = cells and re.fullmatch(r'((?:[FPSU]|UB-GAP-)\d+)\s+\S.*', cells[0])
    entry = tuple(cells)
    if (gap or not row or len(cells) != 9 or entry in entries or '待填写' in line or '<!--' in line
            or placeholder(cells[0].split(maxsplit=1)[1], 0)
            or any(placeholder(cell, i) for i, cell in enumerate(cells[1:], 1))):
        pending.append(number)
        gap = False
        continue
    seen.add(row[1])
    entries.add(entry)
missing = sorted(set(required) - seen)
extra = sorted(seen - set(required))
print('缺编号', missing, '格式异常或占位行号', pending, '清单外编号', extra)
sys.exit(bool(missing or pending or (sys.argv[2] and extra)))
PY
```

**格式边界**：F 目录三列，显式锚点紧邻对应标题。每项保留六个 `- **字段**：正文`：归类／要求、原版或上游对照、当前品牌实现、依赖／平台／接缝、回归入口与必测分支、限制／状态。新增功能用“上游对照＋实际版本”标明依据，不复制旧版编号；没有上游实现也要写明。P/S/U/UB-GAP 只在各自章节登记，编号至少两位；同一 S 组可有多个不同入口，前两列组合须能区分，`Sxx / Fxx` 补充定位必须有主行。注释放在正文独立行，历史表格示例放代码围栏。变更格式须同步检查命令并用两版真实基线复验。

**记录边界**：单元格中的竖线写成 `\|`，表后说明另起标题。可分平台拆行，不得复制完全相同的行、插入 HTML 注释或只填破折号、问号、TODO。分类可为“待确认”，其他列说明待确认内容及影响；未执行或不适用须写原因。单边预检只报告清单外编号，双边复验则拒绝。两份基线和记录都未登记的功能仍须从上游差异反查。脚本不判断覆盖深度、结论真假或风险是否已接受。不得把历史引用、样例、测试名称或全绿构建当作当前结果。

**改检查规则时的最小演练**：只在临时副本做。以 78 项快照为例，候选在五个编号组各加一个不同编号、移去一个旧项，应得 82 项；共用记录必须含 83 项，不得删掉旧侧独有项。互换基线，分别抽掉 6 个差集编号中的任一个都应报出该编号。再试保留 F 标题但删正文、把锚点移到其他标题、用 S 补充定位替代主行。正控保留同组同功能但不同机器定位、按平台拆行和有原因的未验记录。只在错误指向预设缺陷时才算负控通过；路径缺失、程序异常不计。新版本按实际数量重算。

## 本次升级记录模板

以下是模板字段，不是当前结果或可执行配置。按MATERIALS规定的Docs/evidence/upgrade-<版本>/behavior-differences.md归档并填真实值，未取得证据写“待确认”及影响，不用示例值替代：

| 功能ID / 平台 / 品牌 | 上游变化及提交 | 本项目调用证据 | 分类 | 旧品牌行为→目标行为 | 用户决定 / 处理 | 代码与接缝 | 测试 / 成品 / 设备证据 | 未确认及影响 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 待填写 | 待填写 | 待填写 | 复用/自有/未使用/待确认 | 待填写 | 待填写 | 待填写 | 未执行 | 待填写 |

**填写示例（v0.9.5 发布后回溯，非当时验收）**。示例刻意选择一个“功能仍能打开，但实际值改变”的场景。新批次应在本次记录表中使用自己的提交、测试和缺口，不复制此行充数。

| 功能ID / 平台 / 品牌 | 上游变化及提交 | 本项目调用证据 | 分类 | 旧品牌行为→目标行为 | 用户决定 / 处理 | 代码与接缝 | 测试 / 成品 / 设备证据 | 未确认及影响 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| F23 A/B 四端 · 关闭始终查找进程 | `be847366 → deba70d8`，通用设置开关及 `FindProcessMode` 枚举变更 | 品牌设置 → `XbNativePageAdapter` → `GeneralView._connectionItems` 所在设置页 | 复用底座 | `23d710c5` 关闭写 `off` → A62/B63 写 `strict`；旧值与缺键也取 `strict` | 按现行底座记录，不能把关闭解释为完全禁用 | `lib/views/config/general.dart`、`lib/models/clash_config.dart`；S09 只定位外壳 | `xb_settings_page_test.dart` 证明模拟环境能进入通用页；枚举转换按源码核对 | 待验旧偏好冷启、切换后重开及 Core 实际参数；未证实旧用户体验等价 |

验收判定以ACCEPTANCE为唯一门槛。记录不要求所有行强写“通过”：已明确接受的差异和暂缓项也可作为交付边界，但未解释的关键行为变化、隐含权限或缺少必要验证不能静默略过。涉及实现或测试入口变化时核对相应回归与基线；纯文档纠错不要求无关的测试或生产代码改动。
