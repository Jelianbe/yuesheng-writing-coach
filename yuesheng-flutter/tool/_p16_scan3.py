# -*- coding: utf-8 -*-
"""找 4 类 task_type 定义。"""
import re, os

root = r"D:\ai-teacher\yuesheng-flutter\lib"
for f in ["services/chat_training_parser.dart", "services/training_input_builder.dart",
          "services/training_knowledge_base.dart", "services/skills_training_p4.dart",
          "types/teaching_types.dart", "types/display_types.dart"]:
    d = open(os.path.join(root, f), encoding="utf-8").read()
    print("==== ", f)
    for m in re.finditer(r"改写|赏析|仿写|扩写|对比|演示|模型|describe|rewrite|compare|emulate|analyze", d):
        line = d[:m.start()].count("\n") + 1
        ctx = d[max(0, m.start() - 40):m.start() + 50].replace("\n", " ")
        print("  ", line, ctx[:100])
        if line > 80:
            break
