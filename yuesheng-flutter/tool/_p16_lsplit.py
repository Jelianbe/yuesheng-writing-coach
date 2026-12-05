# -*- coding: utf-8 -*-
"""P1-6：practice_launcher build 拆 _buildHeader/_buildStartButton。"""
import sys

p = r"D:\ai-teacher\yuesheng-flutter\lib\widgets\practice_launcher.dart"
d = open(p, encoding="utf-8").read()

A = "          children: [\n            Text('自主练习', style: AppTextStyles.titleLg),\n            const SizedBox(height: 4),\n            const Text(\n              '选择要练的症候、练习类型和难度，练什么由你决定',\n              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),\n            ),\n            const SizedBox(height: 16),\n            _buildSyndromeSection(),\n            const SizedBox(height: 16),\n            _buildSection(\n              title: '练习类型',\n              options: kPracticeTypeText,\n              selected: _taskType,\n              onSelect: (v) => setState(() => _taskType = v),\n            ),\n            const SizedBox(height: 16),\n            _buildSection(\n              title: '难度',\n              options: kPracticeDifficultyText,\n              selected: _difficulty,\n              onSelect: (v) => setState(() => _difficulty = v),\n            ),\n            const SizedBox(height: 16),\n            _buildDescriptionPreview(),\n            const SizedBox(height: 20),\n            SizedBox(\n              width: double.infinity,\n              height: 44,\n              child: FilledButton(\n                onPressed: _syndromeId == null ? null : _start,\n                style: FilledButton.styleFrom(backgroundColor: AppColors.primary),\n                child: const Text(\n                  '开始练习',\n                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),\n                ),\n              ),\n            ),\n          ],"
N = (
    "          children: [\n"
    "            _buildHeader(),\n"
    "            const SizedBox(height: 16),\n"
    "            _buildSyndromeSection(),\n"
    "            const SizedBox(height: 16),\n"
    "            _buildSection(\n"
    "              title: '练习类型',\n"
    "              options: kPracticeTypeText,\n"
    "              selected: _taskType,\n"
    "              onSelect: (v) => setState(() => _taskType = v),\n"
    "            ),\n"
    "            const SizedBox(height: 16),\n"
    "            _buildSection(\n"
    "              title: '难度',\n"
    "              options: kPracticeDifficultyText,\n"
    "              selected: _difficulty,\n"
    "              onSelect: (v) => setState(() => _difficulty = v),\n"
    "            ),\n"
    "            const SizedBox(height: 16),\n"
    "            _buildDescriptionPreview(),\n"
    "            const SizedBox(height: 20),\n"
    "            _buildStartButton(),\n"
    "          ],"
)
assert d.count(A) == 1, d.count(A)
d = d.replace(A, N)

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
    "        style: FilledButton.styleFrom(backgroundColor: AppColors.primary),\n"
    "        child: const Text(\n"
    "          '开始练习',\n"
    "          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),\n"
    "        ),\n"
    "      ),\n"
    "    );\n"
    "  }\n"
)
# 插入到 _buildSyndromeSection 之前
anchor = "  /// 症候区：无候选时显示引导文案。"
assert d.count(anchor) == 1
d = d.replace(anchor, FN + anchor)

open(p, "w", encoding="utf-8", newline="\n").write(d)
print("OK launcher split")
