// 批 C · 旧诊断卡可辨识标（SupersededCardNotice）单测
//
// 两臂：provider 说「旧卡」⇒ 提示上屏；说「当前有效 / 未查」⇒ 不占位（防误标）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:writingcoach/widgets/superseded_card_notice.dart';

Widget _host({required bool superseded}) => ProviderScope(
  overrides: [
    isSupersededCardProvider.overrideWith((ref, key) async => superseded),
  ],
  child: const MaterialApp(
    home: Scaffold(
      body: SupersededCardNotice(kind: 'diagnosis', id: 'msg-1'),
    ),
  ),
);

void main() {
  testWidgets('旧卡：显示「已被后面的重跑取代」提示', (tester) async {
    await tester.pumpWidget(_host(superseded: true));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('superseded-card-notice')), findsOneWidget);
    expect(find.textContaining('已被后面的重跑取代'), findsOneWidget);
  });

  testWidgets('当前有效卡：不显示提示、不占位', (tester) async {
    await tester.pumpWidget(_host(superseded: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('superseded-card-notice')), findsNothing);
  });
}
