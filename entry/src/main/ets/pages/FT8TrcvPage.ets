/**
 * FT8 收发一体（对齐 ft8cn 使用形态）
 * 单页同时完成：麦克风采集 → 瀑布图 → 15 秒时隙解码 → 自动应答状态机 →
 * 时隙对齐发射（可选 CAT PTT）→ QSO 完成自动入日志
 *
 * 时隙调度（壁钟对齐，无累计漂移）：
 *   时隙边界到达 → 解码上一时隙 → 状态机推进 → 决定本时隙发射报文 → 立即播放
 * 自动序列状态机：
 *   主叫: CQ → 收到应答 → 发报告 → 收 R+报告(入日志) → 发 RR73 → 收 73 → 结束
 *   应答: 发 GRID → 收报告 → 发 R+报告 → 收 RR73(入日志) → 发 73 → 结束
 *
 * ⚠️ 合规提醒：实际发射需持有有效业余电台执照并遵守当地法规。
 */
import { ft8RxStart, ft8RxStop, ft8RxProcess, ft8RxDecode, ft8WaveTx } from 'libft8.so';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { Ft8MessageParser, ParsedFt8 } from '../common/Ft8MessageParser';
import { DbService, QsoInput } from '../common/DbService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';
import { Ft8Player } from '../audio/Ft8Player';
import { RadioManager } from '../common/RadioManager';
import { I18n } from '../common/I18n';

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
const ROWS: number = 93;
const WF_FMIN: number = 200;
const WF_FMAX: number = 3000;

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

@Component
export struct FT8TrcvPage {
  @State running: boolean = false;
  @State statusText: string = '待启动';
  @State countdown: number = 0;
  @State messages: RxMessage[] = [];
  @State savedIds: Set<string> = new Set();
  @State audioLevel: number = -60;
  @State peakLevel: number = -60;
  @State bandIdx: number = 4;
  @State txTone: number = 800;
  @State txEnabled: boolean = false;
  @State useCat: boolean = false;
  @State radioConnected: boolean = false;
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
  private peakDecay: number = 0;
  private player: Ft8Player = new Ft8Player();
  private mgr: RadioManager = new RadioManager();
  private capturer: audio.AudioCapturer | null = null;
  private pendingBytes: Uint8Array = new Uint8Array(0);
  private rows: Uint8Array[] = [];
  private nextSlotMs: number = 0;
  private tickTimer: number = -1;
  private canvasCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private canvasReady: boolean = false;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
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
    const ok = await this.requestMicPermission();
    if (!ok) {
      this.statusText = '未获得麦克风权限';
      return;
    }
    ft8RxStart();
    this.rows = [];
    this.messages = [];
    this.pendingBytes = new Uint8Array(0);
    this.statusText = '对齐时隙…';
    const nowMs = Date.now();
    this.nextSlotMs = Math.floor(nowMs / SLOT_MS) * SLOT_MS + SLOT_MS;
    await this.sleep(this.nextSlotMs - nowMs + 200);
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
    try {
      this.capturer = await audio.createAudioCapturer(opts);
      await this.capturer.start();
    } catch (e) {
      this.statusText = '麦克风启动失败: ' + (e as Error).message;
      ft8RxStop();
      return;
    }
    this.running = true;
    this.statusText = '监听中';
    this.tickTimer = setInterval(() => {
      this.tick();
    }, 250);
    this.capturer.on('readData', (buffer: ArrayBuffer) => {
      this.onAudioData(buffer);
    });
  }

  private async stopTrcv(): Promise<void> {
    this.running = false;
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
    this.countdown = Math.max(0, Math.ceil((this.nextSlotMs - Date.now()) / 1000));
  }

  // ==================== 音频采集 → 时隙调度 ====================

  private onAudioData(buf: ArrayBuffer): void {
    if (!this.running) {
      return;
    }
    const incoming = new Uint8Array(buf);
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
    this.calcAudioLevel(chunk);
    const row = ft8RxProcess(chunk);
    if (row !== null) {
      this.rows.push(new Uint8Array(row));
      if (this.rows.length > ROWS) {
        this.rows.shift();
      }
      this.drawWaterfall();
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
      if (this.messages.length > 60) {
        this.messages = this.messages.slice(0, 60);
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
      this.handleSeqTimeout();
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

  private fireTx(): void {
    if (this.txPlaying) {
      return;
    }
    let msg = '';
    if (this.manualTx) {
      msg = this.pendingTx;
      this.manualTx = false;
      this.pendingTx = '';
    } else if (this.txEnabled && this.qsoState !== QS_IDLE && this.pendingTx !== '') {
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

  private calcAudioLevel(buf: ArrayBuffer): void {
    const samples = new Int16Array(buf);
    let sumSq = 0;
    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      sumSq += s * s;
    }
    const rms = Math.sqrt(sumSq / samples.length);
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

  private calcLevelWidth(): string {
    const pct = (this.audioLevel + 60) / 60 * 100;
    return Math.max(0, Math.min(100, pct)).toFixed(0) + '%';
  }

  private calcLevelColor(): ResourceColor {
    if (this.audioLevel > -10) {
      return $r('app.color.danger');
    }
    if (this.audioLevel > -25) {
      return $r('app.color.warning');
    }
    if (this.audioLevel > -40) {
      return $r('app.color.success');
    }
    return $r('app.color.accent_light2');
  }

  private colorFor(v: number): string {
    let r: number = 0;
    let g: number = 0;
    let b: number = 0;
    if (v < 0.5) {
      b = 255;
      g = Math.round(v * 2 * 200);
    } else {
      const t = (v - 0.5) * 2;
      r = Math.round(255 * t + 80 * (1 - t));
      g = Math.round(200 + 20 * t);
      b = Math.round(120 * (1 - t));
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
    ctx.fillStyle = '#000000';
    ctx.fillRect(0, 0, w, h);
    const numBins = this.rows.length > 0 ? this.rows[0].length : 449;
    const rowH = Math.max(1, Math.floor(h / ROWS));
    const nRows = Math.min(this.rows.length, Math.floor(h / rowH));
    const colW = w / numBins;
    for (let r = 0; r < nRows; r++) {
      const row = this.rows[this.rows.length - nRows + r];
      const y = h - (r + 1) * rowH;
      for (let c = 0; c < numBins; c++) {
        const v = row[c] / 255;
        if (v < 0.1) {
          continue;
        }
        ctx.fillStyle = this.colorFor(v);
        ctx.fillRect(c * colW, y, colW + 0.5, rowH);
      }
    }
    // 发射频标线
    const txX = (this.txTone - WF_FMIN) / (WF_FMAX - WF_FMIN) * w;
    ctx.fillStyle = 'rgba(255,80,80,0.85)';
    ctx.fillRect(txX - 1, 0, 2, h);
    ctx.fillStyle = 'rgba(255,120,120,0.9)';
    ctx.fillRect(txX - 8, 0, 16, 8);
  }

  private distText(grid: string): string {
    const dist = Ft8MessageParser.calcDistance(grid, this.myGrid);
    return `📏 ${dist.dist} km ${dist.bearingText}`;
  }

  private qsoStateLabel(): string {
    if (this.qsoState === QS_CQ) {
      return `CQ 呼叫（第 ${this.cqCount} 轮）`;
    }
    if (this.qsoState === QS_ANS) {
      return `已应答，等 ${this.dxCall} 信号报告`;
    }
    if (this.qsoState === QS_REP) {
      return `已发报告 ${this.myReport}，等 R+报告`;
    }
    if (this.qsoState === QS_RREP) {
      return `已发 R${this.myReport}，等 RR73`;
    }
    if (this.qsoState === QS_RR73) {
      return '已发 RR73，等对方 73';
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

  // ==================== UI ====================

  build() {
    Column({ space: 8 }) {
      // 顶部：启停 + 状态 + 倒计时
      Row({ space: 8 }) {
        Button(this.running ? '停止' : '启动')
          .fontSize(13)
          .height(34)
          .backgroundColor(this.running ? $r('app.color.danger') : $r('app.color.success'))
          .onClick(() => {
            if (this.running) {
              this.stopTrcv();
            } else {
              this.startTrcv();
            }
          })
        Column({ space: 2 }) {
          Text(this.statusText)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .maxLines(2)
          if (this.txPlaying) {
            Text(`发射中: ${this.lastTxMsg}`)
              .fontSize(11)
              .fontColor($r('app.color.danger'))
              .maxLines(1)
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.running ? `⏱ ${this.countdown}s` : '⏱ --')
          .fontSize(13)
          .fontColor($r('app.color.accent'))
          .width(56)
          .textAlign(TextAlign.RIGHT)
      }
      .width('100%')

      // 波段 + 音调
      Row({ space: 8 }) {
        Select(this.bandOptions())
          .selected(this.bandIdx)
          .value(FT8_BANDS[this.bandIdx].label)
          .fontColor($r('app.color.text_primary'))
          .font({ size: 12 })
          .height(32)
          .onSelect((index: number) => {
            if (index >= 0 && index < FT8_BANDS.length) {
              this.bandIdx = index;
            }
          })
        Text(`${FT8_BANDS[this.bandIdx].freq} MHz`)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
        Blank()
        Text(`音调 ${this.txTone}Hz`)
          .fontSize(11)
          .fontColor($r('app.color.warning'))
      }
      .width('100%')

      // 瀑布图（点击可设置发射音调，红线为发射频标）
      Canvas(this.canvasCtx)
        .width('100%')
        .height(160)
        .backgroundColor('#000000')
        .borderRadius(8)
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

      // 电平条
      Row({ space: 6 }) {
        Text('电平').fontSize(10).fontColor($r('app.color.text_secondary')).width(26)
        Stack({ alignContent: Alignment.Start }) {
          Column()
            .width('100%')
            .height(10)
            .backgroundColor($r('app.color.fill_bg'))
            .borderRadius(2)
          Column()
            .width(this.calcLevelWidth())
            .height(10)
            .backgroundColor(this.calcLevelColor())
            .borderRadius(2)
        }
        .layoutWeight(1)
        .height(10)
        Text(`${this.audioLevel.toFixed(0)}dB`)
          .fontSize(10)
          .fontColor($r('app.color.text_primary'))
          .width(42)
          .textAlign(TextAlign.RIGHT)
      }
      .width('100%')

      // 解码列表
      Text(`解码 ${this.messages.length} 条 · 点 CQ 行「应答」自动序列 · 「存」入日志`)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
        .width('100%')

      List({ space: 4 }) {
        ForEach(this.messages, (m: RxMessage) => {
          ListItem() {
            Column() {
              Row({ space: 6 }) {
                if (m.parsed !== null) {
                  Text(Ft8MessageParser.typeLabel(m.parsed.type))
                    .fontSize(9)
                    .fontColor('#ffffff')
                    .backgroundColor(Ft8MessageParser.typeColor(m.parsed.type))
                    .borderRadius(4)
                    .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                    .width(36)
                    .textAlign(TextAlign.Center)
                }
                Text(m.time)
                  .fontSize(10)
                  .fontColor($r('app.color.text_secondary'))
                  .width(44)
                Text(`${m.snr >= 0 ? '+' : ''}${m.snr.toString()}`)
                  .fontSize(10)
                  .fontColor($r('app.color.success'))
                  .width(30)
                Text(m.msg)
                  .fontSize(12)
                  .fontColor(m.parsed !== null && m.parsed.myCall === this.myCall && this.myCall !== '' ?
                    $r('app.color.warning') : $r('app.color.text_primary'))
                  .fontWeight(m.parsed !== null && m.parsed.myCall === this.myCall && this.myCall !== '' ?
                    FontWeight.Bold : FontWeight.Normal)
                  .layoutWeight(1)
                  .maxLines(1)
                if (m.parsed !== null && (m.parsed.type === 'cq' || m.parsed.type === 'cq_dx')) {
                  Button('应答')
                    .fontSize(10)
                    .height(22)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor($r('app.color.accent'))
                    .onClick(() => {
                      this.answerCq(m);
                    })
                }
                if (m.parsed !== null && Ft8MessageParser.isQsoWorthy(m.parsed)) {
                  Button(this.savedIds.has(m.time + m.msg) ? '✓' : '存')
                    .fontSize(10)
                    .height(22)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor(this.savedIds.has(m.time + m.msg) ?
                      $r('app.color.success') : $r('app.color.purple'))
                    .onClick(() => {
                      this.saveToLog(m);
                    })
                }
              }
              .width('100%')
              .padding(6)
              .borderRadius(8)
              .backgroundColor($r('app.color.card_bg'))

              if (m.parsed !== null && m.parsed.grid !== '') {
                Row({ space: 8 }) {
                  Text(`📍 ${m.parsed.grid}`)
                    .fontSize(9)
                    .fontColor($r('app.color.warning'))
                  if (this.myGrid.length >= 4 && m.parsed.grid.length >= 4) {
                    Text(this.distText(m.parsed.grid))
                      .fontSize(9)
                      .fontColor($r('app.color.success'))
                  }
                }
                .width('100%')
                .padding({ left: 8, bottom: 2 })
              }
            }
            .width('100%')
          }
        }, (m: RxMessage, idx: number) => m.time + m.msg + idx.toString())
      }
      .layoutWeight(1)
      .width('100%')

      // 底部控制卡
      Column({ space: 8 }) {
        Row({ space: 6 }) {
          Text('呼号').fontSize(11).fontColor($r('app.color.text_secondary'))
          TextInput({ text: this.myCall, placeholder: 'BG1ABC' })
            .onChange((v: string) => {
              this.myCall = v.toUpperCase();
            })
            .width(92)
            .height(32)
            .fontSize(12)
          Text('网格').fontSize(11).fontColor($r('app.color.text_secondary'))
          TextInput({ text: this.myGrid, placeholder: 'OM89' })
            .onChange((v: string) => {
              this.myGrid = v.toUpperCase();
            })
            .width(72)
            .height(32)
            .fontSize(12)
        }
        .width('100%')

        Row({ space: 14 }) {
          Row({ space: 4 }) {
            Toggle({ type: ToggleType.Switch, isOn: this.txEnabled })
              .onChange((on: boolean) => {
                this.txEnabled = on;
                if (on) {
                  this.ensureTxReady();
                }
              })
            Text('允许发射').fontSize(11).fontColor($r('app.color.text_primary'))
          }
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
            Text('CAT PTT').fontSize(11).fontColor($r('app.color.text_primary'))
          }
          if (this.useCat) {
            Text(this.radioConnected ? '电台已连接' : '未连接电台')
              .fontSize(10)
              .fontColor(this.radioConnected ? $r('app.color.success') : $r('app.color.text_tertiary'))
          }
        }
        .width('100%')

        if (this.qsoState !== QS_IDLE) {
          Column({ space: 3 }) {
            Row({ space: 8 }) {
              Text(this.qsoStateLabel())
                .fontSize(11)
                .fontColor($r('app.color.warning'))
                .layoutWeight(1)
                .maxLines(1)
              if (this.retryCount > 0) {
                Text(`重试 ${this.retryCount}/3`)
                  .fontSize(10)
                  .fontColor($r('app.color.danger'))
              }
            }
            .width('100%')
            Row({ space: 8 }) {
              Text(`对方: ${this.dxCall}`)
                .fontSize(13)
                .fontColor($r('app.color.text_primary'))
                .fontWeight(FontWeight.Bold)
              if (this.dxGrid !== '') {
                Text(this.dxGrid).fontSize(12).fontColor($r('app.color.warning'))
                if (this.myGrid.length >= 4) {
                  Text(this.distText(this.dxGrid))
                    .fontSize(10)
                    .fontColor($r('app.color.success'))
                }
              }
              if (this.theirReport !== '') {
                Text(`收报 ${this.theirReport}`)
                  .fontSize(10)
                  .fontColor($r('app.color.accent'))
              }
            }
            .width('100%')
            if (this.pendingTx !== '') {
              Text(`待发: ${this.pendingTx}`)
                .fontSize(12)
                .fontColor($r('app.color.accent_light2'))
                .fontFamily('monospace')
                .width('100%')
                .maxLines(1)
            }
          }
          .width('100%')
          .padding(8)
          .borderRadius(8)
          .backgroundColor($r('app.color.fill_bg'))
          .alignItems(HorizontalAlign.Start)
        } else {
          Row({ space: 6 }) {
            TextInput({ text: this.manualMsg, placeholder: '手动报文，如 K1ABC BG1ABC OM89' })
              .onChange((v: string) => {
                this.manualMsg = v.toUpperCase();
              })
              .layoutWeight(1)
              .height(32)
              .fontSize(12)
            Button('发送')
              .fontSize(12)
              .height(32)
              .backgroundColor($r('app.color.purple'))
              .onClick(() => {
                this.sendManual();
              })
          }
          .width('100%')
        }

        Row({ space: 8 }) {
          Button('📡 CQ 呼叫')
            .fontSize(13)
            .layoutWeight(1)
            .backgroundColor($r('app.color.accent'))
            .onClick(() => {
              this.startCq();
            })
          Button('⏹ 停止发射')
            .fontSize(13)
            .layoutWeight(1)
            .backgroundColor($r('app.color.danger'))
            .onClick(() => {
              this.haltTx();
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding(10)
      .borderRadius(12)
      .backgroundColor($r('app.color.card_bg'))
    }
    .padding(12)
    .width('100%')
    .height('100%')
  }
}

@Builder
export function Ft8TrcvBuilder() {
  NavDestination() {
    FT8TrcvPage()
  }
  .title(I18n.t('title.ft8trcv'))
}
