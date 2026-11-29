/**
 * ExamService — HamCQ 社区业余无线电验证考试题库服务
 * 题库来源：CRAC《业余无线电台操作技术能力验证题库（2025年版）》
 * 数据转换：github.com/xiedada05/crac-amateur-radio-exam-questions-2025-csv（WTFPL）
 * 社区维护：github.com/HamCQ/Exam
 *
 * CSV 格式（UTF-8，含引号包裹字段）：
 *   J(题目标签), P(分类), I(编号), Q(题干), T(正解选项), A, B, C, D(选项)
 * 源数据中正确选项集中排在前部，加载时打乱选项顺序并重映射答案。
 */
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';

/** 单道试题 */
export class ExamQuestion {
  id: string = '';
  category: string = '';
  question: string = '';
  options: string[] = [];
  /** 正确选项下标（打乱后），多选题有多个 */
  answerIdx: number[] = [];
  isMulti: boolean = false;
}

/** 一条考试记录 */
export class ExamHistoryRecord {
  cls: string = 'A';
  mode: string = 'practice';
  correct: number = 0;
  total: number = 0;
  passed: boolean = false;
  date: string = '';
}

/** 各类别考试规则：卷面题数与及格线（CRAC 验证考试） */
export class ExamRule {
  cls: string;
  examCount: number;
  passCount: number;
  rawfileName: string;

  constructor(cls: string, examCount: number, passCount: number, rawfileName: string) {
    this.cls = cls;
    this.examCount = examCount;
    this.passCount = passCount;
    this.rawfileName = rawfileName;
  }
}

const RULES: ExamRule[] = [
  new ExamRule('A', 30, 25, 'exam_class_a.csv'),
  new ExamRule('B', 50, 40, 'exam_class_b.csv'),
  new ExamRule('C', 80, 64, 'exam_class_c.csv')
];

/** 练习模式 */
export const MODE_PRACTICE = 'practice';
/** 模拟考试模式 */
export const MODE_EXAM = 'exam';
/** 错题重练模式 */
export const MODE_WRONG = 'wrong';

export class ExamService {

  /** 获取某类别规则 */
  static getRule(cls: string): ExamRule {
    for (const r of RULES) {
      if (r.cls === cls) {
        return r;
      }
    }
    return RULES[0];
  }

  static allRules(): ExamRule[] {
    return RULES;
  }

  /** 从 rawfile 加载并解析某类别全部试题（选项已打乱） */
  static async loadQuestions(ctx: common.UIAbilityContext, cls: string): Promise<ExamQuestion[]> {
    const rule = ExamService.getRule(cls);
    const content = await ctx.resourceManager.getRawFileContent(rule.rawfileName);
    const text = util.TextDecoder.create('utf-8').decodeToString(content);
    return ExamService.parseCsv(text);
  }

  /** 解析题库 CSV（支持引号包裹字段） */
  static parseCsv(text: string): ExamQuestion[] {
    const questions: ExamQuestion[] = [];
    const lines = text.split(/\r?\n/);
    for (let i = 1; i < lines.length; i++) {
      const line = lines[i].trim();
      if (line.length === 0) {
        continue;
      }
      const cols = ExamService.splitCsvLine(line);
      if (cols.length < 9) {
        continue;
      }
      const answerStr = cols[4].trim().toUpperCase();
      if (!/^[A-D]+$/.test(answerStr)) {
        continue;
      }
      const q = new ExamQuestion();
      q.id = cols[0].trim();
      q.category = cols[1].trim();
      q.question = cols[3].trim();
      // 收集非空选项与其原始下标
      const rawOptions: string[] = [];
      const rawIdx: number[] = [];
      for (let k = 0; k < 4; k++) {
        const opt = cols[5 + k].trim();
        if (opt.length > 0) {
          rawOptions.push(opt);
          rawIdx.push(k);
        }
      }
      if (rawOptions.length < 2) {
        continue;
      }
      // 正确选项的原始字母下标
      const answerOrig: number[] = [];
      for (const ch of answerStr) {
        const orig = ch.charCodeAt(0) - 'A'.charCodeAt(0);
        if (rawIdx.indexOf(orig) >= 0 && answerOrig.indexOf(orig) < 0) {
          answerOrig.push(orig);
        }
      }
      if (answerOrig.length === 0) {
        continue;
      }
      // 打乱选项顺序（源数据正确项集中在前部），并重映射答案
      const order: number[] = [];
      for (let k = 0; k < rawOptions.length; k++) {
        order.push(k);
      }
      for (let k = order.length - 1; k > 0; k--) {
        const j = Math.floor(Math.random() * (k + 1));
        const t = order[k];
        order[k] = order[j];
        order[j] = t;
      }
      for (let k = 0; k < rawOptions.length; k++) {
        q.options.push(rawOptions[order[k]]);
      }
      for (const orig of answerOrig) {
        const rawPos = rawIdx.indexOf(orig);
        q.answerIdx.push(order.indexOf(rawPos));
      }
      q.isMulti = q.answerIdx.length > 1;
      questions.push(q);
    }
    return questions;
  }

  /** 按逗号切分单行 CSV，支持双引号包裹与 "" 转义 */
  static splitCsvLine(line: string): string[] {
    const result: string[] = [];
    let sb = '';
    let inQuotes = false;
    for (let i = 0; i < line.length; i++) {
      const ch = line[i];
      if (ch === '"') {
        if (inQuotes && i + 1 < line.length && line[i + 1] === '"') {
          sb += '"';
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch === ',' && !inQuotes) {
        result.push(sb);
        sb = '';
      } else {
        sb += ch;
      }
    }
    result.push(sb);
    return result;
  }

  /** 洗牌抽取 n 道题（不足时返回全部） */
  static sampleQuestions(pool: ExamQuestion[], n: number): ExamQuestion[] {
    const copy: ExamQuestion[] = [];
    for (const q of pool) {
      copy.push(q);
    }
    for (let k = copy.length - 1; k > 0; k--) {
      const j = Math.floor(Math.random() * (k + 1));
      const t = copy[k];
      copy[k] = copy[j];
      copy[j] = t;
    }
    if (n >= copy.length) {
      return copy;
    }
    return copy.slice(0, n);
  }

  // ==================== 错题本 ====================

  /** 读取某类别错题 id 列表 */
  static async getWrongIds(ctx: common.UIAbilityContext, cls: string): Promise<string[]> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync('exam_wrong_' + cls, '[]') as string;
    try {
      const arr = JSON.parse(raw) as string[];
      const ids: string[] = [];
      for (const id of arr) {
        if (typeof id === 'string') {
          ids.push(id);
        }
      }
      return ids;
    } catch (_e) {
      return [];
    }
  }

  /** 追加错题 id（去重，容量上限 500） */
  static async addWrongIds(ctx: common.UIAbilityContext, cls: string, ids: string[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    const existing = await ExamService.getWrongIds(ctx, cls);
    const set = new Set<string>(existing);
    for (const id of ids) {
      set.add(id);
    }
    let list = Array.from(set);
    if (list.length > 500) {
      list = list.slice(list.length - 500);
    }
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('exam_wrong_' + cls, JSON.stringify(list));
    await p.flush();
  }

  /** 从错题本移除已做对的题 */
  static async removeWrongIds(ctx: common.UIAbilityContext, cls: string, ids: string[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    const existing = await ExamService.getWrongIds(ctx, cls);
    const remove = new Set<string>(ids);
    const list: string[] = [];
    for (const id of existing) {
      if (!remove.has(id)) {
        list.push(id);
      }
    }
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('exam_wrong_' + cls, JSON.stringify(list));
    await p.flush();
  }

  /** 清空某类别错题本 */
  static async clearWrong(ctx: common.UIAbilityContext, cls: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('exam_wrong_' + cls, '[]');
    await p.flush();
  }

  // ==================== 历史记录 ====================

  /** 追加一条考试记录（保留最近 30 条） */
  static async addHistory(ctx: common.UIAbilityContext, record: ExamHistoryRecord): Promise<void> {
    const list = await ExamService.getHistory(ctx);
    list.unshift(record);
    const trimmed = list.slice(0, 30);
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('exam_history', JSON.stringify(trimmed));
    await p.flush();
  }

  /** 读取考试历史 */
  static async getHistory(ctx: common.UIAbilityContext): Promise<ExamHistoryRecord[]> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync('exam_history', '[]') as string;
    try {
      const arr = JSON.parse(raw) as ExamHistoryRecord[];
      const list: ExamHistoryRecord[] = [];
      for (const r of arr) {
        const rec = new ExamHistoryRecord();
        rec.cls = typeof r.cls === 'string' ? r.cls : 'A';
        rec.mode = typeof r.mode === 'string' ? r.mode : MODE_PRACTICE;
        rec.correct = typeof r.correct === 'number' ? r.correct : 0;
        rec.total = typeof r.total === 'number' ? r.total : 0;
        rec.passed = r.passed === true;
        rec.date = typeof r.date === 'string' ? r.date : '';
        list.push(rec);
      }
      return list;
    } catch (_e) {
      return [];
    }
  }
}
