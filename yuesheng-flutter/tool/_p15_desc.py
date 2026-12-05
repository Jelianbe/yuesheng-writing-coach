# -*- coding: utf-8 -*-
"""P1-5：CustomPaint 断言改 descendant。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\test\widgets\growth_detail_components_test.dart"
d = open(p, "rb").read()
text = d.decode("utf-8")

A1 = "      expect(find.text('暂无进步曲线'), findsOneWidget);\n      expect(find.byType(CustomPaint), findsNothing);\n"
N1 = (
    "      expect(find.text('暂无进步曲线'), findsOneWidget);\n"
    "      expect(\n"
    "        find.descendant(\n"
    "          of: find.byType(AbilityProgressChart),\n"
    "          matching: find.byType(CustomPaint),\n"
    "        ),\n"
    "        findsNothing,\n"
    "      );\n"
)
assert text.count(A1) == 1
text = text.replace(A1, N1)

A2 = "      expect(find.text('能力进步曲线'), findsOneWidget);\n      expect(find.byType(CustomPaint), findsOneWidget);\n"
N2 = (
    "      expect(find.text('能力进步曲线'), findsOneWidget);\n"
    "      expect(\n"
    "        find.descendant(\n"
    "          of: find.byType(AbilityProgressChart),\n"
    "          matching: find.byType(CustomPaint),\n"
    "        ),\n"
    "        findsOneWidget,\n"
    "      );\n"
)
assert text.count(A2) == 1
text = text.replace(A2, N2)

open(p, "wb").write(text.encode("utf-8"))
print("OK descendant")
