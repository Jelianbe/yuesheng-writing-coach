import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';

import '../data/database/database.dart';

/// 失败轮指纹（`T-20261210-03`）。
///
/// **只存长度与前缀 hash，绝不存正文**（卡面 AC3）：被 `[YS_*]` 协议块污染的
/// raw 响应全文进库有两重风险 —— 体积（一轮诊断动辄数 KB）×n 轮，以及隐私
/// （学员稿件正文进日志）。
///
/// 长与短的用途分工：
/// - `contentLen` 回答「那一轮到底有多长」——短到 20 字的半截行与数 KB 的
///   正常响应在同一个 case 里长得完全不一样，这是最便宜的第一道判别；
/// - `prefixHash` 回答「两次读到的是不是同一段」——同长度不同内容在只看长度时
///   无法区分，hash 补上这一维。
class FailureFingerprint {
  const FailureFingerprint({
    required this.contentLen,
    required this.prefixHash,
  });

  /// 原文长度（UTF-16 code unit 计数，与 `String.length` 同口径）。
  final int contentLen;

  /// 前缀 hash（[kFingerprintPrefixChars] 个字符的 sha256 前 16 位十六进制）。
  final String prefixHash;

  /// 落进 `error_logs.context` 的两个键（键名即卡面判据用词，逐字不改）。
  Map<String, Object?> toContextKeys() => <String, Object?>{
    'contentLen': contentLen,
    'prefixHash': prefixHash,
  };

  @override
  String toString() => 'FailureFingerprint(len=$contentLen, hash=$prefixHash)';
}

/// 参与 hash 的前缀长度。
///
/// 取 200：一轮诊断的首段（开场 + 第一个症候）通常落在其中，足以判「是不是
/// 同一段」；再长就开始接近「把正文存进日志」的红线。
const int kFingerprintPrefixChars = 200;

/// 计算指纹。空串也照算（`contentLen=0`、`prefixHash` 为空串的 sha256 前 16 位），
/// **不返回 null**：缺键与「长了 0 个字」是两件事，混成一个会让「缺失即伪造」。
FailureFingerprint fingerprintOf(String content) {
  final prefix = content.length <= kFingerprintPrefixChars
      ? content
      : content.substring(0, kFingerprintPrefixChars);
  final digest = sha256.convert(utf8.encode(prefix)).toString();
  return FailureFingerprint(
    contentLen: content.length,
    prefixHash: digest.substring(0, 16),
  );
}

/// 待归档的一行（重试收口删除前的现场读数）。
class ArchiveCandidate {
  const ArchiveCandidate({
    required this.messageId,
    required this.role,
    required this.messageType,
    required this.content,
  });

  final String messageId;
  final String role;
  final String messageType;
  final String content;
}

/// `diagnosis_retry_archive` 的读写（`T-20261210-03` AC2）。
///
/// 为什么不塞进 `SessionRepository`：那张仓库已 585 行、R-019 余量 28 行，
/// 往里加方法会直接顶破函数行数硬墙；而归档与「会话主链读写」是两件事，
/// 分开后归档写失败不会污染会话事务。
class DiagnosisRetryArchive {
  DiagnosisRetryArchive(this._db);

  final AppDatabase _db;

  /// 回滚用的唯一语句（无依赖、无业务数据 ⇒ 直接删表即可）。
  static const String kDropTableSql =
      'DROP TABLE IF EXISTS diagnosis_retry_archive';

  /// 归档一批「即将被删掉的行」，返回实际写入行数。
  ///
  /// 逐行写入、单行失败只留痕不抛出：归档是**举证**手段，不能因为一行写不进
  /// 就把重试（用户主动动作）卡死。写入成功的行数与传入条数不一致时，调用方
  /// 可从返回值判断（卡面 AC2 判据「归档行数 = 删掉的条数」）。
  Future<int> archiveRows(Iterable<ArchiveCandidate> rows) async {
    var written = 0;
    for (final row in rows) {
      final fingerprint = fingerprintOf(row.content);
      try {
        await _db
            .into(_db.diagnosisRetryArchives)
            .insert(
              DiagnosisRetryArchivesCompanion.insert(
                id: _nextId(written),
                messageId: row.messageId,
                role: row.role,
                messageType: row.messageType,
                contentLen: fingerprint.contentLen,
                prefixHash: fingerprint.prefixHash,
              ),
            );
        written += 1;
      } catch (_) {
        // 单行失败不阻断：重试是用户动作，归档只为事后举证。
        continue;
      }
    }
    return written;
  }

  /// 读回全部归档行（供读数与用例使用；按删除时间升序）。
  Future<List<DiagnosisRetryArchiveEntry>> readAll() => (_db.select(
    _db.diagnosisRetryArchives,
  )..orderBy([(t) => OrderingTerm.asc(t.deletedAt)])).get();

  /// 主键：`arc_<微秒时间戳>_<序号>`。
  ///
  /// 不用自增：本表在 drift 里没有 autoincrement 列（卡面未批该形状），
  /// 微秒时间戳 + 批内序号在单进程写入下足够唯一。
  String _nextId(int seq) =>
      'arc_${DateTime.now().microsecondsSinceEpoch}_$seq';
}
