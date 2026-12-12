// SSTVDecoder.ets - SSTV 图像解码器
// 麦克风采集 → FFT VIS 头检测（自动识别模式）→ Goertzel 逐像素解码 → 图像重建
// 时序规范与 SSTVAudioGenerator.ets 编码器及 Dayton Paper 保持一致

import audio from '@ohos.multimedia.audio';
import { image } from '@kit.ImageKit';
import { PromptAction } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { abilityAccessCtrl, Permissions } from '@kit.AbilityKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';

const SAMPLE_RATE = 44100;
const FFT_SIZE = 512;
const HOP_SIZE = 128;

// SSTV 关键频率
const FREQ_SYNC = 1200;
const FREQ_LEADER = 1900;
const FREQ_VIS_BIT_1 = 1100;  // 1100Hz = bit "1"（标准约定）
const FREQ_VIS_BIT_0 = 1300;  // 1300Hz = bit "0"（标准约定）
const FREQ_BLACK = 1500;
const FREQ_WHITE = 2300;

const FREQ_TOLERANCE = 80;
const PEAK_THRESHOLD_DB = -15;

// VIS 解码时序：start(1200Hz 30ms) + 7数据位 + 1校验位（各30ms），LSB first
const VIS_BIT_DURATION_MS = 30;
const SAMPLES_PER_BIT = VIS_BIT_DURATION_MS * SAMPLE_RATE / 1000; // 1323
const VIS_DATA_SLOTS = 8; // 7 data + 1 parity
const FFT_FRAME_MS = HOP_SIZE * 1000 / SAMPLE_RATE; // ≈ 2.9ms
const VIS_ANCHOR_SLACK_MS = 3;

// 环形样本缓冲区（约 3 秒，容纳所有待解码任务的回看窗口）
const RING_SIZE = 131072; // 2^17
const RING_MASK = RING_SIZE - 1;

// 同步搜索参数
const SYNC_SEARCH_MARGIN_MS = 8;    // 预测位置 ±8ms 搜索窗
const SYNC_STEP = 32;               // 粗搜索步进
const REFINE_STEP = 16;             // 边界精化步进
const SYNC_SEARCH_WINDOW = 192;     // 粗搜索窗口长度
const SYNC_REFINE_WINDOW = 96;      // 精化窗口长度
const MISS_LIMIT = 12;              // 连续丢失次数上限，超过进入重锁

// 重锁（await）扫描参数
const AWAIT_STEP = 128;
const AWAIT_WINDOW = 192;
const AFTER_CHECK_LEN = 192;
const AWAIT_P_FLOOR = 1e-4;
const AWAIT_TIMEOUT_MS = 12000;     // 自动模式重锁超时，手动模式不超时

// 像素解码
const MIN_GOERTZEL_WINDOW = 48;

// 模式家族
const FAMILY_MARTIN = 0;
const FAMILY_SCOTTIE = 1;
const FAMILY_WRASSE = 2;
const FAMILY_ROBOT = 3;
const FAMILY_PD = 4;

// 色彩模式
const COLOR_RGB = 0;
const COLOR_YUV = 1;

// 任务类型
const JOB_RUN_END = 0;   // 行0：找 1200Hz 平台（VIS停止位+行0同步脉冲）的末端
const JOB_SYNC = 1;      // 找指定行的同步脉冲起点
const JOB_PIXELS = 2;    // 解码一段扫描通道的像素

// ==================== FFT 实现（与 SpectrumAnalyzer 一致） ====================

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

function createHannWindow(size: number): Float32Array {
  const window = new Float32Array(size);
  for (let i = 0; i < size; i++) {
    window[i] = 0.5 * (1 - Math.cos(2 * Math.PI * i / (size - 1)));
  }
  return window;
}

function msToSmp(ms: number): number {
  return Math.round(ms * SAMPLE_RATE / 1000);
}

// ==================== 数据类型 ====================

// VIS 解码结果记录（用于 UI 展示）
class VISRecord {
  code: number = 0;
  bitString: string = '';
  modeName: string = '';
  isValid: boolean = false;
  timestamp: number = 0;
}

// 解码任务
class DecodeJob {
  kind: number = JOB_PIXELS;
  line: number = 0;          // 行号（PD 模式为组号）
  channel: number = 0;       // 目标通道：0/1/2
  startSample: number = 0;   // 数据起始（RUN_END: 平台起点；SYNC: 预测起点；PIXELS: 扫描段起点）
  dueSample: number = 0;     // 任务可执行条件：totalSamples >= dueSample
  pixelCount: number = 0;    // 像素数（全宽或半宽色度）
}

// 解码模式规格
class DecodedModeSpec {
  pickerKey: string = '';
  name: string = '';
  visCode: number = 0;
  width: number = 0;
  height: number = 0;
  family: number = FAMILY_MARTIN;
  colorMode: number = COLOR_RGB;
  scanMs: number = 0;        // 单通道扫描时长（Martin/Scottie/Wrasse/PD）
  syncMs: number = 0;        // 行同步脉冲时长
  lineMs: number = 0;        // 同步到同步周期（PD 为组周期）
  runLeadMs: number = 0;     // VIS 停止位之后行0前的 1200Hz 时长（起始同步脉冲）
  isRobot36: boolean = false;
  transmissionSec: number = 0;
}

// ==================== 模式表 ====================

class DecodeModeTable {
  private static specs: DecodedModeSpec[] = [];
  private static inited: boolean = false;

  static init(): void {
    if (DecodeModeTable.inited) return;
    DecodeModeTable.inited = true;
    const add = (pickerKey: string, name: string, visCode: number, width: number, height: number,
      family: number, colorMode: number, scanMs: number, syncMs: number, lineMs: number,
      runLeadMs: number, isRobot36: boolean, transmissionSec: number): void => {
      const spec = new DecodedModeSpec();
      spec.pickerKey = pickerKey;
      spec.name = name;
      spec.visCode = visCode;
      spec.width = width;
      spec.height = height;
      spec.family = family;
      spec.colorMode = colorMode;
      spec.scanMs = scanMs;
      spec.syncMs = syncMs;
      spec.lineMs = lineMs;
      spec.runLeadMs = runLeadMs;
      spec.isRobot36 = isRobot36;
      spec.transmissionSec = transmissionSec;
      DecodeModeTable.specs.push(spec);
    };
    // Martin：sync 4.862 + porch 0.572 + 3×(scan+sep0.572)
    add('Martin-M1', 'Martin M1', 44, 320, 256, FAMILY_MARTIN, COLOR_RGB, 146.432, 4.862, 446.446, 4.862, false, 114.3);
    add('Martin-M2', 'Martin M2', 40, 320, 256, FAMILY_MARTIN, COLOR_RGB, 73.216, 4.862, 226.798, 4.862, false, 58.06);
    // Scottie：行中间同步（位于 B 和 R 之间），行0 前有 9ms 起始同步
    add('Scottie-S1', 'Scottie S1', 60, 320, 256, FAMILY_SCOTTIE, COLOR_RGB, 138.240, 9.0, 428.220, 9.0, false, 109.6);
    add('Scottie-S2', 'Scottie S2', 56, 320, 256, FAMILY_SCOTTIE, COLOR_RGB, 88.064, 9.0, 277.692, 9.0, false, 71.1);
    add('Scottie-DX', 'Scottie DX', 76, 320, 256, FAMILY_SCOTTIE, COLOR_RGB, 345.600, 9.0, 1050.300, 9.0, false, 268.9);
    // Wrasse SC2-180：sync 5.5225 + porch 0.5 + R-G-B 连续无分隔
    add('Wrasse-SC2-180', 'Wrasse SC2-180', 55, 320, 256, FAMILY_WRASSE, COLOR_RGB, 235.000, 5.5225, 711.0225, 5.5225, false, 182.0);
    // Robot 36/72（YUV，半宽色度）
    add('Robot-36', 'Robot 36', 8, 320, 240, FAMILY_ROBOT, COLOR_YUV, 44.0, 9.0, 150.0, 9.0, true, 36.0);
    add('Robot-72', 'Robot 72', 12, 320, 240, FAMILY_ROBOT, COLOR_YUV, 69.0, 9.0, 300.0, 9.0, false, 72.0);
    // PD 系列（YUV，两行一组，半宽色度）
    add('PD-50', 'PD 50', 93, 320, 256, FAMILY_PD, COLOR_YUV, 91.520, 20.0, 388.160, 20.0, false, 49.7);
    add('PD-90', 'PD 90', 99, 320, 256, FAMILY_PD, COLOR_YUV, 170.240, 20.0, 703.040, 20.0, false, 90.0);
    add('PD-120', 'PD 120', 95, 640, 496, FAMILY_PD, COLOR_YUV, 121.600, 20.0, 508.480, 20.0, false, 126.1);
    add('PD-160', 'PD 160', 98, 512, 400, FAMILY_PD, COLOR_YUV, 195.584, 20.0, 804.416, 20.0, false, 160.9);
    add('PD-180', 'PD 180', 96, 320, 256, FAMILY_PD, COLOR_YUV, 183.040, 20.0, 754.240, 20.0, false, 187.1);
    add('PD-240', 'PD 240', 97, 640, 496, FAMILY_PD, COLOR_YUV, 244.480, 20.0, 1000.000, 20.0, false, 248.0);
    add('PD-290', 'PD 290', 94, 800, 616, FAMILY_PD, COLOR_YUV, 228.800, 20.0, 937.280, 20.0, false, 288.7);
  }

  static findByVisCode(code: number): DecodedModeSpec | null {
    DecodeModeTable.init();
    for (const spec of DecodeModeTable.specs) {
      if (spec.visCode === code) return spec;
    }
    return null;
  }

  static findByPickerKey(key: string): DecodedModeSpec | null {
    DecodeModeTable.init();
    for (const spec of DecodeModeTable.specs) {
      if (spec.pickerKey === key) return spec;
    }
    return null;
  }
}

// ==================== VIS 解码状态机类型 ====================

type VISDecoderState = 'idle' | 'leader1' | 'break_pulse' | 'leader2' | 'vis_start' | 'vis_decoding';

// 单个 VIS bit 的投票桶
class BitVote {
  ones: number = 0;   // 1100Hz 帧数
  zeros: number = 0;  // 1300Hz 帧数
}

// ==================== 解码核心 ====================

class SSTVDecoderCore {
  // FFT 相关
  private fft: FFT = new FFT(FFT_SIZE);
  private hannWindow: Float32Array = createHannWindow(FFT_SIZE);
  private realBuffer: Float32Array = new Float32Array(FFT_SIZE);
  private imagBuffer: Float32Array = new Float32Array(FFT_SIZE);
  private magBuffer: Float32Array = new Float32Array(FFT_SIZE / 2);
  private freqBuffer: Float32Array = new Float32Array(FFT_SIZE / 2);

  // 环形样本缓冲
  private ring: Float32Array = new Float32Array(RING_SIZE);
  private bufferPos: number = 0;
  private samplesSinceLastFFT: number = 0;
  private totalSamples: number = 0;

  // 当前 FFT 帧主频率/功率
  private currentFreq: number = 0;
  private currentPower: number = -100;
  private fftFrameIndex: number = 0;

  // ===== VIS 状态机 =====
  private visState: VISDecoderState = 'idle';
  private visEntryFrame: number = 0;
  private visBitStartSample: number = 0;   // 数据位0起始采样（已补偿窗口延迟）
  private visBitsDecoded: number = 0;
  private visBitVotes: BitVote[] = [];

  // ===== 解码会话 =====
  phase: string = 'idle';                  // idle | decoding | await_line | await_first | done
  private spec: DecodedModeSpec | null = null;
  sessionId: number = -1;
  private manualSession: boolean = false;
  statusText: string = '等待 SSTV 信号...';
  modeName: string = '--';
  progressPct: number = 0;
  imgW: number = 0;
  imgH: number = 0;
  renderQueued: boolean = false;

  // 通道数据（RGB: 0=R 1=G 2=B；YUV: 0=Y 1=R-Y 2=B-Y，色度半宽）
  private ch0: Uint8Array = new Uint8Array(0);
  private ch1: Uint8Array = new Uint8Array(0);
  private ch2: Uint8Array = new Uint8Array(0);
  private chromaWidth: number = 0;

  // 任务队列与调度
  private jobs: DecodeJob[] = [];
  private lastLineScheduled: boolean = false;
  private completedPixelJobs: number = 0;
  private totalPixelJobs: number = 1;
  private firstSyncStartSmp: number = 0;   // 行0同步脉冲名义起点（锚点推算）
  private missStreak: number = 0;
  private syncPowerRef: number = 0;        // 近期有效同步的能量参考（EMA）

  // await 重锁扫描
  private awaitScanPos: number = 0;
  private awaitDeadline: number = 0;
  private noiseEMA: number = 0;

  // VIS 结果
  visResults: VISRecord[] = [];
  readonly MAX_VIS_RESULTS: number = 10;

  // 回调（节流）
  onUpdate: (() => void) | null = null;
  private lastNotify: number = 0;

  // 像素比值反演 LUT（按窗口长度缓存）
  private ratioLUTCache: Map<number, Float32Array> = new Map();

  constructor() {
    for (let i = 0; i < FFT_SIZE / 2; i++) {
      this.freqBuffer[i] = i * SAMPLE_RATE / FFT_SIZE;
    }
    DecodeModeTable.init();
  }

  reset(): void {
    this.bufferPos = 0;
    this.samplesSinceLastFFT = 0;
    this.totalSamples = 0;
    this.ring.fill(0);
    this.fftFrameIndex = 0;
    this.currentFreq = 0;
    this.currentPower = -100;
    this.visState = 'idle';
    this.visBitVotes = [];
    this.visBitsDecoded = 0;
    this.visEntryFrame = 0;
    this.visBitStartSample = 0;
    this.visResults = [];
    this.jobs = [];
    this.spec = null;
    this.phase = 'idle';
    this.manualSession = false;
    this.modeName = '--';
    this.progressPct = 0;
    this.imgW = 0;
    this.imgH = 0;
    this.statusText = '等待 SSTV 信号...';
    this.lastLineScheduled = false;
    this.completedPixelJobs = 0;
    this.totalPixelJobs = 1;
    this.missStreak = 0;
    this.syncPowerRef = 0;
    this.awaitScanPos = 0;
    this.awaitDeadline = 0;
    this.noiseEMA = 0;
    this.sessionId++;
    this.renderQueued = false;
    this.notify(true);
  }

  // ==================== 样本输入 ====================

  processSamples(samples: Int16Array): void {
    for (let i = 0; i < samples.length; i++) {
      this.ring[this.bufferPos] = samples[i] / 32768.0;
      this.bufferPos = (this.bufferPos + 1) & RING_MASK;
      this.samplesSinceLastFFT++;
      this.totalSamples++;

      if (this.samplesSinceLastFFT >= HOP_SIZE) {
        this.samplesSinceLastFFT = 0;
        this.performFFT();
      }
    }
    this.runJobs();
    this.runAwait();
  }

  private performFFT(): void {
    for (let i = 0; i < FFT_SIZE; i++) {
      const idx = (this.bufferPos + i) & RING_MASK;
      this.realBuffer[i] = this.ring[idx] * this.hannWindow[i];
      this.imagBuffer[i] = 0;
    }

    this.fft.forward(this.realBuffer, this.imagBuffer);
    this.fft.magnitude(this.realBuffer, this.imagBuffer, this.magBuffer);

    let peakFreq = 0;
    let peakPower = -Infinity;
    for (let i = 0; i < FFT_SIZE / 2; i++) {
      const freq = this.freqBuffer[i];
      if (freq >= 800 && freq <= 2800) {
        const db = 20 * Math.log10(this.magBuffer[i] + 1e-10);
        if (db > peakPower) {
          peakPower = db;
          peakFreq = freq;
        }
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

    this.currentFreq = peakFreq;
    this.currentPower = peakPower;

    this.processVISDecoder();
    this.fftFrameIndex++;
  }

  // ==================== VIS 解码状态机 ====================
  // LEADER1(1900Hz) → BREAK(1200Hz 10ms) → LEADER2(1900Hz) →
  // START(1200Hz 30ms) → 7×DATA + 1×PARITY(各30ms, LSB first)

  private isFreqNear(freq: number, target: number): boolean {
    return Math.abs(freq - target) <= FREQ_TOLERANCE;
  }

  private isFreqVisBit(freq: number, power: number): boolean {
    if (power <= PEAK_THRESHOLD_DB) return false;
    const dBit1 = Math.abs(freq - FREQ_VIS_BIT_1);
    const dBit0 = Math.abs(freq - FREQ_VIS_BIT_0);
    return dBit1 <= FREQ_TOLERANCE || dBit0 <= FREQ_TOLERANCE;
  }

  private voteFreqToBucket(freq: number, bucket: BitVote): void {
    const dBit1 = Math.abs(freq - FREQ_VIS_BIT_1);
    const dBit0 = Math.abs(freq - FREQ_VIS_BIT_0);
    const dSync = Math.abs(freq - FREQ_SYNC);

    if (dBit1 <= dBit0 && dBit1 <= dSync && dBit1 <= FREQ_TOLERANCE) {
      bucket.ones++;    // 1100Hz → bit = 1（标准约定）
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
        if (elapsedFrames > 170) {
          this.visState = 'idle';
        }
      } else if (isSync) {
        if (elapsedFrames >= 25) {   // 兼容 Wrasse 100ms leader（约34帧）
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
        if (elapsedFrames > 170) {
          this.visState = 'idle';
        }
      } else if (isSync) {
        if (elapsedFrames >= 25) {
          this.visState = 'vis_start';
          this.visEntryFrame = frame;
        } else {
          this.visState = 'idle';
        }
      } else {
        this.visState = 'idle';
      }

    } else if (this.visState === 'vis_start') {
      // 等待频率从 1200Hz 变为 1100/1300Hz，即数据位0开始
      if (this.isFreqVisBit(freq, power)) {
        // 补偿 FFT 窗口延迟：频率变化发生在 FFT_SIZE/2 样本之前
        this.visBitStartSample = this.totalSamples - Math.floor(FFT_SIZE / 2);
        this.visBitVotes = [];
        for (let i = 0; i < VIS_DATA_SLOTS; i++) {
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
      this.voteFreqToBucket(freq, this.visBitVotes[this.visBitsDecoded]);

      const samplesInBit = this.totalSamples - this.visBitStartSample;
      if (samplesInBit >= SAMPLES_PER_BIT) {
        this.visBitStartSample += SAMPLES_PER_BIT; // 保留余数
        this.visBitsDecoded++;

        if (this.visBitsDecoded >= VIS_DATA_SLOTS) {
          this.finalizeVISDecode();
          this.visState = 'idle';
        }
      }

      if (elapsedFrames > 200) {
        this.visState = 'idle';
      }
    }
  }

  // VIS 解码完成：多数表决 → 双约定模式匹配（标准 1100Hz=1 优先，失败回退本机编码器约定）
  private finalizeVISDecode(): void {
    const votes = this.visBitVotes;
    if (votes.length < VIS_DATA_SLOTS) return;

    const bits: number[] = [];
    let bitString = '';
    for (let i = 0; i < VIS_DATA_SLOTS; i++) {
      const b = votes[i].ones > votes[i].zeros ? 1 : 0;
      bits.push(b);
      if (i < VIS_DATA_SLOTS - 1) {
        bitString += b.toString();
      }
    }

    // 标准约定：1100Hz=1，LSB first，7 个数据位
    let codeStd = 0;
    let xorData = 0;
    let onesCount = 0;
    for (let i = 0; i < 7; i++) {
      if (bits[i] === 1) {
        codeStd |= 1 << i;
        xorData ^= 1;
        onesCount++;
      }
    }
    const parityBit = bits[VIS_DATA_SLOTS - 1];

    const record = new VISRecord();
    record.timestamp = Date.now();
    record.bitString = bitString;

    // 模式匹配：标准约定优先，回退本机编码器约定（位取反 code ^ 0x7F）
    let spec: DecodedModeSpec | null = DecodeModeTable.findByVisCode(codeStd);
    let valid: boolean;
    if (spec !== null) {
      // 标准偶校验：数据位 XOR 应等于校验位
      valid = (xorData === parityBit);
      record.code = codeStd;
      record.modeName = spec.name;
    } else {
      const codeInv = codeStd ^ 0x7F;
      spec = DecodeModeTable.findByVisCode(codeInv);
      if (spec !== null) {
        // 本机编码器约定：1300Hz=1，校验位 = 1当1的个数为偶数
        const invOnes = 7 - onesCount;
        const invParity = 1 - parityBit;
        valid = (invParity === (invOnes % 2 === 0 ? 1 : 0));
        record.code = codeInv;
        record.modeName = spec.name;
      } else {
        valid = (xorData === parityBit);
        record.code = codeStd;
        record.modeName = `未知(VIS=${codeStd})`;
      }
    }

    record.isValid = valid;
    this.visResults.unshift(record);
    if (this.visResults.length > this.MAX_VIS_RESULTS) {
      this.visResults.pop();
    }

    // 空闲或已完成时，自动开启新解码会话
    if (spec !== null && (this.phase === 'idle' || this.phase === 'done')) {
      this.startSession(spec, this.visBitStartSample - (VIS_DATA_SLOTS - 1) * SAMPLES_PER_BIT);
    }
    this.notify(true);
  }

  // ==================== 会话管理 ====================

  private startSession(spec: DecodedModeSpec, visAnchor: number): void {
    this.spec = spec;
    this.manualSession = false;
    this.sessionId++;
    this.phase = 'decoding';
    this.modeName = spec.name;
    this.statusText = `检测到 ${spec.name}，正在解码...`;
    this.imgW = spec.width;
    this.imgH = spec.height;

    // 分配通道缓冲
    const wh = spec.width * spec.height;
    this.chromaWidth = Math.ceil(spec.width / 2);
    const cwH = this.chromaWidth * spec.height;
    if (spec.colorMode === COLOR_YUV) {
      this.ch0 = new Uint8Array(wh);
      this.ch1 = new Uint8Array(cwH);
      this.ch2 = new Uint8Array(cwH);
      this.ch0.fill(127);
      this.ch1.fill(128);
      this.ch2.fill(128);
    } else {
      this.ch0 = new Uint8Array(wh);
      this.ch1 = new Uint8Array(wh);
      this.ch2 = new Uint8Array(wh);
      this.ch0.fill(127);
      this.ch1.fill(127);
      this.ch2.fill(127);
    }

    // 任务总量估算（进度条用）
    if (spec.family === FAMILY_ROBOT) {
      this.totalPixelJobs = spec.isRobot36 ? 2 * spec.height : 3 * spec.height;
    } else if (spec.family === FAMILY_PD) {
      this.totalPixelJobs = 2 * spec.height;
    } else {
      this.totalPixelJobs = 3 * spec.height;
    }
    this.completedPixelJobs = 0;
    this.progressPct = 0;
    this.missStreak = 0;
    this.syncPowerRef = 0;
    this.lastLineScheduled = false;
    this.jobs = [];

    // 锚点：visAnchor 为数据位0起始 → 停止位起点 = visAnchor + 8×1323
    const runStart = visAnchor + VIS_DATA_SLOTS * SAMPLES_PER_BIT;
    this.firstSyncStartSmp = runStart + SAMPLES_PER_BIT; // 行0同步脉冲名义起点

    const job = new DecodeJob();
    job.kind = JOB_RUN_END;
    job.line = 0;
    job.startSample = runStart;
    job.dueSample = runStart + SAMPLES_PER_BIT + msToSmp(spec.runLeadMs) + msToSmp(SYNC_SEARCH_MARGIN_MS);
    this.pushJob(job);
    this.notify(true);
  }

  // 手动锁定解码（用户指定模式，等待下一个有效同步脉冲）
  startManualDecode(spec: DecodedModeSpec): boolean {
    if (this.phase === 'decoding' || this.phase === 'await_line' || this.phase === 'await_first') {
      return false;
    }
    this.spec = spec;
    this.manualSession = true;
    this.sessionId++;
    this.phase = 'await_first';
    this.modeName = spec.name;
    this.statusText = `手动模式 ${spec.name}，正在搜索同步脉冲...`;
    this.imgW = spec.width;
    this.imgH = spec.height;

    const wh = spec.width * spec.height;
    this.chromaWidth = Math.ceil(spec.width / 2);
    const cwH = this.chromaWidth * spec.height;
    if (spec.colorMode === COLOR_YUV) {
      this.ch0 = new Uint8Array(wh);
      this.ch1 = new Uint8Array(cwH);
      this.ch2 = new Uint8Array(cwH);
      this.ch0.fill(127);
      this.ch1.fill(128);
      this.ch2.fill(128);
    } else {
      this.ch0 = new Uint8Array(wh);
      this.ch1 = new Uint8Array(wh);
      this.ch2 = new Uint8Array(wh);
      this.ch0.fill(127);
      this.ch1.fill(127);
      this.ch2.fill(127);
    }

    if (spec.family === FAMILY_ROBOT) {
      this.totalPixelJobs = spec.isRobot36 ? 2 * spec.height : 3 * spec.height;
    } else if (spec.family === FAMILY_PD) {
      this.totalPixelJobs = 2 * spec.height;
    } else {
      this.totalPixelJobs = 3 * spec.height;
    }
    this.completedPixelJobs = 0;
    this.progressPct = 0;
    this.missStreak = 0;
    this.syncPowerRef = 0;
    this.lastLineScheduled = false;
    this.jobs = [];
    this.firstSyncStartSmp = this.totalSamples;
    this.awaitScanPos = this.totalSamples;
    this.awaitDeadline = 0; // 手动模式不超时
    this.noiseEMA = 0;
    this.notify(true);
    return true;
  }

  private finishSession(msg: string): void {
    this.phase = 'done';
    this.statusText = msg;
    this.progressPct = 100;
    this.jobs = [];
    this.notify(true);
  }

  private notify(force: boolean): void {
    const now = Date.now();
    if (force || now - this.lastNotify >= 200) {
      this.lastNotify = now;
      this.renderQueued = true;
      if (this.onUpdate !== null) {
        this.onUpdate();
      }
    }
  }

  // ==================== Goertzel 频率能量 ====================

  private goertzelAt(start: number, len: number, freq: number): number {
    if (len <= 0 || start < 0) return 0;
    if (start + len > this.totalSamples) return 0;
    if (start < this.totalSamples - RING_SIZE) return 0;
    const w = 2 * Math.PI * freq / SAMPLE_RATE;
    const coeff = 2 * Math.cos(w);
    let s1 = 0;
    let s2 = 0;
    for (let i = 0; i < len; i++) {
      const x = this.ring[(start + i) & RING_MASK];
      const s0 = x + coeff * s1 - s2;
      s2 = s1;
      s1 = s0;
    }
    return s1 * s1 + s2 * s2 - coeff * s1 * s2;
  }

  // ==================== 像素比值反演 LUT ====================
  // 对给定窗口长度 N，预计算每个像素值 v 的理论功率比值
  // r(v) = P1500(f) / (P1500(f) + P2300(f))，其中 f = 1500 + 800×v/255

  private dirichletPower(deltaHz: number, n: number): number {
    const x = Math.PI * deltaHz / SAMPLE_RATE;
    const num = Math.sin(Math.PI * n * deltaHz / SAMPLE_RATE);
    const den = Math.sin(x);
    if (Math.abs(den) < 1e-12) {
      return Math.abs(Math.PI * n * deltaHz / SAMPLE_RATE) < 1e-9 ? 1 : 0;
    }
    const d = num / (n * den);
    return d * d;
  }

  private getRatioLUT(n: number): Float32Array {
    const cached = this.ratioLUTCache.get(n);
    if (cached !== undefined) return cached;
    const lut = new Float32Array(256);
    let prev = 2; // 大于1，保证首项不被截断
    for (let v = 0; v < 256; v++) {
      const f = FREQ_BLACK + 800 * v / 255;
      const pB = this.dirichletPower(f - FREQ_BLACK, n);
      const pW = this.dirichletPower(f - FREQ_WHITE, n);
      const total = pB + pW;
      let r = total > 1e-12 ? pB / total : 0.5;
      if (r > prev) r = prev; // 强制非递增
      lut[v] = r;
      prev = r;
    }
    this.ratioLUTCache.set(n, lut);
    return lut;
  }

  private valueFromRatio(r: number, lut: Float32Array): number {
    if (r >= lut[0]) return 0;
    if (r <= lut[255]) return 255;
    let lo = 0;
    let hi = 255;
    while (hi - lo > 1) {
      const mid = (lo + hi) >> 1;
      if (lut[mid] >= r) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    const r0 = lut[lo];
    const r1 = lut[hi];
    if (r0 - r1 < 1e-9) return lo;
    const t = (r0 - r) / (r0 - r1);
    return lo + t * (hi - lo);
  }

  // ==================== 任务调度 ====================

  private pushJob(job: DecodeJob): void {
    let i = this.jobs.length;
    while (i > 0 && this.jobs[i - 1].dueSample > job.dueSample) {
      i--;
    }
    this.jobs.splice(i, 0, job);
  }

  private runJobs(): void {
    while (this.jobs.length > 0 && this.jobs[0].dueSample <= this.totalSamples) {
      const job = this.jobs.shift();
      if (job === undefined) break;
      this.executeJob(job);
    }
    if (this.phase === 'decoding' && this.lastLineScheduled && this.jobs.length === 0) {
      this.finishSession('解码完成');
    }
  }

  private executeJob(job: DecodeJob): void {
    if (job.kind === JOB_RUN_END) {
      this.executeRunEnd(job);
    } else if (job.kind === JOB_SYNC) {
      this.executeSync(job);
    } else {
      this.executePixels(job);
    }
    this.notify(false);
  }

  // 行0：找 1200Hz 平台（VIS 停止位 + 行0起始同步脉冲相连）的末端
  private executeRunEnd(job: DecodeJob): void {
    const spec = this.spec;
    if (spec === null) return;
    const runStart = job.startSample;
    const slack = msToSmp(VIS_ANCHOR_SLACK_MS);
    const runLenSmp = SAMPLES_PER_BIT + msToSmp(spec.runLeadMs);
    const searchStart = runStart - slack;
    const searchEnd = runStart + runLenSmp + msToSmp(SYNC_SEARCH_MARGIN_MS);

    let maxP = 0;
    for (let pos = searchStart; pos + SYNC_SEARCH_WINDOW <= searchEnd; pos += SYNC_STEP) {
      const p = this.goertzelAt(pos, SYNC_SEARCH_WINDOW, FREQ_SYNC);
      if (p > maxP) maxP = p;
    }
    if (maxP <= 0) {
      // 无有效平台：回退名义位置继续
      this.scheduleFromRunEnd(runStart + runLenSmp);
      return;
    }

    // 找平台末窗（最后一个 ≥0.85×maxP 的窗口）
    let lastWin = searchStart;
    for (let pos = searchStart; pos + SYNC_SEARCH_WINDOW <= searchEnd; pos += SYNC_STEP) {
      const p = this.goertzelAt(pos, SYNC_SEARCH_WINDOW, FREQ_SYNC);
      if (p >= maxP * 0.85) lastWin = pos;
    }

    // 精化：1200Hz 结束边界（前后差分最大）
    let best = lastWin;
    let bestScore = -Infinity;
    const refStart = Math.max(searchStart, lastWin - SYNC_SEARCH_WINDOW);
    const refEnd = lastWin + SYNC_SEARCH_WINDOW;
    for (let c = refStart; c <= refEnd; c += REFINE_STEP) {
      const pBef = this.goertzelAt(c - SYNC_REFINE_WINDOW, SYNC_REFINE_WINDOW, FREQ_SYNC);
      const pAft = this.goertzelAt(c, SYNC_REFINE_WINDOW, FREQ_SYNC);
      const score = pBef - pAft;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    this.scheduleFromRunEnd(best);
  }

  // 平台末端确定后，按模式家族调度行0（Scottie 行0 特殊：中同步位置可确定性推算）
  private scheduleFromRunEnd(runEnd: number): void {
    const spec = this.spec;
    if (spec === null) return;
    if (spec.family === FAMILY_SCOTTIE) {
      const sep = msToSmp(1.5);
      const scanSmp = msToSmp(spec.scanMs);
      const g0 = runEnd + sep;
      this.pushPixels(0, 1, g0, scanSmp, spec.width);            // G(0)
      this.pushPixels(0, 2, g0 + sep + scanSmp, scanSmp, spec.width); // B(0)
      const r0 = g0 + 2 * sep + 2 * scanSmp + msToSmp(9) + sep;  // 行0中同步(9ms)+分隔后
      this.pushPixels(0, 0, r0, scanSmp, spec.width);            // R(0)
      if (1 < spec.height) {
        const g1 = r0 + scanSmp + sep;
        this.pushPixels(1, 1, g1, scanSmp, spec.width);          // G(1)
        this.pushPixels(1, 2, g1 + scanSmp, scanSmp, spec.width); // B(1)
        this.pushSync(1, g1 + 2 * scanSmp);
      } else {
        this.lastLineScheduled = true;
      }
    } else {
      // Martin/Wrasse/Robot/PD：平台末端即行0同步末端
      this.scheduleChannelsForSync(0, runEnd - msToSmp(spec.syncMs), runEnd);
    }
  }

  // 执行 SYNC 任务：在预测位置 ±8ms 搜索 1200Hz 同步脉冲
  private executeSync(job: DecodeJob): void {
    const spec = this.spec;
    if (spec === null) return;
    const margin = msToSmp(SYNC_SEARCH_MARGIN_MS);
    const syncSmp = msToSmp(spec.syncMs);
    const searchStart = job.startSample - margin;
    const searchEnd = job.startSample + margin + syncSmp;
    if (searchStart < this.totalSamples - RING_SIZE) {
      this.handleSyncMiss(job);
      return;
    }

    let wBest = -1;
    let maxP = 0;
    for (let pos = searchStart; pos + SYNC_SEARCH_WINDOW <= searchEnd; pos += SYNC_STEP) {
      const p = this.goertzelAt(pos, SYNC_SEARCH_WINDOW, FREQ_SYNC);
      if (p > maxP) {
        maxP = p;
        wBest = pos;
      }
    }
    if (wBest < 0 || maxP <= 0) {
      this.handleSyncMiss(job);
      return;
    }

    // 质量双校验：p1200 必须同时显著高于 p1500 和 p2300
    const pB = this.goertzelAt(wBest, SYNC_SEARCH_WINDOW, FREQ_BLACK);
    const pW = this.goertzelAt(wBest, SYNC_SEARCH_WINDOW, FREQ_WHITE);
    if (!(maxP > 1.5 * pB && maxP > 1.5 * pW)) {
      this.handleSyncMiss(job);
      return;
    }
    // 能量参考校验（防止噪声尖峰被当作同步）
    if (this.syncPowerRef > 0 && maxP < 0.12 * this.syncPowerRef) {
      this.handleSyncMiss(job);
      return;
    }

    // 精化同步起点：非1200→1200 边界
    let best = wBest;
    let bestScore = -Infinity;
    const candStart = Math.max(searchStart, wBest - SYNC_SEARCH_WINDOW);
    const candEnd = Math.min(searchEnd - SYNC_REFINE_WINDOW, wBest + syncSmp);
    for (let c = candStart; c <= candEnd; c += REFINE_STEP) {
      const pBef = this.goertzelAt(c - SYNC_REFINE_WINDOW, SYNC_REFINE_WINDOW, FREQ_SYNC);
      const pAft = this.goertzelAt(c, SYNC_REFINE_WINDOW, FREQ_SYNC);
      const score = pAft - pBef;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }

    this.missStreak = 0;
    this.syncPowerRef = this.syncPowerRef > 0 ? 0.7 * this.syncPowerRef + 0.3 * maxP : maxP;
    const syncStart = best;
    const syncEnd = syncStart + syncSmp;
    this.scheduleChannelsForSync(job.line, syncStart, syncEnd);
  }

  private handleSyncMiss(job: DecodeJob): void {
    const spec = this.spec;
    if (spec === null) return;
    this.missStreak++;
    if (this.missStreak <= MISS_LIMIT) {
      this.pushSync(job.line + 1, job.startSample + msToSmp(spec.lineMs));
      if (this.missStreak === 4) {
        this.statusText = '信号弱，正在跟踪同步...';
      }
    } else {
      this.phase = 'await_line';
      this.statusText = '信号丢失，正在重新搜索同步...';
      this.awaitScanPos = job.startSample + msToSmp(spec.lineMs) - msToSmp(SYNC_SEARCH_MARGIN_MS);
      this.awaitDeadline = this.manualSession ? 0 : this.totalSamples + AWAIT_TIMEOUT_MS * SAMPLE_RATE / 1000;
      this.noiseEMA = 0;
      this.notify(true);
    }
  }

  // ==================== await 重锁扫描 ====================
  // 增量扫描新到达的样本，寻找满足以下全部条件的同步脉冲候选：
  // 1. p1200 > 6×噪声EMA 且 > 绝对下限
  // 2. p1200 > 1.5×p1500 且 > 1.5×p2300（排除扫描段信号）
  // 3. 同步结束后能量显著下降（按时结束，排除 VIS 停止位等长 1200Hz 段）

  private runAwait(): void {
    if (this.phase !== 'await_line' && this.phase !== 'await_first') return;
    const spec = this.spec;
    if (spec === null) return;

    // 超时（自动模式）
    if (this.awaitDeadline > 0 && this.totalSamples > this.awaitDeadline) {
      this.finishSession('信号丢失，解码中止');
      return;
    }

    const syncSmp = msToSmp(spec.syncMs);
    let pos = this.awaitScanPos;
    while (pos + AWAIT_WINDOW <= this.totalSamples) {
      const pS = this.goertzelAt(pos, AWAIT_WINDOW, FREQ_SYNC);
      this.noiseEMA = 0.97 * this.noiseEMA + 0.03 * pS;
      const floor = Math.max(6 * this.noiseEMA, AWAIT_P_FLOOR);
      if (pS > floor) {
        const pB = this.goertzelAt(pos, AWAIT_WINDOW, FREQ_BLACK);
        const pW = this.goertzelAt(pos, AWAIT_WINDOW, FREQ_WHITE);
        if (pS > 1.5 * pB && pS > 1.5 * pW) {
          // 按时结束校验
          const afterStart = pos + syncSmp + 48;
          const pAfter = this.goertzelAt(afterStart, AFTER_CHECK_LEN, FREQ_SYNC);
          if (pAfter < 0.25 * pS) {
            this.lockAwaitSync(pos);
            return;
          }
        }
      }
      pos += AWAIT_STEP;
    }
    this.awaitScanPos = pos;
  }

  // 重锁成功：估算行号并恢复解码
  private lockAwaitSync(syncStart: number): void {
    const spec = this.spec;
    if (spec === null) return;
    let lineIdx = 0;
    if (this.phase === 'await_line') {
      const lineDurSmp = msToSmp(spec.lineMs);
      lineIdx = Math.round((syncStart - this.firstSyncStartSmp) / lineDurSmp);
      if (spec.family === FAMILY_PD) {
        const maxIdx = Math.floor(spec.height / 2) - 1;
        if (lineIdx > maxIdx) lineIdx = maxIdx;
      } else {
        if (lineIdx > spec.height - 1) lineIdx = spec.height - 1;
      }
      if (lineIdx < 0) lineIdx = 0;
    }
    this.phase = 'decoding';
    this.missStreak = 0;
    this.statusText = `已重新锁定同步（行 ${lineIdx}），继续解码...`;
    this.scheduleChannelsForSync(lineIdx, syncStart, syncStart + msToSmp(spec.syncMs));
    this.notify(true);
  }

  // ==================== 通道调度（按模式家族） ====================

  // 找到同步后调度当前行/组的通道扫描与下一次同步
  private scheduleChannelsForSync(line: number, syncStart: number, syncEnd: number): void {
    const spec = this.spec;
    if (spec === null) return;
    const lineDurSmp = msToSmp(spec.lineMs);

    if (spec.family === FAMILY_MARTIN) {
      const scanSmp = msToSmp(spec.scanMs);
      const sep = msToSmp(0.572);
      this.pushPixels(line, 1, syncEnd + sep, scanSmp, spec.width);                 // G
      this.pushPixels(line, 2, syncEnd + sep + scanSmp + sep, scanSmp, spec.width); // B
      this.pushPixels(line, 0, syncEnd + 2 * (scanSmp + sep), scanSmp, spec.width); // R
      this.finishOrNextSync(line, syncStart + lineDurSmp, spec);

    } else if (spec.family === FAMILY_WRASSE) {
      const scanSmp = msToSmp(spec.scanMs);
      const porch = msToSmp(0.5);
      this.pushPixels(line, 0, syncEnd + porch, scanSmp, spec.width);           // R
      this.pushPixels(line, 1, syncEnd + porch + scanSmp, scanSmp, spec.width); // G
      this.pushPixels(line, 2, syncEnd + porch + 2 * scanSmp, scanSmp, spec.width); // B
      this.finishOrNextSync(line, syncStart + lineDurSmp, spec);

    } else if (spec.family === FAMILY_SCOTTIE) {
      // syncStart 为该行中同步（位于 B 和 R 之间）
      const scanSmp = msToSmp(spec.scanMs);
      const sep = msToSmp(1.5);
      const rStart = syncEnd + sep;
      this.pushPixels(line, 0, rStart, scanSmp, spec.width); // R(line)
      if (line + 1 < spec.height) {
        const gNext = rStart + scanSmp + sep;
        this.pushPixels(line + 1, 1, gNext, scanSmp, spec.width);          // G(line+1)
        this.pushPixels(line + 1, 2, gNext + scanSmp, scanSmp, spec.width); // B(line+1)
        this.pushSync(line + 1, gNext + 2 * scanSmp);
      } else {
        this.lastLineScheduled = true;
      }

    } else if (spec.family === FAMILY_ROBOT) {
      if (spec.isRobot36) {
        this.pushPixels(line, 0, syncEnd + msToSmp(3), msToSmp(88), spec.width); // Y
        const chromaCh = (line % 2 === 0) ? 1 : 2; // 偶行 R-Y，奇行 B-Y
        this.pushPixels(line, chromaCh, syncEnd + msToSmp(97), msToSmp(44), this.chromaWidth);
      } else {
        this.pushPixels(line, 0, syncEnd + msToSmp(3), msToSmp(138), spec.width);  // Y
        this.pushPixels(line, 1, syncEnd + msToSmp(147), msToSmp(69), this.chromaWidth); // R-Y
        this.pushPixels(line, 2, syncEnd + msToSmp(222), msToSmp(69), this.chromaWidth); // B-Y
      }
      this.finishOrNextSync(line, syncStart + lineDurSmp, spec);

    } else if (spec.family === FAMILY_PD) {
      // line 为组号：两行一组
      const scanSmp = msToSmp(spec.scanMs);
      const porch = msToSmp(2.08);
      const oddLine = line * 2;
      const evenLine = oddLine + 1;
      this.pushPixels(oddLine, 0, syncEnd + porch, scanSmp, spec.width);            // Y(奇)
      this.pushPixels(line, 1, syncEnd + porch + scanSmp, scanSmp, this.chromaWidth);   // R-Y
      this.pushPixels(line, 2, syncEnd + porch + 2 * scanSmp, scanSmp, this.chromaWidth); // B-Y
      if (evenLine < spec.height) {
        this.pushPixels(evenLine, 0, syncEnd + porch + 3 * scanSmp, scanSmp, spec.width); // Y(偶)
      }
      if (line + 1 <= Math.floor(spec.height / 2) - 1) {
        this.pushSync(line + 1, syncStart + lineDurSmp);
      } else {
        this.lastLineScheduled = true;
      }
    }
  }

  private finishOrNextSync(line: number, nextSyncStart: number, spec: DecodedModeSpec): void {
    if (line + 1 < spec.height) {
      this.pushSync(line + 1, nextSyncStart);
    } else {
      this.lastLineScheduled = true;
    }
  }

  private pushSync(line: number, predictedStart: number): void {
    const spec = this.spec;
    if (spec === null) return;
    const job = new DecodeJob();
    job.kind = JOB_SYNC;
    job.line = line;
    job.startSample = predictedStart;
    job.dueSample = predictedStart + msToSmp(spec.syncMs) + msToSmp(SYNC_SEARCH_MARGIN_MS);
    this.pushJob(job);
  }

  private pushPixels(line: number, channel: number, startSample: number, lenSmp: number, pixelCount: number): void {
    const job = new DecodeJob();
    job.kind = JOB_PIXELS;
    job.line = line;
    job.channel = channel;
    job.startSample = startSample;
    job.pixelCount = pixelCount;
    job.dueSample = startSample + lenSmp;
    this.pushJob(job);
  }

  // ==================== 像素解码 ====================

  private executePixels(job: DecodeJob): void {
    const spec = this.spec;
    if (spec === null) return;
    const chroma = spec.colorMode === COLOR_YUV && job.channel > 0;
    const target = this.channelArray(job.channel);
    const rowStride = chroma ? this.chromaWidth : spec.width;
    const base = job.line * rowStride;
    if (base + job.pixelCount > target.length) return; // 越界保护

    // 数据已滚出环形缓冲：跳过（保留灰色）
    if (job.dueSample < this.totalSamples - RING_SIZE) {
      this.completedPixelJobs++;
      return;
    }

    // 每像素窗口长度：扫描时长/像素数，下限 48 样本
    let n = Math.floor((job.dueSample - job.startSample) / job.pixelCount);
    if (n < MIN_GOERTZEL_WINDOW) n = MIN_GOERTZEL_WINDOW;
    const lut = this.getRatioLUT(n);
    const segLen = job.dueSample - job.startSample;

    for (let i = 0; i < job.pixelCount; i++) {
      let start = job.startSample + Math.floor(i * segLen / job.pixelCount);
      if (start + n > job.startSample + segLen) {
        start = job.startSample + segLen - n; // clamp 到通道段边界
      }
      const pB = this.goertzelAt(start, n, FREQ_BLACK);
      const pW = this.goertzelAt(start, n, FREQ_WHITE);
      const total = pB + pW;
      let v: number;
      if (total < 1e-9) {
        v = 127;
      } else {
        v = this.valueFromRatio(pB / total, lut);
      }
      let iv = Math.round(v);
      if (iv < 0) iv = 0;
      if (iv > 255) iv = 255;
      target[base + i] = iv;
    }

    this.completedPixelJobs++;
    const pct = Math.floor(this.completedPixelJobs * 100 / this.totalPixelJobs);
    this.progressPct = pct > 100 ? 100 : pct;
  }

  private channelArray(channel: number): Uint8Array {
    if (channel === 0) return this.ch0;
    if (channel === 1) return this.ch1;
    return this.ch2;
  }

  currentSpec(): DecodedModeSpec | null {
    return this.spec;
  }

  // ==================== 图像合成（BGRA 输出） ====================
  // channel: 0=合成 1/2/3=原始通道灰度
  // 字节序：BGRA_8888（byte0=B, byte1=G, byte2=R, byte3=A）

  composePixels(channel: number): Uint8Array {
    const spec = this.spec;
    const w = this.imgW;
    const h = this.imgH;
    const buf = new Uint8Array(w * h * 4);
    if (spec === null || w <= 0 || h <= 0) return buf;
    const cw = this.chromaWidth;

    if (channel === 0 && spec.colorMode === COLOR_YUV) {
      // YUV 合成（studio swing 逆变换）
      // Robot36：偶行携带 R-Y、奇行携带 B-Y，色度取相邻行；PD：色度取组内偶行
      for (let y = 0; y < h; y++) {
        let ryRow = y;
        let byRow = y;
        if (spec.family === FAMILY_ROBOT && spec.isRobot36) {
          ryRow = (y % 2 === 0) ? y : y - 1;
          byRow = (y % 2 === 0) ? y + 1 : y;
          if (ryRow < 0) ryRow = 0;
          if (byRow > h - 1) byRow = h - 1;
        } else {
          ryRow = y - (y % 2);
          byRow = ryRow;
        }
        for (let x = 0; x < w; x++) {
          const cx = x >> 1;
          const yv = this.ch0[y * w + x];
          const cr = this.ch1[ryRow * cw + cx] - 128;
          const cb = this.ch2[byRow * cw + cx] - 128;
          let r = 1.164 * (yv - 16) + 1.596 * cr;
          let g = 1.164 * (yv - 16) - 0.813 * cr - 0.391 * cb;
          let b = 1.164 * (yv - 16) + 2.018 * cb;
          r = r < 0 ? 0 : (r > 255 ? 255 : r);
          g = g < 0 ? 0 : (g > 255 ? 255 : g);
          b = b < 0 ? 0 : (b > 255 ? 255 : b);
          const off = (y * w + x) * 4;
          buf[off] = Math.round(b);
          buf[off + 1] = Math.round(g);
          buf[off + 2] = Math.round(r);
          buf[off + 3] = 255;
        }
      }
    } else if (channel === 0) {
      // RGB 合成
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const idx = y * w + x;
          const off = idx * 4;
          buf[off] = this.ch2[idx];     // B
          buf[off + 1] = this.ch1[idx]; // G
          buf[off + 2] = this.ch0[idx]; // R
          buf[off + 3] = 255;
        }
      }
    } else {
      // 原始通道灰度图
      const src = this.channelArray(channel - 1);
      const chroma = spec.colorMode === COLOR_YUV && channel > 1;
      const stride = chroma ? cw : w;
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const sx = chroma ? (x >> 1) : x;
          const v = src[y * stride + sx];
          const off = (y * w + x) * 4;
          buf[off] = v;
          buf[off + 1] = v;
          buf[off + 2] = v;
          buf[off + 3] = 255;
        }
      }
    }
    return buf;
  }
}

// ==================== UI 组件 ====================

@Component
export struct sstv_decoder {
  private uiContext: UIContext = this.getUIContext();
  private promptAction: PromptAction = this.uiContext.getPromptAction();
  private context = this.getUIContext().getHostContext() as common.UIAbilityContext;

  @Consume('index') index: NavPathStack;
  @State isListening: boolean = false;
  @State statusMsg: string = '点击开始，等待 SSTV 信号';
  @State modeName: string = '--';
  @State progressPct: number = 0;
  @State visResults: VISRecord[] = [];
  @State previewImage: image.PixelMap | undefined = undefined;
  @State selectedChannel: number = 0;
  @State isDecoding: boolean = false;
  @State channelLabel0: string = '合成';
  @State channelLabel1: string = 'R';
  @State channelLabel2: string = 'G';
  @State channelLabel3: string = 'B';
  @State manualModeName: string = 'Martin M1';

  private core: SSTVDecoderCore = new SSTVDecoderCore();
  private audioCapturer: audio.AudioCapturer | null = null;
  private isRendering: boolean = false;
  private knownSessionId: number = -2;
  private manualSpec: DecodedModeSpec | null = null;
  private manualSelectIndex: number[] = [0, 0];

  // 模式选择器数据（与 SSTVAudioGenerator 一致）
  private modePickerData: TextCascadePickerRangeContent[] = [
    {
      text: 'Martin',
      children: [{ text: 'M1' }, { text: 'M2' }]
    },
    {
      text: 'Scottie',
      children: [{ text: 'S1' }, { text: 'S2' }, { text: 'DX' }]
    },
    {
      text: 'Wrasse',
      children: [{ text: 'SC2-180' }]
    },
    {
      text: 'Robot',
      children: [{ text: '36' }, { text: '72' }]
    },
    {
      text: 'PD',
      children: [
        { text: '50' },
        { text: '90' },
        { text: '120' },
        { text: '160' },
        { text: '180' },
        { text: '240' },
        { text: '290' }
      ]
    }
  ];

  aboutToAppear(): void {
    const spec = DecodeModeTable.findByPickerKey('Martin-M1');
    if (spec !== null) {
      this.manualSpec = spec;
      this.manualModeName = spec.name;
    }
  }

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

    this.core.reset();
    this.knownSessionId = this.core.sessionId;
    this.visResults = [];
    this.previewImage = undefined;
    this.selectedChannel = 0;
    this.isDecoding = false;

    this.core.onUpdate = (): void => {
      this.handleCoreUpdate();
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
        this.core.processSamples(pcm);
      });

      await this.audioCapturer.start();
      this.isListening = true;
      this.statusMsg = '正在监听 SSTV 信号...';
    } catch (e) {
      const errorMsg = e instanceof Error ? e.message : String(e);
      console.error('[SSTVDecoder] 启动失败: ' + errorMsg);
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
      console.error('[SSTVDecoder] 停止失败: ' + errorMsg);
    }
    this.core.onUpdate = null;
    this.isListening = false;
    this.isDecoding = false;
    this.statusMsg = '已停止';
  }

  aboutToDisappear(): void {
    this.stopListening();
  }

  // ==================== 核心状态同步与渲染 ====================

  private handleCoreUpdate(): void {
    this.statusMsg = this.core.statusText;
    this.modeName = this.core.modeName;
    this.progressPct = this.core.progressPct;
    this.visResults = this.core.visResults;
    this.isDecoding = this.core.phase === 'decoding' || this.core.phase === 'await_line'
      || this.core.phase === 'await_first';

    if (this.core.sessionId !== this.knownSessionId) {
      this.knownSessionId = this.core.sessionId;
      this.selectedChannel = 0;
      this.previewImage = undefined;
      this.updateChannelLabels();
    }

    if (this.core.renderQueued) {
      this.core.renderQueued = false;
      this.renderPreview();
    }
  }

  private updateChannelLabels(): void {
    const spec = this.core.currentSpec();
    if (spec === null) {
      this.channelLabel0 = '合成';
      this.channelLabel1 = 'R';
      this.channelLabel2 = 'G';
      this.channelLabel3 = 'B';
      return;
    }
    if (spec.colorMode === COLOR_YUV) {
      this.channelLabel0 = '合成';
      this.channelLabel1 = 'Y';
      this.channelLabel2 = 'R-Y';
      this.channelLabel3 = 'B-Y';
    } else {
      this.channelLabel0 = '合成';
      this.channelLabel1 = 'R';
      this.channelLabel2 = 'G';
      this.channelLabel3 = 'B';
    }
  }

  private async renderPreview(): Promise<void> {
    if (this.isRendering) return;
    if (this.core.sessionId < 0 || this.core.imgW <= 0 || this.core.imgH <= 0) return;
    this.isRendering = true;
    try {
      const buf = this.core.composePixels(this.selectedChannel);
      const opts: image.InitializationOptions = {
        size: { width: this.core.imgW, height: this.core.imgH },
        pixelFormat: image.PixelMapFormat.BGRA_8888
      };
      const pm = await image.createPixelMap(buf.buffer, opts);
      this.previewImage = pm;
    } catch (e) {
      const errorMsg = e instanceof Error ? e.message : String(e);
      console.error('[SSTVDecoder] 渲染失败: ' + errorMsg);
    } finally {
      this.isRendering = false;
    }
  }

  private selectChannel(channel: number): void {
    this.selectedChannel = channel;
    this.renderPreview();
  }

  /** 保存当前解码图像到相册（SaveButton 已获取临时授权后调用） */
  private async savePreview(): Promise<void> {
    if (this.previewImage === undefined) {
      return;
    }
    let packer: image.ImagePacker | null = null;
    try {
      packer = image.createImagePacker();
      const opts: image.PackingOption = { format: 'image/jpeg', quality: 95 };
      const data: ArrayBuffer = await packer.packToData(this.previewImage, opts);
      const helper = photoAccessHelper.getPhotoAccessHelper(this.context);
      const uri = await helper.createAsset(photoAccessHelper.PhotoType.IMAGE, 'jpg');
      const file = await fs.open(uri, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE);
      await fs.write(file.fd, data);
      await fs.close(file.fd);
      this.promptAction.showToast({ message: '已保存至相册' });
    } catch (e) {
      const errorMsg = e instanceof Error ? e.message : String(e);
      this.promptAction.showToast({ message: '保存失败: ' + errorMsg });
    } finally {
      if (packer !== null) {
        try {
          packer.release();
        } catch (_eRel) {
          // 忽略
        }
      }
    }
  }

  // ==================== 手动模式 ====================

  private showManualModePicker(): void {
    this.getUIContext().showTextPickerDialog({
      range: this.modePickerData,
      selected: this.manualSelectIndex,
      onAccept: (value: TextPickerResult) => {
        const category = value.value[0];
        const subMode = value.value[1];
        const key = `${category}-${subMode}`;
        const spec = DecodeModeTable.findByPickerKey(key);
        if (spec !== null) {
          this.manualSpec = spec;
          this.manualModeName = spec.name;
        }
      }
    });
  }

  private startManualDecode(): void {
    if (!this.isListening) {
      this.promptAction.showToast({ message: '请先开始采集' });
      return;
    }
    if (this.manualSpec === null) {
      this.promptAction.showToast({ message: '请先选择模式' });
      return;
    }
    if (this.core.phase === 'decoding' || this.core.phase === 'await_line' || this.core.phase === 'await_first') {
      this.promptAction.showToast({ message: '正在解码中' });
      return;
    }
    const ok = this.core.startManualDecode(this.manualSpec);
    if (!ok) {
      this.promptAction.showToast({ message: '正在解码中' });
      return;
    }
    this.knownSessionId = -2; // 强制刷新会话相关状态
    this.handleCoreUpdate();
  }

  // ==================== UI 构建 ====================

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          // 页面标题
          Text('SSTV 图像解码器')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.font_primary'))
            .margin({ top: 20 })

          // 状态卡
          Column({ space: 6 }) {
            Row({ space: 8 }) {
              Text('模式')
                .fontSize(12)
                .fontColor($r('sys.color.font_secondary'))
                .width(44)
              Text(this.modeName)
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
                .layoutWeight(1)
            }
            .width('100%')

            Text(this.statusMsg)
              .fontSize(13)
              .fontColor($r('sys.color.font_secondary'))
              .width('100%')

            if (this.isDecoding) {
              Progress({ value: this.progressPct, total: 100 })
                .width('100%')
                .height(8)
                .color('#4CAF50')
            }
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('sys.color.comp_background_primary'))
          .borderRadius(12)

          // 解码图像预览
          Column({ space: 8 }) {
            Text('解码图像')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('sys.color.font_primary'))

            if (this.previewImage) {
              Image(this.previewImage)
                .width('100%')
                .height(220)
                .objectFit(ImageFit.Contain)
                .backgroundColor($r('sys.color.background_secondary'))
                .borderRadius(8)

              // 保存到相册（安全控件临时授权，无需权限声明）
              Row() {
                Blank()
                SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE })
                  .height(36)
                  .onClick(async (_event: ClickEvent, result: SaveButtonOnClickResult) => {
                    if (result === SaveButtonOnClickResult.SUCCESS) {
                      await this.savePreview();
                    } else {
                      this.promptAction.showToast({ message: '未获得保存授权' });
                    }
                  })
              }
              .width('100%')
            } else {
              Column() {
                Text('等待解码...')
                  .fontSize(14)
                  .fontColor($r('sys.color.font_tertiary'))
              }
              .width('100%')
              .height(160)
              .justifyContent(FlexAlign.Center)
            }

            // 通道切换按钮
            Row({ space: 8 }) {
              Button(this.channelLabel0)
                .layoutWeight(1)
                .height(32)
                .fontSize(12)
                .backgroundColor(this.selectedChannel === 0 ? '#007DFF' : $r('sys.color.background_secondary'))
                .fontColor(this.selectedChannel === 0 ? Color.White : $r('sys.color.font_primary'))
                .onClick(() => {
                  this.selectChannel(0);
                })
              Button(this.channelLabel1)
                .layoutWeight(1)
                .height(32)
                .fontSize(12)
                .backgroundColor(this.selectedChannel === 1 ? '#007DFF' : $r('sys.color.background_secondary'))
                .fontColor(this.selectedChannel === 1 ? Color.White : $r('sys.color.font_primary'))
                .onClick(() => {
                  this.selectChannel(1);
                })
              Button(this.channelLabel2)
                .layoutWeight(1)
                .height(32)
                .fontSize(12)
                .backgroundColor(this.selectedChannel === 2 ? '#007DFF' : $r('sys.color.background_secondary'))
                .fontColor(this.selectedChannel === 2 ? Color.White : $r('sys.color.font_primary'))
                .onClick(() => {
                  this.selectChannel(2);
                })
              Button(this.channelLabel3)
                .layoutWeight(1)
                .height(32)
                .fontSize(12)
                .backgroundColor(this.selectedChannel === 3 ? '#007DFF' : $r('sys.color.background_secondary'))
                .fontColor(this.selectedChannel === 3 ? Color.White : $r('sys.color.font_primary'))
                .onClick(() => {
                  this.selectChannel(3);
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('sys.color.comp_background_primary'))
          .borderRadius(12)

          // VIS 解码结果
          Column({ space: 4 }) {
            Text('VIS 解码结果')
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('sys.color.font_primary'))
              .width('100%')

            if (this.visResults.length === 0) {
              Text('等待 SSTV 信号...')
                .fontSize(13)
                .fontColor($r('sys.color.font_tertiary'))
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 8, bottom: 8 })
            } else {
              ForEach(this.visResults, (result: VISRecord, index: number) => {
                Row() {
                  Text(result.modeName)
                    .fontSize(15)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(result.isValid ? '#4CAF50' : '#FF9800')
                    .layoutWeight(1)
                  Text(`VIS=${result.code}`)
                    .fontSize(13)
                    .fontColor('#CCCCCC')
                    .margin({ left: 8 })
                  Text(result.bitString)
                    .fontSize(11)
                    .fontColor('#888888')
                    .fontFamily('monospace')
                    .margin({ left: 8 })
                  Text(result.isValid ? '✓' : '✗')
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(result.isValid ? '#4CAF50' : '#FF5722')
                    .margin({ left: 8 })
                }
                .width('100%')
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(8)
                .backgroundColor(index === 0 ? '#1a2a1a' : '#1a1a2e')
                .border({
                  width: index === 0 ? 2 : 1,
                  color: result.isValid ? '#4CAF50' : '#FF9800'
                })
              }, (result: VISRecord, index: number) => `${index}_${result.code}_${result.timestamp}`)
            }
          }
          .width('100%')

          // 手动模式
          Row({ space: 12 }) {
            Column({ space: 4 }) {
              Text('手动模式')
                .fontSize(11)
                .fontColor($r('sys.color.font_tertiary'))
              Text(this.manualModeName)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('sys.color.font_primary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Button('选择模式')
              .height(40)
              .fontSize(13)
              .backgroundColor($r('sys.color.comp_background_secondary'))
              .fontColor($r('sys.color.font_primary'))
              .borderRadius(8)
              .onClick(() => {
                this.showManualModePicker();
              })

            Button('手动锁定')
              .height(40)
              .fontSize(13)
              .backgroundColor('#FF9800')
              .fontColor(Color.White)
              .borderRadius(8)
              .onClick(() => {
                this.startManualDecode();
              })
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('sys.color.comp_background_primary'))
          .borderRadius(12)

          // 开始/停止按钮
          Button(this.isListening ? '停止解码' : '开始解码')
            .width('80%')
            .height(48)
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .type(ButtonType.Capsule)
            .backgroundColor(this.isListening ? '#F44336' : '#4CAF50')
            .onClick(() => {
              if (this.isListening) {
                this.stopListening();
              } else {
                this.startListening();
              }
            })

          // 说明文字
          Text('说明：开始后自动监听并识别 SSTV 信号（VIS 码自动匹配模式）；信号微弱或模式识别失败时，可先用频谱分析器确认模式，再通过手动模式锁定解码。')
            .fontSize(12)
            .fontColor($r('sys.color.font_tertiary'))
            .width('90%')
            .textAlign(TextAlign.Center)
            .margin({ bottom: 20 })
        }
        .width('100%')
        .padding(16)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Auto)
      .edgeEffect(EdgeEffect.Spring)
    }
    .title('SSTV 解码')
    .systemTransition(NavigationSystemTransitionType.FADE)
    .onBackPressed(() => {
      this.index.pop();
      return true;
    })
  }
}
