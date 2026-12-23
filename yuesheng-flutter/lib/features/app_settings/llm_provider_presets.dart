// ─────────────────────────────────────────────────────────────
// LlmProviderPresets — OpenAI 兼容供应商预设（ADR-C83：扩展多模型）
//
// 选中自动填 Base URL + Model 默认值；API Key 各供应商独立，仍需用户自行
// 填写（R-029 零硬编码）。预设数据与选型时效性说明从 API 配置页抽出，
// 纯数据无 Widget 依赖。
// ─────────────────────────────────────────────────────────────

/// OpenAI 兼容供应商预设（ADR-C83：扩展多模型）。选中自动填 Base URL +
/// Model 默认值；API Key 各供应商独立，仍需用户自行填写（R-029 零硬编码）。
/// 模型时效性核验（2026-10-04，以各供应商官方 API 文档为准）：
/// - deepseek-v4-flash：DeepSeek 现行主模型（deepseek-chat/reasoner 已于
///   2026-07-24 弃用，分别映射至 v4-flash 非思考/思考模式）
/// - gpt-4.1：OpenAI chat/completions 稳定模型（gpt-4o 已从 ChatGPT 淘汰，
///   gpt-5 系为 reasoning-only，走 responses/max_completion_tokens 语义）
/// - kimi-k3：Kimi 现行旗舰（moonshot-v1 系列已于 2026-08-31 下线）
/// - qwen-plus：通义稳定别名，仍可用
/// - glm-4.7-flash：智谱**免费档**（2026-10-04 核验：官方文档归入 free 分类，
///   输入/输出/缓存全免，非「新用户赠额」——赠额烧完不影响本档；200K 上下文 /
///   128K 最大输出）。选它而非付费的 glm-4.7（¥0.6/¥2.2 每 M token），让用户
///   无需充值即可先体验。三个注意点：
///   ① 旧免费档下线会自动路由（glm-4.5-flash 已于 2026-01-30 下线 → 路由至
///      glm-4.7-flash），故只写当前档位 ID 即可，无需跟随换代改代码；
///   ② glm-4.7-**flashx** 是**收费**档（¥0.07/¥0.4），与本档仅差一个字母 x
///      且上下文同为 200K —— 引导文案必须给全模型名，勿简称「flash 档」；
///   ③ 智谱另有 glm-4.6v-flash 同样免费（128K，仅文本/视觉），按需另加预设。
///   另注：网传「GLM-4-Flash 永久免费」在官方当前文档已查无此 ID
///   （zhipuai provider 下不存在 glm-4-flash），勿填该旧名。
/// - doubao-seed-2.1-turbo：火山方舟现行主力（doubao-pro-32k 已过时）
const List<({String name, String baseUrl, String model})> kLlmProviderPresets =
    [
      (
        name: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com',
        model: 'deepseek-v4-flash',
      ),
      (name: 'OpenAI', baseUrl: 'https://api.openai.com/v1', model: 'gpt-4.1'),
      (
        name: 'Kimi（月之暗面）',
        baseUrl: 'https://api.moonshot.cn/v1',
        model: 'kimi-k3',
      ),
      (
        name: '通义千问',
        baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
        model: 'qwen-plus',
      ),
      (
        name: '智谱 GLM',
        baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
        model: 'glm-4.7-flash',
      ),
      (
        name: '豆包（火山方舟）',
        baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
        model: 'doubao-seed-2.1-turbo',
      ),
    ];
