/**
 * Ft8MessageParser — FT8 报文解析器
 * 从 FT8 解码文本中提取呼号、网格、信号报告、消息类型
 *
 * FT8 标准报文格式：
 *   CQ BG1ABC OM89          → CQ + 呼号 + 网格
 *   CQ DX BG1ABC OM89       → CQ DX（稀有台）
 *   K1ABC W9XYZ -10         → 呼叫 + 对方呼号 + 信号报告
 *   K1ABC W9XYZ R+05        → 确认信号报告
 *   K1ABC W9XYZ RR73        → 最终确认
 *   K1ABC W9XYZ 73          → 结束
 *   BG1ABC JA1XYZ +05       → 信号交换
 */
import { lookupDxcc } from './DxccDatabase';
import { gridToLatLng, distanceKm, bearingDeg, bearingText, freqToBand } from './GridLocator';

/** 解析结果 */
export interface ParsedFt8 {
  type: string;         // cq / cq_dx / call / report / r_report / rr73 / signoff / free / unknown
  myCall: string;       // 主叫呼号（报文中的第一个呼号）
  dxCall: string;       // 被叫呼号（报文中的第二个呼号，CQ 时为空）
  grid: string;         // 网格（如有）
  report: string;       // 信号报告（如有）
  text: string;         // 原始报文
}

export interface Ft8MsgDistance {
  dist: number;
  bearing: number;
  bearingText: string;
}

/** 验证网格格式：2字母[A-R] + 2数字 + 0-2字母[a-x]（如 OM89, OM89wx, JN58qm） */
function isGrid(s: string): boolean {
  if (s.length < 4 || s.length > 6) return false;
  const c0 = s.charAt(0);
  const c1 = s.charAt(1);
  if (c0 < 'A' || c0 > 'R' || c1 < 'A' || c1 > 'R') return false;
  const c2 = s.charAt(2);
  const c3 = s.charAt(3);
  if (c2 < '0' || c2 > '9' || c3 < '0' || c3 > '9') return false;
  if (s.length >= 5) {
    const c4 = s.charAt(4);
    if (c4 < 'a' || c4 > 'x') return false;
  }
  if (s.length >= 6) {
    const c5 = s.charAt(5);
    if (c5 < 'a' || c5 > 'x') return false;
  }
  return true;
}

/** 验证信号报告格式：R?R?[+-]?数字+（如 +05, -10, R+05, RR73） */
function isReport(s: string): boolean {
  if (s.length === 0) return false;
  let idx = 0;
  // 跳过前缀 R
  if (s.charAt(0) === 'R') {
    idx = 1;
    if (s.charAt(1) === 'R') {
      // RR73 特殊情况
      if (s.substring(1) === 'R73') return true;
      idx = 2;
    }
  }
  // 跳过符号
  if (idx < s.length && (s.charAt(idx) === '+' || s.charAt(idx) === '-')) {
    idx++;
  }
  if (idx >= s.length) return false;
  // 剩余必须全是数字
  for (let i = idx; i < s.length; i++) {
    const c = s.charAt(i);
    if (c < '0' || c > '9') return false;
  }
  return true;
}

/** 验证呼号格式：[0-9]?[A-Z][0-9]?[A-Z]{1,3} */
function isCallsign(s: string): boolean {
  if (s.length < 2 || s.length > 6) return false;
  let idx = 0;
  // 可选前缀数字
  if (s.charAt(0) >= '0' && s.charAt(0) <= '9') {
    idx = 1;
  }
  // 必须有字母
  if (idx >= s.length) return false;
  const c1 = s.charAt(idx);
  if (c1 < 'A' || c1 > 'Z') return false;
  idx++;
  // 可选中间数字
  if (idx < s.length && s.charAt(idx) >= '0' && s.charAt(idx) <= '9') {
    idx++;
  }
  // 后缀 1-3 个字母
  if (idx >= s.length) return false;
  let suffixLen = 0;
  while (idx < s.length) {
    const c = s.charAt(idx);
    if (c < 'A' || c > 'Z') return false;
    suffixLen++;
    idx++;
  }
  return suffixLen >= 1 && suffixLen <= 3;
}

/** 验证 R[+-]数字 格式 */
function isRReport(s: string): boolean {
  if (s.length < 3) return false;
  if (s.charAt(0) !== 'R') return false;
  if (s.charAt(1) !== '+' && s.charAt(1) !== '-') return false;
  for (let i = 2; i < s.length; i++) {
    const c = s.charAt(i);
    if (c < '0' || c > '9') return false;
  }
  return true;
}

/** 验证 [+-]数字 格式 */
function isPlainReport(s: string): boolean {
  if (s.length < 2) return false;
  if (s.charAt(0) !== '+' && s.charAt(0) !== '-') return false;
  for (let i = 1; i < s.length; i++) {
    const c = s.charAt(i);
    if (c < '0' || c > '9') return false;
  }
  return true;
}

export class Ft8MessageParser {

  /** 解析 FT8 报文 */
  static parse(msg: string): ParsedFt8 {
    const text = msg.trim().toUpperCase();
    // 手动按空格分割（替代 split(/\s+/)）
    const tokens: string[] = [];
    let current = '';
    for (let i = 0; i < text.length; i++) {
      const c = text.charAt(i);
      if (c === ' ' || c === '\t') {
        if (current.length > 0) {
          tokens.push(current);
          current = '';
        }
      } else {
        current += c;
      }
    }
    if (current.length > 0) {
      tokens.push(current);
    }

    // CQ DX 呼叫
    if (tokens.length >= 4 && tokens[0] === 'CQ' && tokens[1] === 'DX') {
      const call = tokens[2];
      const grid = tokens[3];
      return {
        type: 'cq_dx',
        myCall: call,
        dxCall: '',
        grid: isGrid(grid) ? grid : '',
        report: '',
        text: msg
      };
    }

    // CQ 呼叫
    if (tokens.length >= 3 && tokens[0] === 'CQ') {
      const call = tokens[1];
      const grid = tokens[2];
      return {
        type: 'cq',
        myCall: call,
        dxCall: '',
        grid: isGrid(grid) ? grid : '',
        report: '',
        text: msg
      };
    }

    // 双方呼号 + 信号报告/确认
    if (tokens.length >= 3 && isCallsign(tokens[0]) && isCallsign(tokens[1])) {
      const myCall = tokens[0];
      const dxCall = tokens[1];
      const rest = tokens.slice(2).join(' ');

      // RR73 — 最终确认
      if (rest === 'RR73') {
        return { type: 'rr73', myCall, dxCall, grid: '', report: 'RR73', text: msg };
      }
      // 73 — 结束
      if (rest === '73') {
        return { type: 'signoff', myCall, dxCall, grid: '', report: '73', text: msg };
      }
      // R+05 / R-10 — 确认信号报告
      if (isRReport(rest)) {
        return { type: 'r_report', myCall, dxCall, grid: '', report: rest, text: msg };
      }
      // +05 / -10 — 信号报告
      if (isPlainReport(rest)) {
        return { type: 'report', myCall, dxCall, grid: '', report: rest, text: msg };
      }
      // 网格交换（第二个 token 可能是网格而非呼号）
      if (isGrid(rest)) {
        return { type: 'call', myCall, dxCall, grid: rest, report: '', text: msg };
      }
      return { type: 'call', myCall, dxCall, grid: '', report: '', text: msg };
    }

    // 单呼号 + 网格
    if (tokens.length === 2 && isCallsign(tokens[0]) && isGrid(tokens[1])) {
      return { type: 'call', myCall: tokens[0], dxCall: '', grid: tokens[1], report: '', text: msg };
    }

    return { type: 'free', myCall: '', dxCall: '', grid: '', report: '', text: msg };
  }

  /** 获取消息类型标签 */
  static typeLabel(type: string): string {
    const map: Record<string, string> = {
      'cq': 'CQ',
      'cq_dx': 'CQ DX',
      'call': '呼叫',
      'report': '信号',
      'r_report': '确认',
      'rr73': '完成',
      'signoff': '结束',
      'free': '自由',
      'unknown': '未知'
    };
    return map[type] || type;
  }

  /** 获取类型颜色 */
  static typeColor(type: string): ResourceColor {
    const map: Record<string, Resource> = {
      'cq': $r('app.color.success'),
      'cq_dx': $r('app.color.danger'),
      'call': $r('app.color.accent'),
      'report': $r('app.color.warning'),
      'r_report': $r('app.color.purple'),
      'rr73': $r('app.color.success'),
      'signoff': $r('app.color.text_secondary'),
      'free': $r('app.color.text_secondary'),
      'unknown': $r('app.color.text_secondary')
    };
    return map[type] || $r('app.color.text_secondary');
  }

  /** 检查报文是否值得存为 QSO（有呼号且有网格或信号报告） */
  static isQsoWorthy(parsed: ParsedFt8): boolean {
    return parsed.myCall !== '' && (parsed.grid !== '' || parsed.report !== '');
  }

  /** 计算距离和方位（需要本台网格） */
  static calcDistance(grid: string, homeGrid: string): Ft8MsgDistance {
    if (grid === '' || grid.length < 4 || homeGrid === '') {
      return { dist: 0, bearing: 0, bearingText: '' };
    }
    const home = gridToLatLng(homeGrid);
    const target = gridToLatLng(grid);
    return {
      dist: distanceKm(home, target),
      bearing: bearingDeg(home, target),
      bearingText: bearingText(bearingDeg(home, target))
    };
  }
}
