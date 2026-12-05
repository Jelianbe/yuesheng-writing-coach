# -*- coding: utf-8 -*-
"""P1-6：practice_launcher build 拆（A2 自适应 format 形态）。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\practice_launcher.dart"
d = open(p, encoding="utf-8").read()

A1 = "            Text('自主练习', style: AppTextStyles.titleLg),\n            const SizedBox(height: 4),\n            const Text(\n              '选择要练的症候、练习类型和难度，练什么由你决定',\n              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),\n            ),\n            const SizedBox(height: 16),\n            _buildSyndromeSection(),"
N1 = "            _buildHeader(),\n            const SizedBox(height: 16),\n            _buildSyndromeSection(),"
assert d.count(A1) == 1, d.count(A1)
d = d.replace(A1, N1)

A2 = "            const SizedBox(height: 20),\n            SizedBox(\n              width: double.infinity,\n              height: 44,\n              child: FilledButton(\n                onPressed: _syndromeId == null ? null : _start,\n                style: FilledButton.styleFrom(\n                  backgroundColor: AppColors.primary,\n                ),\n                child: const Text(\n                  '开始练习',\n                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),\n                ),\n              ),\n            ),\n          ],"
N2 = "            const SizedBox(height: 20),\n            _buildStartButton(),\n          ],"
assert d.count(A2) == 1, d.count(A2)
d = d.replace(A2, N2)

FN = (
    "\n"
    "  /// 标题区。\n"
    "  Widget _buildHeader() {\n"
    "    return Column(\n"
    "      crossAxisAlignment: CrossAxisAlignment.start,\n"
    "      children: [\n"
    "        Text('自主练习', style: AppTextStyles.titleLg),\n"
    "        const SizedBox(height: 4),\n"
    "        const Text(\n"
    "          '选择要练的症候、练习类型和难度，练什么由你决定',\n"
    "          style: TextStyle(fontSize: 13, color: AppColors.textSecondary),\n"
    "        ),\n"
    "      ],\n"
    "    );\n"
    "  }\n\n"
    "  /// 底部「开始练习」按钮（未选症候时禁用）。\n"
    "  Widget _buildStartButton() {\n"
    "    return SizedBox(\n"
    "      width: double.infinity,\n"
    "      height: 44,\n"
    "      child: FilledButton(\n"
    "        onPressed: _syndromeId == null ? null : _start,\n"
    "        style: FilledButton.styleFrom(\n"
    "          backgroundColor: AppColors.primary,\n"
    "        ),\n"
    "        child: const Text(\n"
    "          '开始练习',\n"
    "          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),\n"
    "        ),\n"
    "      ),\n"
    "    );\n"
    "  }\n"
)
anchor = "  /// 症候区：无候选时显示引导文案。"
assert d.count(anchor) == 1
d = d.replace(anchor, FN + anchor)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK split")
