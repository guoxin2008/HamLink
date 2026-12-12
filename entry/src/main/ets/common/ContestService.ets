/**
 * ContestService — 竞赛规则引擎
 * 支持 CQ WW、ARRL DX、WAEDC 等主流竞赛
 * 积分计算、重复检查、倍数追踪
 */
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DbService } from './DbService';
import { lookupDxcc } from './DxccDatabase';

/** 竞赛类型 */
export type ContestType = 'cqww' | 'cqwpx' | 'cqvhf' | 'iaru' | 'arrldx' | 'arrl10' | 'arrlvhf' | 'waedc' | 'fieldday' | 'arrlss' | 'custom';

/** 竞赛规则 */
export interface ContestRule {
  type: ContestType;
  name: string;
  exchangeType: string;   // 'cqzone' | 'serial' | 'state' | 'power' | 'section' | 'ss'
  scoringMode: string;    // 'dxcc' | 'state' | 'prefix'
  multiplierMode: string; // 'dxcc' | 'cqzone' | 'ituzone' | 'state' | 'prefix'
  bands: string[];
  modes: string[];
  maxPower: number;       // 0 = 无限制
  /** 交换码录入模式：zone / serial / statePower / fdSection / ssExchange / free */
  exchangeMode: string;
  /** 发/收交换码字段标签 */
  sentLabel: string;
  recvLabel: string;
  /** 交换码说明（显示在录入区） */
  exchangeHint: string;
  /** 导出需填写 ARRL LOCATION（分区） */
  needLocation: boolean;
  /** 导出需填写邮寄地址 */
  needAddress: boolean;
}

/** 竞赛 QSO 记录 */
export interface ContestQso {
  id: number;
  contestType: string;
  callsign: string;
  band: string;
  mode: string;
  freq: number;
  qsoDate: string;
  timeOn: string;
  rstSent: string;
  rstRecv: string;
  exchangeSent: string;   // 发出的交换码
  exchangeRecv: string;   // 收到的交换码
  multiplier: boolean;    // 是否为倍数
  duplicate: boolean;     // 是否重复
  points: number;         // 得分
  createdAt: number;
}

/** 竞赛积分统计 */
export interface ContestScore {
  totalQso: number;
  validQso: number;
  duplicates: number;
  multipliers: number;
  totalPoints: number;
  finalScore: number;   // totalPoints × multipliers
}

/** 竞赛会话（一次比赛实例：类型 + 起止时间） */
export interface ContestSession {
  id: number;
  contestType: string;
  name: string;
  startMs: number;
  endMs: number;
}

/** Cabrillo 头部信息（导出前由用户填写） */
export interface CabrilloInfo {
  callsign: string;
  name: string;
  operators: string;
  power: string;       // HIGH / LOW / QRP
  opCategory: string;  // SINGLE-OP / MULTI-OP / CHECKLOG
  email: string;
  club: string;
  soapbox: string;
  location: string;    // ARRL 分区（境外 DX），ARRL 赛事必填
  address: string;     // 邮寄地址（WAE/ARRL）
  city: string;
  postal: string;
}

/** saveQso 入参（不含自动生成字段） */
export interface ContestQsoInput {
  contestType: string;
  callsign: string;
  band: string;
  mode: string;
  freq: number;
  qsoDate: string;
  timeOn: string;
  rstSent: string;
  rstRecv: string;
  exchangeSent: string;
  exchangeRecv: string;
}

/** saveQso 返回结果 */
export interface ContestSaveResult {
  id: number;
  duplicate: boolean;
  multiplier: boolean;
  points: number;
}

/** 竞赛规则预设 */
const RULE_CQWW: ContestRule = {
  type: 'cqww',
  name: 'CQ WW DX Contest',
  exchangeType: 'cqzone',
  scoringMode: 'dxcc',
  multiplierMode: 'cqzone',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'zone',
  sentLabel: 'CQ 分区',
  recvLabel: '对方分区',
  exchangeHint: '交换：RST + CQ 分区（本台默认 24 区，可修改）',
  needLocation: false,
  needAddress: false
};
const RULE_CQWPX: ContestRule = {
  type: 'cqwpx',
  name: 'CQ WPX Contest',
  exchangeType: 'serial',
  scoringMode: 'prefix',
  multiplierMode: 'prefix',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'serial',
  sentLabel: '序号（自动）',
  recvLabel: '对方序号',
  exchangeHint: '交换：RST + 序号（从 001 起自动递增）',
  needLocation: false,
  needAddress: false
};
const RULE_CQVHF: ContestRule = {
  type: 'cqvhf',
  name: 'CQ World Wide VHF',
  exchangeType: 'grid',
  scoringMode: 'grid',
  multiplierMode: 'grid',
  bands: ['6m', '2m'],
  modes: ['SSB', 'CW', 'FM', 'FT8'],
  maxPower: 0,
  exchangeMode: 'grid',
  sentLabel: '网格（4 位）',
  recvLabel: '对方网格',
  exchangeHint: 'CQ VHF：交换呼号 + Maidenhead 网格（4 位，如 PM01），不需信号报告；6m 1 分 / 2m 2 分',
  needLocation: true,
  needAddress: false
};
const RULE_IARU: ContestRule = {
  type: 'iaru',
  name: 'IARU HF Championship',
  exchangeType: 'ituzone',
  scoringMode: 'dxcc',
  multiplierMode: 'ituzone',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'ituzone',
  sentLabel: 'ITU 分区',
  recvLabel: '对方 ITU 分区',
  exchangeHint: 'IARU HF：RST + ITU 分区（本台 44 区）',
  needLocation: true,
  needAddress: false
};
const RULE_ARRL10: ContestRule = {
  type: 'arrl10',
  name: 'ARRL 10-Meter Contest',
  exchangeType: 'state',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'statePower',
  sentLabel: '功率 W（DX 台）',
  recvLabel: '州/省（W/VE）',
  exchangeHint: 'ARRL 10m：美加发 RST+州/省；DX 台发 RST+功率（本台为 DX）',
  needLocation: true,
  needAddress: true
};
const RULE_ARRLVHF: ContestRule = {
  type: 'arrlvhf',
  name: 'ARRL VHF Contest',
  exchangeType: 'grid',
  scoringMode: 'grid',
  multiplierMode: 'grid',
  bands: ['6m', '2m'],
  modes: ['SSB', 'CW', 'FM', 'FT8'],
  maxPower: 0,
  exchangeMode: 'grid',
  sentLabel: '网格（4 位）',
  recvLabel: '对方网格',
  exchangeHint: 'ARRL VHF：RST + Maidenhead 网格（4 位）',
  needLocation: true,
  needAddress: false
};const RULE_ARRLDX: ContestRule = {
  type: 'arrldx',
  name: 'ARRL DX Contest',
  exchangeType: 'state',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'statePower',
  sentLabel: '功率 W（DX 台）',
  recvLabel: '州/省（W/VE）',
  exchangeHint: '美加发 RST+州/省；DX 台发 RST+功率（本台为 DX，发送功率）',
  needLocation: true,
  needAddress: true
};
const RULE_WAEDC: ContestRule = {
  type: 'waedc',
  name: 'Worked All Europe DX Contest',
  exchangeType: 'serial',
  scoringMode: 'prefix',
  multiplierMode: 'prefix',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB', 'RTTY'],
  maxPower: 0,
  exchangeMode: 'serial',
  sentLabel: '序号（自动）',
  recvLabel: '对方序号',
  exchangeHint: '交换：RST + 序号（001 起）；提交日志需邮寄地址',
  needLocation: false,
  needAddress: true
};
const RULE_FIELDDAY: ContestRule = {
  type: 'fieldday',
  name: 'ARRL Field Day',
  exchangeType: 'section',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'],
  modes: ['CW', 'SSB', 'FM', 'DIGI'],
  maxPower: 100,
  exchangeMode: 'fdSection',
  sentLabel: '发射类别 + 分区',
  recvLabel: '对方类别 + 分区',
  exchangeHint: '交换：发射类别 + ARRL/RAC 分区（境外填 DX），如 3A DX',
  needLocation: true,
  needAddress: true
};
const RULE_ARRLSS: ContestRule = {
  type: 'arrlss',
  name: 'ARRL Sweepstakes',
  exchangeType: 'ss',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0,
  exchangeMode: 'ssExchange',
  sentLabel: '序号 优先级 首次年 分区',
  recvLabel: '对方完整交换',
  exchangeHint: '交换：序号 + 优先级(A/B/M/Q/S/U) + 首次发照年份 + 分区，如 001 A 24 DX',
  needLocation: true,
  needAddress: true
};
const RULE_CUSTOM: ContestRule = {
  type: 'custom',
  name: '自定义竞赛',
  exchangeType: 'serial',
  scoringMode: 'dxcc',
  multiplierMode: 'dxcc',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'],
  modes: ['CW', 'SSB', 'FT8', 'FM', 'DIGI'],
  maxPower: 0,
  exchangeMode: 'free',
  sentLabel: '交换（发）',
  recvLabel: '交换（收）',
  exchangeHint: '自定义交换码（如序号/分区/报告）',
  needLocation: false,
  needAddress: false
};

const RULES: Map<string, ContestRule> = new Map<string, ContestRule>();
RULES.set('cqww', RULE_CQWW);
RULES.set('cqwpx', RULE_CQWPX);
RULES.set('cqvhf', RULE_CQVHF);
RULES.set('iaru', RULE_IARU);
RULES.set('arrldx', RULE_ARRLDX);
RULES.set('arrl10', RULE_ARRL10);
RULES.set('arrlvhf', RULE_ARRLVHF);
RULES.set('waedc', RULE_WAEDC);
RULES.set('fieldday', RULE_FIELDDAY);
RULES.set('arrlss', RULE_ARRLSS);
RULES.set('custom', RULE_CUSTOM);

export class ContestService {

  /** 获取规则 */
  static getRule(type: ContestType): ContestRule {
    const r = RULES.get(type);
    if (r !== undefined) return r;
    return RULE_CUSTOM;
  }

  /** 获取全部规则 */
  static getAllRules(): ContestRule[] {
    return [RULE_CQWW, RULE_CQWPX, RULE_CQVHF, RULE_IARU, RULE_ARRLDX, RULE_ARRL10, RULE_ARRLVHF, RULE_WAEDC, RULE_FIELDDAY, RULE_ARRLSS, RULE_CUSTOM];
  }

  /** 初始化竞赛表 */
  static async initContestTable(ctx: common.UIAbilityContext): Promise<void> {
    const store = await DbService.getStore(ctx);
    try {
      await store.executeSql(
        `CREATE TABLE IF NOT EXISTS contest_qso (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          contest_type TEXT DEFAULT 'custom',
          callsign TEXT NOT NULL,
          band TEXT DEFAULT '',
          mode TEXT DEFAULT '',
          freq REAL DEFAULT 0,
          qso_date TEXT DEFAULT '',
          time_on TEXT DEFAULT '',
          rst_sent TEXT DEFAULT '59',
          rst_recv TEXT DEFAULT '59',
          exchange_sent TEXT DEFAULT '',
          exchange_recv TEXT DEFAULT '',
          multiplier INTEGER DEFAULT 0,
          duplicate INTEGER DEFAULT 0,
          points INTEGER DEFAULT 0,
          created_at INTEGER DEFAULT 0
        )`
      );
    } catch (_e) { /* 表已存在 */ }
  }

  /** 检查重复：同竞赛+同呼号+同频段 */
  static async checkDuplicate(
    ctx: common.UIAbilityContext,
    contestType: string,
    callsign: string,
    band: string
  ): Promise<boolean> {
    await ContestService.initContestTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_qso');
    pred.equalTo('contest_type', contestType);
    pred.equalTo('callsign', callsign.toUpperCase());
    pred.equalTo('band', band);
    const rs = await store.query(pred, ['id']);
    const has = rs.goToNextRow();
    rs.close();
    return has;
  }

  /** 检查是否为倍数（首次在该频段上通联此倍数） */
  static async checkMultiplier(
    ctx: common.UIAbilityContext,
    contestType: string,
    multiplierValue: string,
    band: string,
    multiplierMode: string
  ): Promise<boolean> {
    await ContestService.initContestTable(ctx);
    const store = await DbService.getStore(ctx);
    // 查找该竞赛该频段上是否已有此倍数
    const pred = new relationalStore.RdbPredicates('contest_qso');
    pred.equalTo('contest_type', contestType);
    pred.equalTo('band', band);
    pred.equalTo('multiplier', 1);
    const rs = await store.query(pred, ['exchange_recv']);
    let found = false;
    while (rs.goToNextRow()) {
      const ex = rs.getString(rs.getColumnIndex('exchange_recv'));
      if (ex === multiplierValue) {
        found = true;
        break;
      }
    }
    rs.close();
    return !found; // 未找到 = 首次 = 是倍数
  }

  /** 计算单条 QSO 得分 */
  static calcPoints(rule: ContestRule, callsign: string, mode: string): number {
    if (rule.scoringMode === 'dxcc') {
      const ent = lookupDxcc(callsign);
      if (ent !== null) {
        // 不同大洲 3 分，同大洲 1 分（简化版）
        // 国内通联在 ARRL DX 中不计分
        return 1;
      }
      return 1;
    }
    if (rule.scoringMode === 'prefix') {
      // WAE: 每个通联 1 分
      return 1;
    }
    return 1;
  }

  /** 保存竞赛 QSO */
  static async saveQso(
    ctx: common.UIAbilityContext,
    rule: ContestRule,
    qso: ContestQsoInput
  ): Promise<ContestSaveResult> {
    await ContestService.initContestTable(ctx);
    const callUpper = qso.callsign.toUpperCase();

    // 检查重复
    const isDup = await ContestService.checkDuplicate(ctx, qso.contestType, callUpper, qso.band);

    // 检查倍数
    let isMult = false;
    if (!isDup) {
      isMult = await ContestService.checkMultiplier(ctx, qso.contestType, qso.exchangeRecv, qso.band, rule.multiplierMode);
    }

    // 计算得分
    const points = isDup ? 0 : ContestService.calcPoints(rule, callUpper, qso.mode);

    const store = await DbService.getStore(ctx);
    const bucket: relationalStore.ValuesBucket = {
      'contest_type': qso.contestType,
      'callsign': callUpper,
      'band': qso.band,
      'mode': qso.mode,
      'freq': qso.freq,
      'qso_date': qso.qsoDate,
      'time_on': qso.timeOn,
      'rst_sent': qso.rstSent,
      'rst_recv': qso.rstRecv,
      'exchange_sent': qso.exchangeSent,
      'exchange_recv': qso.exchangeRecv,
      'multiplier': isMult ? 1 : 0,
      'duplicate': isDup ? 1 : 0,
      'points': points,
      'created_at': Date.now()
    };
    const id = await store.insert('contest_qso', bucket);

    return { id: id, duplicate: isDup, multiplier: isMult, points: points };
  }

  /** 加载全部竞赛 QSO */
  /** 列出所有存在记录的竞赛类型（用于日志页筛选） */
  static async listContestTypes(ctx: common.UIAbilityContext): Promise<string[]> {
    await ContestService.initContestTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_qso');
    const rs = await store.query(pred, ['contest_type']);
    const seen: Set<string> = new Set<string>();
    const out: string[] = [];
    while (rs.goToNextRow()) {
      const t = rs.getString(rs.getColumnIndex('contest_type'));
      if (t !== '' && !seen.has(t)) {
        seen.add(t);
        out.push(t);
      }
    }
    rs.close();
    return out;
  }

  /** 竞赛类型显示名 */
  static contestDisplayName(type: string): string {
    const r = ContestService.getRule(type as ContestType);
    return r.name;
  }

  static async loadQsos(ctx: common.UIAbilityContext, contestType: string): Promise<ContestQso[]> {
    await ContestService.initContestTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_qso');
    pred.equalTo('contest_type', contestType);
    pred.orderByDesc('id');
    const rs = await store.query(pred, [
      'id', 'contest_type', 'callsign', 'band', 'mode', 'freq',
      'qso_date', 'time_on', 'rst_sent', 'rst_recv',
      'exchange_sent', 'exchange_recv', 'multiplier', 'duplicate', 'points', 'created_at'
    ]);
    const qsos: ContestQso[] = [];
    while (rs.goToNextRow()) {
      qsos.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        contestType: rs.getString(rs.getColumnIndex('contest_type')),
        callsign: rs.getString(rs.getColumnIndex('callsign')),
        band: rs.getString(rs.getColumnIndex('band')),
        mode: rs.getString(rs.getColumnIndex('mode')),
        freq: rs.getDouble(rs.getColumnIndex('freq')),
        qsoDate: rs.getString(rs.getColumnIndex('qso_date')),
        timeOn: rs.getString(rs.getColumnIndex('time_on')),
        rstSent: rs.getString(rs.getColumnIndex('rst_sent')),
        rstRecv: rs.getString(rs.getColumnIndex('rst_recv')),
        exchangeSent: rs.getString(rs.getColumnIndex('exchange_sent')),
        exchangeRecv: rs.getString(rs.getColumnIndex('exchange_recv')),
        multiplier: rs.getLong(rs.getColumnIndex('multiplier')) === 1,
        duplicate: rs.getLong(rs.getColumnIndex('duplicate')) === 1,
        points: rs.getLong(rs.getColumnIndex('points')),
        createdAt: rs.getLong(rs.getColumnIndex('created_at'))
      });
    }
    rs.close();
    return qsos;
  }

  /** 计算竞赛积分 */
  static async getScore(ctx: common.UIAbilityContext, contestType: string): Promise<ContestScore> {
    const qsos = await ContestService.loadQsos(ctx, contestType);
    let totalQso = qsos.length;
    let validQso = 0;
    let duplicates = 0;
    let multipliers = 0;
    let totalPoints = 0;

    const multSet = new Set<string>();
    for (const q of qsos) {
      if (q.duplicate) {
        duplicates++;
      } else {
        validQso++;
        totalPoints += q.points;
        if (q.multiplier) {
          const key = q.band + ':' + q.exchangeRecv;
          if (!multSet.has(key)) {
            multSet.add(key);
            multipliers++;
          }
        }
      }
    }

    return {
      totalQso,
      validQso,
      duplicates,
      multipliers,
      totalPoints,
      finalScore: totalPoints * multipliers
    };
  }

  /** 删除竞赛 QSO */
  static async deleteQso(ctx: common.UIAbilityContext, id: number): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_qso');
    pred.equalTo('id', id);
    await store.delete(pred);
  }

  /** 清空竞赛记录 */
  static async clearContest(ctx: common.UIAbilityContext, contestType: string): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_qso');
    pred.equalTo('contest_type', contestType);
    await store.delete(pred);
  }

  /** 导出 Cabrillo 格式 */
  // ==================== 竞赛会话（先创建竞赛：类型 + 起止时间） ====================

  /** 初始化竞赛会话表 */
  static async initSessionTable(ctx: common.UIAbilityContext): Promise<void> {
    const store = await DbService.getStore(ctx);
    try {
      await store.executeSql(
        `CREATE TABLE IF NOT EXISTS contest_session (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          contest_type TEXT DEFAULT 'custom',
          name TEXT DEFAULT '',
          start_ms INTEGER DEFAULT 0,
          end_ms INTEGER DEFAULT 0,
          created_at INTEGER DEFAULT 0
        )`
      );
    } catch (_e) {
      // 表已存在
    }
  }

  /** 创建竞赛会话 */
  static async createSession(
    ctx: common.UIAbilityContext,
    contestType: string,
    name: string,
    startMs: number,
    endMs: number
  ): Promise<number> {
    await ContestService.initSessionTable(ctx);
    const store = await DbService.getStore(ctx);
    const bucket: relationalStore.ValuesBucket = {
      'contest_type': contestType,
      'name': name,
      'start_ms': startMs,
      'end_ms': endMs,
      'created_at': Date.now()
    };
    return await store.insert('contest_session', bucket);
  }

  /** 竞赛会话列表（按开始时间倒序） */
  static async listSessions(ctx: common.UIAbilityContext): Promise<ContestSession[]> {
    await ContestService.initSessionTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_session');
    pred.orderByDesc('start_ms');
    const rs = await store.query(pred, ['id', 'contest_type', 'name', 'start_ms', 'end_ms']);
    const out: ContestSession[] = [];
    while (rs.goToNextRow()) {
      out.push({
        id: rs.getLong(rs.getColumnIndex('id')),
        contestType: rs.getString(rs.getColumnIndex('contest_type')),
        name: rs.getString(rs.getColumnIndex('name')),
        startMs: rs.getLong(rs.getColumnIndex('start_ms')),
        endMs: rs.getLong(rs.getColumnIndex('end_ms'))
      });
    }
    rs.close();
    return out;
  }

  /** 删除竞赛会话（不删除已记录的 QSO） */
  static async deleteSession(ctx: common.UIAbilityContext, id: number): Promise<void> {
    await ContestService.initSessionTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('contest_session');
    pred.equalTo('id', id);
    await store.delete(pred);
  }

  // ==================== Cabrillo 导出（RFC 规范 v3） ====================

  /** 判断会话时间窗内的 QSO（qsoDate=YYYYMMDD, timeOn=HHMMSS，本地时间） */
  static filterQsosByWindow(qsos: ContestQso[], startMs: number, endMs: number): ContestQso[] {
    const out: ContestQso[] = [];
    for (const q of qsos) {
      const t = ContestService.qsoLocalMs(q);
      if (t >= startMs && t <= endMs) {
        out.push(q);
      }
    }
    return out;
  }

  /** QSO 本地时间戳（容错解析） */
  static qsoLocalMs(q: ContestQso): number {
    const d = q.qsoDate;
    const t = q.timeOn;
    if (d.length < 8) {
      return 0;
    }
    const y = Number(d.substring(0, 4));
    const mo = Number(d.substring(4, 6));
    const da = Number(d.substring(6, 8));
    const hh = t.length >= 2 ? Number(t.substring(0, 2)) : 0;
    const mi = t.length >= 4 ? Number(t.substring(2, 4)) : 0;
    const ss = t.length >= 6 ? Number(t.substring(4, 6)) : 0;
    return new Date(y, mo - 1, da, hh, mi, ss).getTime();
  }

  /** Cabrillo CONTEST 标识（按模式细分） */
  static cabrilloContestId(contestType: string, qsos: ContestQso[]): string {
    let hasCw = false;
    let hasRty = false;
    let hasDigi = false;
    for (const q of qsos) {
      if (q.mode === 'CW') {
        hasCw = true;
      } else if (q.mode === 'RTTY') {
        hasRty = true;
      } else if (q.mode !== 'SSB' && q.mode !== 'FM') {
        hasDigi = true;
      }
    }
    const sfx = hasRty ? 'RTTY' : hasCw ? 'CW' : 'SSB';
    if (contestType === 'cqww') {
      return 'CQ-WW-' + sfx;
    }
    if (contestType === 'cqvhf') {
      return hasDigi ? 'CQ-VHF-DIGI' : 'CQ-VHF-SSBCW';
    }
    if (contestType === 'iaru') {
      return 'IARU-HF';
    }
    if (contestType === 'arrl10') {
      return 'ARRL-10';
    }
    if (contestType === 'arrlvhf') {
      return 'ARRL-VHF-JUN';
    }
    if (contestType === 'cqwpx') {
      return 'CQ-WPX-' + (hasRty ? 'RTTY' : hasCw ? 'CW' : 'SSB');
    }
    if (contestType === 'arrldx') {
      return 'ARRL-DX-' + (hasCw && !hasRty ? 'CW' : 'SSB');
    }
    if (contestType === 'arrlss') {
      return 'ARRL-SS-' + (hasCw && !hasRty ? 'CW' : 'SSB');
    }
    if (contestType === 'fieldday') {
      return 'ARRL-FIELD-DAY';
    }
    if (contestType === 'waedc') {
      return 'DARC-WAEDC-' + sfx;
    }
    return 'GENERAL';
  }

  /** Cabrillo 模式列 */
  private static cabMode(mode: string): string {
    if (mode === 'CW') {
      return 'CW';
    }
    if (mode === 'SSB') {
      return 'PH';
    }
    if (mode === 'FM') {
      return 'FM';
    }
    if (mode === 'RTTY') {
      return 'RY';
    }
    return 'DG';
  }

  /** 频段→kHz（freq 缺失时兜底） */
  private static bandToKhz(band: string): number {
    const map: Record<string, number> = {
      '160m': 1830, '80m': 3700, '40m': 7100, '30m': 10120, '20m': 14070,
      '17m': 18100, '15m': 21070, '12m': 24915, '10m': 28070, '6m': 50300,
      '2m': 144300
    };
    const v = map[band];
    return v !== undefined ? v : 0;
  }

  /** 生成 Cabrillo v3 文本（UTC 时间、kHz 频率、按时间升序） */
  static buildCabrilloV3(qsos: ContestQso[], contestType: string, info: CabrilloInfo): string {
    // 时间升序
    const sorted = qsos.slice();
    sorted.sort((a: ContestQso, b: ContestQso): number => {
      return ContestService.qsoLocalMs(a) - ContestService.qsoLocalMs(b);
    });

    // 统计（去重不计分）
    let points = 0;
    let mults = 0;
    let hasCw = false;
    let hasSsb = false;
    let hasRty = false;
    let hasDigi = false;
    for (const q of sorted) {
      if (!q.duplicate) {
        points += q.points;
      }
      if (q.multiplier) {
        mults++;
      }
      if (q.mode === 'CW') {
        hasCw = true;
      } else if (q.mode === 'SSB') {
        hasSsb = true;
      } else if (q.mode === 'RTTY') {
        hasRty = true;
      } else {
        hasDigi = true;
      }
    }
    const modeKinds = (hasCw ? 1 : 0) + (hasSsb ? 1 : 0) + (hasRty ? 1 : 0) + (hasDigi ? 1 : 0);
    const catMode = modeKinds > 1 ? 'MIXED' : hasCw ? 'CW' : hasSsb ? 'SSB' : hasRty ? 'RTTY' : 'DIGI';
    const claimed = points * (mults > 0 ? mults : 1);

    let cab = 'START-OF-LOG: 3.0\r\n';
    cab += 'CREATED-BY: HamLink v1.0.3\r\n';
    cab += 'CONTEST: ' + ContestService.cabrilloContestId(contestType, sorted) + '\r\n';
    cab += 'CALLSIGN: ' + info.callsign + '\r\n';
    cab += 'CATEGORY-OPERATOR: ' + info.opCategory + '\r\n';
    cab += 'CATEGORY-ASSISTED: NON-ASSISTED\r\n';
    cab += 'CATEGORY-BAND: ALL\r\n';
    cab += 'CATEGORY-MODE: ' + catMode + '\r\n';
    cab += 'CATEGORY-POWER: ' + info.power + '\r\n';
    cab += 'CATEGORY-STATION: FIXED\r\n';
    cab += 'CATEGORY-TRANSMITTER: ONE\r\n';
    cab += 'CLAIMED-SCORE: ' + claimed.toString() + '\r\n';
    cab += 'OPERATORS: ' + info.operators + '\r\n';
    cab += 'NAME: ' + info.name + '\r\n';
    if (info.address !== '') {
      cab += 'ADDRESS: ' + info.address + '\r\n';
      if (info.city !== '') {
        cab += 'ADDRESS-CITY: ' + info.city + '\r\n';
      }
      if (info.postal !== '') {
        cab += 'ADDRESS-POSTALCODE: ' + info.postal + '\r\n';
      }
    }
    if (info.location !== '') {
      cab += 'LOCATION: ' + info.location.toUpperCase() + '\r\n';
    }
    if (info.email !== '') {
      cab += 'EMAIL: ' + info.email + '\r\n';
    }
    if (info.club !== '') {
      cab += 'CLUB: ' + info.club + '\r\n';
    }
    cab += 'SOAPBOX: ' + info.soapbox + '\r\n';

    for (const q of sorted) {
      // 本地时间 → UTC
      const localMs = ContestService.qsoLocalMs(q);
      const utc = new Date(localMs);
      const yyyy = utc.getUTCFullYear().toString();
      const mo = ContestService.pad4(utc.getUTCMonth() + 1);
      const da = ContestService.pad4(utc.getUTCDate());
      const hh = ContestService.pad4(utc.getUTCHours());
      const mi = ContestService.pad4(utc.getUTCMinutes());
      const dateUtc = yyyy + '-' + mo + '-' + da;
      const timeUtc = hh + mi;
      // 频率 kHz
      let khz = Math.round(q.freq * 1000);
      if (khz <= 0) {
        khz = ContestService.bandToKhz(q.band);
      }
      const ex1 = q.exchangeSent !== '' ? q.exchangeSent : '-';
      const ex2 = q.exchangeRecv !== '' ? q.exchangeRecv : '-';
      cab += 'QSO: ' + khz.toString() + ' ' + ContestService.cabMode(q.mode) + ' ' +
        dateUtc + ' ' + timeUtc + ' ' + info.callsign + ' ' +
        q.rstSent + ' ' + ex1 + ' ' + q.callsign + ' ' + q.rstRecv + ' ' + ex2 + '\r\n';
    }
    cab += 'END-OF-LOG:\r\n';
    return cab;
  }

  private static pad4(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }
}
