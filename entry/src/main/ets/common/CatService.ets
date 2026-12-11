/**
 * CatService — Icom CI-V 控制协议引擎（WLAN 专用）
 *
 * 仅保留 ICOM 电台通过网络（RS-BA1 / WLAN）控制所需的 CI-V 编码与解析。
 *   FE FE <addr> E0 <cmd> <data> FD
 *
 * 关键指令：
 *   0x25 0x00 + 5 字节 BCD  : 设置主 VFO 频率
 *   0x25 0x00               : 读取主 VFO 频率
 *   0x06 <mode> <filter>    : 设置模式
 *   0x26 0x00               : 读取模式（返回 subcmd/mode/data/filter）
 *   0x1C 0x00 <0|1>         : PTT 关/开
 *   0x1A 0x06 <0|1> <filt>  : 数据模式关/开
 *   0x14 0x0A               : 读取发射功率
 *   0x15 0x02               : 读取 S 表
 *   0x15 0x12               : 读取 SWR
 */

/** 电台模式（Icom CI-V 模式码） */
export enum RadioMode {
  LSB = 'LSB',
  USB = 'USB',
  AM = 'AM',
  CW = 'CW',
  RTTY = 'RTTY',
  FM = 'FM',
  WFM = 'WFM',
  CW_R = 'CW-R',
  RTTY_R = 'RTTY-R',
  DV = 'DV',
}

/** 电台配置 */
export interface RadioConfig {
  model: string;
  civAddress: number;     // Icom CI-V 地址（IC-705 默认 0xA4）
}

/** 电台状态 */
export interface RadioState {
  frequency: number;      // Hz
  mode: RadioMode;
  ptt: boolean;           // 是否正在发射
  power: number;          // 发射功率百分比 0-100
  sMeter: number;         // S 值 0-18
  swr: number;            // SWR
  connected: boolean;
}

/** CI-V 命令编码结果 */
export interface CatCommand {
  data: Uint8Array;       // 要发送的原始字节
  expectReply: boolean;   // 是否需要等待回复
  replyTimeout: number;   // 回复超时 ms
}

/** 左侧补零到指定长度 */
function padZeroLeft(str: string, len: number): string {
  if (str.length >= len) {
    return str;
  }
  let result = str;
  while (result.length < len) {
    result = '0' + result;
  }
  return result;
}

/** 10 的幂（避免 Math.pow 的浮点误差） */
function pow10(n: number): number {
  let v = 1;
  for (let i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

export class CatService {
  private static instance: CatService | null = null;
  private config: RadioConfig = {
    model: 'IC-705',
    civAddress: 0xA4
  };

  static getInstance(): CatService {
    if (CatService.instance === null) {
      CatService.instance = new CatService();
    }
    return CatService.instance;
  }

  setConfig(config: RadioConfig): void {
    this.config = config;
  }

  getConfig(): RadioConfig {
    return this.config;
  }

  setCivAddress(addr: number): void {
    this.config.civAddress = addr;
  }

  // ==================== 频率控制 ====================

  /** 编码「设置频率」命令（0x25 0x00 + BCD） */
  encodeSetFrequency(freqHz: number): CatCommand {
    const bcd = this.encodeFreqBcd(freqHz);
    const payload: number[] = [0x25, 0x00];
    for (let i = 0; i < bcd.length; i++) {
      payload.push(bcd[i]);
    }
    return this.command(payload, false);
  }

  encodeGetFrequency(): CatCommand {
    return this.command([0x25, 0x00], true);
  }

  // ==================== 模式控制 ====================

  encodeSetMode(mode: RadioMode): CatCommand {
    return this.command([0x06, this.modeCode(mode), 0x01], false);
  }

  encodeGetMode(): CatCommand {
    return this.command([0x26, 0x00], true);
  }

  /** 数据模式（FT8 建议 USB-DATA） */
  encodeSetDataMode(enable: boolean): CatCommand {
    return this.command([0x1A, 0x06, enable ? 0x01 : 0x00, enable ? 0x01 : 0x00], false);
  }

  // ==================== PTT 控制 ====================

  encodePttOn(): CatCommand {
    return this.command([0x1C, 0x00, 0x01], false);
  }

  encodePttOff(): CatCommand {
    return this.command([0x1C, 0x00, 0x00], false);
  }

  encodeGetPtt(): CatCommand {
    return this.command([0x1C, 0x00], true);
  }

  // ==================== 状态读取 ====================

  encodeGetPower(): CatCommand {
    return this.command([0x14, 0x0A], true);
  }

  encodeGetSMeter(): CatCommand {
    return this.command([0x15, 0x02], true);
  }

  encodeGetSwr(): CatCommand {
    return this.command([0x15, 0x12], true);
  }

  // ==================== 解析回复 ====================

  /** 从 CI-V 回复中解析频率（0x25 / 0x03） */
  parseFrequency(reply: Uint8Array): number {
    const start = this.findFrameStart(reply);
    if (start < 0) {
      return 0;
    }
    const cmd = reply[start + 4];
    let dataStart = start + 5;
    if (cmd === 0x25) {
      dataStart = start + 6; // 跳过 subcmd
    }
    if (dataStart + 5 > reply.length) {
      return 0;
    }
    let freq = 0;
    for (let i = 0; i < 5; i++) {
      const b = reply[dataStart + i];
      freq += (b & 0x0F) * pow10(i * 2);
      freq += ((b >> 4) & 0x0F) * pow10(i * 2 + 1);
    }
    return freq;
  }

  /** 从 CI-V 回复中解析模式（0x26 / 0x04 / 0x06） */
  parseMode(reply: Uint8Array): RadioMode {
    const start = this.findFrameStart(reply);
    if (start < 0) {
      return RadioMode.USB;
    }
    const cmd = reply[start + 4];
    let code = 0x01;
    if (cmd === 0x26 && start + 6 < reply.length) {
      code = reply[start + 6];
    } else if ((cmd === 0x04 || cmd === 0x06) && start + 5 < reply.length) {
      code = reply[start + 5];
    }
    return this.modeFromCode(code);
  }

  /** 解析 PTT 状态（0x1C 0x00 <v>） */
  parsePtt(reply: Uint8Array): boolean {
    const start = this.findFrameStart(reply);
    if (start < 0 || start + 6 >= reply.length) {
      return false;
    }
    if (reply[start + 4] !== 0x1C || reply[start + 5] !== 0x00) {
      return false;
    }
    return reply[start + 6] === 0x01;
  }

  /** 解析发射功率百分比（0x14 0x0A） */
  parsePower(reply: Uint8Array): number {
    const start = this.findFrameStart(reply);
    if (start < 0 || start + 8 > reply.length) {
      return 0;
    }
    if (reply[start + 4] !== 0x14 || reply[start + 5] !== 0x0A) {
      return 0;
    }
    const raw = (reply[start + 6] << 8) | reply[start + 7];
    return Math.round(raw / 0x0255 * 100);
  }

  /** 解析 S 表（0x15 0x02） */
  parseSMeter(reply: Uint8Array): number {
    const start = this.findFrameStart(reply);
    if (start < 0 || start + 8 > reply.length) {
      return 0;
    }
    if (reply[start + 4] !== 0x15 || reply[start + 5] !== 0x02) {
      return 0;
    }
    const raw = (reply[start + 6] << 8) | reply[start + 7];
    return Math.round(raw / 0x0241 * 18);
  }

  /** 解析 SWR（0x15 0x12） */
  parseSwr(reply: Uint8Array): number {
    const start = this.findFrameStart(reply);
    if (start < 0 || start + 8 > reply.length) {
      return 0;
    }
    if (reply[start + 4] !== 0x15 || reply[start + 5] !== 0x12) {
      return 0;
    }
    const raw = (reply[start + 6] << 8) | reply[start + 7];
    return Math.round((raw / 0x0120 * 2 + 1) * 10) / 10;
  }

  // ==================== 内部工具 ====================

  private command(payload: number[], expectReply: boolean): CatCommand {
    const frame: number[] = [0xFE, 0xFE, this.config.civAddress, 0xE0];
    for (let i = 0; i < payload.length; i++) {
      frame.push(payload[i]);
    }
    frame.push(0xFD);
    return {
      data: new Uint8Array(frame),
      expectReply: expectReply,
      replyTimeout: 800
    };
  }

  private findFrameStart(reply: Uint8Array): number {
    for (let i = 0; i < reply.length - 4; i++) {
      if (reply[i] === 0xFE && reply[i + 1] === 0xFE) {
        return i;
      }
    }
    return -1;
  }

  /** 频率转 5 字节 BCD（低位在前） */
  private encodeFreqBcd(freqHz: number): number[] {
    const freqStr = padZeroLeft(Math.round(freqHz).toString(), 10);
    const bcd: number[] = [];
    for (let i = freqStr.length - 2; i >= 0; i -= 2) {
      const hi = parseInt(freqStr.charAt(i), 10);
      const lo = parseInt(freqStr.charAt(i + 1), 10);
      bcd.push((hi << 4) | lo);
    }
    return bcd;
  }

  private modeCode(mode: RadioMode): number {
    const map: Record<string, number> = {
      'LSB': 0x00, 'USB': 0x01, 'AM': 0x02, 'CW': 0x03, 'RTTY': 0x04,
      'FM': 0x05, 'WFM': 0x06, 'CW-R': 0x07, 'RTTY-R': 0x08, 'DV': 0x17
    };
    const v = map[mode];
    return v !== undefined ? v : 0x01;
  }

  private modeFromCode(code: number): RadioMode {
    const map: Record<number, RadioMode> = {
      0x00: RadioMode.LSB, 0x01: RadioMode.USB, 0x02: RadioMode.AM,
      0x03: RadioMode.CW, 0x04: RadioMode.RTTY, 0x05: RadioMode.FM,
      0x06: RadioMode.WFM, 0x07: RadioMode.CW_R, 0x08: RadioMode.RTTY_R,
      0x17: RadioMode.DV
    };
    const v = map[code];
    return v !== undefined ? v : RadioMode.USB;
  }

  // ==================== 机型预设 ====================

  /** 支持 WLAN（RS-BA1）的 Icom 机型 */
  static readonly PRESETS: Record<string, RadioConfig> = {
    'IC-705': { model: 'IC-705', civAddress: 0xA4 },
    'IC-9700': { model: 'IC-9700', civAddress: 0xA2 },
    'IC-7610': { model: 'IC-7610', civAddress: 0x98 },
    'IC-905': { model: 'IC-905', civAddress: 0xAC },
    'IC-7300MK2': { model: 'IC-7300MK2', civAddress: 0x94 },
  };

  static modelNames(): string[] {
    return Object.keys(CatService.PRESETS);
  }

  static preset(model: string): RadioConfig {
    const v = CatService.PRESETS[model];
    return v !== undefined ? v : CatService.PRESETS['IC-705'];
  }
}
