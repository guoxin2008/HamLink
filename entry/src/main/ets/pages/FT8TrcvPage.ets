/**
 * FT8 收发一体 — TX5DR 风格现代化界面
 * 单页完成：音频采集（麦克风 / ICOM WLAN）→ 瀑布图 → 15 秒时隙解码 →
 * 自动应答状态机 → 时隙对齐发射（可选 CAT PTT）→ QSO 完成自动入日志
 *
 * ⚠️ 合规提醒：实际发射需持有有效业余电台执照并遵守当地法规。
 */
import { ft8RxStart, ft8RxStop, ft8RxProcess, ft8RxDecode, ft8WaveTx, ft8SetDeep } from 'libft8.so';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { RadioMode } from '../common/CatService';
import { Ft8MessageParser, ParsedFt8 } from '../common/Ft8MessageParser';
import { DbService, QsoInput } from '../common/DbService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';
import { Ft8Player } from '../audio/Ft8Player';
import { RadioManager } from '../common/RadioManager';
import { I18n } from '../common/I18n';
import { QuickQsoSheet } from '../components/QuickQsoSheet';

class RxMessage {
  time: string = '';
  snr: number = 0;
  freq: number = 0;
  dt: number = 0;
  msg: string = '';
  parsed: ParsedFt8 | null = null;
}

interface Ft8Band {
  label: string;
  freq: number;
}

interface Ft8AudioOption {
  value: number;
  label: string;
}

const FT8_BANDS: Ft8Band[] = [
  { label: '160m', freq: 1.84 },
  { label: '80m', freq: 3.573 },
  { label: '40m', freq: 7.074 },
  { label: '30m', freq: 10.136 },
  { label: '20m', freq: 14.074 },
  { label: '17m', freq: 18.1 },
  { label: '15m', freq: 21.074 },
  { label: '12m', freq: 24.915 },
  { label: '10m', freq: 28.074 },
  { label: '6m', freq: 50.313 },
  { label: '2m', freq: 144.174 }
];

const AUDIO_OPTIONS: Ft8AudioOption[] = [
  { value: 0, label: '麦克风' },
  { value: 1, label: '电台 WLAN' }
];

/** 发射时隙（FT8 奇偶交替：只在选定时隙发射，间隔 30 秒） */
const SLOT_OPTIONS: string[] = ['偶数时隙', '奇数时隙'];

const QS_IDLE = 'idle';
const QS_CQ = 'cq';
const QS_ANS = 'ans';
const QS_REP = 'rep';
const QS_RREP = 'rrep';
const QS_RR73 = 'rr73';
const QS_73 = '73';

const CHUNK_SAMPLES: number = 1920;
const CHUNK_BYTES: number = CHUNK_SAMPLES * 2;
const SLOT_MS: number = 15000;

/** 数字模式规格（时隙/发射时长/引擎可用性） */
interface DigitalModeSpec {
  label: string;
  slotMs: number;
  txSeconds: number;
  supported: boolean;
  note: string;
}

const DIGITAL_MODES: DigitalModeSpec[] = [
  { label: 'FT8', slotMs: 15000, txSeconds: 12.64, supported: true, note: '15s 时隙' },
  { label: 'FT4', slotMs: 7500, txSeconds: 4.48, supported: false, note: '引擎适配中' },
  { label: 'FT2', slotMs: 3750, txSeconds: 1.9, supported: false, note: '引擎适配中' }
];
const ROWS: number = 93;
const WF_FMIN: number = 200;
const WF_FMAX: number = 3000;

const C_BG = '#0a0f16';
const C_CARD = '#121b26';
const C_CARD2 = '#1a2634';
const C_LINE = '#233246';
const C_TEXT = '#e8eef6';
const C_SUB = '#8ea3ba';
const C_ACCENT = '#22d3ee';
const C_GREEN = '#34d399';
const C_RED = '#f87171';
const C_AMBER = '#fbbf24';
const C_PURPLE = '#a78bfa';

/** FT8 信号报告格式化：钳位到 [-30,+30]，输出 +05/-15 形式 */
function fmtReport(snr: number): string {
  let v = Math.round(snr);
  if (v < -30) {
    v = -30;
  }
  if (v > 30) {
    v = 30;
  }
  const sign = v >= 0 ? '+' : '-';
  const abs = Math.abs(v);
  return sign + (abs < 10 ? '0' + abs.toString() : abs.toString());
}

function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

@Component
export struct FT8TrcvPage {
  @State running: boolean = false;
  @State statusText: string = '待启动';
  @State countdown: number = 0;
  @State slotProgress: number = 0;
  @State utcText: string = '--:--:--';
  @State messages: RxMessage[] = [];
  @State savedIds: Set<string> = new Set();
  @State audioLevel: number = -60;
  @State peakLevel: number = -60;
  @State bandIdx: number = 4;
  @State txTone: number = 800;
  @State txEnabled: boolean = false;
  /** 发射时隙：0=偶数时隙，1=奇数时隙（FT8 交替发射，30s 一轮） */
  @State txParity: number = 0;
  /** 数字模式索引（0=FT8；FT4/FT2 引擎适配中，暂不可选） */
  @State modeIdx: number = 0;
  @State useCat: boolean = false;
  @State radioConnected: boolean = false;
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') @Watch('onExpCatChanged') expCat: boolean = false;
  @State audioSource: number = 0;
  @State myCall: string = '';
  @State myGrid: string = '';
  @State manualMsg: string = '';
  @State qsoState: string = QS_IDLE;
  @State dxCall: string = '';
  @State dxGrid: string = '';
  @State myReport: string = '';
  @State theirReport: string = '';
  @State pendingTx: string = '';
  @State manualTx: boolean = false;
  @State txPlaying: boolean = false;
  @State lastTxMsg: string = '';
  @State cqCount: number = 0;
  @State retryCount: number = 0;
  /** 解码列表过滤：0=全部 1=仅CQ 2=仅我 */
  @State filterMode: number = 0;
  /** 深度解码（原生第二遍：低门限 + 高迭代） */
  @State deepDecode: boolean = true;
  /** 当前时隙奇偶（EVEN/ODD） */
  @State slotEven: boolean = true;
  /** 距下次我方发射时隙的秒数 */
  @State txInSec: number = 0;
  @State showSetup: boolean = true;

  private peakDecay: number = 0;
  private player: Ft8Player = new Ft8Player();
  private mgr: RadioManager = new RadioManager();
  /** 设置持久化 */
  private prefsStore: preferences.Preferences | null = null;
  private capturer: audio.AudioCapturer | null = null;
  private pendingBytes: Uint8Array = new Uint8Array(0);
  private rows: Uint8Array[] = [];
  private nextSlotMs: number = 0;
  private tickTimer: number = -1;
  /** 麦克风是否走了 48kHz 回退（软件 4:1 降采样到 12kHz） */
  private downsample48: boolean = false;
  /** 本次启动已收到的音频回调次数（用于 12k 静默检测） */
  private heardChunks: number = 0;
  /** 本次启动时间（用于 12k 静默检测） */
  private micStartedMs: number = 0;
  /** 是否已做过 12k→48k 自动回退（每轮启动只回退一次） */
  private micFallbackDone: boolean = false;
  /** 原生解码缓冲是否已启动（对齐到 15s 时隙边界后才开始喂数据，采集本身立即开始） */
  private feedReady: boolean = false;
  /** 对齐时刻（epoch ms），到达后 ft8RxStart + 开始喂数据 */
  private alignAtMs: number = 0;
  /** 瀑布图颜色查找表（v>>2 → rgb 字符串，避免每帧数万次字符串拼接） */
  private colorLUT: string[] = [];
  /** 瀑布图上一次重绘时间（节流） */
  private lastWfMs: number = 0;
  /** 有新的瀑布数据待重绘（由 250ms tick 冲刷） */
  private wfDirty: boolean = false;
  private canvasCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private canvasReady: boolean = false;

  /** 关闭实验开关时停用 CAT PTT */
  private onExpCatChanged(): void {
    if (!this.expCat) {
      this.useCat = false;
    }
  }

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    // 瀑布图颜色 LUT：64 级，避免绘制时反复拼 rgb() 字符串
    this.colorLUT = [];
    for (let i = 0; i < 64; i++) {
      this.colorLUT.push(this.colorFor(i / 63));
    }
    this.loadSettings();
    LocationService.getHomeCallsign(ctx).then((c: string) => {
      if (this.myCall === '' && c !== '') {
        this.myCall = c.toUpperCase();
      }
    });
    LocationService.getHomeGrid(ctx).then((g: string) => {
      if (this.myGrid === '' && g !== '') {
        this.myGrid = g.toUpperCase();
      }
    });
    this.radioConnected = this.mgr.isConnected();
  }

  /** 波段联动电台：设置频率（FT8 拨号频率）+ USB + DATA 模式 */
  private async applyBandToRadio(): Promise<void> {
    if (!this.mgr.isConnected()) {
      return;
    }
    const freqHz = Math.round(FT8_BANDS[this.bandIdx].freq * 1000000);
    try {
      const okFreq = await this.mgr.setFrequency(freqHz);
      const okMode = await this.mgr.setMode(RadioMode.USB);
      const okData = await this.mgr.setDataMode(true);
      if (okFreq && okMode && okData) {
        this.statusText = `电台已调谐至 ${FT8_BANDS[this.bandIdx].label} USB-D`;
      } else {
        this.statusText = '电台调谐部分失败，请检查连接';
      }
    } catch (_e) {
      this.statusText = '电台调谐失败';
    }
  }

  /** 读取持久化设置（音调/时隙/波段/音频源/过滤/深度解码） */
  private async loadSettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.prefsStore = await preferences.getPreferences(ctx, 'ft8_settings');
      const p = this.prefsStore;
      const vTone = p.getSync('txTone', 800);
      if (typeof vTone === 'number') {
        this.txTone = vTone;
      }
      const vParity = p.getSync('txParity', 0);
      if (typeof vParity === 'number') {
        this.txParity = vParity;
      }
      const vBand = p.getSync('bandIdx', 4);
      if (typeof vBand === 'number' && vBand >= 0 && vBand < FT8_BANDS.length) {
        this.bandIdx = vBand;
      }
      const vSrc = p.getSync('audioSource', 0);
      if (typeof vSrc === 'number') {
        this.audioSource = vSrc;
      }
      const vFilter = p.getSync('filterMode', 0);
      if (typeof vFilter === 'number') {
        this.filterMode = vFilter;
      }
      const vDeep = p.getSync('deepDecode', true);
      if (typeof vDeep === 'boolean') {
        this.deepDecode = vDeep;
      }
    } catch (_e) {
      // 读取失败使用默认值
    }
    ft8SetDeep(this.deepDecode);
  }

  /** 保存持久化设置 */
  private saveSettings(): void {
    const p = this.prefsStore;
    if (p === null) {
      return;
    }
    p.putSync('txTone', this.txTone);
    p.putSync('txParity', this.txParity);
    p.putSync('bandIdx', this.bandIdx);
    p.putSync('audioSource', this.audioSource);
    p.putSync('filterMode', this.filterMode);
    p.putSync('deepDecode', this.deepDecode);
    p.flush().catch((_e: Error): void => {
      // 忽略刷盘失败
    });
  }

  aboutToDisappear(): void {
    this.stopTrcv();
  }

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private async requestMicPermission(): Promise<boolean> {
    try {
      const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const atManager = abilityAccessCtrl.createAtManager();
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const res = await atManager.requestPermissionsFromUser(ctx, perms);
      return res.authResults.length > 0 && res.authResults[0] === 0;
    } catch (e) {
      return false;
    }
  }

  // ==================== 启动 / 停止 ====================

  private async startTrcv(): Promise<void> {
    if (this.running) {
      return;
    }
    this.radioConnected = this.mgr.isConnected();
    if (this.audioSource === 1 && !this.radioConnected) {
      this.toast('电台未连接，已切换为麦克风');
      this.audioSource = 0;
    }
    if (this.audioSource === 0) {
      const ok = await this.requestMicPermission();
      if (!ok) {
        this.statusText = '未获得麦克风权限';
        return;
      }
    }
    this.rows = [];
    this.messages = [];
    this.pendingBytes = new Uint8Array(0);
    const nowMs = Date.now();
    this.nextSlotMs = Math.floor(nowMs / SLOT_MS) * SLOT_MS + SLOT_MS; // FT8 15s 时隙
    // 立即开麦/接流（电平与瀑布立即可见）；原生解码缓冲在时隙边界才启动，保证解码对齐
    this.alignAtMs = this.nextSlotMs;
    this.feedReady = false;
    this.statusText = '监听中 · 对齐时隙…';

    if (this.audioSource === 1) {
      this.mgr.onAudio((pcm: Int16Array) => {
        this.onRadioPcm(pcm);
      });
      this.running = true;
      this.tickTimer = setInterval(() => {
        this.tick();
      }, 250);
      this.tick();
      return;
    }

    const opts: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_12000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    };
    // 优先 12kHz 原生采集；部分设备不支持 12kHz 时回退 48kHz + 软件降采样
    try {
      this.capturer = await audio.createAudioCapturer(opts);
      this.downsample48 = false;
    } catch (_e12k) {
      try {
        const opts48 = this.micOptions48k();
        this.capturer = await audio.createAudioCapturer(opts48);
        this.downsample48 = true;
      } catch (e48k) {
        this.statusText = '麦克风启动失败: ' + (e48k as Error).message;
        ft8RxStop();
        return;
      }
    }
    // 官方推荐顺序：先注册 readData 监听，再 start
    this.capturer.on('readData', (buffer: ArrayBuffer) => {
      this.onAudioData(buffer);
    });
    try {
      await this.capturer.start();
    } catch (eStart) {
      this.statusText = '麦克风启动失败: ' + (eStart as Error).message;
      try {
        this.capturer.off('readData');
        await this.capturer.release();
      } catch (_eRel) {
        // 忽略释放错误
      }
      this.capturer = null;
      ft8RxStop();
      return;
    }
    this.running = true;
    this.micStartedMs = Date.now();
    this.heardChunks = 0;
    this.micFallbackDone = this.downsample48;
    this.statusText = '监听中 · 对齐时隙…';
    this.tickTimer = setInterval(() => {
      this.tick();
    }, 250);
    this.tick();
  }

  /** 48kHz 单声道采集参数（12k 不可用时的回退） */
  private micOptions48k(): audio.AudioCapturerOptions {
    const opts: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_48000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_MIC,
        capturerFlags: 0
      }
    };
    return opts;
  }

  /** 12k 采集 4 秒无任何回调时，重启为 48k + 降采样（应对"能创建但无数据流"的设备） */
  private restartMicAt48k(): void {
    if (this.capturer === null) {
      return;
    }
    const old = this.capturer;
    this.capturer = null;
    old.off('readData');
    old.stop().then(() => {
      old.release().catch((_e: Error): void => {
        // 忽略释放错误
      });
    }).catch((_e: Error): void => {
      old.release().catch((_e2: Error): void => {
        // 忽略释放错误
      });
    });
    audio.createAudioCapturer(this.micOptions48k()).then((cap: audio.AudioCapturer) => {
      if (!this.running) {
        cap.release();
        return;
      }
      this.capturer = cap;
      this.downsample48 = true;
      cap.on('readData', (buffer: ArrayBuffer) => {
        this.onAudioData(buffer);
      });
      cap.start().then(() => {
        this.heardChunks = 0;
        this.micStartedMs = Date.now();
        this.statusText = '监听中 · 麦克风（48k↓12k）';
      }).catch((e: Error) => {
        this.statusText = '麦克风启动失败: ' + e.message;
      });
    }).catch((e: Error) => {
      this.statusText = '麦克风启动失败: ' + e.message;
    });
  }

  private async stopTrcv(): Promise<void> {
    this.running = false;
    this.slotProgress = 0;
    if (this.tickTimer >= 0) {
      clearInterval(this.tickTimer);
      this.tickTimer = -1;
    }
    this.qsoState = QS_IDLE;
    this.manualTx = false;
    this.pendingTx = '';
    if (this.txPlaying) {
      await this.player.abort();
      if (this.useCat && this.radioConnected) {
        try {
          await this.mgr.pttOff();
        } catch (e) {
          // 忽略
        }
      }
    }
    this.txPlaying = false;
    this.pendingBytes = new Uint8Array(0);
    this.feedReady = false;
    this.wfDirty = false;
    if (this.capturer !== null) {
      try {
        this.capturer.off('readData');
        await this.capturer.stop();
        await this.capturer.release();
      } catch (e) {
        // 忽略释放错误
      }
      this.capturer = null;
    }
    ft8RxStop();
    this.statusText = '已停止';
  }

  private tick(): void {
    if (!this.running) {
      return;
    }
    // 12kHz 采集 4 秒零回调 → 自动回退 48kHz + 降采样
    if (this.audioSource === 0 && !this.downsample48 && !this.micFallbackDone &&
      this.heardChunks === 0 && Date.now() - this.micStartedMs > 4000) {
      this.micFallbackDone = true;
      this.restartMicAt48k();
    }
    const now = Date.now();
    const remain = this.nextSlotMs - now;
    this.countdown = Math.max(0, Math.ceil(remain / 1000));
    this.slotProgress = Math.max(0, Math.min(1, 1 - remain / SLOT_MS));
    const d = new Date();
    this.utcText = pad2(d.getUTCHours()) + ':' + pad2(d.getUTCMinutes()) + ':' + pad2(d.getUTCSeconds());
    // 时隙奇偶 + 距下次我方发射时隙
    const curSlotIdx = Math.floor(now / SLOT_MS);
    this.slotEven = curSlotIdx % 2 === 0;
    const nextB = (curSlotIdx + 1) * SLOT_MS;
    const txAt = ((curSlotIdx + 1) % 2 === this.txParity) ? nextB : nextB + SLOT_MS;
    this.txInSec = Math.max(0, Math.ceil((txAt - now) / 1000));
    if (!this.feedReady) {
      this.statusText = `监听中 · 对齐时隙 ${this.countdown}s`;
    }
    // 瀑布图节流冲刷（音频回调里只标 dirty，这里统一重绘，避免卡 UI）
    if (this.wfDirty) {
      this.wfDirty = false;
      this.lastWfMs = now;
      this.drawWaterfall();
    }
  }

  // ==================== 音频采集 → 时隙调度 ====================

  private onAudioData(buf: ArrayBuffer): void {
    if (!this.running) {
      return;
    }
    this.heardChunks++;
    if (this.downsample48) {
      this.pushAudio(this.downsample4(new Uint8Array(buf)));
    } else {
      this.pushAudio(new Uint8Array(buf));
    }
  }

  /** 统一入口：电平计算 + 缓存桥接（对齐前也保持电平表活跃） */
  private pushAudio(bytes: Uint8Array): void {
    this.calcAudioLevel(bytes);
    this.feedBytes(bytes);
  }

  /** 48kHz s16le → 12kHz：4:1 盒式平均降采样（自带低通效果） */
  private downsample4(src: Uint8Array): Uint8Array {
    const copy = src.slice();
    const evenLen = copy.length - (copy.length % 2);
    const samples = new Int16Array(copy.buffer, 0, Math.floor(evenLen / 2));
    const outLen = Math.floor(samples.length / 4);
    const out = new Int16Array(outLen);
    for (let i = 0; i < outLen; i++) {
      const b = i * 4;
      out[i] = Math.round((samples[b] + samples[b + 1] + samples[b + 2] + samples[b + 3]) / 4);
    }
    return new Uint8Array(out.buffer);
  }

  /** WLAN 电台音频（12kHz 单声道 s16le） */
  private onRadioPcm(pcm: Int16Array): void {
    if (!this.running) {
      return;
    }
    const bytes = new Uint8Array(pcm.length * 2);
    for (let i = 0; i < pcm.length; i++) {
      const v = pcm[i] & 0xFFFF;
      bytes[i * 2] = v & 0xFF;
      bytes[i * 2 + 1] = (v >> 8) & 0xFF;
    }
    this.pushAudio(bytes);
  }

  private feedBytes(incoming: Uint8Array): void {
    if (!this.feedReady) {
      if (Date.now() < this.alignAtMs) {
        return;
      }
      // 到达时隙边界：此时才启动原生缓冲并丢弃对齐前的样本，保证解码窗口对齐
      ft8RxStart();
      this.pendingBytes = new Uint8Array(0);
      this.rows = [];
      this.feedReady = true;
      this.statusText = this.audioSource === 1 ? '监听中 · 电台音频'
        : (this.downsample48 ? '监听中 · 麦克风（48k↓12k）' : '监听中 · 麦克风');
    }
    const merged = new Uint8Array(this.pendingBytes.length + incoming.length);
    merged.set(this.pendingBytes);
    merged.set(incoming, this.pendingBytes.length);
    let offset = 0;
    while (offset + CHUNK_BYTES <= merged.length) {
      this.processChunk(merged.buffer.slice(offset, offset + CHUNK_BYTES));
      offset += CHUNK_BYTES;
    }
    this.pendingBytes = merged.slice(offset);
  }

  private processChunk(chunk: ArrayBuffer): void {
    const row = ft8RxProcess(chunk);
    if (row !== null) {
      this.rows.push(new Uint8Array(row));
      if (this.rows.length > ROWS) {
        this.rows.shift();
      }
      // 只标记脏位，重绘由 250ms tick 节流完成（避免每块音频都全量重绘）
      this.wfDirty = true;
    }
    if (Date.now() >= this.nextSlotMs) {
      this.onSlotBoundary();
    }
  }

  /** 时隙边界：解码上一时隙 → 状态机推进 → 发射本时隙报文 */
  private onSlotBoundary(): void {
    this.nextSlotMs += SLOT_MS;
    const msgs = this.applyDecoded(ft8RxDecode());
    if (this.qsoState !== QS_IDLE) {
      this.runSequencer(msgs);
    }
    this.fireTx();
  }

  private applyDecoded(json: string): RxMessage[] {
    const out: RxMessage[] = [];
    if (json.length <= 2) {
      return out;
    }
    try {
      const arr: RxMessage[] = JSON.parse(json) as RxMessage[];
      for (const m of arr) {
        m.parsed = Ft8MessageParser.parse(m.msg);
        out.push(m);
        this.messages.unshift(m);
      }
      if (this.messages.length > 120) {
        this.messages = this.messages.slice(0, 120);
      }
    } catch (e) {
      // JSON 异常忽略
    }
    return out;
  }

  // ==================== 自动应答状态机 ====================

  private runSequencer(msgs: RxMessage[]): void {
    const me = this.myCall.toUpperCase();
    let matched = false;
    for (const m of msgs) {
      const p = m.parsed;
      if (p === null) {
        continue;
      }
      const to = p.myCall;
      const from = p.dxCall;
      if (this.qsoState === QS_CQ) {
        if (p.type === 'call' && to === me && from !== '' && p.grid !== '') {
          this.dxCall = from;
          this.dxGrid = p.grid;
          this.myReport = fmtReport(m.snr);
          this.retryCount = 0;
          this.cqCount = 0;
          this.pendingTx = `${from} ${me} ${this.myReport}`;
          this.qsoState = QS_REP;
          this.statusText = `${from} 应答（${p.grid}），发送报告 ${this.myReport}`;
          matched = true;
        }
      } else if (this.qsoState === QS_ANS) {
        if (p.type === 'report' && to === me && from === this.dxCall) {
          this.theirReport = p.report;
          this.myReport = fmtReport(m.snr);
          this.retryCount = 0;
          this.pendingTx = `${this.dxCall} ${me} R${this.myReport}`;
          this.qsoState = QS_RREP;
          this.statusText = `收到 ${from} 报告 ${p.report}，回复 R${this.myReport}`;
          matched = true;
        } else if ((p.type === 'cq' || p.type === 'cq_dx') && p.myCall === this.dxCall) {
          this.retryCount++;
          this.statusText = `${this.dxCall} 重新呼叫，重发应答`;
          matched = true;
        }
      } else if (this.qsoState === QS_REP) {
        if (p.type === 'r_report' && to === me && from === this.dxCall) {
          this.theirReport = p.report;
          this.retryCount = 0;
          this.pendingTx = `${this.dxCall} ${me} RR73`;
          this.qsoState = QS_RR73;
          this.statusText = `收到 ${from} R${p.report}，发送 RR73`;
          matched = true;
          this.logCompletedQso();
        }
      } else if (this.qsoState === QS_RREP) {
        if (p.type === 'rr73' && to === me && from === this.dxCall) {
          this.retryCount = 0;
          this.pendingTx = `${this.dxCall} ${me} 73`;
          this.qsoState = QS_73;
          this.statusText = `收到 RR73，发送 73`;
          matched = true;
          this.logCompletedQso();
        }
      } else if (this.qsoState === QS_RR73) {
        if (p.type === 'signoff' && to === me && from === this.dxCall) {
          this.qsoState = QS_IDLE;
          this.pendingTx = '';
          this.statusText = `QSO 完成: ${this.dxCall}`;
          matched = true;
        }
      }
      if (matched) {
        break;
      }
    }
    if (!matched) {
      // 轮次/重试只在“我的发射时隙”推进，与真实发射节奏一致（每 30 秒一轮）
      if (this.isMyTxSlot()) {
        this.handleSeqTimeout();
      }
    }
  }

  private handleSeqTimeout(): void {
    if (this.qsoState === QS_CQ) {
      this.cqCount++;
      this.statusText = `CQ 呼叫中（第 ${this.cqCount} 轮）`;
      return;
    }
    if (this.qsoState === QS_RR73 || this.qsoState === QS_73) {
      this.qsoState = QS_IDLE;
      this.pendingTx = '';
      this.statusText = `QSO 完成: ${this.dxCall}`;
      return;
    }
    this.retryCount++;
    if (this.qsoState === QS_REP && this.retryCount > 3) {
      this.qsoState = QS_CQ;
      this.pendingTx = this.buildCqMsg();
      this.retryCount = 0;
      this.cqCount = 1;
      this.statusText = '未收到回复，回到 CQ 呼叫';
      return;
    }
    if (this.retryCount > 3) {
      this.statusText = `超时未收到 ${this.dxCall} 回复，已放弃`;
      this.qsoState = QS_IDLE;
      this.pendingTx = '';
      this.retryCount = 0;
      return;
    }
    this.statusText = `等待 ${this.dxCall} 回复（重试 ${this.retryCount}/3）`;
  }

  private buildCqMsg(): string {
    return `CQ ${this.myCall} ${this.myGrid}`;
  }

  private ensureTxReady(): boolean {
    if (!this.running) {
      this.toast('请先启动监听');
      return false;
    }
    const call = this.myCall.trim().toUpperCase();
    const grid = this.myGrid.trim().toUpperCase();
    if (call.length < 3 || call.length > 11) {
      this.toast('请先设置本台呼号');
      return false;
    }
    if (grid.length < 4) {
      this.toast('请先设置本台网格（如 OM89）');
      return false;
    }
    this.myCall = call;
    this.myGrid = grid;
    return true;
  }

  private startCq(): void {
    if (!this.ensureTxReady()) {
      return;
    }
    this.txEnabled = true;
    this.qsoState = QS_CQ;
    this.cqCount = 1;
    this.retryCount = 0;
    this.dxCall = '';
    this.dxGrid = '';
    this.myReport = '';
    this.theirReport = '';
    this.pendingTx = this.buildCqMsg();
    this.statusText = 'CQ 呼叫中';
  }

  private answerCq(m: RxMessage): void {
    const p = m.parsed;
    if (p === null || (p.type !== 'cq' && p.type !== 'cq_dx')) {
      return;
    }
    if (!this.ensureTxReady()) {
      return;
    }
    this.txEnabled = true;
    this.qsoState = QS_ANS;
    this.dxCall = p.myCall;
    this.dxGrid = p.grid;
    this.myReport = '';
    this.theirReport = '';
    this.retryCount = -1;
    this.cqCount = 0;
    this.pendingTx = `${p.myCall} ${this.myCall} ${this.myGrid}`;
    this.statusText = `已应答 ${p.myCall}，等待对方报告`;
  }

  private sendManual(): void {
    if (!this.running) {
      this.toast('请先启动监听');
      return;
    }
    if (this.qsoState !== QS_IDLE) {
      this.toast('正在 QSO 中，请先停止发射');
      return;
    }
    const msg = this.manualMsg.trim().toUpperCase();
    if (msg === '') {
      this.toast('请输入报文');
      return;
    }
    if (ft8WaveTx(msg, this.txTone) === null) {
      this.toast('报文无法打包，请检查格式');
      return;
    }
    this.pendingTx = msg;
    this.manualTx = true;
    this.statusText = `下个时隙发送: ${msg}`;
  }

  private async haltTx(): Promise<void> {
    const wasActive = this.qsoState !== QS_IDLE || this.txPlaying || this.manualTx;
    this.qsoState = QS_IDLE;
    this.manualTx = false;
    this.pendingTx = '';
    this.retryCount = 0;
    this.cqCount = 0;
    if (this.txPlaying) {
      await this.player.abort();
      if (this.useCat && this.radioConnected) {
        try {
          await this.mgr.pttOff();
        } catch (e) {
          // 忽略
        }
      }
    }
    if (wasActive) {
      this.statusText = '已停止发射';
    }
  }

  // ==================== 发射 ====================

  /** 当前时隙是否为我的发射时隙（时隙按 15s 墙钟绝对编号，奇偶交替） */
  private isMyTxSlot(): boolean {
    const curSlot = Math.floor((this.nextSlotMs - SLOT_MS) / SLOT_MS);
    return curSlot % 2 === this.txParity;
  }

  private fireTx(): void {
    if (this.txPlaying) {
      return;
    }
    let msg = '';
    if (this.manualTx) {
      msg = this.pendingTx;
      this.manualTx = false;
      this.pendingTx = '';
    } else if (this.txEnabled && this.qsoState !== QS_IDLE && this.pendingTx !== '' &&
      this.isMyTxSlot()) {
      // 自动 QSO：只在选定的奇/偶时隙发射，中间时隙保持接收
      msg = this.pendingTx;
    }
    if (msg === '') {
      return;
    }
    const buf = ft8WaveTx(msg, this.txTone);
    if (buf === null) {
      this.statusText = `报文打包失败: ${msg}`;
      return;
    }
    this.txPlaying = true;
    this.lastTxMsg = msg;
    this.executeTx(msg, buf);
  }

  private async executeTx(msg: string, buf: ArrayBuffer): Promise<void> {
    try {
      if (this.useCat && this.radioConnected) {
        await this.mgr.pttOn();
        await this.sleep(150);
        await this.player.play(buf);
        await this.mgr.pttOff();
      } else {
        await this.player.play(buf);
      }
    } catch (e) {
      this.statusText = '发射失败: ' + (e as Error).message;
      if (this.useCat && this.radioConnected) {
        try {
          await this.mgr.pttOff();
        } catch (ignored) {
          // 忽略
        }
      }
    }
    this.txPlaying = false;
  }

  // ==================== QSO 记录 ====================

  private async logCompletedQso(): Promise<void> {
    if (this.dxCall === '') {
      return;
    }
    const ent = lookupDxcc(this.dxCall);
    let lat = 0;
    let lon = 0;
    if (this.dxGrid.length >= 4) {
      const ll = gridToLatLng(this.dxGrid);
      lat = ll.lat;
      lon = ll.lon;
    }
    const band = FT8_BANDS[this.bandIdx];
    const d = new Date();
    const pad = (n: number) => n < 10 ? '0' + n.toString() : n.toString();
    const input: QsoInput = {
      callsign: this.dxCall,
      freq: band.freq,
      mode: 'FT8',
      qsoDate: `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`,
      timeOn: `${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`,
      rstSent: this.myReport !== '' ? this.myReport : '-10',
      rstRecv: this.theirReport !== '' ? this.theirReport : '-10',
      grid: this.dxGrid,
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: '',
      qth: '',
      comment: `FT8 收发一体 · ${band.label} ${band.freq}MHz · 音调 ${this.txTone}Hz`,
      lat: lat,
      lon: lon
    };
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DbService.insertQso(ctx, input);
      this.toast(`QSO 已记录: ${this.dxCall}`);
    } catch (e) {
      this.toast('QSO 保存失败: ' + (e as Error).message);
    }
  }

  private async saveToLog(m: RxMessage): Promise<void> {
    const p = m.parsed;
    if (p === null || p.myCall === '') {
      this.toast('报文无法解析，未提取到呼号');
      return;
    }
    const ent = lookupDxcc(p.myCall);
    let lat = 0;
    let lon = 0;
    if (p.grid !== '' && p.grid.length >= 4) {
      const ll = gridToLatLng(p.grid);
      lat = ll.lat;
      lon = ll.lon;
    }
    const band = FT8_BANDS[this.bandIdx];
    const d = new Date();
    const pad = (n: number) => n < 10 ? '0' + n.toString() : n.toString();
    const timeRaw = m.time.replace(/[:]/g, '');
    const input: QsoInput = {
      callsign: p.myCall,
      freq: band.freq,
      mode: 'FT8',
      qsoDate: `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`,
      timeOn: (timeRaw + '000000').substring(0, 6),
      rstSent: m.snr >= 0 ? `59+${m.snr}` : `58${m.snr}`,
      rstRecv: m.snr >= 0 ? `59+${m.snr}` : `58${m.snr}`,
      grid: p.grid,
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: '',
      qth: '',
      comment: `FT8 收发一体解码 · ${m.freq}Hz · SNR ${m.snr}dB · 原文: ${m.msg}`,
      lat: lat,
      lon: lon
    };
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DbService.insertQso(ctx, input);
      this.savedIds = new Set(this.savedIds).add(m.time + m.msg);
      this.toast(`已存入日志: ${p.myCall}`);
    } catch (e) {
      this.toast('保存失败: ' + (e as Error).message);
    }
  }

  // ==================== 电平 / 瀑布图 ====================

  private calcAudioLevel(bytes: Uint8Array): void {
    const evenLen = bytes.length - (bytes.length % 2);
    const n = Math.floor(evenLen / 2);
    if (n <= 0) {
      return;
    }
    const samples = new Int16Array(bytes.buffer, bytes.byteOffset, n);
    let sumSq = 0;
    for (let i = 0; i < n; i++) {
      const s = samples[i];
      sumSq += s * s;
    }
    const rms = Math.sqrt(sumSq / n);
    let db = -60;
    if (rms > 0) {
      db = 20 * Math.log10(rms / 32767);
      if (db < -60) {
        db = -60;
      }
      if (db > 0) {
        db = 0;
      }
    }
    this.audioLevel = db;
    if (db > this.peakLevel) {
      this.peakLevel = db;
      this.peakDecay = 0;
    } else {
      this.peakDecay++;
      if (this.peakDecay > 15) {
        this.peakLevel = Math.max(-60, this.peakLevel - 1.5);
      }
    }
  }

  private levelWidth(): string {
    const pct = (this.audioLevel + 60) / 60 * 100;
    return Math.max(0, Math.min(100, pct)).toFixed(0) + '%';
  }

  private levelColor(): string {
    if (this.audioLevel > -10) {
      return C_RED;
    }
    if (this.audioLevel > -25) {
      return C_AMBER;
    }
    if (this.audioLevel > -40) {
      return C_GREEN;
    }
    return '#2563eb';
  }

  private colorFor(v: number): string {
    let r: number = 0;
    let g: number = 0;
    let b: number = 0;
    if (v < 0.33) {
      const t = v / 0.33;
      r = Math.round(10 + 20 * t);
      g = Math.round(30 + 170 * t);
      b = Math.round(90 + 130 * t);
    } else if (v < 0.66) {
      const t = (v - 0.33) / 0.33;
      r = Math.round(30 + 220 * t);
      g = Math.round(200 + 40 * t);
      b = Math.round(220 - 180 * t);
    } else {
      const t = (v - 0.66) / 0.34;
      r = Math.round(250 + 5 * t);
      g = Math.round(240 - 140 * t);
      b = Math.round(40 + 20 * t);
    }
    return `rgb(${r.toString()},${g.toString()},${b.toString()})`;
  }

  private drawWaterfall(): void {
    if (!this.canvasReady) {
      return;
    }
    const ctx = this.canvasCtx;
    const w = ctx.width;
    const h = ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    ctx.fillStyle = '#05080c';
    ctx.fillRect(0, 0, w, h);
    const numBins = this.rows.length > 0 ? this.rows[0].length : 449;
    const rowH = Math.max(1, Math.floor(h / ROWS));
    const nRows = Math.min(this.rows.length, Math.floor(h / rowH));
    const colW = w / numBins;
    // 横向 2:1 降采样 + 64 级颜色 LUT：把每帧数万次 fillRect/字符串拼接降到 1/4
    const step = numBins >= 300 ? 2 : 1;
    for (let r = 0; r < nRows; r++) {
      const row = this.rows[this.rows.length - nRows + r];
      const y = h - (r + 1) * rowH;
      for (let c = 0; c < numBins; c += step) {
        let maxV = row[c];
        if (step > 1 && c + 1 < numBins && row[c + 1] > maxV) {
          maxV = row[c + 1];
        }
        const qi = maxV >> 2;
        if (qi <= 5) {
          continue;
        }
        ctx.fillStyle = this.colorLUT[qi];
        ctx.fillRect(c * colW, y, colW * step + 0.5, rowH);
      }
    }
    // 频率网格
    ctx.fillStyle = 'rgba(120,160,200,0.18)';
    ctx.font = '9px sans-serif';
    for (let f = 500; f < WF_FMAX; f += 500) {
      const x = (f - WF_FMIN) / (WF_FMAX - WF_FMIN) * w;
      ctx.fillRect(x, 0, 1, h);
      ctx.fillStyle = 'rgba(170,195,220,0.65)';
      ctx.fillText(`${f}`, x + 2, h - 3);
      ctx.fillStyle = 'rgba(120,160,200,0.18)';
    }
    // 本时隙 CQ 解码标记
    for (let i = 0; i < this.messages.length && i < 12; i++) {
      const m = this.messages[i];
      if (m.parsed !== null && (m.parsed.type === 'cq' || m.parsed.type === 'cq_dx') &&
        m.freq >= WF_FMIN && m.freq <= WF_FMAX) {
        const x = (m.freq - WF_FMIN) / (WF_FMAX - WF_FMIN) * w;
        ctx.fillStyle = 'rgba(34,211,238,0.9)';
        ctx.fillRect(x - 1, 0, 2, 10);
        ctx.fillText('CQ', x + 2, 10);
      }
    }
    // 发射频标
    const txX = (this.txTone - WF_FMIN) / (WF_FMAX - WF_FMIN) * w;
    ctx.fillStyle = 'rgba(248,113,113,0.85)';
    ctx.fillRect(txX - 1, 0, 2, h);
    ctx.fillStyle = 'rgba(248,113,113,0.95)';
    ctx.fillRect(txX - 9, 0, 18, 9);
    ctx.fillStyle = '#ffffff';
    ctx.font = '8px sans-serif';
    ctx.fillText('TX', txX - 6, 8);
  }

  private distText(grid: string): string {
    const dist = Ft8MessageParser.calcDistance(grid, this.myGrid);
    return `${dist.dist}km ${dist.bearingText}`;
  }

  private qsoStateLabel(): string {
    if (this.qsoState === QS_CQ) {
      return `CQ 呼叫（第 ${this.cqCount} 轮）`;
    }
    if (this.qsoState === QS_ANS) {
      return `已应答，等 ${this.dxCall} 报告`;
    }
    if (this.qsoState === QS_REP) {
      return `已发 ${this.myReport}，等 R+报告`;
    }
    if (this.qsoState === QS_RREP) {
      return `已发 R${this.myReport}，等 RR73`;
    }
    if (this.qsoState === QS_RR73) {
      return '已发 RR73，等 73';
    }
    if (this.qsoState === QS_73) {
      return '发送 73 中';
    }
    return '';
  }

  private bandOptions(): SelectOption[] {
    const opts: SelectOption[] = [];
    for (const b of FT8_BANDS) {
      const o: SelectOption = { value: `${b.label} ${b.freq}` };
      opts.push(o);
    }
    return opts;
  }

  private visibleMessages(): RxMessage[] {
    if (this.filterMode === 0) {
      return this.messages;
    }
    const out: RxMessage[] = [];
    const me = this.myCall.toUpperCase();
    for (const m of this.messages) {
      if (m.parsed === null) {
        continue;
      }
      if (this.filterMode === 1) {
        // 仅 CQ
        if (m.parsed.type === 'cq' || m.parsed.type === 'cq_dx') {
          out.push(m);
        }
      } else {
        // 仅我：报文收发双方包含我的呼号
        if (me !== '' && (m.parsed.myCall === me || m.parsed.dxCall === me)) {
          out.push(m);
        }
      }
    }
    return out;
  }

  private filterLabel(): string {
    if (this.filterMode === 1) {
      return '仅 CQ';
    }
    if (this.filterMode === 2) {
      return '仅我';
    }
    return '全部';
  }

  private typeColor(type: string): string {
    if (type === 'cq') {
      return C_GREEN;
    }
    if (type === 'cq_dx') {
      return C_RED;
    }
    if (type === 'call') {
      return C_ACCENT;
    }
    if (type === 'report' || type === 'r_report') {
      return C_AMBER;
    }
    if (type === 'rr73' || type === 'signoff') {
      return C_PURPLE;
    }
    return C_SUB;
  }

  @Builder
  private badge(text: string, color: string, width: number) {
    Text(text)
      .fontSize(9)
      .fontColor('#08121b')
      .fontWeight(FontWeight.Bold)
      .backgroundColor(color)
      .borderRadius(4)
      .padding({ left: 4, right: 4, top: 1, bottom: 1 })
      .width(width)
      .textAlign(TextAlign.Center)
  }

  // ==================== UI ====================

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column({ space: 0 }) {
      // ===== 顶部状态条 =====
      Row({ space: 8 }) {
        Text(this.txPlaying ? 'TX' : (this.running ? 'RX' : '—'))
          .fontSize(11)
          .fontWeight(FontWeight.Bold)
          .fontColor('#08121b')
          .backgroundColor(this.txPlaying ? C_RED : (this.running ? C_GREEN : C_SUB))
          .borderRadius(6)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .width(40)
          .textAlign(TextAlign.Center)

        Select(this.bandOptions())
          .selected(this.bandIdx)
          .value(FT8_BANDS[this.bandIdx].label)
          .fontColor(C_TEXT)
          .backgroundColor(C_CARD2)
          .height(30)
          .onSelect((index: number) => {
            if (index >= 0 && index < FT8_BANDS.length) {
              this.bandIdx = index;
              this.saveSettings();
              // 电台已连接时联动调谐（频率 + USB + DATA）
              this.applyBandToRadio();
            }
          })

        Text(`${FT8_BANDS[this.bandIdx].freq}`)
          .fontSize(12)
          .fontColor(C_SUB)
          .fontFamily('monospace')

        Blank()

        // 时隙奇偶 + 距下次发射
        Row({ space: 4 }) {
          Text(this.slotEven ? 'EVEN' : 'ODD')
            .fontSize(9)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.slotEven === (this.txParity === 0) ? C_GREEN : C_SUB)
            .backgroundColor(C_CARD2)
            .borderRadius(4)
            .padding({ left: 5, right: 5, top: 2, bottom: 2 })
          Text(this.running ? `发 ${this.txInSec}s` : '发 --')
            .fontSize(9)
            .fontColor(C_AMBER)
            .fontFamily('monospace')
        }
        .alignItems(VerticalAlign.Center)

        Column({ space: 1 }) {
          Text(this.utcText)
            .fontSize(12)
            .fontColor(C_TEXT)
            .fontFamily('monospace')
          Text(this.running ? `${this.countdown}s` : '--')
            .fontSize(10)
            .fontColor(C_ACCENT)
            .fontFamily('monospace')
        }
        .alignItems(HorizontalAlign.End)

        Button(this.running ? '停止' : '启动')
          .fontSize(12)
          .height(32)
          .backgroundColor(this.running ? C_RED : C_GREEN)
          .fontColor('#08121b')
          .onClick(() => {
            if (this.running) {
              this.stopTrcv();
            } else {
              this.startTrcv();
            }
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 8 })

      // ===== 数字模式选择（FT8 可用；FT4/FT2 引擎适配中） =====
      Row({ space: 8 }) {
        ForEach(DIGITAL_MODES, (m: DigitalModeSpec, idx: number) => {
          Row({ space: 4 }) {
            Text(m.label)
              .fontSize(11)
              .fontWeight(this.modeIdx === idx ? FontWeight.Bold : FontWeight.Normal)
              .fontColor(this.modeIdx === idx ? '#08121b' : (m.supported ? C_TEXT : '#5c7189'))
            if (!m.supported) {
              Text('待适配')
                .fontSize(8)
                .fontColor('#5c7189')
            }
          }
          .padding({ left: 10, right: 10, top: 4, bottom: 4 })
          .borderRadius(10)
          .backgroundColor(this.modeIdx === idx ? C_ACCENT : C_CARD2)
          .onClick(() => {
            if (m.supported) {
              this.modeIdx = idx;
            } else {
              this.toast(`${m.label} 解码引擎适配中，当前版本请使用 FT8`);
            }
          })
        }, (m: DigitalModeSpec, idx: number) => m.label)
        Blank()
        Text(`${DIGITAL_MODES[this.modeIdx].note} · 自动存日志已开启`)
          .fontSize(9)
          .fontColor(C_SUB)
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: 6 })

      // 时隙进度
      Progress({ value: this.slotProgress * 100, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(3)
        .color(this.txPlaying ? C_RED : C_ACCENT)
        .backgroundColor(C_LINE)

      // 运行状态一行直显（此前状态文本未渲染，启动后看起来"没反应"）
      Text(this.statusText)
        .fontSize(10)
        .fontColor(this.running ? C_ACCENT : C_SUB)
        .fontFamily('monospace')
        .width('100%')
        .padding({ left: 12, right: 12, top: 4 })
        .textAlign(TextAlign.Start)

      // ===== 瀑布图 =====
      Column({ space: 4 }) {
        Canvas(this.canvasCtx)
          .width('100%')
          .height(168)
          .backgroundColor('#05080c')
          .borderRadius(10)
          .onReady(() => {
            this.canvasReady = true;
            this.drawWaterfall();
          })
          .onClick((event: ClickEvent) => {
            const w = this.canvasCtx.width;
            if (w <= 0) {
              return;
            }
            let f = WF_FMIN + (WF_FMAX - WF_FMIN) * event.x / w;
            f = Math.round(f / 10) * 10;
            if (f < 300) {
              f = 300;
            }
            if (f > 2500) {
              f = 2500;
            }
            this.txTone = f;
            this.drawWaterfall();
          })

        Row({ space: 8 }) {
          Text('电平')
            .fontSize(9).fontColor(C_SUB).width(24)
          Stack({ alignContent: Alignment.Start }) {
            Column().width('100%').height(6).backgroundColor(C_CARD2).borderRadius(3)
            Column().width(this.levelWidth()).height(6).backgroundColor(this.levelColor()).borderRadius(3)
          }
          .layoutWeight(1).height(6)
          Text(`${this.audioLevel.toFixed(0)}dB`)
            .fontSize(9).fontColor(C_SUB).fontFamily('monospace').width(40)
            .textAlign(TextAlign.RIGHT)
          Text(`TX ${this.txTone}Hz`)
            .fontSize(9).fontColor(C_AMBER).fontFamily('monospace')
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 8 })

      // ===== 解码列表头 =====
      Row({ space: 8 }) {
        Text(`解码 ${this.messages.length}`)
          .fontSize(11).fontColor(C_SUB)
        Text('点击瀑布图设置发射音调')
          .fontSize(9).fontColor('#5c7189')
        Blank()
        Text(this.filterLabel())
          .fontSize(10)
          .fontColor(this.filterMode !== 0 ? C_ACCENT : C_SUB)
          .backgroundColor(this.filterMode !== 0 ? '#133040' : C_CARD2)
          .borderRadius(8)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .onClick(() => {
            this.filterMode = (this.filterMode + 1) % 3;
            this.saveSettings();
          })
        Text('清空')
          .fontSize(10).fontColor(C_SUB)
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
          .onClick(() => { this.messages = []; })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 6 })

      // ===== 解码列表 =====
      List({ space: 4 }) {
        ForEach(this.visibleMessages(), (m: RxMessage, idx: number) => {
          ListItem() {
            Column({ space: 2 }) {
              Row({ space: 6 }) {
                if (m.parsed !== null) {
                  this.badge(Ft8MessageParser.typeLabel(m.parsed.type).substring(0, 4),
                    this.typeColor(m.parsed.type), 38)
                }
                Text(m.time)
                  .fontSize(10).fontColor(C_SUB).fontFamily('monospace').width(48)
                Text(`${m.snr >= 0 ? '+' : ''}${m.snr.toString()}`)
                  .fontSize(10)
                  .fontColor(m.snr >= -6 ? C_GREEN : (m.snr >= -15 ? C_AMBER : C_SUB))
                  .fontFamily('monospace')
                  .width(28)
                Text(m.msg)
                  .fontSize(12)
                  .fontColor(m.parsed !== null && m.parsed.myCall === this.myCall && this.myCall !== '' ?
                    C_AMBER : C_TEXT)
                  .fontWeight(m.parsed !== null && m.parsed.myCall === this.myCall && this.myCall !== '' ?
                    FontWeight.Bold : FontWeight.Normal)
                  .fontFamily('monospace')
                  .layoutWeight(1)
                  .maxLines(1)
                if (m.parsed !== null && (m.parsed.type === 'cq' || m.parsed.type === 'cq_dx')) {
                  Button('应答')
                    .fontSize(10).height(22)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor(C_ACCENT)
                    .fontColor('#08121b')
                    .onClick(() => {
                      this.answerCq(m);
                    })
                }
                if (m.parsed !== null && Ft8MessageParser.isQsoWorthy(m.parsed)) {
                  Button(this.savedIds.has(m.time + m.msg) ? '✓' : '存')
                    .fontSize(10).height(22)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor(this.savedIds.has(m.time + m.msg) ? C_GREEN : C_CARD2)
                    .fontColor(this.savedIds.has(m.time + m.msg) ? '#08121b' : C_SUB)
                    .onClick(() => {
                      this.saveToLog(m);
                    })
                }
              }
              .width('100%')

              if (m.parsed !== null && (m.parsed.grid !== '' || m.freq > 0)) {
                Row({ space: 10 }) {
                  if (m.freq > 0) {
                    Text(`${m.freq}Hz`)
                      .fontSize(8).fontColor('#5c7189').fontFamily('monospace')
                  }
                  if (m.parsed.grid !== '') {
                    Text(`📍${m.parsed.grid}`)
                      .fontSize(8).fontColor(C_AMBER).fontFamily('monospace')
                    if (this.myGrid.length >= 4 && m.parsed.grid.length >= 4) {
                      Text(this.distText(m.parsed.grid))
                        .fontSize(8).fontColor(C_GREEN)
                    }
                  }
                }
                .width('100%')
                .padding({ left: 44 })
              }
            }
            .width('100%')
            .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            .borderRadius(8)
            .backgroundColor(this.qsoState !== QS_IDLE && m.parsed !== null &&
              m.parsed.myCall === this.dxCall ? '#1b2a1f' : C_CARD)
            .onClick(() => {
              if (m.freq >= WF_FMIN && m.freq <= WF_FMAX) {
                this.txTone = Math.round(m.freq / 10) * 10;
                this.drawWaterfall();
                this.saveSettings();
              }
            })
          }
        }, (m: RxMessage, idx: number) => m.time + '|' + m.msg + '|' + idx.toString())
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 10, right: 10 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // ===== 底部控制区 =====
      Column({ space: 8 }) {
        // 本台信息
        Row({ space: 6 }) {
          Text('我').fontSize(10).fontColor(C_SUB)
          TextInput({ text: this.myCall, placeholder: 'BG1ABC' })
            .backgroundColor(C_CARD2)
            .fontColor(C_TEXT)
            .placeholderColor('#5c7189')
            .fontFamily('monospace')
            .height(30)
            .width(92)
            .fontSize(12)
            .onChange((v: string) => {
              this.myCall = v.toUpperCase();
            })
          TextInput({ text: this.myGrid, placeholder: 'OM89' })
            .backgroundColor(C_CARD2)
            .fontColor(C_TEXT)
            .placeholderColor('#5c7189')
            .fontFamily('monospace')
            .height(30)
            .width(70)
            .fontSize(12)
            .onChange((v: string) => {
              this.myGrid = v.toUpperCase();
            })
          Blank()
          Text(this.radioConnected ? '● 电台已连' : '○ 电台未连')
            .fontSize(9)
            .fontColor(this.radioConnected ? C_GREEN : '#5c7189')
        }
        .width('100%')

        // 音频源 / 开关
        // 窄窗口横向滚动，避免控件溢出
        Scroll() {
        Row({ space: 14 }) {
          Row({ space: 3 }) {
            Text('音频').fontSize(10).fontColor(C_SUB)
            Select(AUDIO_OPTIONS.map((o: Ft8AudioOption): SelectOption => { return { value: o.label }; }))
              .selected(this.audioSource)
              .value(AUDIO_OPTIONS[this.audioSource].label)
              .backgroundColor(C_CARD2)
              .fontColor(C_TEXT)
              .height(28)
              .onSelect((idx: number) => {
                this.audioSource = idx;
                this.saveSettings();
                if (idx === 1 && !this.mgr.isConnected()) {
                  this.radioConnected = false;
                  this.toast('请先在「电台」页连接 ICOM WLAN');
                }
              })
          }
          Row({ space: 4 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.txEnabled })
              .onChange((on: boolean) => {
                this.txEnabled = on;
                if (on) {
                  this.ensureTxReady();
                }
              })
            Text('允许发射').fontSize(10).fontColor(C_TEXT)
          }
          Row({ space: 3 }) {
            Text('时隙').fontSize(10).fontColor(C_SUB)
            Select(SLOT_OPTIONS.map((l: string): SelectOption => { return { value: l }; }))
              .selected(this.txParity)
              .value(SLOT_OPTIONS[this.txParity])
              .backgroundColor(C_CARD2)
              .fontColor(C_TEXT)
              .height(28)
              .onSelect((idx: number) => {
                this.txParity = idx;
                this.saveSettings();
                this.statusText = `发射时隙已设为${SLOT_OPTIONS[idx]}（每 30 秒发射一次）`;
              })
          }
          Row({ space: 4 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.deepDecode })
              .onChange((on: boolean) => {
                this.deepDecode = on;
                ft8SetDeep(on);
                this.saveSettings();
              })
            Text('深度解码').fontSize(10).fontColor(C_TEXT)
          }
          if (this.expCat) {
            Row({ space: 4 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.useCat })
                .onChange((on: boolean) => {
                  this.useCat = on;
                  if (on) {
                    this.radioConnected = this.mgr.isConnected();
                    if (!this.radioConnected) {
                      this.toast('未连接电台，CAT PTT 不可用');
                    }
                  }
                })
              Text('CAT PTT').fontSize(10).fontColor(C_TEXT)
            }
          }
        }
        .width('100%')
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)

        // QSO 进行中
        if (this.qsoState !== QS_IDLE) {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Text(this.qsoStateLabel())
                .fontSize(11).fontColor(C_AMBER)
                .layoutWeight(1).maxLines(1)
              if (this.retryCount > 0) {
                Text(`重试 ${this.retryCount}/3`)
                  .fontSize(9).fontColor(C_RED)
              }
            }
            .width('100%')
            Row({ space: 8 }) {
              Text(this.dxCall)
                .fontSize(15).fontWeight(FontWeight.Bold).fontColor(C_TEXT)
                .fontFamily('monospace')
              if (this.dxGrid !== '') {
                Text(this.dxGrid).fontSize(11).fontColor(C_AMBER).fontFamily('monospace')
                if (this.myGrid.length >= 4) {
                  Text(this.distText(this.dxGrid)).fontSize(9).fontColor(C_GREEN)
                }
              }
              Blank()
              if (this.theirReport !== '') {
                Text(`收报 ${this.theirReport}`).fontSize(10).fontColor(C_ACCENT).fontFamily('monospace')
              }
              if (this.myReport !== '') {
                Text(`发报 ${this.myReport}`).fontSize(10).fontColor(C_PURPLE).fontFamily('monospace')
              }
            }
            .width('100%')
            if (this.pendingTx !== '') {
              Text(`▸ ${this.pendingTx}`)
                .fontSize(12).fontColor(C_ACCENT).fontFamily('monospace')
                .width('100%').maxLines(1)
            }
          }
          .width('100%')
          .padding(9)
          .borderRadius(9)
          .backgroundColor('#16202c')
          .border({ width: { left: 2 }, color: { left: C_AMBER } })
          .alignItems(HorizontalAlign.Start)
        } else {
          Row({ space: 6 }) {
            TextInput({ text: this.manualMsg, placeholder: '手动报文：K1ABC BG1ABC OM89' })
              .backgroundColor(C_CARD2)
              .fontColor(C_TEXT)
              .placeholderColor('#5c7189')
              .fontFamily('monospace')
              .height(32)
              .fontSize(12)
              .onChange((v: string) => {
                this.manualMsg = v.toUpperCase();
              })
              .layoutWeight(1)
            Button('发送')
              .fontSize(12).height(32)
              .backgroundColor(C_PURPLE)
              .fontColor('#08121b')
              .onClick(() => {
                this.sendManual();
              })
          }
          .width('100%')
        }

        if (this.txPlaying) {
          Row({ space: 6 }) {
            Text('发射中')
              .fontSize(10).fontColor(C_RED).fontWeight(FontWeight.Bold)
            Text(this.lastTxMsg)
              .fontSize(11).fontColor(C_TEXT).fontFamily('monospace')
              .layoutWeight(1).maxLines(1)
          }
          .width('100%')
        }

        Row({ space: 8 }) {
          Button('📡 CQ 呼叫')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .layoutWeight(1)
            .height(42)
            .backgroundColor(C_ACCENT)
            .fontColor('#08121b')
            .onClick(() => {
              this.startCq();
            })
          Button('⏹ 停止发射')
            .fontSize(13)
            .layoutWeight(1)
            .height(42)
            .backgroundColor(C_CARD2)
            .fontColor(C_RED)
            .onClick(() => {
              this.haltTx();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 14 })
      .backgroundColor(C_CARD)
      .borderRadius({ topLeft: 16, topRight: 16 })
    }
    .padding({ top: 0 })
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)

      // 数字通联中手动快速记录 QSO（自动保存之外的手动补充）
      QuickQsoSheet({
        presetMode: 'FT8',
        presetFreq: FT8_BANDS[this.bandIdx].freq,
        presetCall: this.dxCall,
        presetComment: `FT8 · ${FT8_BANDS[this.bandIdx].label}`,
        accentColor: '#22d3ee'
      })
        .margin({ right: 18, bottom: 120 })
    }
  }
}

@Builder
export function Ft8TrcvBuilder() {
  NavDestination() {
    FT8TrcvPage()
  }
  .title(I18n.t('title.ft8trcv'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
