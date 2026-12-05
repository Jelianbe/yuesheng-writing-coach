# -*- coding: utf-8 -*-
"""解析 uiautomator dump 的 UI 节点。"""
import re, os, sys

path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.environ["TEMP"], "ui.xml")
xml = open(path, encoding="utf-8").read()
pat = re.compile(r'<node[^>]*text="([^"]*)"[^>]*resource-id="([^"]*)"[^>]*class="([^"]*)"[^>]*bounds="([^"]*)"')
for t, rid, cls, b in pat.findall(xml):
    if t.strip() or rid.strip():
        print(f"text={t!r} id={rid} cls={cls.split('.')[-1]} bounds={b}")
