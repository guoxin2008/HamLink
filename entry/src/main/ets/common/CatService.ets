/**
 * CatService — CAT 控制协议引擎
 * 支持 Icom CI-V（二进制）、Yaesu（文本）、Kenwood（文本）三种主流协议
 *
 * 各品牌关键指令：
 *   Icom CI-V:  FE FE <addr> E0 <cmd> <data> FD
 *     - 05 <data>: 设置频率（5 字节 BCD，小端）
 *     - 06 <data>: 设置模式（1 字节模式码 + 1 字节滤波器）
 *     - 1C 00 01: PTT 开 / 1C 00 00: PTT 关
 *   Yaesu: 文本指令
 *     - FA<freq>;: 设置频率（9 位 Hz）
 *     - MD<mode>;: 设置模式
 *     - TX1;: PTT 开 / TX0;: PTT 关
 *   Kenwood: 文本指令（同 Yaesu 但频率 11 位）
 *     - FA<freq>;: 设置频率（11 位 Hz）
 *     - MD<mode>;: 设置模式
 *     - TX1;: PTT 开 / TX0;: PTT 关
 */

/** 电台品牌 */
export enum RadioBrand {
  ICOM = 'icom',
  YAESU = 'yaesu',
  KENWOOD = 'kenwood',
  ELECRAFT = 'elecraft',  // 兼容 Kenwood 协议
  XIEGU = 'xiegu',        // 兼容 Yaesu 协议
}

/** 电台模式 */
export enum RadioMode {
  LSB = 'LSB',
  USB = 'USB',
  CW = 'CW',
  FM = 'FM',
  AM = 'AM',
  RTTY = 'RTTY',
  DIGI = 'DIGI',
  PSK = 'PSK',
}

/** 电台配置 */
export interface RadioConfig {
  brand: RadioBrand;
  model: string;
  civAddress: number;     // Icom CI-V 地址（默认 0x94）
  baudRate: number;       // 串口波特率
}

/** 电台状态 */
export interface RadioState {
  frequency: number;      // Hz
  mode: RadioMode;
  ptt: boolean;           // 是否正在发射
  power: number;          // 功率 W（如支持读取）
  connected: boolean;
}

/** CAT 命令编码结果 */
export interface CatCommand {
  data: Uint8Array;       // 要发送的原始字节
  expectReply: boolean;   // 是否需要等待回复
  replyTimeout: number;   // 回复超时 ms
}

/** 左侧补零到指定长度 */
function padZeroLeft(str: string, len: number): string {
  if (str.length >= len) return str;
  let result = str;
  while (result.length < len) {
    result = '0' + result;
  }
  return result;
}

export class CatService {
  private static instance: CatService | null = null;
  private config: RadioConfig = {
    brand: RadioBrand.ICOM,
    model: 'IC-7300',
    civAddress: 0x94,
    baudRate: 19200
  };

  static getInstance(): CatService {
    if (CatService.instance === null) {
      CatService.instance = new CatService();
    }
    return CatService.instance;
  }

  /** 设置电台配置 */
  setConfig(config: RadioConfig): void {
    this.config = config;
  }

  getConfig(): RadioConfig {
    return this.config;
  }

  // ==================== 频率控制 ====================

  /** 编码「设置频率」命令 */
  encodeSetFrequency(freqHz: number): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomSetFreq(freqHz);
      case RadioBrand.YAESU:
      case RadioBrand.XIEGU:
        return this.yaesuSetFreq(freqHz, 9);
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
        return this.yaesuSetFreq(freqHz, 11);
      default:
        return this.yaesuSetFreq(freqHz, 11);
    }
  }

  /** 编码「读取频率」命令 */
  encodeGetFrequency(): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomCommand([0x03]);
      case RadioBrand.YAESU:
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
      case RadioBrand.XIEGU:
        return this.textCommand('FA;');
      default:
        return this.textCommand('FA;');
    }
  }

  // ==================== 模式控制 ====================

  /** 编码「设置模式」命令 */
  encodeSetMode(mode: RadioMode): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomSetMode(mode);
      case RadioBrand.YAESU:
      case RadioBrand.XIEGU:
        return this.textCommand('MD' + this.yaesuModeCode(mode) + ';');
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
        return this.textCommand('MD' + this.kenwoodModeCode(mode) + ';');
      default:
        return this.textCommand('MD' + this.kenwoodModeCode(mode) + ';');
    }
  }

  /** 编码「读取模式」命令 */
  encodeGetMode(): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomCommand([0x04]);
      case RadioBrand.YAESU:
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
      case RadioBrand.XIEGU:
        return this.textCommand('MD;');
      default:
        return this.textCommand('MD;');
    }
  }

  // ==================== PTT 控制 ====================

  /** 编码「PTT 开」命令 */
  encodePttOn(): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomCommand([0x1C, 0x00, 0x01]);
      case RadioBrand.YAESU:
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
      case RadioBrand.XIEGU:
        return this.textCommand('TX1;');
      default:
        return this.textCommand('TX1;');
    }
  }

  /** 编码「PTT 关」命令 */
  encodePttOff(): CatCommand {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomCommand([0x1C, 0x00, 0x00]);
      case RadioBrand.YAESU:
      case RadioBrand.KENWOOD:
      case RadioBrand.ELECRAFT:
      case RadioBrand.XIEGU:
        return this.textCommand('TX0;');
      default:
        return this.textCommand('TX0;');
    }
  }

  // ==================== 解析回复 ====================

  /** 从回复中解析频率 */
  parseFrequency(reply: Uint8Array): number {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomParseFreq(reply);
      default:
        return this.textParseFreq(reply);
    }
  }

  /** 从回复中解析模式 */
  parseMode(reply: Uint8Array): RadioMode {
    switch (this.config.brand) {
      case RadioBrand.ICOM:
        return this.icomParseMode(reply);
      default:
        return this.textParseMode(reply);
    }
  }

  // ==================== Icom CI-V 实现 ====================

  /** Icom: 构建完整 CI-V 帧 */
  private icomCommand(payload: number[]): CatCommand {
    const addr = this.config.civAddress;
    const frame: number[] = [0xFE, 0xFE, addr, 0xE0];
    for (const p of payload) {
      frame.push(p);
    }
    frame.push(0xFD);
    return {
      data: new Uint8Array(frame),
      expectReply: true,
      replyTimeout: 500
    };
  }

  /** Icom: 设置频率（BCD 编码，5 字节小端） */
  private icomSetFreq(freqHz: number): CatCommand {
    // 频率转 10 位 BCD（每位 4 bit，共 5 字节）
    // 例如 14.074000 MHz = 14074000 → "0001407400" → BCD 小端
    const freqStr = padZeroLeft(freqHz.toString(), 10);
    const bcd: number[] = [];
    // 每 2 位组成 1 字节，小端序（低位在前）
    for (let i = freqStr.length - 2; i >= 0; i -= 2) {
      const hi = parseInt(freqStr.charAt(i), 10);
      const lo = parseInt(freqStr.charAt(i + 1), 10);
      bcd.push((hi << 4) | lo);
    }
    // 命令 0x05 + 5 字节 BCD
    const payload: number[] = [0x05];
    for (const b of bcd) {
      payload.push(b);
    }
    return this.icomCommand(payload);
  }

  /** Icom: 设置模式 */
  private icomSetMode(mode: RadioMode): CatCommand {
    const modeCode = this.icomModeCode(mode);
    // 命令 0x06 + 模式码 + 滤波器（0 = 默认）
    return this.icomCommand([0x06, modeCode, 0x01]);
  }

  /** Icom: 从回复解析频率 */
  private icomParseFreq(reply: Uint8Array): number {
    // 找 payload（跳过 FE FE addr E0，到 FD 之前）
    let start = -1;
    for (let i = 0; i < reply.length - 1; i++) {
      if (reply[i] === 0xFE && reply[i + 1] === 0xFE) {
        start = i + 4; // 跳过 FE FE addr E0
        break;
      }
    }
    if (start < 0 || start + 6 > reply.length) return 0;
    // 跳过命令字节（0x03），读 5 字节 BCD
    let freq = 0;
    for (let i = start + 1; i < start + 6 && i < reply.length; i++) {
      const hi = (reply[i] >> 4) & 0x0F;
      const lo = reply[i] & 0x0F;
      freq = freq * 100 + hi * 10 + lo;
    }
    return freq;
  }

  /** Icom: 从回复解析模式 */
  private icomParseMode(reply: Uint8Array): RadioMode {
    let start = -1;
    for (let i = 0; i < reply.length - 1; i++) {
      if (reply[i] === 0xFE && reply[i + 1] === 0xFE) {
        start = i + 4;
        break;
      }
    }
    if (start < 0 || start + 2 > reply.length) return RadioMode.USB;
    const modeCode = reply[start + 1];
    return this.icomModeFromCode(modeCode);
  }

  /** Icom 模式码映射 */
  private icomModeCode(mode: RadioMode): number {
    const map: Record<string, number> = {
      'LSB': 0x01, 'USB': 0x02, 'CW': 0x03, 'RTTY': 0x04,
      'FM': 0x05, 'AM': 0x06, 'PSK': 0x08, 'DIGI': 0x89
    };
    const v = map[mode];
    return v !== undefined ? v : 0x02;
  }

  private icomModeFromCode(code: number): RadioMode {
    const map: Record<number, RadioMode> = {
      0x01: RadioMode.LSB, 0x02: RadioMode.USB, 0x03: RadioMode.CW,
      0x04: RadioMode.RTTY, 0x05: RadioMode.FM, 0x06: RadioMode.AM,
      0x08: RadioMode.PSK, 0x89: RadioMode.DIGI
    };
    const v = map[code];
    return v !== undefined ? v : RadioMode.USB;
  }

  // ==================== Yaesu/Kenwood 文本协议 ====================

  /** 文本命令编码 */
  private textCommand(cmd: string): CatCommand {
    const bytes = new Uint8Array(cmd.length);
    for (let i = 0; i < cmd.length; i++) {
      bytes[i] = cmd.charCodeAt(i);
    }
    return {
      data: bytes,
      expectReply: true,
      replyTimeout: 500
    };
  }

  /** Yaesu/Kenwood: 设置频率 */
  private yaesuSetFreq(freqHz: number, digits: number): CatCommand {
    const freqStr = padZeroLeft(freqHz.toString(), digits);
    return this.textCommand('FA' + freqStr + ';');
  }

  /** Yaesu 模式码 */
  private yaesuModeCode(mode: RadioMode): string {
    const map: Record<string, string> = {
      'LSB': '1', 'USB': '2', 'CW': '3', 'FM': '4',
      'AM': '5', 'RTTY': '6', 'DIGI': '7', 'PSK': '8'
    };
    const v = map[mode];
    return v !== undefined ? v : '2';
  }

  /** Kenwood 模式码 */
  private kenwoodModeCode(mode: RadioMode): string {
    const map: Record<string, string> = {
      'LSB': '1', 'USB': '2', 'CW': '3', 'FM': '4',
      'AM': '5', 'RTTY': '6', 'DIGI': '7', 'PSK': '8'
    };
    const v = map[mode];
    return v !== undefined ? v : '2';
  }

  /** 从文本回复解析频率 */
  private textParseFreq(reply: Uint8Array): number {
    let text = '';
    for (let i = 0; i < reply.length; i++) {
      text += String.fromCharCode(reply[i]);
    }
    // FA00140740000; 格式 — 手动提取 FA 和 ; 之间的数字
    const faIdx = text.indexOf('FA');
    if (faIdx >= 0) {
      const semiIdx = text.indexOf(';', faIdx + 2);
      if (semiIdx > faIdx + 2) {
        const numStr = text.substring(faIdx + 2, semiIdx);
        const freq = parseInt(numStr, 10);
        if (!isNaN(freq)) {
          return freq;
        }
      }
    }
    return 0;
  }

  /** 从文本回复解析模式 */
  private textParseMode(reply: Uint8Array): RadioMode {
    let text = '';
    for (let i = 0; i < reply.length; i++) {
      text += String.fromCharCode(reply[i]);
    }
    // MD2; 格式 — 手动提取 MD 和 ; 之间的数字
    const mdIdx = text.indexOf('MD');
    if (mdIdx >= 0) {
      const semiIdx = text.indexOf(';', mdIdx + 2);
      if (semiIdx > mdIdx + 2) {
        const code = text.substring(mdIdx + 2, semiIdx);
        const map: Record<string, RadioMode> = {
          '1': RadioMode.LSB, '2': RadioMode.USB, '3': RadioMode.CW,
          '4': RadioMode.FM, '5': RadioMode.AM, '6': RadioMode.RTTY,
          '7': RadioMode.DIGI, '8': RadioMode.PSK
        };
        const v = map[code];
        return v !== undefined ? v : RadioMode.USB;
      }
    }
    return RadioMode.USB;
  }

  // ==================== 预设电台配置 ====================

  /** 常见电台预设 */
  static readonly PRESETS: Record<string, RadioConfig> = {
    'IC-7300': { brand: RadioBrand.ICOM, model: 'IC-7300', civAddress: 0x94, baudRate: 115200 },
    'IC-705': { brand: RadioBrand.ICOM, model: 'IC-705', civAddress: 0xA4, baudRate: 115200 },
    'IC-7610': { brand: RadioBrand.ICOM, model: 'IC-7610', civAddress: 0xA4, baudRate: 115200 },
    'IC-9700': { brand: RadioBrand.ICOM, model: 'IC-9700', civAddress: 0x88, baudRate: 115200 },
    'FT-817': { brand: RadioBrand.YAESU, model: 'FT-817', civAddress: 0x00, baudRate: 38400 },
    'FT-857': { brand: RadioBrand.YAESU, model: 'FT-857', civAddress: 0x00, baudRate: 38400 },
    'FT-991A': { brand: RadioBrand.YAESU, model: 'FT-991A', civAddress: 0x00, baudRate: 38400 },
    'FTDX-10': { brand: RadioBrand.YAESU, model: 'FTDX-10', civAddress: 0x00, baudRate: 38400 },
    'TS-590': { brand: RadioBrand.KENWOOD, model: 'TS-590', civAddress: 0x00, baudRate: 57600 },
    'TS-890': { brand: RadioBrand.KENWOOD, model: 'TS-890', civAddress: 0x00, baudRate: 57600 },
    'KX2': { brand: RadioBrand.ELECRAFT, model: 'KX2', civAddress: 0x00, baudRate: 38400 },
    'KX3': { brand: RadioBrand.ELECRAFT, model: 'KX3', civAddress: 0x00, baudRate: 38400 },
    'K3': { brand: RadioBrand.ELECRAFT, model: 'K3', civAddress: 0x00, baudRate: 38400 },
    'X6100': { brand: RadioBrand.XIEGU, model: 'X6100', civAddress: 0x00, baudRate: 38400 },
    'G90': { brand: RadioBrand.XIEGU, model: 'G90', civAddress: 0x00, baudRate: 19200 },
  };

  /** 获取品牌标签 */
  static brandLabel(brand: RadioBrand): string {
    const map: Record<string, string> = {
      'icom': 'Icom',
      'yaesu': 'Yaesu',
      'kenwood': 'Kenwood',
      'elecraft': 'Elecraft',
      'xiegu': 'Xiegu',
    };
    const v = map[brand];
    return v !== undefined ? v : brand;
  }
}
