# -*- coding: utf-8 -*-
"""P1-6：chat_welcome_test 追加自主练习用例。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\chat_welcome_test.dart"
d = open(p, encoding="utf-8").read()

A = "  testWidgets('#5 批次62 未传 onStartWriting → 不显示按钮', (tester) async {\n    await tester.pumpWidget(buildWelcome());\n\n    expect(find.text('去书架写一写'), findsNothing);\n  });\n}"
N = (
    "  testWidgets('#5 批次62 未传 onStartWriting → 不显示按钮', (tester) async {\n"
    "    await tester.pumpWidget(buildWelcome());\n\n"
    "    expect(find.text('去书架写一写'), findsNothing);\n"
    "  });\n\n"
    "  testWidgets('#6 P1-6 传 onSelfPractice → 显示「自主练习」并可点击', (tester) async {\n"
    "    var tapped = false;\n"
    "    await tester.pumpWidget(\n"
    "      MaterialApp(\n"
    "        home: Scaffold(\n"
    "          body: ChatWelcome(onSelfPractice: () => tapped = true),\n"
    "        ),\n"
    "      ),\n"
    "    );\n\n"
    "    expect(find.text('自主练习'), findsOneWidget);\n"
    "    await tester.tap(find.text('自主练习'));\n"
    "    expect(tapped, isTrue);\n"
    "  });\n\n"
    "  testWidgets('#7 P1-6 未传 onSelfPractice → 不显示按钮', (tester) async {\n"
    "    await tester.pumpWidget(buildWelcome());\n\n"
    "    expect(find.text('自主练习'), findsNothing);\n"
    "  });\n"
    "}"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)
open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK welcome tests")
