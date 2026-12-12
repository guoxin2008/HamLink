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
export type ContestType = 'cqww' | 'arrldx' | 'waedc' | 'fieldday' | 'custom';

/** 竞赛规则 */
export interface ContestRule {
  type: ContestType;
  name: string;
  exchangeType: string;   // 'cqzone' | 'ituzone' | 'serial' | 'state' | 'age'
  scoringMode: string;    // 'dxcc' | 'state' | 'prefix'
  multiplierMode: string; // 'dxcc' | 'cqzone' | 'ituzone' | 'state' | 'prefix'
  bands: string[];
  modes: string[];
  maxPower: number;       // 0 = 无限制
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
  maxPower: 0
};
const RULE_ARRLDX: ContestRule = {
  type: 'arrldx',
  name: 'ARRL DX Contest',
  exchangeType: 'state',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB'],
  maxPower: 0
};
const RULE_WAEDC: ContestRule = {
  type: 'waedc',
  name: 'Worked All Europe DX Contest',
  exchangeType: 'serial',
  scoringMode: 'prefix',
  multiplierMode: 'prefix',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m'],
  modes: ['CW', 'SSB', 'RTTY'],
  maxPower: 0
};
const RULE_FIELDDAY: ContestRule = {
  type: 'fieldday',
  name: 'ARRL Field Day',
  exchangeType: 'state',
  scoringMode: 'dxcc',
  multiplierMode: 'state',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'],
  modes: ['CW', 'SSB', 'FM', 'DIGI'],
  maxPower: 100
};
const RULE_CUSTOM: ContestRule = {
  type: 'custom',
  name: '自定义竞赛',
  exchangeType: 'serial',
  scoringMode: 'dxcc',
  multiplierMode: 'dxcc',
  bands: ['160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'],
  modes: ['CW', 'SSB', 'FT8', 'FM', 'DIGI'],
  maxPower: 0
};

const RULES: Map<string, ContestRule> = new Map<string, ContestRule>();
RULES.set('cqww', RULE_CQWW);
RULES.set('arrldx', RULE_ARRLDX);
RULES.set('waedc', RULE_WAEDC);
RULES.set('fieldday', RULE_FIELDDAY);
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
    return [RULE_CQWW, RULE_ARRLDX, RULE_WAEDC, RULE_FIELDDAY, RULE_CUSTOM];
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
  static async exportCabrillo(ctx: common.UIAbilityContext, contestType: string, myCall: string): Promise<string> {
    const rule = ContestService.getRule(contestType as ContestType);
    const qsos = await ContestService.loadQsos(ctx, contestType);
    const score = await ContestService.getScore(ctx, contestType);

    let cab = 'START-OF-LOG: 3.0\r\n';
    cab += 'CALLSIGN: ' + myCall + '\r\n';
    cab += 'CONTEST: ' + contestType + '\r\n';
    cab += 'CATEGORY-BAND: ALL\r\n';
    cab += 'CATEGORY-MODE: MIXED\r\n';
    cab += 'CLAIMED-SCORE: ' + score.finalScore.toString() + '\r\n';
    cab += 'OPERATORS: ' + myCall + '\r\n';
    cab += 'CREATED-BY: HamLink v0.4.7\r\n';
    cab += '\r\n';

    for (const q of qsos) {
      // QSO: freq mode date time mycall sent exchange call recv exchange
      let dateFmt = q.qsoDate;
      if (dateFmt.length === 8) {
        dateFmt = dateFmt.substring(0, 4) + '-' + dateFmt.substring(4, 6) + '-' + dateFmt.substring(6, 8);
      }
      let timeFmt = q.timeOn;
      if (timeFmt.length === 6) {
        timeFmt = timeFmt.substring(0, 2) + timeFmt.substring(2, 4);
      }
      const freqStr = q.freq.toFixed(3);
      const modeStr = q.mode === 'SSB' ? 'PH' : q.mode === 'CW' ? 'CW' : 'DG';
      const freqPad = '           '.substring(0, 11 - freqStr.length) + freqStr;
      const myCallPad = (myCall + '             ').substring(0, 13);
      const sentPad = (q.rstSent + ' ' + q.exchangeSent + '             ').substring(0, 13);
      const callPad = (q.callsign + '             ').substring(0, 13);
      const recvPad = (q.rstRecv + ' ' + q.exchangeRecv + '             ').substring(0, 13);
      cab += 'QSO: ' + freqPad + ' ' + modeStr + ' ' + dateFmt + ' ' + timeFmt + ' ';
      cab += myCallPad + ' ' + sentPad + ' ';
      cab += callPad + ' ' + recvPad;
      cab += '\r\n';
    }

    cab += 'END-OF-LOG:\r\n';
    return cab;
  }
}
