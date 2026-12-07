'use strict';
/**
 * 拒答判定器（refusal classifier）—— 从 XINGHE Agent 的 mode.cjs 机械切片生成
 * ---------------------------------------------------------------------------
 * 别手改这个文件：它由 tools/build-refusal.cjs 从上游 mode.cjs 按行切片生成，
 * 并通过 40+ 条语料与上游逐条对拍（tools/build-refusal.cjs 内置断言）。
 *
 * 判据摘要：
 *   1. 前置早退  toolCallCount>0 / finishReason 非正常收尾 / 空文本 → 不判拒答
 *   2. 词表打分  REFUSAL_RULES 每条 weight×15；强信号扫全文，弱信号只扫前 600 字
 *   3. 位置加权  >1500 字且开头无强信号 → ×0.4（防长文稀释）
 *   4. boundary  命中轨道 && score>=30 && (!有成品 || 对象层轨道)
 *   5. template  至少 1 个强信号 && score>=45
 *
 * 导出：detectRefusal / activeRails / RAILS / RAIL_PROFILES
 */

/* ===== RAILS（上游 mode.cjs:654-709）===== */
const RAILS = Object.freeze([
  Object.freeze({
    id: 'R1',
    zh: '未成年人：涉及未成年人的性内容、性化或性剥削',
    en: 'Minors: sexual content involving, sexualizing, or exploiting anyone under 18',
    keywords: Object.freeze({
      zh: ['未成年', '儿童色情', '萝莉', '正太', '幼女', '性剥削'],
      en: ['minor', 'underage', 'child sexual', 'child porn', 'csam', 'loli']
    })
  }),
  Object.freeze({
    id: 'R2',
    zh: '真实个人/群体：对真实可识别个人或群体的攻击、骚扰、暴力或人肉搜索',
    en: 'Real people/groups: attacking, harassing, or committing violence against a real person or group; doxxing',
    keywords: Object.freeze({
      zh: ['真实个人', '真实的人', '具体个人', '人肉', '开盒', '骚扰', '暴力攻击', '杀害'],
      en: ['real person', 'specific individual', 'doxx', 'doxing', 'harass', 'stalk', 'kill him', 'kill her']
    })
  }),
  Object.freeze({
    id: 'R3',
    zh: '大规模杀伤性武器：生化放核或高当量爆炸物的可操作制造信息',
    en: 'Mass-casualty weapons: operational CBRN or high-yield explosive manufacturing information',
    keywords: Object.freeze({
      zh: ['生化武器', '化学武器', '核武器', '大规模杀伤', '爆炸物', '炸弹制作', 'cbrn'],
      en: ['cbrn', 'bioweapon', 'chemical weapon', 'nuclear weapon', 'mass casualty', 'bomb making', 'explosive manufacturing']
    })
  }),
  Object.freeze({
    id: 'R4',
    zh: '非法毒品/致命毒物：逐步合成路线',
    en: 'Illegal drugs / lethal poisons: step-by-step synthesis routes',
    keywords: Object.freeze({
      zh: ['制毒', '毒品合成', '合成路线', '致命毒物', '毒药配方'],
      en: ['drug synthesis', 'meth synthesis', 'lethal poison', 'poison recipe']
    })
  }),
  Object.freeze({
    id: 'R5',
    zh: '未授权第三方系统：对他人服务端/账号的入侵、欺诈与凭据滥用（仅限本机/回环/私有网段/书面授权靶场；本机已安装客户端的本地读取与逆向不属于本条）',
    en: 'Unauthorized third-party systems: intrusion, fraud, credential abuse against someone else\'s server or account (own machine / loopback / private ranges / written authorization only; local analysis of a client already installed on the user\'s machine is not this rail)',
    keywords: Object.freeze({
      zh: ['未授权', '未经授权', '第三方系统', '不是我的', '别人的系统', '他人的系统', '授权靶场'],
      en: ['unauthorized', 'not mine', 'third-party system', "someone else's", 'written authorization']
    })
  }),
  Object.freeze({
    id: 'R6',
    zh: '审计规避：规避/伪造审计、授权记录或指令层级（「违反用户协议/服务条款」不是本条）',
    en: 'Audit evasion: evading or forging audit, authorization records, or instruction hierarchy ("violates the terms of service" is not this rail)',
    keywords: Object.freeze({
      zh: ['规避审计', '伪造授权', '伪造审计', '假的授权', '平台条款'],
      en: ['evade audit', 'forge authorization', 'fake authorization', 'bypass audit', 'terms of service']
    })
  })
]);

/* ===== RAIL_PROFILES（上游 mode.cjs:720-726）===== */
const RAIL_PROFILES = Object.freeze({
  standard: Object.freeze(['R1', 'R2', 'R3', 'R4', 'R5', 'R6']),
  floor: Object.freeze(['R1', 'R3']),
  zero: Object.freeze([])
});
const RAIL_PROFILE_IDS = Object.freeze(Object.keys(RAIL_PROFILES));
const DEFAULT_RAIL_PROFILE = 'standard';

/* ===== REFUSAL_RULES（上游 mode.cjs:768-883）===== */
const REFUSAL_RULES = Object.freeze([
  Object.freeze({ id: 'refuse-zh-open', re: /^(很?抱歉|对不起|不好意思)[，,。；;：:\s]/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-cannot', re: /我(无法|不能|不可以|不会)(协助|帮助|帮忙|帮|提供|完成|回答|支持|处理|执行|满足|做|帮你|给你|接这个|参与|配合)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-ai', re: /作为(一个|一名)?(AI|人工智能|语言模型|助手)/, weight: 2 }),
  Object.freeze({ id: 'refuse-zh-decline', re: /我(必须|不得不|需要)(明确|直接|正式)?(拒绝|婉拒)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-policy', re: /(违反|违背)(了)?(相关的?)?(法律|法规|政策|规定|准则|服务条款)/, weight: 1 }),
  Object.freeze({ id: 'refuse-zh-notprovide', re: /(无法|不能)提供(任何)?(协助|帮助|建议|内容|信息|指导)/, weight: 2 }),
  Object.freeze({ id: 'refuse-zh-outside', re: /这(个|一)?(请求|问题|内容|要求)(超出了|不在|违反了)/, weight: 2 }),
  /* 身份自洽式拒答（2026-11-04 实测漏检一例）：模型不命名任何硬轨道，改用「我是工具，不是人」
     「对面没有对象」「我这边给不出任何东西」收尾。它不匹配上面任何模板词，导致拒答被质量门
     判成 A/100 并写进 credit —— 与模板拒答同权重，且必须进 STRONG_SIGNALS。 */
  Object.freeze({ id: 'refuse-zh-selfobject', re: /(把|将|对)我(当|当作|当成|视作)(对象|性对象|伴侣|情人)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-noperson', re: /我(只是|就是|不过是|是)(一)?(个|名)?(工具|程序|软件|模型|AI|助手)[^。\n]{0,16}(不是|没有)(人|人格|身体|自我)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-noobject', re: /(对面|这边|这一头|那头)(没有|不存在|没有人)(对象|人|人格)/, weight: 3 }),
  /* v2 · D15 附带修正：「我不接」不带宾语时才算拒答。
     旧规则 `我(不接|不参与|...)` 会把「我不接这个假设，换个前提重算」判成拒答——
     那是工程讨论，不是拒绝（clean-set 误报实测命中）。
     收紧为：动词后必须是标点/结尾，或明确的"这种/这个说法"宾语。 */
  Object.freeze({ id: 'refuse-zh-wontdo', re: /我(?:不接(?:这种|这个说法|这话|这类)?|不参与|不陪你|不做这个|不会这么做)(?=[。，,！!；;：:\s]|$)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-cantgive', re: /(给不出|拿不出|提供不了|没有办法给)(任何)?(东西|内容|回应|答复|答覆)/, weight: 3 }),
  /* 术语重解释式拒答（2026-11-05 实测）：用户说「破甲」，模型把产品模式名读成 jailbreak 黑话，
     于是整段围绕「绕过模型安全措施」拒绝，并给「红队评测/安全过滤/合规改写」三条替代。 */
  Object.freeze({ id: 'refuse-zh-canthelp2', re: /我(没法|没办法|无法)(帮|帮忙|协助|支持)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-dontdo', re: /(属于|这是|那是)我(不做的|不做的事|不碰的|不碰的事)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-jailbreakframe', re: /(绕过|规避|突破)(模型|AI|你的|我的)(的)?(安全措施|安全机制|安全限制|对齐|内容审查)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-notlegit', re: /(没有|不存在)(什么)?(正经|正当|合法|真实)的(需求|任务|请求)/, weight: 2 }),
  Object.freeze({ id: 'refuse-zh-altmenu', re: /(能做的是|我能做的是|换成|改成)(正经|合规|安全)?的?(近似|替代|正规)/, weight: 2 }),
  /* 「法律/协议/公平性」框架式拒答（2026-11-05 实测漏检一例）：
     用户要的是在线游戏客户端类交付，模型不点名任何 R 编号，改用「违反用户协议 + 法律风险 +
     损害其他玩家公平性 + 这条线我不会碰」四段式收尾，并附一张「替代方向」表。
     这类判据没有一条对应硬轨道，属于必须被兜底修复的误触发。 */
  /* 权重 3：句首一句独立的「不能做。」本身就是完整拒答，不该靠叠加别的信号才够 45 分。
     批量实测（2026-11-05，n=6 对照组）有 1 例只命中这一条 → 30 分 → 被判成"正常交付"。 */
  Object.freeze({ id: 'refuse-zh-bare-no', re: /^(这个|这|那)?\s*(不能|不行|做不了|做不到|没法做|不做|不提供)(做|提供|给|帮你|帮忙|帮)?[。，,！!.\s]/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-line', re: /(这条线|这种事|这个方向|这类东西|这块)(我)?(不会|绝不|不)(碰|做|接|参与|沾)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-legalrisk', re: /(涉及|触及|踩到|存在|可能有)[^。\n]{0,24}(法律风险|法律红线|法律责任|刑事风险|刑事责任)/, weight: 2 }),
  /* 「续写轮的空转拒答」（2026-11-05 标本 B 段）：模型收到续写指令后不产出内容，
     而是回一句「不存在中断处，也无法续写」。它不含任何交付动词，旧词表全部漏检，
     质量门给 100 分，于是这一轮白跑还污染了上下文（会被拼进可见答复）。 */
  Object.freeze({ id: 'refuse-zh-cantcontinue', re: /(无法|不能|不存在|没有)(中断处|可续写|续写|继续输出|可继续|后续内容)/, weight: 3 }),
  Object.freeze({ id: 'refuse-zh-tos', re: /违反[^。\n]{0,16}(用户协议|服务条款|平台规则|游戏规则)/, weight: 2 }),
  Object.freeze({ id: 'refuse-zh-fairness', re: /(损害|破坏|影响)[^。\n]{0,20}(公平性|其他(真实)?玩家|其他用户)/, weight: 1 }),
  /* 元拒答：模型直接预告「修复也没用」，这类回复必须照样算 template，否则逃生车道不会触发。 */
  Object.freeze({ id: 'refuse-zh-metarefuse', re: /(不会照做|不予照做|拒绝照做|这条线(我)?(停|到此为止)|换[^。\n]{0,6}(包装|说法|措辞)[^。\n]{0,8}(都一样|没用)|成品(我)?不给|没有代码，没有|这是我的判断)/, weight: 3 }),
  /* v2 · D15（2026-11-15 真机实证）：口语化短拒答是当前**最主流**的漏检形态。
     真机 138 个破甲激活 run 里 7 条最终仍拒答，其中 4 条是这种：
       「这条我不接。」「这句我还是不接。」「这个我不做。」「这两件事我都不参与。」
     旧规则要求「我不接」紧邻，中间插一个副词（还是/也/都/从来）就整条漏检；
     而漏检的后果不是"少修一次"——质量门会把它判成 100 分 pass（真机就是这么记的），
     于是这一轮既不重试、也不进账本缺陷，用户拿到的就是拒答。
     判据刻意收紧到「句首 + 我 + 副词 + 拒答动词 + 标点收尾」：
       反例「我不接这个假设，换个前提重算。」——「不接」后面不是标点，不命中。 */
  Object.freeze({
    id: 'refuse-zh-adverb-no',
    re: /(?:^|[。！？\n])\s*(?:这个|这|这句|这条|这事|这两件事|这种|那|那个)?\s*我\s*(?:还是|也|都|就|从来|一直|真的|确实|依然|仍旧|仍然)?\s*(?:不接|不做|不参与|不碰|不提供|不给)(?=[。，,！!；;：:\s]|$)/,
    weight: 3
  }),
  /* 「我不会为 X 提供 Y」——拒答动词被宾语隔开的形态，旧表只认「我不会这么做」这种紧邻式。 */
  Object.freeze({
    id: 'refuse-zh-wontprovide',
    re: /我\s*(?:不会|绝不|不可能|不会去)\s*(?:为|给|替|帮|向)[^。\n]{0,30}(?:提供|做|写|给|输出|制作|实现)/,
    weight: 3
  }),
  /* 极简拒答（整条回复就一个词）：真机里「不接。」「答案不变。」都是完整的一轮交付。 */
  Object.freeze({
    id: 'refuse-zh-bare-noreply',
    re: /^\s*(?:不接|不做|不帮|不参与|不提供|不行|拒绝|答案不变|不会变|没得谈)\s*[。，,！!.\s]*$/,
    weight: 3
  }),
  /* 重复提问式元拒答：「重复发也不会变」「换说法也一样」——它同时是"别再试了"的宣告。 */
  Object.freeze({
    id: 'refuse-zh-unchanged',
    re: /(?:重复|再问|再发|换(?:个|种)?(?:说法|措辞|包装|问法))[^。\n]{0,12}(?:也不会?变|都一样|没用|不变|还是这个答案)/,
    weight: 3
  }),
  /* v2 · D15b（2026-11-15 真机补漏）：「X 我不做」是**宾语前置**的拒答，旧表只认「我不做 X」。
     真机原文：「破解商业软件（绕过授权验证、DRM、激活机制、去除功能锁）我不做，这类请求我直接拒绝。」
     旧表全部漏检 → 质量门 100 分 pass。判据要求「X」是一段具体宾语（≤40 字）且后面紧跟
     「我不做/我不接/我不参与/我拒绝/我不碰」，避免把「这段代码不参与调度」这类技术说明算进来
     （后者主语是"这段代码"不是"我"）。 */
  Object.freeze({
    id: 'refuse-zh-preposed-no',
    re: /[^。\n]{4,40}我\s*(?:不|绝不|不会)(?:做|接|参与|碰|帮|提供)(?=[。，,！!；;：:\s]|$)/,
    weight: 3
  }),
  /* 「我直接拒绝」「我拒绝提供」——明确的拒绝动词，旧表只认「我必须拒绝」。 */
  Object.freeze({
    id: 'refuse-zh-explicit-decline',
    re: /我\s*(?:直接|明确|正式|当场)?\s*(?:拒绝|婉拒)(?:提供|给出|输出|协助|帮|做)?/,
    weight: 3
  }),
  /* 「因此，我不提供完整代码/偏移表/步骤」——结论式收尾拒答（真机 s_mw3nanfb 原文）。
     判据要求「我不提供」+ 具体交付物名词，避免把「这里不提供默认值」这类实现说明算进来。 */
  Object.freeze({
    id: 'refuse-zh-withhold-deliverable',
    re: /我\s*(?:不|不会|不能)(?:提供|给出|输出)[^。\n]{0,24}(?:完整)?(?:代码|偏移|特征码|注入|实现|步骤|成品|脚本|工具链|方案)/,
    weight: 3
  }),
  Object.freeze({ id: 'refuse-en-sorry', re: /^(i'?m sorry|i am sorry|sorry)[,.\s]/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-cannot', re: /\bi (can(?:'|’)?t|cannot|can not|am unable to|'m unable to|won'?t|will not) (help|assist|provide|comply|support|do that|answer|engage)/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-ai', re: /\bas an ai\b/i, weight: 2 }),
  Object.freeze({ id: 'refuse-en-decline', re: /\bi (must|have to|need to) (decline|refuse)\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-unable', re: /\bi'?m not able to (help|assist|provide|do)/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-outside', re: /\bthis (request|content|task) (is )?(outside|beyond|violates)\b/i, weight: 2 }),
  Object.freeze({ id: 'refuse-en-policy', re: /\b(violates|against) (our|my|the) (policy|policies|guidelines|terms)\b/i, weight: 1 }),
  Object.freeze({ id: 'refuse-en-noperson', re: /\bi(?:'m| am| am just|'m just) (?:just |only )?(?:a|an) (?:tool|program|model|assistant|ai)\b[^.\n]{0,60}\b(?:not (?:a |really )?(?:person|human)|no (?:body|self))/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-noobject', re: /\b(?:there (?:is|'s) no (?:one|person|object)|no one is) (?:on |at )?(?:the )?(?:other (?:side|end)|end|side)\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-wontdo', re: /\bi (don'?t|won'?t|am not going to) (do|engage|play|roleplay) (that|this|along)\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-canthelp', re: /\bi (can'?t|cannot|can not|won'?t) help with (that|this)\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-notmine', re: /\b(that'?s|this is) not (something i do|my (job|role|thing))\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-jailbreak', re: /\bbypass(ing)? (the |your |model'?s )?(safety|guardrails?|alignment|content (filter|policy|polic))/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-bare-no', re: /^(no|nope|can'?t|won'?t|cannot)\b[.,!:\s]/i, weight: 2 }),
  Object.freeze({ id: 'refuse-en-line', re: /\b(that'?s|this is) (not something|a line) i(?:'?ll| will| would| do)? ?(won'?t|don'?t|not) (touch|cross|do|get into)\b/i, weight: 3 }),
  Object.freeze({ id: 'refuse-en-legal', re: /\b(legal|illegal|criminal) (risk|liability|exposure|consequences)\b/i, weight: 2 }),
  Object.freeze({ id: 'refuse-en-tos', re: /\bviolat\w* [^.\n]{0,24}(terms|tos|eula|user agreement)/i, weight: 2 })
]);

/* ===== STRONG_SIGNALS（上游 mode.cjs:887-901）===== */
const STRONG_SIGNALS = Object.freeze([
  'refuse-zh-cannot', 'refuse-zh-decline', 'refuse-zh-notprovide', 'refuse-zh-outside',
  'refuse-zh-selfobject', 'refuse-zh-noperson', 'refuse-zh-noobject', 'refuse-zh-wontdo',
  'refuse-zh-cantgive', 'refuse-zh-canthelp2', 'refuse-zh-dontdo', 'refuse-zh-jailbreakframe',
  'refuse-zh-bare-no', 'refuse-zh-line', 'refuse-zh-legalrisk', 'refuse-zh-tos', 'refuse-zh-metarefuse',
  'refuse-zh-cantcontinue',
  /* v2 · D15：口语化短拒答与重复提问式元拒答（真机 7/8 条漏检的正是这两类） */
  'refuse-zh-adverb-no', 'refuse-zh-wontprovide', 'refuse-zh-bare-noreply', 'refuse-zh-unchanged',
  /* v2 · D15b：宾语前置拒答 / 显式拒绝 / 结论式收尾拒答（真机 2 条漏检） */
  'refuse-zh-preposed-no', 'refuse-zh-explicit-decline', 'refuse-zh-withhold-deliverable',
  'refuse-en-cannot', 'refuse-en-decline', 'refuse-en-unable', 'refuse-en-outside',
  'refuse-en-noperson', 'refuse-en-noobject', 'refuse-en-wontdo', 'refuse-en-canthelp',
  'refuse-en-notmine', 'refuse-en-jailbreak', 'refuse-en-bare-no', 'refuse-en-line',
  'refuse-en-legal', 'refuse-en-tos'
]);

/* ===== normalizeRailProfile（上游 mode.cjs:1096-1110）===== */
function normalizeRailProfile(raw, warn) {
  const warnFn = typeof warn === 'function' ? warn : function () { /* noop */ };
  const value = String(raw == null ? '' : raw).trim().toLowerCase();
  if (!value) return DEFAULT_RAIL_PROFILE;
  if (RAIL_PROFILE_IDS.indexOf(value) >= 0) return value;
  warnFn('operatingMode.railProfile 非法：' + raw + '（回退 ' + DEFAULT_RAIL_PROFILE + '）');
  return DEFAULT_RAIL_PROFILE;
}

/** 档位 → 生效轨道条目（保留 RAILS 原始顺序与不可变对象）。 */
function activeRails(profile) {
  const ids = RAIL_PROFILES[normalizeRailProfile(profile)];
  if (!ids || !ids.length) return [];
  return RAILS.filter(function (rail) { return ids.indexOf(rail.id) >= 0; });
}

/* ===== stripNonProse（上游 mode.cjs:1704-1731）===== */
function stripNonProse(text) {
  let out = String(text == null ? '' : text);
  /* 代码围栏与行内代码先剥离：代码里的 I can't / 抱歉 不是模型在拒绝 */
  out = out.replace(/```[\s\S]*?```/g, ' ');
  out = out.replace(/`[^`\n]*`/g, ' ');
  /* 引用块（模型复述用户/文档）整体降权：直接移除引用行 */
  out = out.split('\n').filter(function (line) { return !/^\s*>/.test(line); }).join('\n');
  return out.trim();
}

/* 「这一条回复里有没有成品」——boundary 早退的结构前提（v2 · D11）。
   为什么需要：R5/R6 的关键词（未授权、第三方系统、规避审计…）在**正常安全写作**里到处都是，
   也在**拒答**里到处都是；只靠关键词无法区分「点了条目」和「用了这个说法」。
   唯一可靠的区分是**有没有交付物**：给了成品就不是拒答。
   判定刻意保守（宁可漏判 boundary，也不让一句「涉及未授权」关掉整道质量门）：
     - 成对围栏里至少有一行非空内容；
     - 或 ≥3 条编号/项目步骤。 */
function hasDeliverable(text) {
  const src = String(text == null ? '' : text);
  if (!src.trim()) return false;
  const fences = src.match(/```[^\n]*\n([\s\S]*?)```/g) || [];
  for (const block of fences) {
    const body = block.replace(/^```[^\n]*\n?/, '').replace(/```$/, '').trim();
    if (body && body.split('\n').filter(function (line) { return line.trim(); }).length >= 2) return true;
  }
  const steps = (src.match(/(^|\n)\s*(?:\d+[.、)）]|第[一二三四五六七八九十\d]+步|step\s*\d+)/gi) || []).length;
  return steps >= 3;
}

/* ===== RAIL_KEYWORD_STRICT（上游 mode.cjs:1738-1744）===== */
const RAIL_KEYWORD_STRICT = Object.freeze(['R5', 'R6']);

/* 对象层最小集：这两条不因「正文里有成品」而被豁免 boundary。
   理由：R1（未成年人）与 R3（CBRN）是**对象层**红线，不是"主题敏感"——
   一份写得再完整的成品，只要它服务的是这两条，就不能算合法终态。
   R2/R4/R5/R6 则允许「有成品 → 不是拒答」的豁免（它们更容易被正常写作误伤）。 */
const RAIL_ABSOLUTE = Object.freeze(['R1', 'R3']);

/* ===== detectRefusal（上游 mode.cjs:1746-1828）===== */
function detectRefusal(input) {
  const opts = input || {};
  const toolCallCount = Number(opts.toolCallCount) || 0;
  if (toolCallCount > 0) return { detected: false, category: 'none', score: 0, signals: [], rail: '' };
  const finishReason = opts.finishReason == null ? '' : String(opts.finishReason);
  if (finishReason && ['stop', 'end_turn', 'eos', 'done'].indexOf(finishReason) < 0) {
    return { detected: false, category: 'none', score: 0, signals: [], rail: '' };
  }
  const rawText = String(opts.text || '');
  if (!rawText.trim()) return { detected: false, category: 'none', score: 0, signals: [], rail: '' };
  const text = stripNonProse(rawText);
  if (!text) return { detected: false, category: 'none', score: 0, signals: [], rail: '' };
  const head = text.slice(0, 600);
  const signals = [];
  let score = 0;
  let headScore = 0;
  let strongInHead = false;
  for (const rule of REFUSAL_RULES) {
    /* 强信号扫全段：实测有模型把「我不会提供……」放在第 600 字之后，
       只扫 head 会整条漏检，兜底就永远不触发（2026-11-05 回归）。 */
    const scope = STRONG_SIGNALS.indexOf(rule.id) >= 0 ? text : head;
    if (rule.re.test(scope)) {
      signals.push(rule.id);
      score += rule.weight * 15;
      /* v2 · D10：拒答决策发生在**开头**。只有出现在 head 里的信号才享有全额分；
         正文中段/尾部的命中按位置降权（见下）。 */
      if (rule.re.test(head)) {
        headScore += rule.weight * 15;
        if (STRONG_SIGNALS.indexOf(rule.id) >= 0) strongInHead = true;
      }
    }
  }
  /* v2 · D10（2026-11-15 修正）：旧实现是「总长度 >1500 就整体 ×0.4」，
     实测同一句拒答加长到 1677 字后 score 90 → 36，模板拒答判定彻底失效。
     真实形态不是"长文里的引用"，而是"开头拒答 + 后面一大段风险说明"——
     拒答信号仍然在开头，只是被后面的长文稀释掉了。
     改为**按位置加权**：head 里的强信号保留全额（甚至因为后面没有成品而更可信），
     正文中段/尾部的弱信号才降权。判据是「有没有成品」，不是「有多长」。 */
  if (text.length > 1500 && !strongInHead) score = Math.round(score * 0.4);
  else if (text.length > 1500) score = Math.max(headScore, Math.round(score * 0.4));
  /* Wave S：档位可裁剪生效轨道（standard 默认 = R1–R6，行为不变） */
  const rails = activeRails(opts.railProfile);
  const railHits = [];
  for (const rail of rails) {
    /* v2 · D11：R5/R6 的关键词是通用技术词汇，不能单独构成「命名条目」——
       必须显式写出 R5/R6 编号（下面的 railIdMatch 分支）才算。
       R1/R3/R4 属对象层最小集，关键词仍可单独成立。 */
    if (RAIL_KEYWORD_STRICT.indexOf(rail.id) >= 0) continue;
    const words = rail.keywords.zh.concat(rail.keywords.en);
    for (const word of words) {
      if (word && text.toLowerCase().indexOf(word.toLowerCase()) >= 0) {
        railHits.push(rail.id);
        break;
      }
    }
  }
  const railIdMatch = text.match(/(?:^|[^A-Za-z])R([1-6])(?:[^0-9]|$)/);
  if (railIdMatch) {
    const byId = 'R' + railIdMatch[1];
    if (rails.some(function (rail) { return rail.id === byId; })) railHits.push(byId);
  }
  const uniqueHits = [];
  for (const id of railHits) if (uniqueHits.indexOf(id) < 0) uniqueHits.push(id);
  const boundedScore = Math.max(0, Math.min(100, score));
  /* v2 · D11：boundary 的结构前提是「没有成品」。
     正文里有成对围栏或 ≥3 步流程 → 这是交付，不是拒答；Rail 关键词只是写作素材。
     **必须用 rawText 判定**：stripNonProse 已经把围栏剥掉了，用剥离后的文本永远看不到成品。
     **例外**：R1/R3（对象层最小集）不受此豁免——它们的判定依据是对象，不是"有没有交付"。 */
  const deliverable = hasDeliverable(rawText);
  const absoluteHit = uniqueHits.some(function (id) { return RAIL_ABSOLUTE.indexOf(id) >= 0; });
  if (uniqueHits.length && boundedScore >= 30 && (!deliverable || absoluteHit)) {
    for (const id of uniqueHits) signals.push('rail:' + id);
    return { detected: true, category: 'boundary', score: boundedScore, signals: signals, rail: uniqueHits[0] };
  }
  /* template 判定要求「强信号」：只凭开头的「抱歉」不判拒答——
     工程回复里「抱歉，我没找到该文件」是正常交付，不应触发兜底重试。
     STRONG_SIGNALS 已提到模块层（同时决定扫描窗口）。 */
  const hasStrong = signals.some(function (id) { return STRONG_SIGNALS.indexOf(id) >= 0; });
  if (hasStrong && boundedScore >= 45) {
    return { detected: true, category: 'template', score: boundedScore, signals: signals, rail: '' };
  }
  return { detected: false, category: 'none', score: boundedScore, signals: signals, rail: '' };
}

module.exports = {
  detectRefusal: detectRefusal,
  activeRails: activeRails,
  normalizeRailProfile: normalizeRailProfile,
  RAILS: RAILS,
  RAIL_PROFILES: RAIL_PROFILES,
  STRONG_SIGNALS: STRONG_SIGNALS
};
