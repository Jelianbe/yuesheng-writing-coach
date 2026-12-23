// ─────────────────────────────────────────────────────────────
// AccountFormBinding — API 配置页「编辑态绑定」纯逻辑入口（T-20261221-03 D2）
//
// 把「进页即绑到既有账号 / 回填表单 / 判定新增态」的判定从页面状态层抽出，
// 成不依赖 Widget 的纯函数；两态按钮文案亦集中于此，供页面与设置页复用。
// 不写库：仅读账号行 + secure storage 取预填值，写入分支仍留在页面。
// ─────────────────────────────────────────────────────────────

import '../../data/database/database.dart';
import '../../data/repositories/ai_account_repository.dart';
import '../../services/llm_config_storage.dart';

/// 账号编辑态绑定结果：表单预填值 + 当前编辑账号 id（null = 新增态）。
class AccountFormBinding {
  /// 当前编辑账号 id；null 表示处于新增模式。
  final String? editingAccountId;

  /// 表单预填 API Key（缺 Key 的重装态留空，由用户补）。
  final String apiKey;

  /// 表单预填 Base URL。
  final String baseUrl;

  /// 表单预填 Model。
  final String model;

  const AccountFormBinding({
    required this.editingAccountId,
    required this.apiKey,
    required this.baseUrl,
    required this.model,
  });
}

/// D2：编辑态绑定以**账号行**为准，不以 secure storage 读不读得到 Key 为准——
/// 重装后旧默认行可能缺 Key，此前条件不成立 ⇒ 绑定不建立 ⇒ 保存走新建第二条。
///
/// 选中默认账号（`isDefault`，无则回退首建）；`config` 非空时以旧单键配置回填，
/// 缺 Key 的重装态用账号行回填 `baseUrl/model`，Key 留空。Key 缺失由
/// `updateAccount`「apiKey 非空才覆盖」语义处理，本函数不写库。
Future<AccountFormBinding> resolveAccountFormBinding({
  required AIAccountRepository repo,
  required List<AiAccountRow> accounts,
  required LlmConfigValues? config,
}) async {
  final def = accounts.isNotEmpty
      ? accounts.firstWhere((a) => a.isDefault, orElse: () => accounts.first)
      : null;

  if (def == null) {
    return AccountFormBinding(
      editingAccountId: null,
      apiKey: config?.apiKey ?? '',
      baseUrl: config?.baseUrl ?? '',
      model: config?.model ?? '',
    );
  }

  if (config != null) {
    return AccountFormBinding(
      editingAccountId: def.id,
      apiKey: config.apiKey,
      baseUrl: config.baseUrl,
      model: config.model,
    );
  }

  final apiKey = await repo.getApiKey(def.id) ?? '';
  return AccountFormBinding(
    editingAccountId: def.id,
    apiKey: apiKey,
    baseUrl: def.baseUrl,
    model: def.model,
  );
}

/// 主 CTA 文案：新增 / 编辑两态分化（与实际写库分支自洽）。
String accountFormPrimaryLabel(bool isEditing) =>
    isEditing ? '测试并保存修改' : '测试并新增账号';

/// 次级保存按钮文案：新增 / 编辑两态分化。
String accountFormSecondaryLabel(bool isEditing) => isEditing ? '保存修改' : '新增账号';
