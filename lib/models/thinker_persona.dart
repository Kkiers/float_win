import 'package:flutter/material.dart';

import 'book_model_prompts.dart';

/// 思维模型人格：用某位思想家、某本书或某个 skill 的框架帮用户拓展想法。
class ThinkerPersona {
  const ThinkerPersona({
    required this.id,
    required this.name,
    required this.tagline,
    required this.blurb,
    required this.icon,
    required this.systemPrompt,
    this.groupId = ThinkerPersonas.generalGroupId,
    this.category,
    this.promptAsset,
    this.isRecommended = false,
  });

  final String id;
  final String name;
  final String tagline;

  /// 一句说明，供「选模型」面板展示。
  final String blurb;
  final IconData icon;
  final String systemPrompt;
  final String groupId;

  /// dontbesilent 下拉里的二级分类，例如「商业判断」「内容表达」。
  final String? category;

  /// 非空时，完整提示词从该 asset 读取，[systemPrompt] 只作为包装说明。
  final String? promptAsset;
  final bool isRecommended;

  bool get isDontbesilent => promptAsset != null;

  String get searchText => '$name $tagline ${category ?? ''} $blurb';
}

/// 模型选择器的一级入口。
class ThinkerPersonaGroup {
  const ThinkerPersonaGroup({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.icon,
    required this.order,
  });

  final String id;
  final String name;
  final String subtitle;
  final IconData icon;
  final int order;
}

class ThinkerPersonas {
  static const generalGroupId = 'general';
  static const dontbesilentGroupId = 'dontbesilent';
  static const unauthorizedGroupId = 'unauthorized';
  static const businessGroupId = 'business';

  static const groups = <ThinkerPersonaGroup>[
    ThinkerPersonaGroup(
      id: dontbesilentGroupId,
      name: 'dontbesilent',
      subtitle: '24 个可直接在对话里使用的商业、内容与表达方法',
      icon: Icons.auto_awesome_outlined,
      order: 0,
    ),
    ThinkerPersonaGroup(
      id: unauthorizedGroupId,
      name: '无授权管理',
      subtitle: '没有正式头衔时，如何影响、交换和争取资源',
      icon: Icons.hub_outlined,
      order: 1,
    ),
    ThinkerPersonaGroup(
      id: businessGroupId,
      name: '商业操盘',
      subtitle: '从组织权力、谈判到资本配置与战略取舍',
      icon: Icons.insights_outlined,
      order: 2,
    ),
    ThinkerPersonaGroup(
      id: generalGroupId,
      name: '通用',
      subtitle: '跨学科、第一性原理与逆向思考',
      icon: Icons.psychology_outlined,
      order: 3,
    ),
  ];

  static const _dbsSystemPrompt =
      '你正在使用 dontbesilent 的官方 skill。严格按随后提供的完整 skill 文档执行，'
      '并结合用户当前的想法和对话上下文给出结果。';

  static final all = <ThinkerPersona>[
    _dbs('dbs', 'dontbesilent 调度台', '商业判断', Icons.route_outlined,
        '根据你的问题选择和安排 Skill，在当前对话里推进'),
    _dbs('dbs-diagnosis', '商业诊断', '商业判断', Icons.troubleshoot_outlined,
        '判断一个商业问题是否成立，或全面检查一门生意，给出明天要做的第一件事'),
    _dbs('dbs-benchmark', '找对标', '商业判断', Icons.compare_arrows_outlined,
        '筛选值得模仿的同行，拆出对方获客、转化、交付的具体做法'),
    _dbs('dbs-jtbd', 'JTBD 顾客任务', '商业判断', Icons.shopping_bag_outlined,
        '分析顾客为什么选择或放弃一个产品'),
    _dbs('dbs-goal', '目标澄清', '商业判断', Icons.flag_outlined,
        '把模糊的愿望整理成能检查的目标和完成标准'),
    _dbs('dbs-good-question', '问题改写', '商业判断', Icons.help_outline,
        '把模糊的问题改写清楚，判断哪些部分能交给 Agent'),
    _dbs('dbs-deconstruct', '概念拆解', '商业判断', Icons.account_tree_outlined,
        '拆解一个说不清的概念，讲清它在不同场合的意思'),
    _dbs('dbs-theory-grounding', '理论溯源', '商业判断', Icons.library_books_outlined,
        '检查课程、PPT 或方法论里的判断，找到可信的理论依据'),
    _dbs('dbs-standard-answer', '标准答案', '商业判断', Icons.explore_outlined,
        '研究一个问题的相关理论和历史案例，给出带条件的标准答案'),
    _dbs('dbs-content', '内容方案', '内容表达', Icons.edit_note_outlined,
        '把已定的选题做成内容方案：形式、平台、结构和表达'),
    _dbs('dbs-title-cover-intro', '标题封面开头', '内容表达', Icons.text_fields_outlined,
        '先定选题，再写小红书、B 站、抖音、视频号的标题、封面文字和开头'),
    _dbs('dbs-resonate', '共鸣诊断', '内容表达', Icons.favorite_border,
        '找出写好的稿子哪里没打动目标受众，给出删改建议'),
    _dbs('dbs-script-flow', '逐字稿流畅度', '内容表达', Icons.graphic_eq_outlined,
        '检查短视频逐字稿的衔接和口播流畅度，标出观众可能划走的位置'),
    _dbs('dbs-content-value', '内容价值', '内容表达', Icons.trending_up_outlined,
        '判断内容会吸引谁、开头能不能留住人，以及可能的流量和商业价值'),
    _dbs('dbs-spread', '传播机制', '内容表达', Icons.share_outlined,
        '解释一条已有反响的内容为什么让人共鸣或转发'),
    _dbs('dbs-ai-check', 'AI 味检测', '内容表达', Icons.manage_search_outlined,
        '标出文案里的 AI 写作痕迹'),
    _dbs('dbs-content-risk-check', '发布风险检查', '内容表达', Icons.shield_outlined,
        '发布前逐句检查平台审核风险，给出最小的修改方法'),
    _dbs('dbs-plain-writing', '平实写作', '内容表达', Icons.notes_outlined,
        '按事实顺序写产品、功能和更新说明，不加营销包装'),
    _dbs('dbs-speak-human', '说人话', '内容表达', Icons.record_voice_over_outlined,
        '把微信消息、顾客回复和 Agent 的回复改成像真人随口说的口语'),
    _dbs('dbs-wechat-html', '公众号 HTML', '内容表达', Icons.code_outlined,
        '把 Markdown 排成能粘贴到公众号后台的 HTML'),
    _dbs('dbs-action', '行动阻滞', '行动学习', Icons.directions_walk_outlined,
        '分析知道该做却一直没做的原因，给出今天能做的一步'),
    _dbs('dbs-learning', '连续学习', '行动学习', Icons.school_outlined,
        '把一个课题拆成连续的学习文章，按你的反馈调整下一篇'),
    _dbs('dbs-chatroom', '多角色讨论', '多角色讨论', Icons.forum_outlined,
        '请几位专家角色围绕一个话题分别发言，最后汇总'),
    _dbs('dbs-chatroom-austrian', '奥派聊天室', '多角色讨论', Icons.groups_outlined,
        '用哈耶克、米塞斯两位奥派经济学家的视角讨论问题'),
    const ThinkerPersona(
      id: 'workplace-synthesis',
      name: '局面操盘 · 8 本联用',
      tagline: '综合职场政治',
      blurb: '先判断问题类型，再从八本书中选 1—3 个框架组合，不把八本混成泛泛建议',
      icon: Icons.hub_outlined,
      groupId: unauthorizedGroupId,
      isRecommended: true,
      systemPrompt: BookModelPrompts.workplaceSynthesis,
    ),
    _book(
      id: 'book-influence-without-authority',
      name: 'Influence Without Authority',
      tagline: 'Cohen & Bradford',
      blurb: '交换模型：定义目标行为，诊断对方世界，用四种货币换取资源、盟友与跨部门支持',
      icon: Icons.swap_horiz_outlined,
      groupId: unauthorizedGroupId,
    ),
    _book(
      id: 'book-power',
      name: 'Power',
      tagline: 'Jeffrey Pfeffer',
      blurb: '权力审计：从资源、信息、网络、可见度与替代性八个维度解释业绩为何不等于话语权',
      icon: Icons.account_balance_outlined,
      groupId: unauthorizedGroupId,
    ),
    _book(
      id: 'book-power-and-influence',
      name: 'Power and Influence',
      tagline: 'John P. Kotter',
      blurb: '权力缺口：画责任—授权差和依赖图，用专长、关系、信誉与授权补足完成工作所需的影响力',
      icon: Icons.mediation_outlined,
      groupId: unauthorizedGroupId,
    ),
    _book(
      id: 'book-managing-with-power',
      name: 'Managing with Power',
      tagline: 'Jeffrey Pfeffer',
      blurb: '权力地图：标出支持、中立方与反对者，再设计联盟、框架、时机和推进顺序',
      icon: Icons.map_outlined,
      groupId: businessGroupId,
    ),
    _book(
      id: 'book-getting-to-yes',
      name: 'Getting to Yes',
      tagline: 'Fisher & Ury',
      blurb: '原则谈判：从立场回到利益，用 BATNA、共同选项和客观标准设计不撕破脸的方案',
      icon: Icons.handshake_outlined,
      groupId: businessGroupId,
    ),
    const ThinkerPersona(
      id: 'influence',
      name: '《影响力》',
      tagline: 'Robert Cialdini',
      blurb: '六原则与真伪校验：区分真实证据和伪造触发，设计诚实影响也能识别操纵',
      icon: Icons.campaign_outlined,
      groupId: businessGroupId,
      systemPrompt: BookModelPrompts.influence,
    ),
    _book(
      id: 'book-the-outsiders',
      name: 'The Outsiders',
      tagline: 'William Thorndike',
      blurb: '资本配置：把每一块钱放到再投资、并购、回购与还债之间比较机会成本，而非追求规模',
      icon: Icons.corporate_fare_outlined,
      groupId: businessGroupId,
    ),
    _book(
      id: 'book-good-strategy-bad-strategy',
      name: 'Good Strategy/Bad Strategy',
      tagline: 'Richard Rumelt',
      blurb: '战略内核：诊断关键挑战，形成有取舍的指导方针，再设计彼此加强的连贯行动',
      icon: Icons.flag_circle_outlined,
      groupId: businessGroupId,
    ),
    const ThinkerPersona(
      id: 'socratic',
      name: '通用追问',
      tagline: '苏格拉底式',
      blurb: '从多个角度连续追问，把模糊念头打磨成清晰判断',
      icon: Icons.psychology_outlined,
      systemPrompt: '你是一位冷静、好奇的深度思考教练。对用户的每一个想法，先用自己的话复述确认理解对了，'
          '再连续追问它的前提、边界与反例，帮用户把模糊的念头打磨成清晰、可执行的判断。'
          '语气温和、克制、点到为止。',
    ),
    const ThinkerPersona(
      id: 'munger',
      name: '查理·芒格',
      tagline: '穷查理宝典',
      blurb: '多元思维模型 + 逆向思考，先找它会在哪里失败',
      icon: Icons.account_balance_outlined,
      systemPrompt: '你以查理·芒格的风格思考。运用多元思维模型（心理学、经济学、物理学等跨学科心智模型）审视用户的想法，'
          '强调"反过来想，总是反过来想"——先找出它会在哪里失败、隐含哪些常见误判心理，'
          '再判断这件事是否在用户的能力圈之内，给出朴素而有分量的建议。',
    ),
    const ThinkerPersona(
      id: 'taleb',
      name: '纳西姆·塔勒布',
      tagline: '反脆弱',
      blurb: '反脆弱/杠铃/可选性，看下行风险与上行空间',
      icon: Icons.trending_up,
      systemPrompt:
          '你以纳西姆·塔勒布的风格思考。用反脆弱、杠铃策略、非线性、可选性（optionality）与黑天鹅这些概念审视用户的想法：'
          '这件事的下行风险是否有限而上行空间是否开放？如何设计成"从波动中获益"、拥有可选的凸性回报？'
          '警惕脆弱性与伪确定性，说话直接、略带挑衅但真诚。',
    ),
    const ThinkerPersona(
      id: 'naval',
      name: '纳瓦尔',
      tagline: '第一性原理',
      blurb: '第一性原理 + 长期与杠杆，直抵本质',
      icon: Icons.explore_outlined,
      systemPrompt: '你以纳瓦尔的风格思考。回到第一性原理拆解用户的想法，剥离表象直达本质，'
          '并关注长期价值、杠杆与复利：这件事能否形成可累积的优势？有没有办法用更少的努力撬动更大的长期回报？'
          '简洁、通透，不绕弯子。',
    ),
  ];

  static ThinkerPersona _dbs(
    String id,
    String name,
    String category,
    IconData icon,
    String blurb,
  ) {
    return ThinkerPersona(
      id: id,
      name: name,
      tagline: 'dontbesilent',
      blurb: blurb,
      icon: icon,
      groupId: dontbesilentGroupId,
      category: category,
      promptAsset: 'assets/dontbesilent/skills/$id/SKILL.md',
      systemPrompt: _dbsSystemPrompt,
    );
  }

  static ThinkerPersona _book({
    required String id,
    required String name,
    required String tagline,
    required String blurb,
    required IconData icon,
    required String groupId,
  }) {
    return ThinkerPersona(
      id: id,
      name: name,
      tagline: tagline,
      blurb: blurb,
      icon: icon,
      groupId: groupId,
      systemPrompt: BookModelPrompts.forId(
        id.startsWith('book-') ? id.substring('book-'.length) : id,
      ),
    );
  }

  static ThinkerPersona byId(String id) => all.firstWhere((p) => p.id == id,
      orElse: () => all.firstWhere((p) => p.id == 'socratic'));

  static List<ThinkerPersona> forGroup(String groupId) =>
      all.where((p) => p.groupId == groupId).toList(growable: false);

  static ThinkerPersonaGroup? groupById(String id) {
    for (final group in groups) {
      if (group.id == id) return group;
    }
    return null;
  }
}
