# check_dead_wiring.py — 只写不读 / 只读不写 静态接线检测

## 0. 入库说明（2026-12-20 · 夜间巡检批）

- **位置**：`yuesheng-flutter/tool/dead_wiring/`（5 个标准库模块 + 本 README）。
- **默认扫描根已改**：原稿默认扫「90f01918 导出快照」，入库后默认扫**本仓工作区**
  （`tool/dead_wiring/` 上两级 = `yuesheng-flutter`）。理由：本工具若将来接门禁，
  运行时点必然是「推送前、工作区已干净」，那时工作区 == HEAD，扫工作区没有基准偏置；
  而快照方案要求每轮多一次 `git archive` 导出（几十秒 + 磁盘），不适合放进门禁。
  工作区正被别的施工方改脏时，**显式传 `--root` 指向导出快照**（第 2 节命令照旧可用）。
- **本批没有接门禁，也不打算偷偷接**：接入会让门禁第一天就红——
  既有 `tool/wiring_baseline.json` 只人工登记了 6 列，本工具在 90f01918 与
  `a04c76e4` 两处实测都是 16 条（判据内 13 条），基线外**多出 7 条未人工精核**的
  db 列。按 README 第 7.2 节与项目「检出即豁免不允许」的规矩，这 7 条必须先逐条
  走查（真退化 → 登记豁免并写 reason；撞名/间接消费 → 在工具侧收敛），才能接线。
  在此之前它只是一个**可复跑的取证工具**，跑它出的红**不阻断任何流程**。
- **三件待舰长裁的事**：① 7 条基线外新检出逐条定性；② 基线文件归属（`tool/` 还是 `.ai/`）
  与豁免记录格式；③ 接哪一档门禁（README 第 7.1 节建议 full 固定 + fast 可选提示）。
- 一次实测读数留档：`.ai/reports/2026-12-20-死写入检测-读数.json`（工作区 1437 个
  `.dart`，16 条 / 判据内 13 条）。

## 1. 用途与一句话口径

月笙产品里反复出现一类隐性退化：某个 KV 键 / drift 列 / Provider 状态 / 回调
参数，一侧写了（或声明了），另一侧在人工代码里零消费。这类问题没有编译错误，
只能靠走查；本脚本把它落成**机械判据**：在提交快照上做近似的声明面 + 读写面
对账，输出不对称条目。

- 这是**静态近似**，不是调用图，也不做 Dart 类型推断；结构性盲区见第 6 节。
- 工具只判不拆：不改被扫目录、不联网、不引第三方依赖。
- 每条目给 `high / medium / low` 置信度；`low` 一律进「存疑区」，**默认不进判据**
  （撞名误报集中在这一档，需人工精核）。

## 2. 仓库路径口径（实测，避免下一个人踩）

- 仓根是 `D:\ai-teacher`；产品代码在 commit 树里带前缀 `yuesheng-flutter/`。
  所以快照内文件相对路径形如 `yuesheng-flutter/lib/...`，**不要**写成 `tool/...`
  那一类无前缀路径（会 404）。
- 本次扫描基准是提交 `90f01918` 的导出快照，**不是工作区**：工作区此刻有脏改动
  （13 改 + 4 新增的并集），在工作区上扫会把基准搞错。
- 快照导出（PowerShell 自带 `tar`）：

```powershell
git -C D:\ai-teacher archive --format=tar 90f01918 yuesheng-flutter | tar -x -C <临时目录>
# 解出 <临时目录>\yuesheng-flutter\lib\...
# --root 指到 <临时目录>\yuesheng-flutter
```

实测：archive 在含中文文档文件名的树上报编码警告（rc=1），但产品 `.dart` 文件
解包完整；本工具只扫 `.dart`，非 dart 的词表 JSON 缺漏不影响判定。

- `--root` 缺省值：脚本同目录下的 `snapshot\yuesheng-flutter`。

## 3. 四类目标与识别规则

### 3.1 `kv` — app_state KV 键

- 扫描面：`lib/data/repositories/app_state_repository.dart`。
- 写侧：`setValue('<key>', …)`、`key: '<key>'`。
- 读侧：`getValue('<key>')`、`.key.equals('<key>')`。
- 常量键解析：`const String x = 'literal'` / `static const String _xKey = '...'`
  先收成全局常量表，再把读写侧的常量名解析回字面量；解析不到的保留原名、降置信度。
- 正则在**整段掩码文本**上 `finditer`（不逐行），避免 `setValue(\n 'key'` 这类
  换行参数漏抓；行号由起点之前的换行数推出。
- 动态拼键（含 `$`，如 `eval_round:$sessionId`、`volume_collapsed_$id`）不收：
  拼出来的键追不到消费者，记盲区（6.1）。

### 3.2 `db_column` — drift 列

- 声明：`(TextColumn|IntColumn|BoolColumn|DateTimeColumn|RealColumn) get <名> =>`，
  只取表定义 `tables_*.dart`；生成物 `database.g.dart` 不扫。
- 引用面限定 `lib/`，`test/` 内夹具引用不计入生产活性。
- 写点：Companion 字段 `\b(\w+)\s*:`。
- 读点：`.(\w+)(?!\s*\()`，排除 `.方法(` 撞名（如 `config.isEnabled(...)` 是
  别的对象上的同名方法，不是列读取）。
- 通用撞名词（id / title / content / status …）压 `low`。
- 性能口径：单遍分词 + 字典查表（旧实现「列 × 文件 × 行」三层 `re.search`
  分钟级卡死，已废弃）。

### 3.3 `provider` — notifier 状态

- 声明：`xxxProvider = StateNotifierProvider<Store, State>(...)`、
  `NotifierProvider` / `AsyncNotifierProvider` / `StateProvider` 等，允许
  `.family` 后缀（`StateNotifierProvider.family<Store, State, Arg>`）。
- 写点：notifier 类体内 `state =` / `state.copyWith`；外部 `<provider>.notifier)`
  方法调用（写侧表面）。
- 读点：类体内对 `state` 的 RHS 访问；外部 `ref.watch(...)` / `ref.read(...)` /
  `ref.listen(...)`（允许 `<int>` 一类泛型实参）。类体内自读 `state` 也算消费，
  避免把「经内部自读存活」的 provider 误判成只写。
- 纯值 Provider（`Provider` / `FutureProvider` / `StreamProvider`）设计上无写侧，
  **排除出判据**（盲区 6.6）。

### 3.4 `callback` — 回调参数

- 参数形态：`Future<void> Function(...)`、`void Function(...)`、
  `Future<X> Function(...)`、`VoidCallback?`。
- 声明跨类收集：widget 回调字段挂在 widget 类、使用在 State 类；顶层函数参数
  同理（同一文件内 pass-through）。
- 除声明行外，裸标识符出现即算已接：覆盖 invoke `x()`、relay `x:`（向下传给
  子组件 / 服务）、值侧传参、位置传参 `f(x)`、`widget.x`。
- 构造函数绑定 `this.x` 先剥掉，不算消费。
- 降档：abstract 契约方法参数 → `low`；无 `build(` 的回调包数据类 → `medium`。

## 4. 条目 schema

```json
{
  "type": "kv | db_column | provider | callback",
  "name": "条目名（callback 为 类名.参数；顶层函数记 <fn>.参数）",
  "verdict": "write_only | read_only | unreferenced | unwired_callback",
  "confidence": "high | medium | low",
  "writes": ["file:line"],
  "reads": ["file:line"],
  "note": "补充说明（可空）"
}
```

- 基线 key 取 `(type, name)`，**不取行号**（行号随施工漂移，不参与豁免匹配）。
- 落盘 JSON：`ensure_ascii=False, indent=2, sort_keys=True`，LF 换行；条目按
  `(类型, 名称)` 排序、行号升序，保证两次跑 byte 一致。
- `--json` **一律落全量**：基线过滤只影响终端展示与退出码，不落盘裁剪
  （对齐 `tool/check_r019.py` 的教训，防「基线自己清空自己」假绿）。

## 5. 90f01918 快照实测读数

扫描目录：`D:\ai-teacher\.ai\tmp\night-batch\snapshot\yuesheng-flutter`
（1376 个 `.dart` 文件）。两次全量扫描 byte 一致。

| 类型 | high | medium | low | 合计 |
|---|---:|---:|---:|---:|
| kv | 0 | 0 | 0 | 0 |
| db_column | 8 | 3 | 2 | 13 |
| provider | 0 | 0 | 0 | 0 |
| callback | 1 | 1 | 1 | 3 |

判据内（high + medium）13 条；存疑 low 3 条；合计 16 条。

### 5.1 db_column（13）

**high — write_only（8）**

| 列 | 写点 |
|---|---|
| attitudePreference | `lib/data/repositories/teaching_state_repository.dart:91`, `:102` |
| diagnosisSummary | `lib/data/repositories/session_repository.dart:40`, `lib/data/repositories/diagnosis_repository.dart:866` |
| filePath | `lib/services/database_backup_service.dart:88`, `:97`, `:357` |
| fileSize | `lib/services/database_backup_service.dart:89`, `:98`, `:358` |
| firstSeenAt | `lib/features/character/character_list_view.dart:66`, `lib/features/world/world_fact_list_view.dart:99`, `lib/data/repositories/world_fact_repository.dart:107`, `lib/data/repositories/character_fact_repository.dart:148`, `lib/data/repositories/world_fact_repository.dart:161`, `lib/data/repositories/character_fact_repository.dart:205`, `lib/services/diagnosis_committer.dart:901` |
| keySnippet | `lib/services/material_entry_service.dart:52`, `lib/data/repositories/material_entry_repository.dart:64` |
| resolvedChapterSortOrder | `lib/data/repositories/subplot_fact_repository.dart:44`, `:56`, `:98`, `:125`, `lib/services/diagnosis_committer.dart:1054` |
| sourceChapterId | `lib/data/repositories/outline_repository.dart:120`, `lib/services/outline_service.dart:273`, `lib/services/diagnosis_committer.dart:688` |

**medium — write_only（3）**

| 列 | 写点 |
|---|---|
| decidedAt | `lib/data/repositories/record_entry_repository.dart:84` |
| errorMessage | `lib/services/database_backup_service.dart:360` |
| sourceCredibility | `lib/data/repositories/material_entry_repository.dart:62` |

**low — 存疑（2）**

| 列 | verdict | 说明 |
|---|---|---|
| isEnabled | unreferenced | 表定义之外零引用；同名方法撞名已排除，落 low |
| language | write_only | `lib/data/repositories/manuscript_repository.dart:43`；通用撞名风险，落 low |

### 5.2 callback（3）

| 置信 | 条目 | 定位 | 说明 |
|---|---|---|---|
| high | `<fn>.onStream` | `lib/services/editor_service.dart:73` | 顶层函数参数；注释自述「onStream 不再回调（签名保留兼容既有调用方）」，真阳性 |
| medium | `SendMessageCallbacks.onStream` | `lib/services/chat_message_types.dart:32` | 回调包数据类；回调由生产者在类外部触发，类体内不调 |
| low | `PlatformQuotaChannel.onDelta` | abstract 契约方法参数 | 实现类在外部，本类体内不可见 |

> 行号取自 90f01918 快照；与既有基线登记的行号可能存在少量漂移，以快照源码为准。

### 5.3 与既有 `tool/wiring_baseline.json` 对照

既有人工 lv2c 基线登记 6 列：`isEnabled`（dead）、`attitudePreference`、
`decidedAt`、`diagnosisSummary`、`errorMessage`、`sourceCredibility`（write_only）。
本工具复现全部 6 条（`isEnabled` 落 unreferenced low，其余 5 条 write_only）。

基线外新检出 7 条 db 列：`filePath`、`fileSize`、`firstSeenAt`、`keySnippet`、
`language`、`resolvedChapterSortOrder`、`sourceChapterId`。这些**尚未人工精核**，
接入门禁前需逐条走查，确认为退化再登记豁免，确认是撞名/间接消费则在工具侧收敛。

## 6. 盲区与误报面

1. **动态拼 KV 键不可见**：含 `$` 的拼接键不收，拼出来的键既追不到消费者，
   也漏报。
2. **wrapper / adapter / extension 间接消费不可见**：经 map、List、回调转发
   一层的消费，正则只看裸标识符与 `.字段` 访问，跨方法/跨对象转发可能算漏。
3. **生成物 `database.g.dart` 不扫**：build_runner 产出、人工不可改；若列只在
   生成物里被引用，工具侧看不到（漏报面）。
4. **接收方类型不解析**：不做 Dart 类型推断，`.x` 访问到哪一类对象不判；
   跨类同名字段撞名会造成假读点（假绿），也可能假写点。通用撞名词压 low。
5. **provider 状态对象内部字段级盲区**：工具判整个 provider 状态是否被
   watch / notifier，不拆 State 对象里哪个字段只写不读。
6. **纯值 Provider 从不被 watch 不报**：`Provider` / `FutureProvider` /
   `StreamProvider` 设计上无写侧，已排除出判据。
7. **abstract 契约 / 回调包已降档**：契约方法参数 low、回调包 medium，不进
   高置信判据。
8. **test/ 引用不计活性**：测试夹具里的读写不算消费，避免测试双标把生产退化
   洗白。
9. **字符串内 JSON 键残余误报**：`标识符:` 写点正则会捞到字符串内 JSON 键，
   残余误报由 low 档兜底。

### 误报源排序（当前判断）

1. **最大**：drift 列名与同名局部变量 / JSON 键 / 他类字段撞名（`.字段` 不解析
   接收方类型）；low 档兜底。
2. **其次**：接收方类型不解析导致的跨类字段撞名。
3. **再次**：wrapper / extension 间接转发未识别，可能形成假读点（偏假绿方向）。

## 7. 门禁接入建议

### 7.1 档位

- 单遍分词、1376 文件秒级完成，无网络、无三方依赖，可放 **full 档**固定；
  fast 档可作为可选提示。接入前先用第 8 节负向验证。

### 7.2 基线文件

- 位置：`.ai/` 或 `tool/` 下，格式 `{"entries":[{"type":..,"name":..}]}`。
- key = `(type, name)`，不含行号。
- 存量豁免必须带人工精核记录（对齐既有 `wiring_baseline.json` 的 `reason` 口径）；
  工具不允许仅凭「检出即豁免」。

### 7.3 退出码

| rc | 含义 |
|---|---|
| 0 | 判据内无问题（存疑 low 单列，不卡） |
| 1 | 有基线外新增；全量模式下有 high/medium 问题 |
| 2 | fail-closed：root 不存在、分母 0、基线损坏 |

### 7.4 负向验证（接门禁前必做）

1. `python check_dead_wiring.py --selftest`，四条夹具全过、rc=0。
2. 把一条 high 写进基线 → 应 rc=0；从基线删掉 → 应 rc=1。
3. 构造一个只读字段 / 只写键夹具，确认能被对应判据检出。
4. 对同一快照连跑两次 `--json`，diff 应 byte 一致。

### 7.5 红线（边界）

- 只读被扫目录；不写 `yuesheng-flutter/lib/`、`yuesheng-flutter/tool/`、
  `yuesheng-flutter/scripts/gate.sh`。
- 不做任何 git 索引操作（add / commit / stash / checkout）；不跑 `gate.sh`。
- 不联网；不引入第三方依赖。

## 8. 运行方式

```powershell
# 内置自测（四条正反夹具）
python check_dead_wiring.py --selftest

# 全量扫描 + 落盘全量 JSON
python check_dead_wiring.py --root .\snapshot\yuesheng-flutter --json dead_wiring_report.json

# 基线模式：存量豁免，只卡基线外新增
python check_dead_wiring.py --root .\snapshot\yuesheng-flutter --baseline tool\wiring_baseline.json
```

## 9. 模块拆分说明

单文件上限 400 行，按域拆为 5 个纯标准库模块：

| 文件 | 行数 | 职责 |
|---|---:|---|
| `check_dead_wiring.py` | 242 | CLI 入口、参数、基线装载、终端展示、落盘、selftest 夹具 |
| `dw_code.py` | 106 | 源码装载、注释剥离、常量键表、共享行号 helper |
| `dw_db.py` | 166 | kv 键 + drift 列扫描 |
| `dw_state.py` | 218 | provider/notifier + 回调参数扫描 |
| `dw_scan.py` | 24 | `scan_root` 聚合与稳定排序 |

`dw_scan.py` 只做装配；四类扫描各自独立，新增一类目标时在对应域模块内加函数、
在 `scan_root` 挂接即可。
