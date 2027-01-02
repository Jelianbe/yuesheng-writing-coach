# 月笙写作教练（Yuesheng Writing Coach）

> AI 驱动的中文小说写作辅导工具 · **写作教练，不是写作助手**

月笙写作教练面向中文小说写作者，**不替你写句子，也不替你做创作决策**——而是通过「诊断 → 教学 → 训练 → 复盘」的闭环，帮你识别写作中的系统性问题，并提供针对性训练。

**定位**：不生成内容，只提升能力。

## 文档导航

| 想知道 | 看 |
|:--|:--|
| 怎么用、去哪里下载 | 本文件 |
| **诊断/教学是怎么走的**（机制说明 · 给评审者） | [`DIAGNOSIS-FLOW.md`](DIAGNOSIS-FLOW.md) |
| 改了什么、当前版本 | [`CHANGELOG.md`](CHANGELOG.md)（版本号真源 = `yuesheng-flutter/pubspec.yaml`） |
| 产品是什么、给谁用 | [`PRODUCT.md`](PRODUCT.md) · [`PROJECT-BRIEF.md`](PROJECT-BRIEF.md) |
| 怎么贡献、怎么跑门禁 | [`CONTRIBUTING.md`](CONTRIBUTING.md) |
| 安全边界与漏洞报告 | [`SECURITY.md`](SECURITY.md) |
| 行为准则 | [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) |
| 给 AI 协作者的入口 | [`AI-GUIDE.md`](AI-GUIDE.md) |

---

## 普通用户 · 只想装到手机上用

本应用是 **Android 手机应用**。用起来**不需要 GitHub 账号**，也不需要看懂下面任何技术内容。

**当前状态：已有可下载的正式版（Android APK）。**

最新版本、改了什么、怎么升级 —— 一律以 [`CHANGELOG.md`](CHANGELOG.md) 为准
（版本号真源 = `yuesheng-flutter/pubspec.yaml`，本文按项目纪律不复述具体数字）。

源码已经公开，但**「能拿到源码」不等于「能用上」**——下面这一节就是给不想自己构建的人准备的。

| 你是 | 怎么做 |
|:--|:--|
| 只想用 | 见下方「下载地址」 |
| 有 Flutter 开发环境 | 见下方「开发者 · 快速开始」，自行构建 |

### 下载地址

| 通道 | 地址 | 说明 |
|:--|:--|:--|
| **项目落地页**（推荐） | <https://yuesheng-trial.app.workbuddy.host/?sharecode=A6WIASPI6X> | 国内下载入口；在微信里打不开时选「在浏览器打开」 |
| **GitHub Releases**（备用） | <https://github.com/Jelianbe/yuesheng-writing-coach/releases/latest> | 每个版本一份说明 + 两个安装包 |

同一版本发两个包：**arm64 包**（约 40 MB，2018 年之后的手机基本适用）与**通用包**（约 90 MB，
含 arm64 / armeabi-v7a / x86_64，老 32 位手机或模拟器提示架构不兼容时用它）。两者签名相同、
可直接覆盖安装。具体版本号与变更以 [`CHANGELOG.md`](CHANGELOG.md) 为准。

> **覆盖安装前先看版本**：正式版与调试版（`flutter run` 装的、图标带 D 角标）**签名不同**，
> 签名不一致时 Android 会拒绝覆盖并报 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`。
> 遇到这种情况的处理方式（含数据是否会丢的提醒）写在 `CHANGELOG.md` 对应版本条目里。

**两点须知**

- **自带密钥（BYOK）**：需自备一家大模型服务的 API Key。应用**不内置密钥**，也**不经任何中转服务器**。
- **稿件不出手机**：小说草稿、诊断结果只写入本机数据库，不上传。

**首次配置步骤（装好之后怎么让它动起来）**

1. 打开应用，进底部标签「成长」，在页面的快捷入口区点「设置」。
2. 在「AI 账号」区新建账号：应用内置六家服务预设——DeepSeek、OpenAI、Kimi（月之暗面）、通义千问、智谱 GLM、豆包（火山方舟）；也支持自填兼容的 API 地址（baseUrl）。
3. 填入你在所选服务商官网申请的 API Key，点「测试连接」确认通了，保存。
4. 把该账号「设为默认」——应用同一时间只使用一个默认账号。

密钥本身只存进本机加密存储（不上传、不中转）；这一点和上面「两点须知」一样，源码可查。

> 你不需要「相信」上面两条 —— 这正是源码公开的原因：
> 手机应用是个黑盒，源码是唯一能让你（或任何人）自己验证「怎么说就怎么做」的通道。

---

## 仓库结构

| 目录 | 状态 | 说明 |
|:--|:--:|:--|
| **`yuesheng-flutter/`** | ✅ 活跃真源 | Flutter + Dart 实现，所有开发在这里进行 |
| `yuesheng-landing/` | 对外分发 | 产品落地页与发版台账（`RELEASES.md`）所在目录 —— 上方「下载地址」一节指向的就是它 |
| `yuesheng-writing-coach/` | 归档 | 早期 Electron + React 原型，已停止开发，仅作历史参考 |

> **给 AI 协作者**：若你是被要求修改本仓的 AI，先读 [`AI-GUIDE.md`](AI-GUIDE.md) ——
> 那里有代际纪律、已撤销命题清单与判据口径（摘要 + 指针，不含治理真源正文）。
> 本仓**有意不包含**治理真源；读到「引用了不存在的文件」时多半如此，**请先问，不要凭空补一份**。

---

## 核心能力

- **五阶段教学状态机**（`TeachingPhase`：P0 建立投入 → P1 暴露问题 → P2 训练循环 → P3 深度训练 → P4 复盘阶段）驱动对话流程；中文名真源 `yuesheng-flutter/lib/services/progress_service.dart`
- **诊断引擎**：分析写作片段，识别症候并排序（症候条数与编号范围以 `yuesheng-flutter/lib/types/syndrome_registry.dart` 及其 `syndrome_registry_records_*.dart` 为准 —— 按 `CONTRIBUTING.md` 纪律，本文不复述会漂移的数字）。**机制怎么走、怎么判别**见 [`DIAGNOSIS-FLOW.md`](DIAGNOSIS-FLOW.md)
- **训练框架**：解说 → 例证 → 确认 → 尝试 → 反馈，配套写作技法库按症候动态填充
- **能力图谱与训练推荐**：基于诊断结果推荐针对性训练，支撑进度追踪
- **学生模型**：基于本地数据库（drift/SQLite）的学习画像，记录诊断历史与训练进度
- **症候跨轮次历史引用**：诊断卡可回溯历史表现，标注好转或复发的进展

---

## 技术栈（yuesheng-flutter）

| 层 | 技术 |
|:---|:-----|
| 框架 | Flutter + Dart |
| 状态管理 | Riverpod |
| 持久化 | drift（SQLite） |
| 样式 | 设计令牌体系（竹青 `#2D5A52` 色系） |
| LLM 接入 | 多供应商适配（OpenAI 兼容 / DeepSeek / Kimi / 智谱 / 豆包等），支持自定义 baseUrl 与多账号 |
| 测试 | Flutter test（**用例数 / 文件数不复述**，以 `bash scripts/gate.sh` 实测为准） |

## 质量门禁

开发流程内置一整套质量门禁，`bash scripts/gate.sh` 一键全跑。

> **本文不复述门禁道数与用例数。** 按 `CONTRIBUTING.md` 的约定
> （「不要在本仓任何文档里复述会漂移的数字」），一切以脚本实测为准 ——
> 本节原写「六道门禁 / 2600+ 用例」，两个数都已漂移。

门禁道数、逐道命令与覆盖范围**一律以 `scripts/gate.sh` 头部注释为准**（本文不复述清单，避免与脚本漂移）。
静态分析复现请用 `dart analyze`，**勿用 `flutter analyze`**（后者会把 info 当 fatal，造出假红）。

---

## 开发者 · 快速开始

### 前置依赖

- Flutter SDK（稳定版）
- Android SDK / Xcode（移动端构建）

### 运行

```bash
cd yuesheng-flutter
flutter pub get
flutter run
```

### 测试

```bash
cd yuesheng-flutter
flutter test
```

---

## 发布状态

> **本节的历史写法（已订正）**：原文写「Git tag 最新 `v5.0.0` / GitHub Release `v1.4.0`」——
> 字面为真但严重误导（`v5.0.0` 只有 tag、无对应 Release；`v1.4.0` 是**已归档的 Electron 原型**，
> 其说明里的运行方式还是 `npm install`）。原文据此写下的「**当前应用尚未发布任何版本**」
> 也已失效 —— 下表一律以 `CHANGELOG.md` 为准。

| 标识 | 实际情况 |
|:--|:--|
| 应用版本号 | 真源 = `yuesheng-flutter/pubspec.yaml` 的 `version`（本文不复述，见 `CHANGELOG.md`） |
| Git tag | ⚠️ 存在**两代混用的历史编号**：已归档的 Electron 原型用 `v1.4.0` / `v3.9.0` / `v5.0.0` 一类编号，当前应用用 `v0.x.y`。**tag 号不能单独用来判断「这是不是当前应用」**，须与 `CHANGELOG.md` 交叉核对 |
| GitHub Release | ✅ 有，可下载。当前版本的说明与两个安装包发布在 Releases（以 latest 为准，见上文「下载地址」）。注意：**历史上两代编号并存**（如已归档 Electron 原型的 `v1.4.0`），**tag 号不能单独用来判断「这是不是当前应用」**，须与 `CHANGELOG.md` 交叉核对 |
| 安装包 | ✅ **当前应用已有正式发布的安装包**（Android APK）；具体版本与变更见 `CHANGELOG.md` |
| 发布形态 | **安装包**（非库）—— 见 `CHANGELOG.md` |
| 分发方式 | 通过**产品落地页**提供（落地页所在目录见上文「仓库结构」）。本仓库**不存放安装包**，构建产物目录在 `.gitignore` 内 |

---

## 反馈

欢迎通过 GitHub Issues 提交 bug 或功能建议。
