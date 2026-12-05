# -*- coding: utf-8 -*-
import re

for f in ["_p15_live2.py", "_p15_cmp2.py"]:
    src = open(r"D:\ai-teacher\yuesheng-flutter\tool\\" + f, encoding="utf-8").read()
    m = re.search(r'a = "(.+?)"\n', src, re.S)
    print("====", f)
    print(repr(m.group(1))[:400])
