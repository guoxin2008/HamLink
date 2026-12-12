/**
 * SidePanel — 横屏/宽屏右侧固定栏
 * 上：通联地图缩略（静态预览）；下：最近 QSO 记录列表
 * 由 Index 在窗口宽 ≥840vp 且横向时显示，左侧保留当前功能页
 */
import { common } from '@kit.AbilityKit';
import { QsoFull, DbService } from '../common/DbService';
import { LocationService } from '../common/LocationService';
import { WorldMapCanvas } from './WorldMap';

@Component
export struct SidePanel {
  @Consume('index') stack: NavPathStack;
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State homeGrid: string = '';
  @State loading: boolean = true;

  aboutToAppear(): void {
    this.reload();
  }

  private async reload(): Promise<void> {
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const home = await LocationService.getHomeLatLng(ctx);
      this.homeLat = home.lat;
      this.homeLon = home.lon;
      this.homeGrid = await LocationService.getHomeGrid(ctx);
      this.qsos = await DbService.loadAllQsos(ctx);
    } catch (_e) {
      this.qsos = [];
    }
    this.loading = false;
  }

  build() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        Text('🗺️')
          .fontSize(14)
        Text('通联总览')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('刷新')
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .onClick(() => {
            this.reload();
          })
      }
      .width('100%')

      WorldMapCanvas({
        qsos: this.qsos,
        showQso: true,
        showDx: false,
        showSat: false,
        showGridLabels: true,
        showWorkedGrids: true,
        showLegend: false,
        homeLat: this.homeLat,
        homeLon: this.homeLon,
        homeGrid: this.homeGrid,
        interactive: false
      })
        .width('100%')
        .borderRadius(10)

      Row() {
        Text('最近通联')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('查看全部 ›')
          .fontSize(11)
          .fontColor($r('app.color.accent'))
          .onClick(() => {
            this.stack.pushPathByName('log', null);
          })
      }
      .width('100%')

      if (this.loading) {
        Text('加载中…')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .padding(16)
      } else if (this.qsos.length === 0) {
        Text('暂无通联记录')
          .fontSize(12)
          .fontColor($r('app.color.text_tertiary'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .padding(16)
      } else {
        List({ space: 2 }) {
          ForEach(this.qsos, (q: QsoFull) => {
            ListItem() {
              Row({ space: 6 }) {
                Text(q.callsign)
                  .fontSize(12)
                  .fontColor($r('app.color.text_primary'))
                  .fontFamily('monospace')
                  .width(96)
                Text(q.band)
                  .fontSize(10)
                  .fontColor($r('app.color.accent'))
                  .width(40)
                Text(q.mode)
                  .fontSize(10)
                  .fontColor($r('app.color.text_secondary'))
                  .width(44)
                Text(q.qsoDate)
                  .fontSize(9)
                  .fontColor($r('app.color.text_tertiary'))
                  .fontFamily('monospace')
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ top: 5, bottom: 5 })
              .onClick(() => {
                this.stack.pushPathByName('log', null);
              })
            }
          }, (q: QsoFull) => q.id.toString())
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
      }
    }
    .width('100%')
    .height('100%')
    .padding(12)
    .backgroundColor($r('app.color.card_bg'))
    .border({ width: { left: 1 }, color: $r('app.color.border') })
  }
}
