/**
 * FT8 接收解码（v0.4.2 增强）
 * 麦克风采集 12kHz 音频 -> 原生层逐帧处理生成瀑布图 ->
 * 每个时隙(15秒)解码一次，显示收到的 FT8 报文
 * 新增：报文解析（呼号/网格/类型）+ 一键存入通联日志
 */
import { ft8RxStart, ft8RxStop, ft8RxProcess, ft8RxDecode } from 'libft8.so';
import { audio } from '@kit.AudioKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { Ft8MessageParser, ParsedFt8 } from '../common/Ft8MessageParser';
import { DbService, QsoInput } from '../common/DbService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';

class RxMessage {
  time: string = '';
  snr: number = 0;
  freq: number = 0;
  dt: number = 0;
  msg: string = '';
  parsed: ParsedFt8 | null = null;
}

const ROWS: number = 93;            // 一个时隙 15 秒 = 93 行瀑布
const CHUNK_SAMPLES: number = 1920; // 每帧 0.16 秒
const CHUNK_BYTES: number = CHUNK_SAMPLES * 2;
const DEFAULT_FREQ = 14.074;        // 默认频率 MHz（20m FT8）

@Component
export struct FT8RxPage {
  @State running: boolean = false;
  @State status: string = '待开始';
  @State messages: RxMessage[] = [];
  @State rxFreq: string = '14.074';
  @State homeGrid: string = '';
  @State savedIds: Set<string> = new Set();
  @State audioLevel: number = -60;     // 当前音频电平 dB
  @State peakLevel: number = -60;      // 峰值保持
  private peakDecay: number = 0;       // 峰值衰减计数
  private capturer: audio.AudioCapturer | null = null;
  private pending: Uint8Array = new Uint8Array(0); // 采集数据累积缓冲（凑满 1920 样本再处理）
  private rows: Uint8Array[] = [];
  private canvasCtx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private canvasReady: boolean = false;
  private samplesInSlot: number = 0;

  private sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve) => {
      setTimeout(resolve, ms);
    });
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

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
    });
  }

  private async startRx(): Promise<void> {
    if (this.running) {
      return;
    }
    const ok = await this.requestMicPermission();
    if (!ok) {
      this.status = '未获得麦克风权限';
      return;
    }
    ft8RxStart();
    this.rows = [];
    this.messages = [];
    this.savedIds = new Set();
    this.samplesInSlot = 0;
    this.pending = new Uint8Array(0);

    // 对齐 FT8 时隙（每 15 秒一个：:00/:15/:30/:45）
    this.status = '对齐时隙…';
    const now = new Date();
    const secNow = now.getSeconds() + now.getMilliseconds() / 1000;
    let waitSec = 15 - (secNow % 15);
    if (waitSec < 1.0) {
      waitSec += 15;
    }
    await this.sleep(Math.round((waitSec + 0.2) * 1000));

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
      this.status = '麦克风启动失败: ' + (e as Error).message;
      ft8RxStop();
      return;
    }
    this.running = true;
    this.status = '监听中 · 每 15 秒解码一个时隙';
    // 拉模式：采集器产生数据时回调，累积到 1920 样本后逐帧处理
    this.capturer.on('readData', (buffer: ArrayBuffer) => {
      this.onAudioData(buffer);
    });
  }

  /** 处理采集回调数据：累积缓冲并按 CHUNK_BYTES 整块喂入解码器 */
  private onAudioData(buf: ArrayBuffer): void {
    if (!this.running) {
      return;
    }
    const incoming = new Uint8Array(buf);
    const merged = new Uint8Array(this.pending.length + incoming.length);
    merged.set(this.pending);
    merged.set(incoming, this.pending.length);
    let offset = 0;
    while (offset + CHUNK_BYTES <= merged.length) {
      this.processChunk(merged.buffer.slice(offset, offset + CHUNK_BYTES));
      offset += CHUNK_BYTES;
    }
    this.pending = merged.slice(offset);
  }

  /** 处理一个 1920 样本块：电平计算 + 瀑布图 + 时隙解码 */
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
    this.samplesInSlot += CHUNK_SAMPLES;
    if (this.samplesInSlot >= CHUNK_SAMPLES * ROWS) {
      this.samplesInSlot = 0;
      this.handleDecode(ft8RxDecode());
    }
  }

  /** 计算 16-bit PCM 音频的 RMS 电平 (dB) */
  private calcAudioLevel(buf: ArrayBuffer): void {
    const samples = new Int16Array(buf);
    let sumSq = 0;
    for (let i = 0; i < samples.length; i++) {
      const s = samples[i];
      sumSq += s * s;
    }
    const rms = Math.sqrt(sumSq / samples.length);
    // 转 dB（满量程 32767 = 0dB）
    let db = -60;
    if (rms > 0) {
      db = 20 * Math.log10(rms / 32767);
      if (db < -60) db = -60;
      if (db > 0) db = 0;
    }
    this.audioLevel = db;
    // 峰值保持（缓慢衰减）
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

  private handleDecode(json: string): void {
    if (json.length <= 2) {
      return;
    }
    try {
      const arr: RxMessage[] = JSON.parse(json) as RxMessage[];
      for (const m of arr) {
        m.parsed = Ft8MessageParser.parse(m.msg);
        this.messages.unshift(m);
      }
      if (this.messages.length > 50) {
        this.messages = this.messages.slice(0, 50);
      }
    } catch (e) {
      // JSON 解析异常忽略
    }
  }

  /** 将接收到的 FT8 报文存入通联日志 */
  private async saveToLog(m: RxMessage): Promise<void> {
    if (m.parsed === null || m.parsed.myCall === '') {
      this.getUIContext().getPromptAction().showToast({ message: '报文无法解析，未提取到呼号' });
      return;
    }

    const call = m.parsed.myCall;
    const grid = m.parsed.grid;
    const ent = lookupDxcc(call);

    let lat = 0;
    let lon = 0;
    if (grid !== '' && grid.length >= 4) {
      const ll = gridToLatLng(grid);
      lat = ll.lat;
      lon = ll.lon;
    }

    // 信号报告转为 RST（FT8 用 SNR，近似转 5x9 格式）
    const snrRst = m.snr >= 0 ? `59${m.snr >= 10 ? '+' : ''}${m.snr}` : `58${m.snr}`;

    const freq = parseFloat(this.rxFreq) || DEFAULT_FREQ;
    const d = new Date();
    const pad = (n: number) => n < 10 ? '0' + n.toString() : n.toString();
    const qsoDate = `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`;
    const timeRaw = m.time.replace(/[:]/g, '');
    const timeOn = (timeRaw + '000000').substring(0, 6);

    const input: QsoInput = {
      callsign: call,
      freq: freq,
      mode: 'FT8',
      qsoDate: qsoDate,
      timeOn: timeOn,
      rstSent: snrRst,
      rstRecv: snrRst,
      grid: grid,
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: '',
      qth: '',
      comment: `FT8 接收解码 · ${m.freq}Hz · SNR ${m.snr}dB · 原文: ${m.msg}`,
      lat: lat,
      lon: lon
    };

    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DbService.insertQso(ctx, input);
      const key = m.time + m.msg;
      this.savedIds = new Set(this.savedIds).add(key);
      this.getUIContext().getPromptAction().showToast({ message: `已存入日志: ${call}` });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '保存失败: ' + (e as Error).message });
    }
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

  /** 电平条宽度百分比 */
  private calcLevelWidth(): string {
    const pct = (this.audioLevel + 60) / 60 * 100;
    return Math.max(0, Math.min(100, pct)).toFixed(0) + '%';
  }

  /** 峰值标记位置 */
  private calcPeakWidth(): number {
    const pct = (this.peakLevel + 60) / 60 * 100;
    return Math.max(0, Math.min(100, pct));
  }

  /** 距离方位文本 */
  private distText(grid: string): string {
    const dist = Ft8MessageParser.calcDistance(grid, this.homeGrid);
    return `  📏 ${dist.dist} km ${dist.bearingText}`;
  }

  /** 电平颜色（绿→黄→红） */
  private calcLevelColor(): ResourceColor {
    if (this.audioLevel > -10) return $r('app.color.danger');
    if (this.audioLevel > -25) return $r('app.color.warning');
    if (this.audioLevel > -40) return $r('app.color.success');
    return $r('app.color.accent_light2');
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
  }

  private async stopRx(): Promise<void> {
    this.running = false;
    this.status = '已停止';
    this.pending = new Uint8Array(0);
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
  }

  build() {
    Column({ space: 12 }) {
      Row({ space: 10 }) {
        Button(this.running ? '停止' : '开始监听')
          .layoutWeight(1)
          .backgroundColor(this.running ? $r('app.color.danger') : $r('app.color.accent'))
          .onClick(() => {
            if (this.running) {
              this.stopRx();
            } else {
              this.startRx();
            }
          })
        Text(this.status)
          .layoutWeight(2)
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .maxLines(2)
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('频率 MHz:').fontSize(12).fontColor($r('app.color.text_secondary'))
        TextInput({ text: this.rxFreq })
          .onChange((v: string) => { this.rxFreq = v; })
          .width(80)
          .height(32)
          .fontSize(12)
      }
      .width('100%')

      // 音频电平表
      if (this.running) {
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('电平').fontSize(10).fontColor($r('app.color.text_secondary')).width(28)
            // 电平条
            Stack({ alignContent: Alignment.Start }) {
              // 背景
              Column()
                .width('100%')
                .height(14)
                .backgroundColor($r('app.color.fill_bg'))
                .borderRadius(3)
              // 当前电平
              Column()
                .width(this.calcLevelWidth())
                .height(14)
                .backgroundColor(this.calcLevelColor())
                .borderRadius(3)
              // 峰值标记线
              Column()
                .width(2)
                .height(14)
                .backgroundColor($r('app.color.danger'))
                .margin({ left: this.calcPeakWidth() })
            }
            .layoutWeight(1)
            .height(14)
            // dB 数值
            Text(this.audioLevel.toFixed(0) + ' dB')
              .fontSize(11).fontColor($r('app.color.text_primary')).width(48)
              .textAlign(TextAlign.RIGHT)
          }
          .width('100%')

          // dB 刻度
          Row() {
            Text('-60').fontSize(8).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
            Text('-40').fontSize(8).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
            Text('-20').fontSize(8).fontColor($r('app.color.text_tertiary')).layoutWeight(1)
            Text('0').fontSize(8).fontColor($r('app.color.text_tertiary')).width(48).textAlign(TextAlign.RIGHT)
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 4, bottom: 4 })
      }

      Text('瀑布图 200~3000 Hz')
        .fontSize(12).fontColor($r('app.color.text_secondary'))

      Canvas(this.canvasCtx)
        .width('100%')
        .height(200)
        .backgroundColor('#000000')
        .borderRadius(8)
        .onReady(() => {
          this.canvasReady = true;
          this.drawWaterfall();
        })

      Text(`收到 ${this.messages.length.toString()} 条报文（点击「存」可存入日志）`)
        .fontSize(12).fontColor($r('app.color.text_secondary'))

      List({ space: 6 }) {
        ForEach(this.messages, (m: RxMessage) => {
          ListItem() {
            Column() {
              Row({ space: 6 }) {
                // 类型标签
                if (m.parsed !== null) {
                  Text(Ft8MessageParser.typeLabel(m.parsed.type))
                    .fontSize(10).fontColor('#ffffff')
                    .backgroundColor(Ft8MessageParser.typeColor(m.parsed.type))
                    .borderRadius(4)
                    .padding({ left: 4, right: 4, top: 1, bottom: 1 })
                    .width(36)
                    .textAlign(TextAlign.Center)
                }
                Text(m.time).fontSize(11).fontColor($r('app.color.text_secondary')).width(48)
                Text(`${m.snr >= 0 ? '+' : ''}${m.snr.toString()}`).fontSize(11).fontColor($r('app.color.success')).width(32)
                Text(m.msg).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)

                // 存入日志按钮
                if (m.parsed !== null && Ft8MessageParser.isQsoWorthy(m.parsed)) {
                  Button(this.savedIds.has(m.time + m.msg) ? '✓' : '存')
                    .fontSize(11)
                    .height(24)
                    .padding({ left: 8, right: 8 })
                    .backgroundColor(this.savedIds.has(m.time + m.msg) ? $r('app.color.success') : $r('app.color.purple'))
                    .onClick(() => { this.saveToLog(m); })
                }
              }
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.card_bg'))
              .borderRadius(8)

              // 解析信息展开行
              if (m.parsed !== null && m.parsed.grid !== '') {
                Row({ space: 6 }) {
                  Text(`  📍 ${m.parsed.grid}`).fontSize(10).fontColor($r('app.color.warning'))
                  if (m.parsed.myCall !== '') {
                    Text(`  📻 ${m.parsed.myCall}`).fontSize(10).fontColor($r('app.color.accent'))
                  }
                  if (this.homeGrid !== '' && m.parsed.grid.length >= 4) {
                    Text(this.distText(m.parsed.grid)).fontSize(10).fontColor($r('app.color.success'))
                  }
                }
                .width('100%')
                .padding({ left: 8, bottom: 4 })
              }
            }
            .width('100%')
          }
        }, (m: RxMessage, idx: number) => m.time + m.msg + idx.toString())
      }
      .layoutWeight(1)
      .width('100%')

      Text('提示：电台音频接手机（喇叭对麦克风/声卡连接）即可解码；CQ/信号交换类报文可一键存入日志')
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }
}


@Builder
export function Ft8RxBuilder() {
  NavDestination() {
    FT8RxPage()
  }
  .title('FT8 接收')
}
