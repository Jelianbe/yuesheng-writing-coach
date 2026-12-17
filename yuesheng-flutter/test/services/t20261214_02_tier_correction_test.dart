// T-20261214-02 B 段夹具：第四档 zero → N0 + 对话更正识别（纯函数）
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/features/chat/tier_correction_confirm.dart';
import 'package:writingcoach/services/diagnosis_tier_bridge.dart';
import 'package:writingcoach/types/teaching_types.dart';

void main() {
  group('T-20261214-02 B 段 · tier 第四档', () {
    test('K1′ zero 登记且桥到 N0，四档单调', () {
      expect(isKnownTier('zero'), isTrue);
      expect(kTierToBeginnerLevel['zero'], BeginnerLevel.n0Engage);
      expect(
        resolveBeginnerLevelFromTier(tier: 'zero', beginnerLevel: null),
        BeginnerLevel.n0Engage,
      );
      final order = ['zero', 'beginner', 'story', 'full'];
      final mapped = order.map((t) => kTierToBeginnerLevel[t]!.index).toList();
      for (var i = 1; i < mapped.length; i++) {
        expect(mapped[i], greaterThan(mapped[i - 1]));
      }
    });
  });

  group('T-20261214-02 B 段 · 显式更正识别', () {
    test('K2′ 更正值口且带档位词 → 返回候选 tier', () {
      expect(detectTierCorrection('其实我从来没写过，零基础'), 'zero');
      expect(detectTierCorrection('我说错了，其实我有点基础'), 'beginner');
      expect(detectTierCorrection('更正一下，我写到一半就卡住'), 'story');
      expect(detectTierCorrection('其实我之前说错了，我写过完整作品'), 'full');
    });

    test('K3′ 普通叙述不触发（不弹卡不写库）', () {
      expect(detectTierCorrection('我之前写过一点'), isNull);
      expect(detectTierCorrection('帮我把这段开头改顺'), isNull);
      expect(detectTierCorrection('其实我觉得主角太弱了'), isNull);
    });

    test('K4′ 有更正则但无档位词 → 不猜档位', () {
      expect(detectTierCorrection('其实我想换个方向写'), isNull);
    });
  });
}
