# 一次性工具（不入库：.gitignore 的 /yuesheng-flutter/tool/_* 规则）
# 把 buildSystemPromptV2 转储出的真 system prompt 按 skill 边界切块，
# 供「每轮固定夸一句」代理回放精确投喂相关段。
# 为什么需要切块：整份 gentle prompt 64291 字符，全量投喂既超上下文预算，
# 也会把无关段（世界观/大纲/技法）噪声带进行为判读。
import re
import pathlib

base = pathlib.Path('outputs/praise_replay')
out = base / 'blocks'
out.mkdir(parents=True, exist_ok=True)

idx = []
for src in ['sys_beginner_gentle.txt', 'sys_diagnosis_gentle.txt']:
    p = base / src
    if not p.exists():
        print('MISSING', p)
        continue
    text = p.read_text(encoding='utf-8')
    lines = text.split('\n')
    # 块起点：标题行里含 SKILL
    starts = [i for i, l in enumerate(lines) if re.match(r'^#{1,4}\s*SKILL', l.strip())]
    tag = src.replace('sys_', '').replace('.txt', '')
    if not starts:
        (base / f'whole_{tag}.txt').write_text(text, encoding='utf-8')
        print(f'[no-skill-header] {tag} len={len(text)} -> whole_{tag}.txt')
        continue
    for n, s in enumerate(starts):
        e = starts[n + 1] if n + 1 < len(starts) else len(lines)
        name = re.sub(r'[^A-Za-z0-9_-]+', '_', lines[s].strip())[:60]
        fn = f'{tag}__{n:02d}__{name}.txt'
        (out / fn).write_text('\n'.join(lines[s:e]), encoding='utf-8')
        idx.append((tag, n, name, e - s, fn))

for tag, n, name, ln, fn in idx:
    print(f'{tag} #{n:02d} {name} lines={ln} -> {fn}')
print('TOTAL_BLOCKS', len(idx))
