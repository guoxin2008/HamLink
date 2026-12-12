/**
 * APRS 页（v0.5.0 新增）
 * APRS-IS 连接、位置信标收发、附近站点列表、消息发送
 */
import { AprsService, AprsPosition, AprsMessage, AprsStation, AprsStatus } from '../common/AprsService';
import { LocationService } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

const SERVERS: string[] = AprsService.getServers();

@Component
export struct AprsPage {
  @State status: AprsStatus = 'disconnected';
  @State callsign: string = '';
  @State passcode: string = '';
  @State serverIdx: number = 0;
  @State filterRange: string = '50';

  @State stations: AprsStation[] = [];
  @State positions: AprsPosition[] = [];
  @State messages: AprsMessage[] = [];
  @State homeGrid: string = '';
  @State homeLat: number = 39.9042;
  @State homeLon: number = 116.4074;

  // 信标发送
  @State beaconComment: string = 'HamLink Mobile';
  @State statusText: string = 'On the air';

  // 消息发送
  @State msgTo: string = '';
  @State msgText: string = '';

  // 刷新计时
  private timerId: number = -1;
  private svc: AprsService = new AprsService();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
      if (g !== '' && g.length >= 4) {
        const ll = gridToLatLng(g);
        this.homeLat = ll.lat;
        this.homeLon = ll.lon;
        this.updateFilter();
      }
    });
    LocationService.getHomeCallsign(ctx).then((c: string) => {
      this.callsign = c;
      if (c !== '') {
        this.passcode = AprsService.calculatePasscode(c).toString();
      }
    });

    // 设置回调
    this.svc.setCallbacks(
      (s: AprsStatus) => {
        this.status = s;
        if (s === 'connected') {
          this.getUIContext().getPromptAction().showToast({ message: 'APRS-IS 已连接' });
        }
      },
      (pos: AprsPosition) => {
        this.positions.unshift(pos);
        if (this.positions.length > 100) {
          this.positions.pop();
        }
        this.stations = this.svc.getStations();
      },
      (msg: AprsMessage) => {
        this.messages.unshift(msg);
        if (this.messages.length > 50) {
          this.messages.pop();
        }
      }
    );

    // 定时刷新站点列表（更新"最后听到"时间）
    this.timerId = setInterval(() => {
      if (this.status === 'connected') {
        this.stations = this.svc.getStations();
      }
    }, 5000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    this.svc.disconnect();
  }

  private updateFilter(): void {
    // APRS-IS 过滤器: r/lat/lon/radius（以本台为中心，半径km）
    const filter = 'r/' + this.homeLat.toFixed(2) + '/' + this.homeLon.toFixed(2) + '/' + this.filterRange;
    this.svc.setFilter(filter);
  }

  private async doConnect(): Promise<void> {
    if (this.callsign === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请先在设置中配置呼号' });
      return;
    }
    const pc = parseInt(this.passcode, 10);
    this.svc.setCallsign(this.callsign, isNaN(pc) ? -1 : pc);
    this.svc.setServer(SERVERS[this.serverIdx]);
    this.updateFilter();
    const ok = await this.svc.connect();
    if (!ok) {
      this.getUIContext().getPromptAction().showToast({ message: '连接失败，请检查网络' });
    }
  }

  private async doDisconnect(): Promise<void> {
    await this.svc.disconnect();
  }

  private async sendBeacon(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接 APRS-IS' });
      return;
    }
    const ok = await this.svc.sendPositionBeacon(
      this.homeLat, this.homeLon, this.beaconComment, '/', '>'
    );
    this.getUIContext().getPromptAction().showToast({ message: ok ? '信标已发送' : '发送失败' });
  }

  private async sendGridBeacon(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接 APRS-IS' });
      return;
    }
    if (this.homeGrid === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请先设置本台网格' });
      return;
    }
    const ok = await this.svc.sendGridBeacon(this.homeGrid, this.beaconComment);
    this.getUIContext().getPromptAction().showToast({ message: ok ? '网格信标已发送' : '发送失败' });
  }

  private async sendStatus(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接 APRS-IS' });
      return;
    }
    if (this.statusText === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入状态文本' });
      return;
    }
    const ok = await this.svc.sendStatus(this.statusText);
    this.getUIContext().getPromptAction().showToast({ message: ok ? '状态已发送' : '发送失败' });
  }

  private async sendMsg(): Promise<void> {
    if (this.status !== 'connected') {
      this.getUIContext().getPromptAction().showToast({ message: '请先连接 APRS-IS' });
      return;
    }
    if (this.msgTo === '' || this.msgText === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请填写接收方和消息' });
      return;
    }
    const ok = await this.svc.sendTextMessage(this.msgTo, this.msgText);
    if (ok) {
      this.getUIContext().getPromptAction().showToast({ message: '消息已发送' });
      this.msgText = '';
    } else {
      this.getUIContext().getPromptAction().showToast({ message: '发送失败' });
    }
  }

  private statusText2(s: AprsStatus): string {
    switch (s) {
      case 'disconnected': return '未连接';
      case 'connecting': return '连接中…';
      case 'connected': return '已连接';
      case 'error': return '连接错误';
    }
    return '未知';
  }

  private statusColor(s: AprsStatus): ResourceColor {
    switch (s) {
      case 'connected': return $r('app.color.success');
      case 'connecting': return $r('app.color.warning');
      case 'error': return $r('app.color.danger');
      default: return $r('app.color.text_secondary');
    }
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Text('Automatic Packet Reporting System')
          .fontSize(11).fontColor($r('app.color.text_secondary'))

        // ===== 连接状态 =====
        Row({ space: 10 }) {
          Text(this.statusText2(this.status))
            .fontSize(14)
            .fontColor(this.statusColor(this.status))
            .layoutWeight(1)
          if (this.status === 'connected' || this.status === 'connecting') {
            Button('断开')
              .height(32).fontSize(12)
              .backgroundColor($r('app.color.danger'))
              .onClick(() => { this.doDisconnect(); })
          } else {
            Button('连接')
              .height(32).fontSize(12)
              .backgroundColor($r('app.color.success_strong'))
              .onClick(() => { this.doConnect(); })
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(10)

        // ===== 配置 =====
        Column({ space: 10 }) {
          Text('APRS-IS 配置')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 10 }) {
            Text('呼号').fontSize(12).fontColor($r('app.color.text_secondary')).width(50)
            TextInput({ text: this.callsign, placeholder: '你的呼号' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.callsign = v; })
          }
          .width('100%')

          Row({ space: 10 }) {
            Text('Passcode').fontSize(12).fontColor($r('app.color.text_secondary')).width(50)
            TextInput({ text: this.passcode, placeholder: '留空为只读模式' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => {
                this.passcode = v;
                if (this.callsign !== '' && v === '') {
                  this.passcode = AprsService.calculatePasscode(this.callsign).toString();
                }
              })
          }
          .width('100%')

          Row({ space: 10 }) {
            Text('服务器').fontSize(12).fontColor($r('app.color.text_secondary')).width(50)
            Select(SERVERS.map((s: string): SelectOption => { return { value: s }; }))
              .selected(this.serverIdx)
              .value(SERVERS[this.serverIdx])
              .onSelect((idx: number) => { this.serverIdx = idx; })
              .layoutWeight(1)
          }
          .width('100%')

          Row({ space: 10 }) {
            Text('半径(km)').fontSize(12).fontColor($r('app.color.text_secondary')).width(60)
            TextInput({ text: this.filterRange, placeholder: '50' })
              .type(InputType.Number)
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .width(80)
              .onChange((v: string) => {
                this.filterRange = v;
                this.updateFilter();
              })
            Text('本台: ' + this.homeGrid)
              .fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 信标发送 =====
        Column({ space: 10 }) {
          Text('位置信标')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          TextInput({ text: this.beaconComment, placeholder: '信标备注' })
            .fontSize(13)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .onChange((v: string) => { this.beaconComment = v; })

          Row({ space: 8 }) {
            Button('发送位置')
              .height(36).fontSize(12)
              .backgroundColor($r('app.color.accent'))
              .layoutWeight(1)
              .onClick(() => { this.sendBeacon(); })
            Button('网格信标')
              .height(36).fontSize(12)
              .backgroundColor($r('app.color.success_strong'))
              .layoutWeight(1)
              .onClick(() => { this.sendGridBeacon(); })
          }
          .width('100%')

          Row({ space: 8 }) {
            TextInput({ text: this.statusText, placeholder: '状态文本' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.statusText = v; })
            Button('发送')
              .height(36).fontSize(12)
              .backgroundColor($r('app.color.border'))
              .onClick(() => { this.sendStatus(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 消息发送 =====
        Column({ space: 10 }) {
          Text('APRS 消息')
            .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 8 }) {
            TextInput({ text: this.msgTo, placeholder: '接收方呼号' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .width(120)
              .onChange((v: string) => { this.msgTo = v.toUpperCase(); })
            TextInput({ text: this.msgText, placeholder: '消息内容' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
              .onChange((v: string) => { this.msgText = v; })
          }
          .width('100%')

          Button('发送消息')
            .height(36).fontSize(12)
            .backgroundColor($r('app.color.accent'))
            .onClick(() => { this.sendMsg(); })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 消息列表 =====
        if (this.messages.length > 0) {
          Column({ space: 6 }) {
            Text('收到消息 (' + this.messages.length.toString() + ')')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
            ForEach(this.messages.slice(0, 10), (msg: AprsMessage) => {
              Column() {
                Row() {
                  Text(msg.from + ' → ' + msg.to)
                    .fontSize(12).fontColor($r('app.color.accent_light'))
                  Text(AprsService.formatLastHeard(msg.timestamp))
                    .fontSize(10).fontColor($r('app.color.text_tertiary'))
                }
                .width('100%')
                .justifyContent(FlexAlign.SpaceBetween)
                Text(msg.text)
                  .fontSize(12).fontColor($r('app.color.text_primary'))
                  .width('100%')
                  .margin({ top: 2 })
              }
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.page_bg'))
              .borderRadius(6)
            }, (msg: AprsMessage) => msg.timestamp.toString())
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 附近站点 =====
        Column({ space: 6 }) {
          Text('附近站点 (' + this.stations.length.toString() + ')')
            .fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          if (this.stations.length === 0) {
            Text('连接后显示附近 APRS 站点')
              .fontSize(12).fontColor($r('app.color.text_tertiary'))
          } else {
            ForEach(this.stations.slice(0, 30), (st: AprsStation) => {
              Row({ space: 8 }) {
                Column() {
                  Text(st.callsign + (st.isDirect ? ' (直跳)' : ''))
                    .fontSize(12).fontColor(st.isDirect ? $r('app.color.success') : $r('app.color.text_primary'))
                  if (st.position !== null) {
                    Text(st.position.lat.toFixed(2) + '°, ' + st.position.lon.toFixed(2) + '°')
                      .fontSize(10).fontColor($r('app.color.text_secondary'))
                      .fontFamily('monospace')
                  }
                  if (st.position !== null && st.position.comment !== '') {
                    Text(st.position.comment)
                      .fontSize(10).fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                  }
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)
                Column() {
                  Text(st.packets.toString() + ' 包')
                    .fontSize(10).fontColor($r('app.color.text_secondary'))
                  Text(AprsService.formatLastHeard(st.lastHeard))
                    .fontSize(10).fontColor($r('app.color.text_tertiary'))
                }
                .alignItems(HorizontalAlign.End)
              }
              .width('100%')
              .padding(8)
              .backgroundColor($r('app.color.page_bg'))
              .borderRadius(6)
            }, (st: AprsStation) => st.callsign)
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(10)
        .alignItems(HorizontalAlign.Start)

        Text('⚠ APRS 使用需要持有业余无线电执照，请遵守当地法规')
          .fontSize(11).fontColor($r('app.color.warning'))
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function AprsBuilder() {
  NavDestination() {
    AprsPage()
  }
  .title(I18n.t('title.aprs'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
