// ─────────────────────────────────────────────────────────────
// punctuation_item — 标点项数据模型（types 层）
//
// 2026-12-22 T-20261222-01（小口子批）：原住 lib/widgets/punctuation_bar.dart。
// data 层仓库（app_state_repository 自定义标点读写）需要 PunctuationItem，而
// data→widgets 是反向边（ADR-0026 基线违例）⇒ 纯数据类型下沉 types 层；
// punctuation_bar.dart 以 export 保留旧读点（类型真源仅此一处）。
// ─────────────────────────────────────────────────────────────

/// 标点项（id 供自定义工具栏配置标识；display 展示；insert 插入文本）
class PunctuationItem {
  final String id;
  final String display;
  final String insert;
  const PunctuationItem(this.id, this.display, this.insert);
}

/// 全部标点项（默认顺序 = 配置的初始值）
const List<PunctuationItem> punctuationItems = [
  PunctuationItem('comma', '，', '，'),
  PunctuationItem('period', '。', '。'),
  PunctuationItem('question', '？', '？'),
  PunctuationItem('exclaim', '！', '！'),
  PunctuationItem('colon', '：', '：'),
  PunctuationItem('quoteL', '「', '「'),
  PunctuationItem('quoteR', '」', '」'),
  PunctuationItem('ellipsis', '……', '……'),
  PunctuationItem('dash', '——', '——'),
  PunctuationItem('bookL', '《', '《'),
  PunctuationItem('bookR', '》', '》'),
  PunctuationItem('bracketL', '【', '【'),
  PunctuationItem('bracketR', '】', '】'),
  PunctuationItem('tab', '缩进', '\t'),
  PunctuationItem('newline', '换行', '\n'),
];

/// 默认标点 id 顺序（未配置时的完整列表）
List<String> get defaultPunctuationIds =>
    punctuationItems.map((e) => e.id).toList();
