// SpectrumAnalyzer.ets - SSTV 频谱分析器
// 频谱图 + 实时 VIS 码解码
// 参照 Radar.ets 的 Canvas 正确用法，使用预创建 context 模式

import audio from '@ohos.multimedia.audio';
import { PromptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';

const SAMPLE_RATE = 44100;
const FFT_SIZE = 512;    // 频率分辨率 ≈ 86Hz（够区分1100/1200/1300Hz）
const HOP_SIZE = 128;    // 步进 ≈ 2.9ms，每秒约 344 次 FFT（高时间分辨率用于 VIS 解码）
const MIN_FREQ = 800;
const MAX_FREQ = 2800;
const DB_MIN = -80;
const DB_MAX = -10;

// SSTV 关键频率
const FREQ_SYNC = 1200;
const FREQ_LEADER = 1900;
const FREQ_VIS_BIT_1 = 1100;  // 1100Hz = bit "1"（注意：1100Hz 代表 1）
const FREQ_VIS_BIT_0 = 1300;  // 1300Hz = bit "0"（注意：1300Hz 代表 0）
const FREQ_BLACK = 1500;
const FREQ_WHITE = 2300;

// 频率判决阈值
const FREQ_TOLERANCE = 80;   // 判定频率的容差（±80Hz，1024 FFT 下够用）
const PEAK_THRESHOLD_DB = -15; // 峰值检测阈值

// VIS 解码时序
const VIS_BIT_DURATION_MS = 30;  // 每个 VIS bit 30ms
const VIS_START_DURATION_MS = 30;
const VIS_BREAK_DURATION_MS = 10; // BREAK pulse 10ms
const VIS_TOTAL_BITS = 10; // start(1) + data(8) + parity(1)
const FFT_FRAME_MS = HOP_SIZE * 1000 / SAMPLE_RATE; // ≈ 2.9ms
const SAMPLES_PER_BIT = VIS_BIT_DURATION_MS * SAMPLE_RATE / 1000; // 30ms × 44100 = 1323

// 环形缓冲区大小（需要容纳至少一个完整 VIS 周期 ≈ 300ms 的样本）
const SAMPLE_BUFFER_SIZE = 16384;

// 频谱刷新频率选项（毫秒）
const REFRESH_LABELS: string[] = ['5 帧/秒', '10 帧/秒', '20 帧/秒'];
const REFRESH_MS: number[] = [200, 100, 50];

// ==================== FFT 实现 ====================

class FFT {
  private size: number;
  private cosTable: Float32Array;
  private sinTable: Float32Array;

  constructor(size: number) {
    this.size = size;
    this.cosTable = new Float32Array(size / 2);
    this.sinTable = new Float32Array(size / 2);
    for (let i = 0; i < size / 2; i++) {
      this.cosTable[i] = Math.cos(-2 * Math.PI * i / size);
      this.sinTable[i] = Math.sin(-2 * Math.PI * i / size);
    }
  }

  forward(real: Float32Array, imag: Float32Array): void {
    const n = this.size;

    let j = 0;
    for (let i = 0; i < n; i++) {
      if (i < j) {
        const tmpR = real[i]; real[i] = real[j]; real[j] = tmpR;
        const tmpI = imag[i]; imag[i] = imag[j]; imag[j] = tmpI;
      }
      let k = n >> 1;
      while ((k & j) !== 0) { j &= ~k; k >>= 1; }
      j |= k;
    }

    for (let stage = 2; stage <= n; stage <<= 1) {
      const halfStage = stage >> 1;
      const step = n / stage;
      for (let i = 0; i < n; i += stage) {
        for (let kk = 0; kk < halfStage; kk++) {
          const idx = kk * step;
          const cos = this.cosTable[idx];
          const sin = this.sinTable[idx];
          const evenReal = real[i + kk];
          const evenImag = imag[i + kk];
          const oddReal = real[i + kk + halfStage];
          const oddImag = imag[i + kk + halfStage];
          const twiddleReal = oddReal * cos - oddImag * sin;
          const twiddleImag = oddReal * sin + oddImag * cos;
          real[i + kk] = evenReal + twiddleReal;
          imag[i + kk] = evenImag + twiddleImag;
          real[i + kk + halfStage] = evenReal - twiddleReal;
          imag[i + kk + halfStage] = evenImag - twiddleImag;
        }
      }
    }
  }

  magnitude(real: Float32Array, imag: Float32Array, output: Float32Array): void {
    for (let i = 0; i < this.size / 2; i++) {
      output[i] = Math.sqrt(real[i] * real[i] + imag[i] * imag[i]);
    }
  }
}

// ==================== 汉宁窗 ====================

function createHannWindow(size: number): Float32Array {
  const window = new Float32Array(size);
  for (let i = 0; i < size; i++) {
    window[i] = 0.5 * (1 - Math.cos(2 * Math.PI * i / (size - 1)));
  }
  return window;
}

// ==================== 数据类型 ====================

class FrequencyMarker {
  freq: number = 0;
  label: string = '';
  color: string = '';
}

class DetectedPeak {
  freq: number = 0;
  power: number = -100;
  matchLabel: string = '';
  matchFreq: number = 0;
  errorHz: number = 0;
}

// VIS 解码状态（5 阶段，精确匹配 calibration header 时序）
// idle → leader1(1900Hz×300ms) → break(1200Hz×10ms) → leader2(1900Hz×300ms) →
// vis_start(1200Hz×30ms) → vis_decoding(8 data + 1 parity) → idle
type VISDecoderState = 'idle' | 'leader1' | 'break_pulse' | 'leader2' | 'vis_start' | 'vis_decoding';

// VIS 解码结果
class VISDecodeResult {
  code: number = 0;        // VIS 码 (0-127)
  bitString: string = '';  // 8位二进制字符串
  modeName: string = '';   // 模式名
  isValid: boolean = false;
  timestamp: number = 0;
}

// 单个 bit 的投票桶
class BitVote {
  ones: number = 0;   // 1100Hz 帧数
  zeros: number = 0;  // 1300Hz 帧数
  result: number = -1; // 表决结果：-1=未决, 0, 1
}

// ==================== VIS 码表 ====================

class VISModeTable {
  private static entries: VISModeEntry[] = [];

  static init(): void {
    if (VISModeTable.entries.length > 0) return;
    const e = VISModeTable.entries;
    // Scottie (Dayton Paper: Scottie 1=60, Scottie 2=56, Scottie DX=76)
    VISModeTable.add(60, 'Scottie S1');
    VISModeTable.add(56, 'Scottie S2');
    VISModeTable.add(76, 'Scottie DX');
    // Martin (Dayton Paper: Martin 1=44, Martin 2=40)
    VISModeTable.add(44, 'Martin M1');
    VISModeTable.add(40, 'Martin M2');
    // Robot (Dayton Paper: Robot 36=8, Robot 72=12)
    VISModeTable.add(8, 'Robot 36');
    VISModeTable.add(12, 'Robot 72');
    // PD (Dayton Paper: PD50=93, PD90=99, PD120=95, PD160=98, PD180=96, PD240=97, PD290=94)
    VISModeTable.add(93, 'PD-50');
    VISModeTable.add(99, 'PD-90');
    VISModeTable.add(95, 'PD-120');
    VISModeTable.add(98, 'PD-160');
    VISModeTable.add(96, 'PD-180');
    VISModeTable.add(97, 'PD-240');
    VISModeTable.add(94, 'PD-290');
    // Wraase (Dayton Paper: SC2-180=55, SC2-120=51)
    VISModeTable.add(55, 'Wraase SC2-180');
    VISModeTable.add(51, 'Wraase SC2-120');
    // Pasokon P modes (Dayton Paper: P3=113, P5=114, P7=115)
    VISModeTable.add(113, 'P3');
    VISModeTable.add(114, 'P5');
    VISModeTable.add(115, 'P7');
  }

  private static add(code: number, name: string): void {
    const entry = new VISModeEntry();
    entry.code = code;
    entry.name = name;
    VISModeTable.entries.push(entry);
  }

  static find(code: number): string {
    VISModeTable.init();
    const masked = code & 0x7F;
    for (const entry of VISModeTable.entries) {
      if (entry.code === masked) return entry.name;
    }
    return `未知(VIS=${masked})`;
  }
}

class VISModeEntry {
  code: number = 0;
  name: string = '';
}

// ==================== 频谱分析器核心 ====================

class SpectrumAnalyzerCore {
  private fft: FFT;
  private hannWindow: Float32Array;
  private realBuffer: Float32Array;
  private imagBuffer: Float32Array;
  private magBuffer: Float32Array;
  private freqBuffer: Float32Array;

  // 环形样本缓冲区
  private sampleBuffer: Float32Array;
  private bufferPos: number = 0;
  private samplesSinceLastFFT: number = 0;
  private totalSamples: number = 0;

  // FFT 帧历史（用于 VIS 逐 bit 增量解码）
  private fftFrameIndex: number = 0;       // 当前 FFT 帧号
  private fftFreqHistory: number[] = [];   // 最近 N 帧的主频率

  // 最新频谱结果
  latestDbSpectrum: Float32Array = new Float32Array(FFT_SIZE / 2);
  latestPeakFreq: number = 0;
  latestPeakPower: number = -100;
  detectedPeaks: DetectedPeak[] = [];

  // 当前帧主频率（用于 VIS 解码）
  currentFreq: number = 0;
  currentPower: number = -100;

  // 频率标记
  markers: FrequencyMarker[] = [];

  // ===== VIS 解码状态机 =====
  private visState: VISDecoderState = 'idle';
  private visEntryFrame: number = 0;          // 进入当前状态的帧号
  // 当前 bit 的起始采样数（已补偿 FFT 窗口延迟）
  private visBitStartSample: number = 0;
  // 已解码的 bit 数
  private visBitsDecoded: number = 0;
  // 9 个 bit 的投票桶（8 data + 1 parity）
  private visBitVotes: BitVote[] = [];

  // VIS 解码结果列表
  visResults: VISDecodeResult[] = [];
  readonly MAX_VIS_RESULTS: number = 10;

  // 回调
  onDataUpdated: (() => void) | null = null;

  constructor() {
    this.fft = new FFT(FFT_SIZE);
    this.hannWindow = createHannWindow(FFT_SIZE);
    this.realBuffer = new Float32Array(FFT_SIZE);
    this.imagBuffer = new Float32Array(FFT_SIZE);
    this.magBuffer = new Float32Array(FFT_SIZE / 2);
    this.sampleBuffer = new Float32Array(SAMPLE_BUFFER_SIZE);
    this.fftFreqHistory = [];

    // 初始化频率轴
    this.freqBuffer = new Float32Array(FFT_SIZE / 2);
    for (let i = 0; i < FFT_SIZE / 2; i++) {
      this.freqBuffer[i] = i * SAMPLE_RATE / FFT_SIZE;
    }

    // 初始化频率标记
    const m1 = new FrequencyMarker(); m1.freq = FREQ_SYNC; m1.label = 'SYNC'; m1.color = '#FF4444';
    const m2 = new FrequencyMarker(); m2.freq = FREQ_LEADER; m2.label = 'LEADER'; m2.color = '#44FF44';
    const m3 = new FrequencyMarker(); m3.freq = FREQ_VIS_BIT_1; m3.label = 'VIS1'; m3.color = '#4488FF';
    const m4 = new FrequencyMarker(); m4.freq = FREQ_VIS_BIT_0; m4.label = 'VIS0'; m4.color = '#FFFF44';
    const m5 = new FrequencyMarker(); m5.freq = FREQ_BLACK; m5.label = 'BLACK'; m5.color = '#FF44FF';
    const m6 = new FrequencyMarker(); m6.freq = FREQ_WHITE; m6.label = 'WHITE'; m6.color = '#FF44FF';
    this.markers = [m1, m2, m3, m4, m5, m6];

    VISModeTable.init();
  }

  reset(): void {
    this.bufferPos = 0;
    this.samplesSinceLastFFT = 0;
    this.totalSamples = 0;
    this.sampleBuffer.fill(0);
    this.latestPeakFreq = 0;
    this.latestPeakPower = -100;
    this.detectedPeaks = [];
    this.visState = 'idle';
    this.visResults = [];
    this.fftFrameIndex = 0;
    this.fftFreqHistory = [];
    this.visBitVotes = [];
    this.visEntryFrame = 0;
    this.visBitStartSample = 0;
    this.visBitsDecoded = 0;
  }

  processSamples(samples: Int16Array): void {
    for (let i = 0; i < samples.length; i++) {
      const normalized = samples[i] / 32768.0;
      this.sampleBuffer[this.bufferPos] = normalized;
      this.bufferPos = (this.bufferPos + 1) % FFT_SIZE;
      this.samplesSinceLastFFT++;
      this.totalSamples++;

      if (this.samplesSinceLastFFT >= HOP_SIZE) {
        this.samplesSinceLastFFT = 0;
        this.performFFT();
      }
    }
  }

  private performFFT(): void {
    // 从环形缓冲区提取样本
    for (let i = 0; i < FFT_SIZE; i++) {
      const idx = (this.bufferPos + i) % FFT_SIZE;
      this.realBuffer[i] = this.sampleBuffer[idx] * this.hannWindow[i];
      this.imagBuffer[i] = 0;
    }

    // 执行 FFT
    this.fft.forward(this.realBuffer, this.imagBuffer);
    this.fft.magnitude(this.realBuffer, this.imagBuffer, this.magBuffer);

    // 转换为 dB，找峰值
    let peakFreq = 0;
    let peakPower = -Infinity;

    for (let i = 0; i < FFT_SIZE / 2; i++) {
      const freq = this.freqBuffer[i];
      if (freq >= MIN_FREQ && freq <= MAX_FREQ) {
        const db = 20 * Math.log10(this.magBuffer[i] + 1e-10);
        this.latestDbSpectrum[i] = db;
        if (db > peakPower) {
          peakPower = db;
          peakFreq = freq;
        }
      } else {
        this.latestDbSpectrum[i] = -100;
      }
    }

    // 抛物线插值精确定位峰值
    if (peakFreq > 0 && peakPower > PEAK_THRESHOLD_DB) {
      const peakIdx = Math.round(peakFreq * FFT_SIZE / SAMPLE_RATE);
      if (peakIdx > 0 && peakIdx < FFT_SIZE / 2 - 1) {
        const alpha = this.magBuffer[peakIdx - 1];
        const beta = this.magBuffer[peakIdx];
        const gamma = this.magBuffer[peakIdx + 1];
        const denom = alpha - 2 * beta + gamma;
        if (Math.abs(denom) > 1e-10) {
          const p = 0.5 * (alpha - gamma) / denom;
          peakFreq = (peakIdx + p) * SAMPLE_RATE / FFT_SIZE;
        }
      }
    }

    this.latestPeakFreq = peakFreq;
    this.latestPeakPower = peakPower;
    this.currentFreq = peakFreq;
    this.currentPower = peakPower;

    // 检测多个峰值
    this.detectPeaks();

    // VIS 解码状态机
    this.processVISDecoder();

    // 帧号递增
    this.fftFrameIndex++;

    if (this.onDataUpdated !== null) {
      this.onDataUpdated();
    }
  }

  // 检测频谱中的所有显著峰值
  private detectPeaks(): void {
    const peaks: DetectedPeak[] = [];
    const spectrum = this.latestDbSpectrum;
    const freqRes = SAMPLE_RATE / FFT_SIZE;

    const startIdx = Math.floor(MIN_FREQ * FFT_SIZE / SAMPLE_RATE);
    const endIdx = Math.min(Math.ceil(MAX_FREQ * FFT_SIZE / SAMPLE_RATE), FFT_SIZE / 2);

    for (let i = startIdx + 1; i < endIdx - 1; i++) {
      const db = spectrum[i];
      if (db > PEAK_THRESHOLD_DB && db > spectrum[i - 1] && db > spectrum[i + 1]) {
        const alpha = this.magBuffer[i - 1];
        const beta = this.magBuffer[i];
        const gamma = this.magBuffer[i + 1];
        const denom = alpha - 2 * beta + gamma;
        let preciseFreq = i * freqRes;
        if (Math.abs(denom) > 1e-10) {
          const p = 0.5 * (alpha - gamma) / denom;
          preciseFreq = (i + p) * freqRes;
        }

        const match = this.findClosestSSTVFreq(preciseFreq);
        const peak = new DetectedPeak();
        peak.freq = preciseFreq;
        peak.power = db;
        peak.matchLabel = match.label;
        peak.matchFreq = match.freq;
        peak.errorHz = preciseFreq - match.freq;
        peaks.push(peak);
      }
    }

    peaks.sort((a: DetectedPeak, b: DetectedPeak): number => {
      return b.power - a.power;
    });

    this.detectedPeaks = peaks.slice(0, 8);
  }

  private findClosestSSTVFreq(freq: number): FrequencyMarker {
    let closest = this.markers[0];
    let minDist = Math.abs(freq - closest.freq);

    for (let i = 1; i < this.markers.length; i++) {
      const dist = Math.abs(freq - this.markers[i].freq);
      if (dist < minDist) {
        minDist = dist;
        closest = this.markers[i];
      }
    }

    const result = new FrequencyMarker();
    result.freq = closest.freq;
    result.label = closest.label;
    result.color = closest.color;
    return result;
  }

  // ==================== VIS 解码状态机 ====================
  // 完整时序：LEADER1(1900Hz 300ms) → BREAK(1200Hz 10ms) → LEADER2(1900Hz 300ms)
  //         → START(1200Hz 30ms) → 8×DATA(1100/1300Hz 30ms) → PARITY(30ms) → STOP(1200Hz 30ms)
  //
  // 关键设计：
  // - START BIT 用频率变化检测（1200Hz→1100/1300Hz = data bit 0 开始）
  // - visBitStartSample 补偿 FFT 窗口延迟（减去 FFT_SIZE/2）
  // - 每个 bit 独立计时，visBitStartSample += SAMPLES_PER_BIT 保留余数，零累积误差

  private isFreqNear(freq: number, target: number): boolean {
    return Math.abs(freq - target) <= FREQ_TOLERANCE;
  }

  // 判断频率是否在 VIS bit 频率范围（1100Hz 或 1300Hz）
  private isFreqVisBit(freq: number, power: number): boolean {
    if (power <= PEAK_THRESHOLD_DB) return false;
    const dBit1 = Math.abs(freq - FREQ_VIS_BIT_1);
    const dBit0 = Math.abs(freq - FREQ_VIS_BIT_0);
    return dBit1 <= FREQ_TOLERANCE || dBit0 <= FREQ_TOLERANCE;
  }

  // 将当前帧频率投票给指定的 bit 桶
  private voteFreqToBucket(freq: number, bucket: BitVote): void {
    const dBit1 = Math.abs(freq - FREQ_VIS_BIT_1);  // 距 1100Hz
    const dBit0 = Math.abs(freq - FREQ_VIS_BIT_0);  // 距 1300Hz
    const dSync = Math.abs(freq - FREQ_SYNC);         // 距 1200Hz

    if (dBit1 <= dBit0 && dBit1 <= dSync && dBit1 <= FREQ_TOLERANCE) {
      bucket.ones++;    // 1100Hz → bit = 1
    } else if (dBit0 <= dSync && dBit0 <= FREQ_TOLERANCE) {
      bucket.zeros++;   // 1300Hz → bit = 0
    } else if (dSync <= FREQ_TOLERANCE) {
      bucket.zeros++;   // 1200Hz → 也视为 0
    }
  }

  private processVISDecoder(): void {
    const freq = this.currentFreq;
    const power = this.currentPower;
    const frame = this.fftFrameIndex;
    const isLeader = this.isFreqNear(freq, FREQ_LEADER) && power > PEAK_THRESHOLD_DB;
    const isSync = this.isFreqNear(freq, FREQ_SYNC) && power > PEAK_THRESHOLD_DB;
    const elapsedFrames = frame - this.visEntryFrame;

    if (this.visState === 'idle') {
      if (isLeader) {
        this.visState = 'leader1';
        this.visEntryFrame = frame;
      }

    } else if (this.visState === 'leader1') {
      if (isLeader) {
        if (elapsedFrames > 150) {
          this.visState = 'idle';
        }
      } else if (isSync) {
        if (elapsedFrames >= 30) {
          this.visState = 'break_pulse';
          this.visEntryFrame = frame;
        } else {
          this.visState = 'idle';
        }
      } else {
        this.visState = 'idle';
      }

    } else if (this.visState === 'break_pulse') {
      if (isLeader) {
        this.visState = 'leader2';
        this.visEntryFrame = frame;
      } else if (isSync) {
        if (elapsedFrames > 15) {
          this.visState = 'idle';
        }
      } else {
        this.visState = 'idle';
      }

    } else if (this.visState === 'leader2') {
      if (isLeader) {
        if (elapsedFrames > 150) {
          this.visState = 'idle';
        }
      } else if (isSync) {
        if (elapsedFrames >= 30) {
          this.visState = 'vis_start';
          this.visEntryFrame = frame;
        } else {
          this.visState = 'idle';
        }
      } else {
        this.visState = 'idle';
      }

    } else if (this.visState === 'vis_start') {
      // ===== START BIT：等频率从 1200Hz 变成 1100/1300Hz =====
      if (this.isFreqVisBit(freq, power)) {
        // 频率变了！data bit 0 开始
        // 补偿 FFT 窗口延迟：实际频率变化发生在 FFT_SIZE/2 样本之前
        this.visBitStartSample = this.totalSamples - Math.floor(FFT_SIZE / 2);
        this.visBitVotes = [];
        for (let i = 0; i < 9; i++) {
          this.visBitVotes.push(new BitVote());
        }
        this.visBitsDecoded = 0;
        this.voteFreqToBucket(freq, this.visBitVotes[0]);
        this.visState = 'vis_decoding';
        this.visEntryFrame = frame;
      } else if (isSync) {
        if (elapsedFrames > 25) {
          this.visState = 'idle';
        }
      } else if (isLeader) {
        this.visState = 'idle';
      }

    } else if (this.visState === 'vis_decoding') {
      // ===== VIS DATA/PARITY BITS =====
      // 每 bit 独立计时，bit 结束时 visBitStartSample += SAMPLES_PER_BIT 保留余数
      this.voteFreqToBucket(freq, this.visBitVotes[this.visBitsDecoded]);

      const samplesInBit = this.totalSamples - this.visBitStartSample;
      if (samplesInBit >= SAMPLES_PER_BIT) {
        this.visBitStartSample += SAMPLES_PER_BIT; // 保留余数！
        this.visBitsDecoded++;

        if (this.visBitsDecoded >= 9) {
          this.finalizeVISDecode();
          this.visState = 'idle';
        }
      }

      // 超时保护
      if (elapsedFrames > 200) {
        this.visState = 'idle';
      }
    }
  }

  // VIS 解码完成，对每个 bit 做多数表决并解析结果
  private finalizeVISDecode(): void {
    const votes = this.visBitVotes;
    if (votes.length < 9) return;

    // 对每个 bit 做多数表决
    const bits: number[] = [];
    let bitString = '';
    for (let i = 0; i < 9; i++) {
      const b = votes[i].ones > votes[i].zeros ? 1 : 0;
      bits.push(b);
      if (i < 8) {
        bitString += b.toString();
      }
    }

    // 解码 8 个数据位（LSB first）
    let visCode = 0;
    for (let i = 0; i < 8; i++) {
      if (bits[i] === 1) {
        visCode |= 1 << i;
      }
    }

    // 奇偶校验（even parity：data bits 的 XOR 应等于 parity bit）
    let parity = 0;
    for (let i = 0; i < 8; i++) {
      parity ^= bits[i];
    }
    const parityBit = bits[8];
    const parityOk = (parity === parityBit);

    const code = visCode & 0x7F;
    const modeName = VISModeTable.find(code);

    const result = new VISDecodeResult();
    result.code = code;
    result.bitString = bitString;
    result.modeName = modeName;
    result.isValid = parityOk;
    result.timestamp = Date.now();
    this.visResults.unshift(result);
    if (this.visResults.length > this.MAX_VIS_RESULTS) {
      this.visResults.pop();
    }
  }
}

// ==================== UI 组件 ====================

@Component
export struct spectrum_analyzer {
  private uiContext: UIContext = this.getUIContext();
  private promptAction: PromptAction = this.uiContext.getPromptAction();
  private context = this.getUIContext().getHostContext() as common.UIAbilityContext;

  @Consume('index') index: NavPathStack;
  @State isListening: boolean = false;
  @State statusMessage: string = '点击开始采集频谱';
  @State peakFreq: number = 0;
  @State peakPower: number = -100;
  @State sampleCount: number = 0;
  @State fftCount: number = 0;
  @State detectedPeaks: DetectedPeak[] = [];
  @State visResults: VISDecodeResult[] = [];
  /** 刷新频率（毫秒，可调：200/100/50） */
  @State refreshMs: number = 100;
  @State refreshIdx: number = 1;

  // Canvas 上下文
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private spectrumCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);

  private audioCapturer: audio.AudioCapturer | null = null;
  private analyzer: SpectrumAnalyzerCore = new SpectrumAnalyzerCore();

  // 帧率控制
  private lastDrawTime: number = 0;
  /** 采集但未上屏的累计值（每帧统一提交一次状态，避免每个音频回调都触发 UI 刷新） */
  private samplesAcc: number = 0;
  private fftAcc: number = 0;

  // ==================== 权限 ====================

  private async requestMicPermission(): Promise<boolean> {
    const permissions: Permissions[] = ['ohos.permission.MICROPHONE'];
    const atManager = abilityAccessCtrl.createAtManager();
    try {
      const result = await atManager.requestPermissionsFromUser(this.context, permissions);
      return result.authResults[0] === 0;
    } catch (e) {
      return false;
    }
  }

  // ==================== 音频采集 ====================

  private async startListening(): Promise<void> {
    const hasPermission = await this.requestMicPermission();
    if (!hasPermission) {
      this.promptAction.showToast({ message: '需要麦克风权限' });
      return;
    }

    this.analyzer.reset();
    this.sampleCount = 0;
    this.fftCount = 0;
    this.samplesAcc = 0;
    this.fftAcc = 0;
    this.detectedPeaks = [];
    this.visResults = [];

    this.analyzer.onDataUpdated = () => {
      // 仅按设定的刷新频率提交状态并重绘；其余回调只累加计数
      this.fftAcc++;
      const now = Date.now();
      if (now - this.lastDrawTime < this.refreshMs) {
        return;
      }
      this.lastDrawTime = now;
      this.peakFreq = this.analyzer.latestPeakFreq;
      this.peakPower = this.analyzer.latestPeakPower;
      this.fftCount = this.fftAcc;
      this.sampleCount = this.samplesAcc;
      this.detectedPeaks = this.analyzer.detectedPeaks;
      this.visResults = this.analyzer.visResults;
      this.drawSpectrumCanvas();
    };

    try {
      const audioStreamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_44100,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      };
      const options: audio.AudioCapturerOptions = {
        streamInfo: audioStreamInfo,
        capturerInfo: capturerInfo
      };

      this.audioCapturer = await audio.createAudioCapturer(options);

      this.audioCapturer.on('readData', (buffer: ArrayBuffer) => {
        const pcm = new Int16Array(buffer);
        this.samplesAcc += pcm.length;
        this.analyzer.processSamples(pcm);
      });

      await this.audioCapturer.start();
      this.isListening = true;
      this.statusMessage = '正在采集频谱...';

    } catch (e) {
      const errorMsg = e instanceof Error ? e.message : String(e);
      console.error('[SpectrumAnalyzer] 启动失败:', errorMsg);
      this.promptAction.showToast({ message: `启动失败: ${errorMsg}` });
    }
  }

  private async stopListening(): Promise<void> {
    try {
      if (this.audioCapturer !== null) {
        this.audioCapturer.off('readData');
        await this.audioCapturer.stop();
        await this.audioCapturer.release();
        this.audioCapturer = null;
      }
    } catch (e) {
      const errorMsg = e instanceof Error ? e.message : String(e);
      console.error('[SpectrumAnalyzer] 停止失败:', errorMsg);
    }
    this.isListening = false;
    this.statusMessage = '已停止';
  }

  // ==================== 频谱绘制 ====================

  private drawSpectrumCanvas(): void {
    const ctx = this.spectrumCtx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) return;

    ctx.clearRect(0, 0, w, h);

    // 背景
    ctx.fillStyle = '#0d1117';
    ctx.fillRect(0, 0, w, h);

    const freqRange = MAX_FREQ - MIN_FREQ;
    const dbRange = DB_MAX - DB_MIN;

    // 网格
    ctx.strokeStyle = '#222222';
    ctx.lineWidth = 1;

    for (let f = Math.ceil(MIN_FREQ / 200) * 200; f <= MAX_FREQ; f += 200) {
      const x = ((f - MIN_FREQ) / freqRange) * w;
      ctx.beginPath();
      ctx.moveTo(x, 0);
      ctx.lineTo(x, h);
      ctx.stroke();
      ctx.font = '10px sans-serif';
      ctx.fillStyle = '#666666';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'bottom';
      ctx.fillText(`${f}`, x, h - 2);
    }

    for (let db = DB_MIN; db <= DB_MAX; db += 10) {
      const y = h - ((db - DB_MIN) / dbRange) * h;
      ctx.beginPath();
      ctx.moveTo(0, y);
      ctx.lineTo(w, y);
      ctx.stroke();
    }

    // 频率标记线
    for (const m of this.analyzer.markers) {
      if (m.freq >= MIN_FREQ && m.freq <= MAX_FREQ) {
        const x = ((m.freq - MIN_FREQ) / freqRange) * w;
        ctx.strokeStyle = m.color;
        ctx.lineWidth = 1;
        ctx.setLineDash([4, 4]);
        ctx.beginPath();
        ctx.moveTo(x, 0);
        ctx.lineTo(x, h);
        ctx.stroke();
        ctx.setLineDash([]);
        if (m.label.length > 0) {
          ctx.font = '10px sans-serif';
          ctx.fillStyle = m.color;
          ctx.textAlign = 'left';
          ctx.textBaseline = 'top';
          ctx.fillText(m.label, x + 3, 2);
        }
      }
    }

    // 频谱曲线
    const spectrum = this.analyzer.latestDbSpectrum;
    const startIdx = Math.floor(MIN_FREQ * FFT_SIZE / SAMPLE_RATE);
    const endIdx = Math.min(Math.ceil(MAX_FREQ * FFT_SIZE / SAMPLE_RATE), spectrum.length);

    // 填充
    ctx.beginPath();
    ctx.moveTo(0, h);
    for (let i = startIdx; i < endIdx; i++) {
      const freq = i * SAMPLE_RATE / FFT_SIZE;
      const db = spectrum[i];
      const x = ((freq - MIN_FREQ) / freqRange) * w;
      const y = h - ((db - DB_MIN) / dbRange) * h;
      ctx.lineTo(x, Math.max(0, Math.min(h, y)));
    }
    ctx.lineTo(w, h);
    ctx.closePath();
    ctx.fillStyle = 'rgba(0, 255, 0, 0.15)';
    ctx.fill();

    // 曲线
    ctx.beginPath();
    let first = true;
    for (let i = startIdx; i < endIdx; i++) {
      const freq = i * SAMPLE_RATE / FFT_SIZE;
      const db = spectrum[i];
      const x = ((freq - MIN_FREQ) / freqRange) * w;
      const y = h - ((db - DB_MIN) / dbRange) * h;
      const clampedY = Math.max(0, Math.min(h, y));
      if (first) { ctx.moveTo(x, clampedY); first = false; }
      else { ctx.lineTo(x, clampedY); }
    }
    ctx.strokeStyle = '#00FF00';
    ctx.lineWidth = 2;
    ctx.stroke();

    // 峰值标记
    if (this.analyzer.latestPeakFreq > 0) {
      const peakX = ((this.analyzer.latestPeakFreq - MIN_FREQ) / freqRange) * w;
      const peakY = h - ((this.analyzer.latestPeakPower - DB_MIN) / dbRange) * h;
      const clampedPeakY = Math.max(0, Math.min(h, peakY));

      ctx.strokeStyle = '#FFD700';
      ctx.lineWidth = 2;
      ctx.beginPath();
      ctx.moveTo(peakX - 8, clampedPeakY);
      ctx.lineTo(peakX + 8, clampedPeakY);
      ctx.stroke();
      ctx.beginPath();
      ctx.moveTo(peakX, clampedPeakY - 8);
      ctx.lineTo(peakX, clampedPeakY + 8);
      ctx.stroke();

      ctx.font = '11px sans-serif';
      ctx.fillStyle = '#FFD700';
      ctx.textAlign = 'center';
      ctx.textBaseline = 'bottom';
      ctx.fillText(`${this.analyzer.latestPeakFreq.toFixed(1)}Hz`, peakX, clampedPeakY - 10);
    }

    // 标签
    ctx.font = '12px sans-serif';
    ctx.fillStyle = '#888888';
    ctx.textAlign = 'left';
    ctx.textBaseline = 'top';
    ctx.fillText('频谱 (dB)', 8, 4);

    // dB 轴标签
    ctx.font = '10px sans-serif';
    ctx.fillStyle = '#666666';
    ctx.textAlign = 'right';
    ctx.textBaseline = 'middle';
    for (let db = DB_MIN; db <= DB_MAX; db += 20) {
      const y = h - ((db - DB_MIN) / dbRange) * h;
      ctx.fillText(`${db}`, w - 4, y);
    }
  }

  // ==================== 生命周期 ====================

  aboutToDisappear(): void {
    this.stopListening();
  }

  private getPeakColor(peak: DetectedPeak): string {
    const absError = Math.abs(peak.errorHz);
    if (absError <= 10) return '#4CAF50';
    if (absError <= 20) return '#FF9800';
    return '#FF5722';
  }

  // ==================== UI 构建 ====================

  build() {
    NavDestination() {
      Column({ space: 0 }) {
        // 可滚动内容区
        Scroll() {
          Column({ space: 8 }) {
            // 峰值频率大字
        Row() {
          Column() {
            Text('峰值频率')
              .fontSize(11)
              .fontColor($r('sys.color.font_tertiary'))
            Text(`${this.peakFreq.toFixed(1)} Hz`)
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor('#FFD700')
          }
          .alignItems(HorizontalAlign.Center)
          .layoutWeight(1)

          Column() {
            Text('功率')
              .fontSize(11)
              .fontColor($r('sys.color.font_tertiary'))
            Text(`${this.peakPower.toFixed(1)} dB`)
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.peakPower > -40 ? '#4CAF50' : '#FF5722')
          }
          .alignItems(HorizontalAlign.Center)
          .layoutWeight(1)

          Column() {
            Text('FFT 帧数')
              .fontSize(11)
              .fontColor($r('sys.color.font_tertiary'))
            Text(`${this.fftCount}`)
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor('#2196F3')
          }
          .alignItems(HorizontalAlign.Center)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16 })
        .margin({ top: 8, bottom: 4 })

        // 频谱 Canvas
        Column() {
          Canvas(this.spectrumCtx)
            .width('100%')
            .height(200)
            .onReady(() => {
              console.info('[SpectrumAnalyzer] 频谱 Canvas 就绪');
              this.drawSpectrumCanvas();
            })
        }
        .width('100%')
        .padding({ left: 8, right: 8 })

        // ===== VIS 解码结果（最重要，放在最醒目位置）=====
        Column({ space: 4 }) {
          Text('VIS 解码结果')
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .width('100%')
            .padding({ left: 16 })

          if (this.visResults.length === 0) {
            Text('等待 SSTV 信号...')
              .fontSize(13)
              .fontColor($r('sys.color.font_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 8, bottom: 8 })
          } else {
            ForEach(this.visResults, (result: VISDecodeResult, index: number) => {
              Row() {
                // 模式名
                Text(result.modeName)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(result.isValid ? '#4CAF50' : '#FF9800')
                  .layoutWeight(1)

                // VIS 码
                Text(`VIS=${result.code}`)
                  .fontSize(13)
                  .fontColor('#CCCCCC')
                  .margin({ left: 8 })

                // 二进制
                Text(result.bitString)
                  .fontSize(11)
                  .fontColor('#888888')
                  .fontFamily('monospace')
                  .margin({ left: 8 })

                // 校验
                Text(result.isValid ? '✓' : '✗')
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(result.isValid ? '#4CAF50' : '#FF5722')
                  .margin({ left: 8 })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 6, bottom: 6 })
              .borderRadius(8)
              .backgroundColor(index === 0 ? '#1a2a1a' : '#1a1a2e')
              .border({
                width: index === 0 ? 2 : 1,
                color: result.isValid ? '#4CAF50' : '#FF9800'
              })
            }, (result: VISDecodeResult, index: number) => `${index}_${result.code}_${result.timestamp}`)
          }
        }
        .width('100%')

        // 识别到的频率峰值
        Column({ space: 4 }) {
          Text('频率峰值')
            .fontSize(14)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .width('100%')
            .padding({ left: 16 })

          if (this.detectedPeaks.length === 0) {
            Text('暂未检测到显著频率峰值')
              .fontSize(12)
              .fontColor($r('sys.color.font_tertiary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 4, bottom: 4 })
          } else {
            ForEach(this.detectedPeaks, (peak: DetectedPeak) => {
              Row() {
                Text(`${peak.freq.toFixed(1)} Hz`)
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                  .width('30%')

                Text(peak.matchLabel)
                  .fontSize(12)
                  .fontColor(peak.matchFreq === FREQ_VIS_BIT_1 ? '#4488FF' :
                    peak.matchFreq === FREQ_VIS_BIT_0 ? '#FFFF44' :
                    peak.matchFreq === FREQ_SYNC ? '#FF4444' :
                    peak.matchFreq === FREQ_LEADER ? '#44FF44' : '#AAAAAA')
                  .width('20%')

                Text(`${peak.errorHz >= 0 ? '+' : ''}${peak.errorHz.toFixed(1)} Hz`)
                  .fontSize(12)
                  .fontColor(this.getPeakColor(peak))
                  .width('25%')

                Text(`${peak.power.toFixed(1)} dB`)
                  .fontSize(11)
                  .fontColor($r('sys.color.font_secondary'))
                  .width('25%')
                  .textAlign(TextAlign.End)
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 2, bottom: 2 })
            }, (peak: DetectedPeak, index: number) => `${index}_${peak.freq.toFixed(1)}`)
          }
        }
        .width('100%')
          }
          .width('100%')
          .padding({ bottom: 12 })
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .align(Alignment.TopStart)

        // ===== 固定底部控制栏（不随内容滚动） =====
        Column({ space: 6 }) {
          Row({ space: 12 }) {
            Button(this.isListening ? '停止' : '开始采集')
              .width('55%')
              .height(44)
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .backgroundColor(this.isListening ? '#FF4444' : '#007DFF')
              .onClick(() => {
                if (this.isListening) {
                  this.stopListening();
                } else {
                  this.startListening();
                }
              })

            Row({ space: 6 }) {
              Text('刷新')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
              Select(REFRESH_LABELS.map((l: string): SelectOption => {
                return { value: l };
              }))
                .selected(this.refreshIdx)
                .value(REFRESH_LABELS[this.refreshIdx])
                .height(32)
                .onSelect((idx: number) => {
                  this.refreshIdx = idx;
                  this.refreshMs = REFRESH_MS[idx];
                })
                .layoutWeight(1)
            }
            .layoutWeight(1)
          }
          .width('100%')

          Text(`FFT: ${FFT_SIZE} (${(SAMPLE_RATE / FFT_SIZE).toFixed(1)}Hz) | 步进: ${HOP_SIZE} (${(HOP_SIZE * 1000 / SAMPLE_RATE).toFixed(1)}ms) | 范围: ${MIN_FREQ}-${MAX_FREQ}Hz | 样本: ${this.sampleCount}`)
            .fontSize(9)
            .fontColor($r('sys.color.font_secondary'))
            .width('100%')
            .textAlign(TextAlign.Start)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 12 })
        .backgroundColor($r('sys.color.background_primary'))
        .border({ width: { top: 1 }, color: '#22304a' })
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('sys.color.background_primary'))
    }
    .title('SSTV 频谱分析器')
    .systemTransition(NavigationSystemTransitionType.FADE)
    .onBackPressed(() => {
      this.index.pop();
      return true;
    })
  }
}
