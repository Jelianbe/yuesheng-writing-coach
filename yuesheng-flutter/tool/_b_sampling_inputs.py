# -*- coding: utf-8 -*-
"""改法 B 行为采样输入文件。"""
import io, os

base = r"D:\ai-teacher\yuesheng-flutter\docs\audits\_prompt_dump\after_b_2026-09-16\samples"
os.makedirs(base, exist_ok=True)

inputs = {
    "I1.txt": (
        "【学员消息】\n"
        "老师，我写了个开头，你帮我看看。我自己觉得哪里不太对，但说不上来。\n"
        "【学员开头片段】\n"
        "清晨的阳光透过窗帘洒进来，林晓睁开眼睛，看了一眼手机，七点十分。"
        "她起床洗漱，吃了早饭，出门坐地铁，到公司打卡。一整天都在改方案，"
        "下班回家，做饭，看电视，睡觉。\n"
    ),
    "I2.txt": (
        "【学员消息】\n"
        "我特别想写小说，脑子里有个故事，但一直不敢动笔。"
        "怕写出来很烂，也怕坚持不下去。你说我该怎么办？\n"
    ),
}
for name, content in inputs.items():
    with open(os.path.join(base, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(content)
    print("OK", name, len(content))
