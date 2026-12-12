/**
 * RBN 信号监测页（v0.7.3 新增）
 * 实时接收 Reverse Beacon Network 的 CW/RTTY Skimmer spot
 * 查看自己的信号被哪些侦听台抄收：数量、SNR、发报速度
 * 支持频段筛选、只看自己呼号
 */
import { RbnService, RbnSpot, RbnServer } from '../common/RbnService';
import { LocationService } from '../common/LocationService';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const BANDS: string[] = ['ALL', '160m', '80m', '40m', '30m', '20m', '17m', '15m', '12m', '10m', '6m'];

@Component
export struct RbnPage {
  @State modeIdx: number = 0;
  @State callsign: string = '';
  @State connected: boolean = false;
  @State statusMsg: string = '未连接';
  @State spots: RbnSpot[] = [];
  @State filterBand: string = 'ALL';
  @State onlyMine: boolean = false;
  @State mineCount: number = 0;
  @State mineAvgSnr: number = 0;
  @State mineBestSnr: number = 0;
  private svc: RbnService = RbnService.getInstance();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeCallsign(ctx).then((cs: string) => {
      if (cs !== '') {
        this.callsign = cs;
      }
    });
    this.svc.onSpot((s: RbnSpot[]) => {
      this.spots = s;
      this.refreshMineStats();
    });
    this.svc.onStatus((c: boolean, m: string) => {
      this.connected = c;
      this.statusMsg = m;
    });
  }

  aboutToDisappear(): void {
    this.svc.disconnect();
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 自己被抄收的 spot */
  private mySpots(): RbnSpot[] {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      return [];
    }
    return this.spots.filter((s: RbnSpot) => s.dxCall === cs);
  }

  private refreshMineStats(): void {
    const stats = RbnService.statsFor(this.spots, this.callsign.trim(), 10);
    this.mineCount = stats['count'];
    this.mineAvgSnr = stats['avgSnr'];
    this.mineBestSnr = stats['bestSnr'];
  }

  /** 筛选后的列表 */
  private getFilteredSpots(): RbnSpot[] {
    let result = this.spots;
    if (this.onlyMine) {
      result = this.mySpots();
    }
    if (this.filterBand !== 'ALL') {
      result = result.filter((s: RbnSpot) => s.band === this.filterBand);
    }
    return result;
  }

  /** 连接 */
  private async doConnect(): Promise<void> {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入呼号（用于登录 RBN）' });
      return;
    }
    const ctx = this.ctx();
    await LocationService.saveHomeCallsign(ctx, cs);
    const sIdx = Math.min(this.modeIdx, RbnService.SERVERS.length - 1);
    const server = RbnService.SERVERS[sIdx];
    this.statusMsg = '连接中…';
    await this.svc.connect(server.host, server.port, cs);
  }

  /** 断开 */
  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  private bandColor(band: string): ResourceColor {
    const map: Record<string, string> = {
      '160m': '#f85149', '80m': '#d29922', '40m': '#3fb950', '30m': '#2f81f7',
      '20m': '#a371f7', '17m': '#f0883e', '15m': '#79c0ff', '12m': '#56d364',
      '10m': '#ff7b72', '6m': '#7ee787', 'Other': '#8b949e'
    };
    const v = map[band];
    return v !== undefined ? v : $r('app.color.text_secondary');
  }

  /** SNR 颜色 */
  private snrColor(snr: number): ResourceColor {
    if (snr >= 20) return $r('app.color.success');
    if (snr >= 10) return $r('app.color.accent_light2');
    if (snr >= 0) return $r('app.color.warning');
    return $r('app.color.danger');
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 连接配置 =====
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            Text('模式')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
            ForEach(RbnService.SERVERS, (srv: RbnServer, idx: number) => {
              Text(srv.name)
                .fontSize(12)
                .fontColor(this.modeIdx === idx ? '#ffffff' : $r('app.color.text_secondary'))
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor(this.modeIdx === idx ? $r('app.color.accent') : $r('app.color.page_bg'))
                .border({ width: 1, color: $r('app.color.border') })
                .onClick(() => {
                  if (this.connected) {
                    this.getUIContext().getPromptAction().showToast({ message: '请先断开当前连接' });
                    return;
                  }
                  this.modeIdx = idx;
                })
            }, (srv: RbnServer) => srv.name)
            Blank()
            Text(this.statusMsg)
              .fontSize(11)
              .fontColor(this.connected ? $r('app.color.success') : $r('app.color.text_tertiary'))
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.callsign, placeholder: '你的呼号' })
              .onChange((v: string) => {
                this.callsign = v.toUpperCase();
                this.refreshMineStats();
              })
              .layoutWeight(1)
            if (this.connected) {
              Button('断开')
                .backgroundColor($r('app.color.danger'))
                .onClick(() => { this.doDisconnect(); })
            } else {
              Button('连接')
                .backgroundColor($r('app.color.success_strong'))
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 我的信号统计 =====
        if (this.callsign.trim() !== '') {
          Column({ space: 6 }) {
            Text('📡 ' + this.callsign + ' 近 10 分钟被抄收')
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              .width('100%')
            Row({ space: 10 }) {
              Column() {
                Text(this.mineCount.toString())
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
                Text('侦听台数')
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
              }
              .layoutWeight(1)
              Column() {
                Text(this.mineCount > 0 ? this.mineAvgSnr.toString() + ' dB' : '-')
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor(this.snrColor(this.mineAvgSnr))
                Text('平均 SNR')
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
              }
              .layoutWeight(1)
              Column() {
                Text(this.mineBestSnr > -99 ? this.mineBestSnr.toString() + ' dB' : '-')
                  .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
                Text('最佳 SNR')
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
              }
              .layoutWeight(1)
            }
            .width('100%')
            if (this.mineCount === 0 && this.connected) {
              Text('尚未被抄收 — 发 CQ 试试，或检查天线/功率')
                .fontSize(11).fontColor($r('app.color.text_tertiary'))
            }
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Center)
        }

        // ===== 筛选 =====
        Row({ space: 6 }) {
          Text(this.onlyMine ? '✅ 只看自己' : '只看自己')
            .fontSize(12)
            .fontColor(this.onlyMine ? '#ffffff' : $r('app.color.text_secondary'))
            .padding({ left: 10, right: 10, top: 5, bottom: 5 })
            .borderRadius(12)
            .backgroundColor(this.onlyMine ? $r('app.color.accent') : $r('app.color.card_bg'))
            .border({ width: 1, color: $r('app.color.border') })
            .onClick(() => { this.onlyMine = !this.onlyMine; })
          Scroll() {
            Row({ space: 6 }) {
              ForEach(BANDS, (b: string) => {
                Text(b)
                  .fontSize(12)
                  .fontColor(this.filterBand === b ? '#ffffff' : $r('app.color.text_secondary'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(12)
                  .backgroundColor(this.filterBand === b ? $r('app.color.accent') : $r('app.color.card_bg'))
                  .border({ width: 1, color: $r('app.color.border') })
                  .onClick(() => { this.filterBand = b; })
              }, (b: string) => b)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .layoutWeight(1)
        }
        .width('100%')

        // ===== Spot 列表 =====
        if (this.getFilteredSpots().length > 0) {
          Column({ space: 6 }) {
            ForEach(this.getFilteredSpots().slice(0, 100), (s: RbnSpot) => {
              Column({ space: 3 }) {
                Row({ space: 8 }) {
                  // 被抄收呼号（自己是高亮）
                  Text(s.dxCall)
                    .fontSize(14)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(s.dxCall === this.callsign.trim().toUpperCase()
                      ? $r('app.color.accent') : $r('app.color.text_primary'))
                    .layoutWeight(1)
                  Text(s.snrDb.toString() + ' dB')
                    .fontSize(12)
                    .fontWeight(FontWeight.Bold)
                    .fontColor(this.snrColor(s.snrDb))
                  Text(s.time)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                    .fontFamily('monospace')
                }
                .width('100%')

                Row({ space: 8 }) {
                  Text(s.band)
                    .fontSize(10)
                    .fontColor('#ffffff')
                    .backgroundColor(this.bandColor(s.band))
                    .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                    .borderRadius(4)
                  Text((s.frequency / 1000).toFixed(1) + ' MHz')
                    .fontSize(11)
                    .fontColor($r('app.color.text_secondary'))
                    .fontFamily('monospace')
                  Text('by ' + s.spotter)
                    .fontSize(11)
                    .fontColor($r('app.color.purple'))
                  if (s.spotterCountry !== '') {
                    Text(s.spotterCountry)
                      .fontSize(10)
                      .fontColor($r('app.color.text_tertiary'))
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  } else {
                    Blank()
                  }
                  if (s.wpm > 0) {
                    Text(s.wpm.toString() + ' WPM')
                      .fontSize(10)
                      .fontColor($r('app.color.text_tertiary'))
                  }
                  if (s.message !== '') {
                    Text(s.message)
                      .fontSize(10)
                      .fontColor($r('app.color.warning'))
                      .maxLines(1)
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(10)
              .borderRadius(8)
              .backgroundColor(s.dxCall === this.callsign.trim().toUpperCase()
                ? $r('app.color.accent_soft') : $r('app.color.card_bg'))
              .border({ width: 1, color: $r('app.color.border') })
            }, (s: RbnSpot) => s.timestamp.toString() + s.dxCall)
          }
          .width('100%')
        } else {
          Column({ space: 6 }) {
            Text('🛰️ RBN 反向信标网络')
              .fontSize(14).fontColor($r('app.color.text_secondary'))
            Text('· 全球 CW/RTTY Skimmer 自动侦听网络')
              .fontSize(12).fontColor($r('app.color.text_disabled'))
            Text('· 连接后实时显示被侦听台抄收的 CQ 呼叫')
              .fontSize(12).fontColor($r('app.color.text_disabled'))
            Text('· 自己发 CQ 后可在此看到信号被哪些台听到（SNR/WPM）')
              .fontSize(12).fontColor($r('app.color.text_disabled'))
            Text('· 用于评估天线效果、发报质量与传播状况')
              .fontSize(12).fontColor($r('app.color.text_disabled'))
            if (!this.connected) {
              Button('🔌 连接 RBN')
                .backgroundColor($r('app.color.accent'))
                .margin({ top: 6 })
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')
          .padding(20)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }
}

@Builder
export function RbnBuilder() {
  NavDestination() {
    RbnPage()
  }
  .title(I18n.t('title.rbn'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
