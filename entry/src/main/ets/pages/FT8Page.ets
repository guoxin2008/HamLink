/**
 * FT8 编码器（v0.4.3 增强：CAT 自动发射）
 * 报文 -> 原生层打包编码 -> 79 个音频符号 -> GFSK 波形 -> 播放
 *
 * 新增：当电台已连接时，可启用 CAT 自动发射模式
 *   PTT 开 → 延迟 → 播放 FT8 音频 → PTT 关 → 自动记录 QSO
 *
 * ⚠️ 合规提醒：实际发射需持有有效业余电台执照并遵守当地法规。
 */
import { ft8Tones, ft8Wave } from 'libft8.so';
import { Ft8Player } from '../audio/Ft8Player';
import { RadioManager } from '../common/RadioManager';
import { DbService, QsoInput } from '../common/DbService';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { Ft8MessageParser } from '../common/Ft8MessageParser';
import { common } from '@kit.AbilityKit';

@Component
export struct FT8Page {
  @State message: string = 'CQ AB1CD FN42';
  @State baseFreq: number = 800;
  @State tonesText: string = '';
  @State error: string = '';
  @State encodedOk: boolean = false;
  @State playing: boolean = false;
  @State radioConnected: boolean = false;
  @State catAutoTx: boolean = false;
  @State txStatus: string = '';
  private player: Ft8Player = new Ft8Player();
  private mgr: RadioManager = new RadioManager();

  aboutToAppear(): void {
    this.checkRadioConnection();
  }

  private checkRadioConnection(): void {
    this.radioConnected = this.mgr.isConnected();
  }

  private doEncode(): void {
    const msg = this.message.trim();
    if (msg === '') {
      this.error = '请输入报文';
      return;
    }
    const tones = ft8Tones(msg);
    if (tones === null) {
      this.encodedOk = false;
      this.tonesText = '';
      this.error = '报文无法打包，请检查格式（示例：CQ AB1CD FN42 / K1ABC W9XYZ -10）';
      return;
    }
    this.error = '';
    this.encodedOk = true;
    let s = '';
    for (const t of tones) {
      s += t.toString();
    }
    this.tonesText = s;
  }

  private async doPlay(): Promise<void> {
    const msg = this.message.trim();
    const buf = ft8Wave(msg, this.baseFreq);
    if (buf === null) {
      this.error = '报文无法打包，无法生成音频';
      return;
    }
    this.error = '';

    if (this.catAutoTx && this.radioConnected) {
      // CAT 自动发射模式
      await this.catAutoPlay(buf, msg);
    } else {
      // 普通播放模式
      this.playing = true;
      try {
        await this.player.play(buf);
      } catch (e) {
        this.error = '播放失败: ' + (e as Error).message;
      }
      this.playing = false;
    }
  }

  /** CAT 自动发射：PTT → 播放 → PTT 关 → 记录 QSO */
  private async catAutoPlay(buf: ArrayBuffer, msg: string): Promise<void> {
    this.playing = true;
    this.txStatus = 'PTT 开启中…';
    try {
      // 1. PTT 开
      await this.mgr.pttOn();
      this.txStatus = '发射中（12.6 秒）…';
      // 2. 延迟 200ms（等电台 TX 稳定）
      await new Promise<void>((resolve) => setTimeout(resolve, 200));
      // 3. 播放 FT8 音频
      await this.player.play(buf);
      // 4. PTT 关
      await this.mgr.pttOff();
      this.txStatus = '发射完成，记录 QSO…';
      // 5. 自动记录 QSO
      await this.autoLogQso(msg);
      this.txStatus = '✓ 通联完成并已记录';
    } catch (e) {
      this.error = 'CAT 发射失败: ' + (e as Error).message;
      // 确保 PTT 关闭
      await this.mgr.pttOff();
    }
    this.playing = false;
  }

  /** 从发射的 FT8 报文中自动提取信息并记录 QSO */
  private async autoLogQso(msg: string): Promise<void> {
    const parsed = Ft8MessageParser.parse(msg);
    // 如果是 CQ，记录对方为"我台"
    // 如果是双向报文，dxCall 是对方呼号
    const dxCall = parsed.dxCall !== '' ? parsed.dxCall : '';
    const myCall = parsed.myCall;

    // 取电台当前频率
    const state = this.mgr.getState();
    const freqMHz = state.frequency / 1000000;

    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const homeGrid = await LocationService.getHomeGrid(ctx);
    const homeCall = await LocationService.getHomeCallsign(ctx);

    // 使用对方呼号查 DXCC
    const targetCall = dxCall !== '' ? dxCall : myCall;
    const ent = lookupDxcc(targetCall);

    let lat = 0;
    let lon = 0;
    if (parsed.grid !== '') {
      const ll = gridToLatLng(parsed.grid);
      lat = ll.lat;
      lon = ll.lon;
    }

    const d = new Date();
    const pad = (n: number) => n < 10 ? '0' + n.toString() : n.toString();
    const qsoDate = `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}`;
    const timeOn = `${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`;

    const input: QsoInput = {
      callsign: targetCall,
      freq: freqMHz,
      mode: 'FT8',
      qsoDate: qsoDate,
      timeOn: timeOn,
      rstSent: parsed.report !== '' ? parsed.report : '-10',
      rstRecv: parsed.report !== '' ? parsed.report : '-10',
      grid: parsed.grid,
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: '',
      qth: '',
      comment: `CAT 自动发射 · ${msg} · ${freqMHz.toFixed(3)} MHz`,
      lat: lat,
      lon: lon
    };

    await DbService.insertQso(ctx, input);
    this.getUIContext().getPromptAction().showToast({ message: `QSO 已自动记录: ${targetCall}` });
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        TextInput({ text: this.message, placeholder: 'FT8 报文，如 CQ AB1CD FN42' })
          .maxLength(25)
          .onChange((v: string) => { this.message = v; })
          .width('100%')

        Row({ space: 8 }) {
          Text('音频基频').fontSize(14).fontColor($r('app.color.text_secondary'))
          Slider({ value: this.baseFreq, min: 400, max: 1500, step: 50 })
            .layoutWeight(1)
            .onChange((v: number) => { this.baseFreq = v; })
          Text(`${this.baseFreq.toString()} Hz`).fontSize(14).width(70)
        }
        .width('100%')

        // CAT 自动发射开关
        Row({ space: 8 }) {
          Text('CAT 自动发射')
            .fontSize(14).fontColor($r('app.color.text_primary'))
          Toggle({ type: ToggleType.Switch, isOn: this.catAutoTx })
            .onChange((on: boolean) => {
              this.catAutoTx = on;
              if (on) {
                this.checkRadioConnection();
                if (!this.radioConnected) {
                  this.getUIContext().getPromptAction().showToast({ message: '请先在「电台」页连接电台' });
                  this.catAutoTx = false;
                }
              }
            })
          if (this.radioConnected) {
            Text('电台已连接').fontSize(11).fontColor($r('app.color.success')).margin({ left: 8 })
          } else {
            Text('未连接电台').fontSize(11).fontColor($r('app.color.text_secondary')).margin({ left: 8 })
          }
        }
        .width('100%')

        Row({ space: 10 }) {
          Button('编码')
            .layoutWeight(1)
            .backgroundColor($r('app.color.accent'))
            .onClick(() => { this.doEncode(); })
          Button(this.playing ? (this.catAutoTx ? '发射中…' : '播放中… 12.6s') : (this.catAutoTx ? '📡 CAT 发射' : '▶ 播放 FT8 音频'))
            .layoutWeight(2)
            .enabled(!this.playing)
            .backgroundColor(this.catAutoTx ? $r('app.color.danger') : $r('app.color.success'))
            .onClick(() => { this.doPlay(); })
        }
        .width('100%')

        if (this.txStatus !== '') {
          Text(this.txStatus).fontColor($r('app.color.success')).fontSize(13)
        }

        if (this.error !== '') {
          Text(this.error).fontColor($r('app.color.danger')).fontSize(14)
        }

        if (this.encodedOk) {
          Column({ space: 6 }) {
            Text('79 个音频符号（0-7）')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
            Text(this.tonesText)
              .fontSize(15)
              .fontColor($r('app.color.accent_light2'))
              .fontFamily('monospace')
              .width('100%')
              .textAlign(TextAlign.LEFT)
              .copyOption(CopyOptions.LocalDevice)
          }
          .width('100%')
          .padding(16)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)
        }

        Column({ space: 6 }) {
          Text('使用提示')
            .fontSize(14).fontWeight(FontWeight.Bold)
          if (this.catAutoTx) {
            Text('· CAT 自动发射模式：PTT→播放→PTT关→自动记录 QSO')
              .fontSize(13).fontColor($r('app.color.success'))
          } else {
            Text('· 播放的是标准 FT8 信号（12kHz 采样、15 秒时隙、79 符号）')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
            Text('· 手机喇叭对准电台麦克风，或接入声卡数据口')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
          }
          Text('· 在「电台」页连接电台后可启用 CAT 自动发射')
            .fontSize(13).fontColor($r('app.color.text_secondary'))
          Text('· 实际发射请确认你持有有效的业余电台执照')
            .fontSize(13).fontColor($r('app.color.warning'))
        }
        .width('100%')
        .padding(16)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }
}


@Builder
export function Ft8Builder() {
  NavDestination() {
    FT8Page()
  }
  .title('FT8 发送')
}
