/// 分块进度标签纯函数（可单测，无状态）。
///
/// 规则：`current <= 0 || total <= 1` ⇒ null（维持原文案，不出现「0/N」「1/1」）；
/// 否则返回「正在{phase} {current}/{total}…」。
library;

/// 分块进度标签：current<=0||total<=1 ⇒ null，否则「正在{phase} c/n…」。
String? diagnosisProgressLabel(String phase, int current, int total) =>
    (current <= 0 || total <= 1) ? null : '正在$phase $current/$total…';
