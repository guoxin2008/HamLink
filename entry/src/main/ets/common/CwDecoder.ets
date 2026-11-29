/**
 * CW 音频解码引擎（v0.9.0 新增，纯 ArkTS DSP）
 * 输入：麦克风采集的 PCM S16LE 单声道 12000Hz 音频
 * 流程：Goertzel 带通提取侧音能量 → 快攻慢衰包络 → 自适应噪声/峰值阈值（滞回二值化）
 *      → 点划元素定时（自适应单位，支持 5~40 WPM）→ 摩斯字典解码
 * 输出：通过 onText 回调逐字符输出解码文本，getLevel/getWpm 查询电平与速度
 */
import { MORSE_MAP } from './MorseCode';

/** 新增解码文本回调（delta 为本次新增字符） */
export type CwTextCallback = (delta: string) => void;

/** 业余通信扩展符号（prosigns） */
const EXTRA_MORSE: Record<string, string> = {
  '+': '.-.-.',   // AR 结束联络
  '<AS>': '.-...',  // AS 等待
  '<KN>': '-.--.',  // KN 仅回答
  '<SK>': '...-.-', // SK 结束
  '"': '.-..-.',
  '@': '.--.-.',
  '&': '.-...'
};

/** 反向解码表：摩斯序列 -> 字符 */
function buildReverseMap(): Record<string, string> {
  const map: Record<string, string> = {};
  const keys = Object.keys(MORSE_MAP);
  for (const k of keys) {
    map[MORSE_MAP[k]] = k;
  }
  const extraKeys = Object.keys(EXTRA_MORSE);
  for (const k of extraKeys) {
    map[EXTRA_MORSE[k]] = k;
  }
  return map;
}
const MORSE_REVERSE: Record<string, string> = buildReverseMap();

/** 块大小（样本数）：128 样本 @ 12kHz ≈ 10.67ms */
const BLOCK_SIZE = 128;
/** 块时长（毫秒） */
const BLOCK_MS = BLOCK_SIZE / 12000 * 1000;
/** 元素时长历史容量（用于中值估计单位长度） */
const HISTORY_CAP = 8;

export class CwDecoderEngine {
  private goertzelCoeff: number = 0;
  private targetFreq: number = 700;
  /** 跨 buffer 的样本残留 */
  private carry: number[] = [];
  /** 平滑包络 */
  private env: number = 0;
  /** 噪声底估计 */
  private noiseFloor: number = 0;
  /** 峰值包络估计 */
  private peakEnv: number = 0;
  /** 0-100 相对电平 */
  private level: number = 0;
  /** 按键（有音）状态 */
  private keyDown: boolean = false;
  /** 连续有音块数 */
  private onBlocks: number = 0;
  /** 连续静默块数 */
  private offBlocks: number = 0;
  /** 自适应单位长度（块数），初始 ~128ms ≈ 9 WPM */
  private unitBlocks: number = 12;
  /** 元素时长估计历史 */
  private elemHistory: number[] = [];
  /** 当前字符的点划缓冲 */
  private symbolBuf: string = '';
  /** 字符结束是否已触发 */
  private charEmitted: boolean = false;
  /** 词间隔是否已触发 */
  private wordEmitted: boolean = false;
  /** 文本缓冲（回调前暂存） */
  private textBuf: string = '';
  private textCb: CwTextCallback | null = null;

  constructor(targetFreq: number) {
    this.setFreq(targetFreq);
  }

  /** 注册解码文本回调 */
  onText(cb: CwTextCallback): void {
    this.textCb = cb;
  }

  /** 设置目标侧音频率（Hz），运行中可调 */
  setFreq(freq: number): void {
    this.targetFreq = freq;
    const k = Math.round(BLOCK_SIZE * freq / 12000);
    const w = 2 * Math.PI * k / BLOCK_SIZE;
    this.goertzelCoeff = 2 * Math.cos(w);
  }

  getFreq(): number {
    return this.targetFreq;
  }

  /** 相对电平 0-100 */
  getLevel(): number {
    return this.level;
  }

  /** 当前估计速度（WPM） */
  getWpm(): number {
    return Math.round(1200 / (this.unitBlocks * BLOCK_MS));
  }

  /** 是否检测到按键中 */
  isKeyDown(): boolean {
    return this.keyDown;
  }

  /** 喂入 PCM S16LE 音频数据 */
  feed(buf: ArrayBuffer): void {
    const int16 = new Int16Array(buf);
    for (let i = 0; i < int16.length; i++) {
      this.carry.push(int16[i] / 32768);
    }
    while (this.carry.length >= BLOCK_SIZE) {
      const block = new Float32Array(BLOCK_SIZE);
      for (let i = 0; i < BLOCK_SIZE; i++) {
        block[i] = this.carry[i];
      }
      this.carry.splice(0, BLOCK_SIZE);
      this.processBlock(block);
    }
    // 防止异常超长积压
    if (this.carry.length > BLOCK_SIZE * 32) {
      this.carry.splice(0, this.carry.length - BLOCK_SIZE);
    }
  }

  /** 处理一个块（约 10.67ms） */
  private processBlock(block: Float32Array): void {
    const p = this.goertzelPower(block);
    // 快攻慢衰包络
    this.env = Math.max(p, this.env * 0.9);
    // 噪声底：快速下移 / 缓慢上移
    if (this.env < this.noiseFloor) {
      this.noiseFloor = this.noiseFloor * 0.7 + this.env * 0.3;
    } else {
      this.noiseFloor += (this.env - this.noiseFloor) * 0.0005;
    }
    // 峰值：即时上冲 / 缓慢衰减
    if (this.env > this.peakEnv) {
      this.peakEnv = this.env;
    } else {
      this.peakEnv += (this.env - this.peakEnv) * 0.005;
    }
    const snr = this.peakEnv - this.noiseFloor;
    if (snr <= 0) {
      return;
    }
    const onTh = this.noiseFloor + snr * 0.55;
    const offTh = this.noiseFloor + snr * 0.30;
    this.level = Math.round(Math.max(0, Math.min(100, (this.env - this.noiseFloor) / snr * 100)));

    if (!this.keyDown) {
      this.offBlocks++;
      if (this.env > onTh) {
        // 开始按键
        this.keyDown = true;
        this.onBlocks = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
      } else {
        // 静默中：实时检测字符结束（> 2.2 单位）与词间隔（> 6.5 单位）
        if (!this.charEmitted && this.symbolBuf !== '' && this.offBlocks >= this.unitBlocks * 2.2) {
          this.emitChar();
          this.charEmitted = true;
        }
        if (!this.wordEmitted && this.offBlocks >= this.unitBlocks * 6.5) {
          this.pushText(' ');
          this.wordEmitted = true;
        }
        if (this.offBlocks > 100000) {
          this.offBlocks = 100000;
        }
      }
    } else {
      this.onBlocks++;
      if (this.env < offTh) {
        // 结束按键：结算元素时长
        this.keyDown = false;
        this.offBlocks = 1;
        this.charEmitted = false;
        this.wordEmitted = false;
        this.recordElement(this.onBlocks);
      }
    }
  }

  /** Goertzel 单块功率 */
  private goertzelPower(block: Float32Array): number {
    let s1 = 0;
    let s2 = 0;
    for (let i = 0; i < block.length; i++) {
      const s0 = block[i] + this.goertzelCoeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return s1 * s1 + s2 * s2 - this.goertzelCoeff * s1 * s2;
  }

  /** 记录一个点/划元素并自适应单位长度 */
  private recordElement(dur: number): void {
    // 过滤毛刺
    if (dur < Math.max(2, this.unitBlocks * 0.3)) {
      return;
    }
    const isDit = dur < this.unitBlocks * 2;
    this.symbolBuf += isDit ? '.' : '-';
    const estUnit = isDit ? dur : dur / 3;
    this.elemHistory.push(estUnit);
    if (this.elemHistory.length > HISTORY_CAP) {
      this.elemHistory.shift();
    }
    // 中值估计单位长度
    const sorted = this.elemHistory.slice().sort((a: number, b: number): number => a - b);
    const mid = Math.floor(sorted.length / 2);
    let unit: number;
    if (sorted.length % 2 === 0) {
      unit = (sorted[mid - 1] + sorted[mid]) / 2;
    } else {
      unit = sorted[mid];
    }
    this.unitBlocks = Math.max(2, Math.min(35, unit));
  }

  /** 解码当前字符缓冲 */
  private emitChar(): void {
    const code = this.symbolBuf;
    this.symbolBuf = '';
    if (code === '') {
      return;
    }
    const ch = MORSE_REVERSE[code];
    if (ch !== undefined) {
      this.pushText(ch);
    } else {
      this.pushText('<' + code + '>');
    }
  }

  /** 输出文本到回调 */
  private pushText(delta: string): void {
    this.textBuf += delta;
    if (this.textBuf.length > 400) {
      this.textBuf = this.textBuf.slice(this.textBuf.length - 200);
    }
    if (this.textCb !== null) {
      this.textCb(delta);
    }
  }
}
