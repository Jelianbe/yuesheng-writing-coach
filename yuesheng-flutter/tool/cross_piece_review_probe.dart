// 跨片复核离线探针（`T-20261211 队列6`）
//
// 产物读数用，**不进产品链**：不写库、不改上屏、不改任何钉值。
// 用法（在 yuesheng-flutter 目录下）：
//   dart run tool/cross_piece_review_probe.dart \
//     --chapter outputs/q6/ch_seed.txt --title "第一章 匆匆百年" \
//     --items outputs/q6/items_seed.json --out outputs/q6/review_seed.json \
//     --usage outputs/q6/token_log.jsonl
//
// 密钥只在 `C:\Users\NewName\.yuesheng\llm_env.json`（仓库外），本脚本只读不写、
// 不打印；token 记账追加到 [usage] 指定的 jsonl（每行一条，含章名 / 条数 / 用量）。

import 'dart:convert';
import 'dart:io';

import 'package:writingcoach/services/cross_piece_review.dart';

const String _kKeyPath = r'C:\Users\NewName\.yuesheng\llm_env.json';

// 推理型模型（deepseek-v4-flash 等）的 completion 里 reasoning 与正文共用上限：
// 900 会被思路占满、正文一个字都不出（本轮实测：900 tokens 全是 reasoning）。
// 复核输出很短，但思考很长，上限给足 4096。
const int _kMaxTokens = 4096;

Future<void> main(List<String> args) async {
  final opts = _parseArgs(args);
  final chapterPath = opts['chapter'];
  final title = opts['title'] ?? '';
  final itemsPath = opts['items'];
  final outPath = opts['out'];
  final usagePath = opts['usage'];
  if (chapterPath == null || itemsPath == null || outPath == null) {
    stderr.writeln('missing --chapter / --items / --out');
    exit(2);
  }

  final chapterText = File(chapterPath).readAsStringSync();
  final rawItems = jsonDecode(File(itemsPath).readAsStringSync());
  if (rawItems is! List) {
    stderr.writeln('items file must be a JSON array');
    exit(2);
  }
  final items = [
    for (final e in rawItems)
      if (e is Map)
        ReviewItem(
          id: e['id'].toString(),
          phenomenon: e['phenomenon']?.toString() ?? '',
          dimensionName: e['dimension']?.toString() ?? '',
          severity: e['severity']?.toString() ?? '',
          evidence: [
            for (final s in (e['evidence'] as List? ?? const [])) s.toString(),
          ],
        ),
  ];

  final user = buildCrossPieceReviewUser(
    chapterTitle: title,
    chapterText: chapterText,
    items: items,
  );
  if (user == null) {
    stderr.writeln('nothing to review');
    exit(3);
  }
  if (opts['dry'] == '1') {
    stdout.writeln(user);
    exit(0);
  }

  final env = jsonDecode(File(_kKeyPath).readAsStringSync());
  final baseUrl = env['base_url']?.toString() ?? 'https://api.deepseek.com';
  final model = env['model']?.toString() ?? 'deepseek-chat';
  final apiKey = env['api_key']?.toString() ?? '';
  if (apiKey.isEmpty) {
    stderr.writeln('api_key missing in external env file');
    exit(4);
  }

  final requestBody = jsonEncode({
    'model': model,
    'messages': [
      {'role': 'system', 'content': kCrossPieceReviewSystem},
      {'role': 'user', 'content': user},
    ],
    'temperature': 0.2,
    'max_tokens': _kMaxTokens,
    'stream': false,
  });

  final client = HttpClient();
  final uri = Uri.parse('$baseUrl/chat/completions');
  final req = await client.postUrl(uri);
  req.headers.set('Content-Type', 'application/json');
  req.headers.set('Authorization', 'Bearer $apiKey');
  req.add(utf8.encode(requestBody));
  final resp = await req.close();
  final body = await resp.transform(utf8.decoder).join();
  client.close();

  final decoded = jsonDecode(body);
  final content =
      decoded['choices']?[0]?['message']?['content']?.toString() ?? '';
  final usage = decoded['usage'] ?? const <String, Object?>{};
  final outcome = parseCrossPieceReview(
    content,
    expectedIds: [for (final i in items) i.id],
  );

  final record = {
    'chapter': title,
    'chapter_chars': chapterText.length,
    'items': items.length,
    'summary': outcome.summary,
    'usage': usage,
    'verdicts': [
      for (final v in outcome.verdicts)
        {'id': v.id, 'decision': v.decision.name, 'reason': v.reason},
    ],
    'raw_content': content,
  };
  File(
    outPath,
  ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(record));
  if (usagePath != null) {
    File(usagePath).writeAsStringSync(
      '${jsonEncode({'at': DateTime.now().toIso8601String(), ...record})}\n',
      mode: FileMode.append,
    );
  }
  stdout.writeln(outcome.summary);
}

Map<String, String> _parseArgs(List<String> args) {
  final map = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (!a.startsWith('--')) continue;
    final key = a.substring(2);
    if (i + 1 < args.length && !args[i + 1].startsWith('--')) {
      map[key] = args[i + 1];
      i++;
    } else {
      map[key] = '1';
    }
  }
  return map;
}
