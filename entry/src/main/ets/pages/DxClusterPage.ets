/**
 * DX Cluster 页面（v0.4.5 新增）
 * 实时接收全球稀有台 spot，支持频段筛选、搜索、CAT 联动设频率
 */
import { DxClusterService, DxSpot, ClusterServer } from '../common/DxClusterService';
import { RadioManager } from '../common/RadioManager';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng, distanceKm, bearingDeg, bearingText } from '../common/GridLocator';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const BANDS: string[] = ['ALL', '160m', '80m', '40m', '30m', '20m', '17m', '15m', '12m', '10m', '6m', '2m'];

@Component
export struct DxClusterPage {
  @State serverIdx: number = 0;
  @State callsign: string = '';
  @State connected: boolean = false;
  @State statusMsg: string = '未连接';
  @State spots: DxSpot[] = [];
  @State filterBand: string = 'ALL';
  @State searchQuery: string = '';
  @State showFiltered: boolean = true;
  @State radioConnected: boolean = false;
  @State homeGrid: string = '';
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') expCat: boolean = false;
  private svc: DxClusterService = DxClusterService.getInstance();
  private mgr: RadioManager = new RadioManager();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => { this.homeGrid = g; });
    this.svc.onSpot((s: DxSpot[]) => {
      this.spots = s;
    });
    this.svc.onStatus((c: boolean, m: string) => {
      this.connected = c;
      this.statusMsg = m;
    });
    this.radioConnected = this.mgr.isConnected();
  }

  /** 获取筛选后的 spot 列表 */
  private getFilteredSpots(): DxSpot[] {
    let result = this.spots;
    if (this.filterBand !== 'ALL') {
      result = result.filter((s: DxSpot) => s.band === this.filterBand);
    }
    if (this.searchQuery.trim() !== '') {
      const q = this.searchQuery.trim().toUpperCase();
      result = result.filter((s: DxSpot) =>
        s.dxCall.includes(q) || s.spotter.includes(q) || s.country.toUpperCase().includes(q));
    }
    return result;
  }

  /** 连接 DX Cluster */
  private async doConnect(): Promise<void> {
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入呼号' });
      return;
    }
    const server: ClusterServer = DxClusterService.SERVERS[this.serverIdx];
    this.statusMsg = '连接中…';
    await this.svc.connect(server.host, server.port, cs);
  }

  /** 断开 */
  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  /** 点击 spot — 设电台频率或查看详情 */
  private async onSpotClick(spot: DxSpot): Promise<void> {
    if (this.expCat && this.radioConnected) {
      // CAT 联动：设置电台频率
      const freqHz = Math.round(spot.frequency * 1000); // kHz → Hz
      const ok = await this.mgr.setFrequency(freqHz);
      if (ok) {
        this.getUIContext().getPromptAction().showToast({ message: `已设频率: ${(spot.frequency / 1000).toFixed(3)} MHz` });
      } else {
        this.getUIContext().getPromptAction().showToast({ message: '设置频率失败' });
      }
    } else {
      // 显示详情
      const distInfo = this.calcDistance(spot);
      this.getUIContext().getPromptAction().showToast({ message: `${spot.dxCall} · ${spot.country}\n${spot.frequency} kHz · ${spot.comment}\n${distInfo}` });
    }
  }

  /** 计算距离 */
  private calcDistance(spot: DxSpot): string {
    if (this.homeGrid === '') return '';
    const ent = lookupDxcc(spot.dxCall);
    if (ent === null) return '';
    // 简化：用 DXCC 国家的大致坐标（这里用 CQ 分区估算方向）
    return `${spot.country} · ${spot.continent} · CQ${spot.cqZone}`;
  }

  /** 获取频段颜色 */
  private bandColor(band: string): ResourceColor {
    const map: Record<string, string> = {
      '160m': '#f85149', '80m': '#d29922', '40m': '#3fb950', '30m': '#2f81f7',
      '20m': '#a371f7', '17m': '#f0883e', '15m': '#79c0ff', '12m': '#56d364',
      '10m': '#ff7b72', '6m': '#7ee787', '2m': '#ffa657', 'Other': '#8b949e'
    };
    const v = map[band];
    return v !== undefined ? v : $r('app.color.text_secondary');
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 连接配置 =====
        Column({ space: 8 }) {
          Text('服务器')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Select(DxClusterService.SERVERS.map((s: ClusterServer): SelectOption => {
            return { value: s.name };
          }))
            .selected(this.serverIdx)
            .value(DxClusterService.SERVERS[this.serverIdx].name)
            .onSelect((idx: number) => { this.serverIdx = idx; })
            .width('100%')

          TextInput({ text: this.callsign, placeholder: '你的呼号（用于登录 Cluster）' })
            .onChange((v: string) => { this.callsign = v; })
            .width('100%')

          Row({ space: 10 }) {
            if (this.connected) {
              Button('断开')
                .layoutWeight(1)
                .backgroundColor($r('app.color.danger'))
                .onClick(() => { this.doDisconnect(); })
            } else {
              Button('连接')
                .layoutWeight(1)
                .backgroundColor($r('app.color.success_strong'))
                .onClick(() => { this.doConnect(); })
            }
          }
          .width('100%')

          Text(this.statusMsg)
            .fontSize(12).fontColor(this.connected ? $r('app.color.success') : $r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 筛选和搜索 =====
        if (this.connected) {
          Column({ space: 8 }) {
            TextInput({ text: this.searchQuery, placeholder: '搜索呼号/国家…' })
              .onChange((v: string) => { this.searchQuery = v; })
              .width('100%')

            // 频段筛选
            Row() {
              ForEach(BANDS, (band: string) => {
                Text(band)
                  .fontSize(11)
                  .fontColor(this.filterBand === band ? '#ffffff' : $r('app.color.text_secondary'))
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .borderRadius(6)
                  .backgroundColor(this.filterBand === band ? $r('app.color.accent') : $r('app.color.fill_bg'))
                  .margin({ right: 4 })
                  .onClick(() => { this.filterBand = band; })
              }, (band: string) => band)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)

          // ===== Spot 列表 =====
          if (this.getFilteredSpots().length === 0) {
            Text('暂无 spot 数据，等待接收中…')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding(20)
          } else {
            Text(`共 ${this.getFilteredSpots().length.toString()} 条 spot`)
              .fontSize(12).fontColor($r('app.color.text_secondary'))

            ForEach(this.getFilteredSpots(), (spot: DxSpot) => {
              Row({ space: 8 }) {
                // 频率
                Column() {
                  Text((spot.frequency / 1000).toFixed(3))
                    .fontSize(14).fontWeight(FontWeight.Bold).fontColor(this.bandColor(spot.band))
                  Text(spot.band)
                    .fontSize(9).fontColor($r('app.color.text_tertiary'))
                }
                .width(70)
                .alignItems(HorizontalAlign.Center)

                // 呼号和国家
                Column({ space: 2 }) {
                  Row({ space: 6 }) {
                    Text(spot.dxCall)
                      .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
                    if (spot.continent !== '') {
                      Text(spot.continent)
                        .fontSize(9).fontColor($r('app.color.purple'))
                    }
                  }
                  if (spot.country !== '') {
                    Text(spot.country)
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                  }
                  if (spot.comment !== '') {
                    Text(spot.comment)
                      .fontSize(10).fontColor($r('app.color.text_disabled'))
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                // 时间和操作
                Column() {
                  Text(spot.time)
                    .fontSize(10).fontColor($r('app.color.text_tertiary'))
                  if (this.radioConnected) {
                    Text('→设频')
                      .fontSize(9).fontColor($r('app.color.accent'))
                  }
                }
                .width(50)
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
              .padding(10)
              .borderRadius(8)
              .backgroundColor($r('app.color.page_bg'))
              .onClick(() => { this.onSpotClick(spot); })
            }, (spot: DxSpot) => spot.dxCall + spot.frequency.toString() + spot.timestamp.toString())
          }
        }

        // ===== 说明 =====
        if (!this.connected) {
          Column({ space: 6 }) {
            Text('📡 DX Cluster 使用说明')
              .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text('· 选择服务器并输入呼号，点击连接')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
            Text('· 连接后自动接收全球火腿发布的 spot')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
            Text('· 按频段筛选或搜索特定呼号/国家')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
            Text('· 点击 spot 可查看详情或设电台频率（需先连接电台）')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
            Text('· 蓝色频率 = 20m，绿色 = 40m，黄色 = 80m 等')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .padding(16)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function DxClusterBuilder() {
  NavDestination() {
    DxClusterPage()
  }
  .title(I18n.t('title.dxcluster'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
