// ─────────────────────────────────────────────────────────────
// quick_prompt_catalog — 空会话首屏建议提示词（D 方案 UI 层目录）
//
// 口径（T-20261213-07 D 方案 v2）：
//   · 类一 starter：文案必须落入 skills_beginner_p5.dart:27 的 N0 四簇原词
//   · 类二 technique：指向具体技法/方法，覆盖 N1–N4，且不得含 N0 四簇短语
//   · 文案只在 UI 层，不注册 skill、不进 prompt、不写库；点击后作为普通用户
//     消息经 teaching.handleSend 发送
// ─────────────────────────────────────────────────────────────

/// 建议提示词类别：类一新手入口 / 类二技法索取。
enum QuickPromptCategory { starter, technique }

/// 新手路径阶段（仅目录分组与测试断言用，不进 prompt）。
enum QuickPromptStage { n0, n1, n2, n3, n4 }

/// N0 激活四簇原词（与 skills_beginner_p5.dart:27 对齐）。
const List<String> kBeginnerTriggerPhrases = <String>[
  '我从来没写过',
  '写了几行就写不下去',
  '不知道从哪里开始',
  '觉得自己写得不好',
];

const String kQuickPromptHeader = '可以这样开始';
const String kQuickPromptAllEntry = '全部建议';
const String kQuickPromptSheetTitle = '全部建议';
const String kStarterSectionTitle = '刚开始写';
const String kTechniqueSectionTitle = '想练技法';

class QuickPrompt {
  final String id;
  final String text;
  final QuickPromptCategory category;
  final QuickPromptStage stage;

  const QuickPrompt({
    required this.id,
    required this.text,
    required this.category,
    required this.stage,
  });
}

/// 类一 · 新手入口（4 条，全部 N0，分别含四簇原词）。
const List<QuickPrompt> kStarterQuickPrompts = <QuickPrompt>[
  QuickPrompt(
    id: 'starter-never',
    text: '我从来没写过，怎么开始？',
    category: QuickPromptCategory.starter,
    stage: QuickPromptStage.n0,
  ),
  QuickPrompt(
    id: 'starter-stuck',
    text: '写了几行就写不下去',
    category: QuickPromptCategory.starter,
    stage: QuickPromptStage.n0,
  ),
  QuickPrompt(
    id: 'starter-where',
    text: '不知道从哪里开始',
    category: QuickPromptCategory.starter,
    stage: QuickPromptStage.n0,
  ),
  QuickPrompt(
    id: 'starter-insecure',
    text: '总觉得自己写得不好',
    category: QuickPromptCategory.starter,
    stage: QuickPromptStage.n0,
  ),
];

/// 类二 · 技法索取（8 条，覆盖 N1–N4，不含 N0 四簇短语）。
const List<QuickPrompt> kTechniqueQuickPrompts = <QuickPrompt>[
  QuickPrompt(
    id: 'tech-sensory',
    text: '写出来的东西没画面感',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n1,
  ),
  QuickPrompt(
    id: 'tech-action',
    text: '动作总是写不具体',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n1,
  ),
  QuickPrompt(
    id: 'tech-scene',
    text: '拼不成完整的场景',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n2,
  ),
  QuickPrompt(
    id: 'tech-world',
    text: '我不会构建世界观',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n2,
  ),
  QuickPrompt(
    id: 'tech-character',
    text: '我不会刻画人物',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n2,
  ),
  QuickPrompt(
    id: 'tech-dialogue',
    text: '对话写得像念台词',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n3,
  ),
  QuickPrompt(
    id: 'tech-revision-order',
    text: '改稿不知道先改哪个',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n3,
  ),
  QuickPrompt(
    id: 'tech-self-check',
    text: '写完怎么自己检查',
    category: QuickPromptCategory.technique,
    stage: QuickPromptStage.n4,
  ),
];

/// 全量目录（类一 + 类二，共 12 条）。
final List<QuickPrompt> kQuickPromptCatalog = List<QuickPrompt>.unmodifiable(
  <QuickPrompt>[...kStarterQuickPrompts, ...kTechniqueQuickPrompts],
);

/// 首屏 2×2 四张卡：上排 2 条 N0，下排 2 条技法（世界/人物）。
final List<QuickPrompt> kFeaturedQuickPrompts =
    List<QuickPrompt>.unmodifiable(<QuickPrompt>[
      kStarterQuickPrompts[0],
      kStarterQuickPrompts[1],
      kTechniqueQuickPrompts[3],
      kTechniqueQuickPrompts[4],
    ]);
