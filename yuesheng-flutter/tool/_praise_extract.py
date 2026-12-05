# 一次性工具（不入库）：从 A 臂真 prompt 转储中切出「口吻相关」原文段落，
# 供子代理回放投喂。禁止手抄 —— 手抄即失真（prompt 已改过）。
import pathlib, re

base = pathlib.Path('outputs/praise_replay')
src = base / 'sys_diagnosis_gentle.txt'
lines = src.read_text(encoding='utf-8').split('\n')

# 段范围来自标题行定位（实测行号，见会话记录）
RANGES = [
    ('L1_教学目的与挫折处理', 186, 262),   # 3.1 对话以教学目的为主轴 ~ 3.5 挫折处理
    ('reply_voice_去AI味', 940, 972),
    ('attitude_gentle_温柔档', 973, 1017),
    ('诊断前置_先认对的地方', 2096, 2104),
]

out = base / 'tone_excerpts.md'
parts = ['# A 臂（HEAD）真 system prompt —— 口吻相关段落原文',
         '',
         '> 本文件由 `tool/_praise_extract.py` 从 `outputs/praise_replay/sys_diagnosis_gentle.txt`',
         '> 按实测行号机械切出，**未经任何手工改写**。行号为该转储文件内的 0-based 索引。', '']
for name, s, e in RANGES:
    parts.append(f'## ── {name}（行 {s}–{e}） ──')
    parts.append('```')
    parts.extend(lines[s:e])
    parts.append('```')
    parts.append('')

out.write_text('\n'.join(parts), encoding='utf-8')
print('WROTE', out, 'bytes=', out.stat().st_size, 'blocks=', len(RANGES))

# 自检：三处关键新措辞必须命中，证明切对了段
t = out.read_text(encoding='utf-8')
for probe in ['肯定要有出处', '这里读着卡了一下', '泛泛夸赞', '接住情绪']:
    print(f'  probe {probe!r} count={t.count(probe)}')