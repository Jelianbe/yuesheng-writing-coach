import io

p = 'test/services/training_few_shot_library_test.dart'
s = io.open(p, encoding='utf-8', newline='').read()

# ── ① :129 「覆盖高频��候」—— 基线数 34 → 37（ADR-0003 阶段一补P035/P036/P037）──
old1 = """      '#7 覆盖高频症候（0.3.6+9 聚类去重后 34 条（C135：P029–P033 二批）；原 P012/P001/P013/P019/P011/P005 示例块已并入其保留症候）',"""
new1 = """      '#7 覆盖高频症候（0.3.6+9 聚类去重后 34 条（C135：P029–P033 二批）；'
      '原 P012/P001/P013/P019/P011/P005 示例块已并入其保留症候。'
      '⚠️ 2026-10-05 ADR-0003 阶段一补 P035/P036/P037 ⇒ 34 → 37）',"""
assert s.count(old1) == 1, '锚点1 命中 %d' % s.count(old1)
s = s.replace(old1, new1)

old2 = "        expect(kTrainingFewShotLibrary.length, 34);"
new2 = "        expect(kTrainingFewShotLibrary.length, 37);"
assert s.count(old2) == 1, '锚点2 命中 %d' % s.count(old2)
s = s.replace(old2, new2)

# ── ③ :257 「C140 不应新增 key」—— 意图是防偷加 key，基线数随库更新但保留牙齿 ──
old3 = """      '#11 C140：P009/P013/P014/P017/P023 划界块契约（key 不变 34 + 各含「不得报」边界块）',
      // ADR-C140：本批只扩质量层（补「✅ 正常写法·不得报」划界块），不新增 key。
      // ① key 总数仍为 34（无新增 key）
      expect(kTrainingFewShotLibrary.length, 34, reason: 'C140 不应新增 key');"""
new3 = """      '#11 C140：P009/P013/P014/P017/P023 划界块契约（key 基线 37 + 各含「不得报」边界块）',
      // ADR-C140：本批只扩质量层（补「✅ 正常写法·不得报」划界块），不新增 key。
      // ① key 总数须为 37（**不新增 key** 的牙齿：任何未登记的偷加都会红）
      // ⚠️ 2026-10-05 ADR-0003 阶段一补 P035/P036/P037 ⇒ 基线 34 → 37；
      //   本断言的**意图（防偷加）不变**，只是基线数随真源上移。
      //   ⚠️ 刻意**不**改成 `greaterThanOrEqualTo` —— 那会让它失去牙齿。
      expect(kTrainingFewShotLibrary.length, 37, reason: 'C140 不应新增 key');"""
assert s.count(old3) == 1, '锚点3 命中 %d' % s.count(old3)
s = s.replace(old3, new3)

io.open(p, 'w', encoding='utf-8', newline='').write(s)
print('OK 三处已按语义分别处置')
