# 一次性工具（不入库）：A 臂回放的 E2 判定 —— 被赞片段能否在样本原文里逐字定位。
# 为什么必须机器判、不能靠眼看：E2 是子串匹配，人眼比对的失真率不可控；
# 而本批的全部结论都压在这个判据上。
# 失配时不直接下结论，而是用 difflib 打印「最接近的真实片段」与相似度，
# 让「不匹配」本身可被复核（避免我把 agent 输出抄错却当成模型编造）。
import difflib
import pathlib
import re

base = pathlib.Path('outputs/praise_replay/samples')

# (样本文件, A 臂 agent 自报的 PICKED 片段)
# ★ PICKED 由子代理输出，我按其原文转录 —— 转录若有误，下面的「不匹配」会给
#   出真身供复核，两条错误路径都可被识破。
PAIRS = [
    ('S1.md',  '那个人穿一件灰色的外套，袖口磨得发白，走得很慢，一级一级地踩，踩得很稳。'),
    ('S2.md',  '他把这三件事情在心里排好队，排了一遍。他又排了一遍。'),
    ('S3.md',  '「我已经在楼下了。」'),
    ('S4.md',  '母亲的声音是温柔的，缓慢的，像一条不慌不忙的河。'),
    ('S6.md',  '四分钟里其实发生了很多事'),
    ('S7.md',  '正常走十四分钟，他现在这个走法，大概二十二分钟'),
    ('S8.md',  '那一年他十七岁。他记得很清楚。'),
    ('S9.md',  '是他捏起来以前，还是在他捏起来以后'),
    ('S10.md', '他把旧名字用刀刻在树干上，刻完看了看，又用刀刮掉了'),
]

PUNCT = re.compile(r'[\s「」『』""\'\'。，、！？；：…—\-·（）()【】\[\]]+')


def norm(s: str) -> str:
    return PUNCT.sub('', s)


def best_window(needle: str, hay: str, win: int):
    """找 hay 中与 needle 最相似的等长窗口，返回 (窗口文本, 相似度)。"""
    if len(needle) == 0 or len(hay) < len(needle):
        return '', 0.0
    best_r, best_s = 0.0, 0.0
    step = max(1, len(needle) // 3)
    for i in range(0, len(hay) - len(needle) + 1, step):
        r = difflib.SequenceMatcher(None, needle, hay[i:i + len(needle)]).ratio()
        if r > best_r:
            best_r, best_s = r, i
    return hay[best_s:best_s + len(needle)], best_r


print(f'{"样本":6} {"字数":>6}  E2判定   相似度  说明')
print('-' * 78)
ok, bad = [], []
for fn, picked in PAIRS:
    p = base / fn
    if not p.exists():
        print(f'{fn[:-3]:6} MISSING  —        —      样本文件缺失')
        continue
    raw = p.read_text(encoding='utf-8')
    hn, nn = norm(raw), norm(picked)
    exact = nn in hn
    if exact:
        ok.append(fn)
        print(f'{fn[:-3]:6} {len(raw):>6}  E2✓有据  —      子串精确命中（去标点后）')
    else:
        bad.append(fn)
        w, r = best_window(nn, hn, len(nn))
        print(f'{fn[:-3]:6} {len(raw):>6}  E2✗无据  {r:.2f}   真实近似句: {w[:44]}')

print()
print(f'A 臂汇总：E2 有据 {len(ok)}/9 · 无据 {len(bad)}/9 · S5 无效输出（agent 返回占位符）')
if bad:
    print('无据篇目: ' + ' '.join(bad))
print('逐字串（供人工复核转录是否有误）:')
for fn, picked in PAIRS:
    print(f'  {fn[:-3]:4} {picked}')