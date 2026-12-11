/**
 * HamLink 首页仪表盘（v0.7）
 * Hero（含 UTC）→ 通联地图卡（wavelog 风格，WorldMapCanvas）→ 分组功能磁贴
 * 通过 Navigation 路由表（router_map.json）按名称推入各功能页
 */
import { common, bundleManager } from '@kit.AbilityKit';
import { UtcClock } from '../common/UtcClock';
import { QsoFull } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DbService } from '../common/DbService';
import { latLngToGrid } from '../common/GridLocator';
import { SpaceWeatherService } from '../common/SpaceWeatherService';
import { WorldMapCanvas } from '../components/WorldMap';
import { I18n } from '../common/I18n';
import { FeatureItem, buildQuickItems } from '../common/FeatureCatalog';

@Component
export struct HomePage {
  @Consume('index') stack: NavPathStack;
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State homeGrid: string = '';
  @State gridCount: number = 0;
  @State quickItems: FeatureItem[] = [];
  /** 应用版本号（bundleManager 动态读取，避免硬编码漏更） */
  @State appVersion: string = '';
  /** 跟随 AppStorage('app_lang')，语言切换时重建分组标签 */
  @StorageProp('app_lang') @Watch('onLangChanged') appLang: string = 'zh';

  /** 首页快捷入口（完整功能见底部标签） */
  private buildQuick(): void {
    this.quickItems = buildQuickItems();
  }

  private onLangChanged(): void {
    this.buildQuick();
  }

  aboutToAppear(): void {
    this.buildQuick();
    this.appVersion = 'v' + bundleManager.getBundleInfoForSelfSync(
      bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT).versionName;
    this.loadMapData();
    // 静默刷新空间天气：缓存供桌面卡片读取，K ≥ 5 地磁暴时本地通知（6 小时节流）
    SpaceWeatherService.refreshSolarData(this.getUIContext().getHostContext() as common.UIAbilityContext);
  }

  private async loadMapData(): Promise<void> {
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
    const grids = new Set<string>();
    for (const q of this.qsos) {
      let g = q.grid;
      if (g.length < 4 && !(q.lat === 0 && q.lon === 0)) {
        g = latLngToGrid(q.lat, q.lon, 4);
      }
      if (g.length >= 4) {
        grids.add(g.toUpperCase().substring(0, 4));
      }
    }
    this.gridCount = grids.size;
  }

  build() {
    Scroll() {
      Column() {
        // 顶部 Hero（紧凑，含 UTC 时间）
        Row() {
          Row({ space: 8 }) {
            Text(I18n.t('home.app_name'))
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .maxLines(1)
              .fontColor($r('app.color.text_primary'))
            Text(this.appVersion)
              .fontSize(11)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.accent_soft'))
              .borderRadius(10)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          }

          Blank()

          HomeUtcClock()
        }
        .width('100%')
        .margin({ bottom: 14 })

        // 通联地图卡（wavelog 首页风格）
        Column({ space: 10 }) {
          Row() {
            Row({ space: 6 }) {
              Text('🗺️')
                .fontSize(14)
              Text(I18n.t('home.map_card'))
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
            }
            Blank()
            Text(this.qsos.length.toString() + I18n.t('home.qso_unit')
              + this.gridCount.toString() + I18n.t('home.grid_unit'))
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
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

          Text(I18n.t('map.attribution'))
            .fontSize(9)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
            .textAlign(TextAlign.Center)

          Text(I18n.t('home.expand_map'))
            .fontSize(12)
            .fontColor($r('app.color.accent'))
            .alignSelf(ItemAlign.End)
            .onClick(() => {
              this.stack.pushPathByName('map', null);
            })
        }
        .width('100%')
        .padding(12)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))
        .border({ width: 1, color: $r('app.color.border') })
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 20 })

        // 快捷入口（完整功能见底部标签）
        Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
          ForEach(this.quickItems, (it: FeatureItem) => {
            Column({ space: 6 }) {
              Text(it.icon)
                .fontSize(26)
              Text(it.name)
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.text_primary'))
              Text(it.desc)
                .fontSize(10)
                .fontColor($r('app.color.text_tertiary'))
            }
            .width('48.5%')
            .padding({ top: 14, bottom: 12, left: 8, right: 8 })
            .borderRadius(14)
            .backgroundColor($r('app.color.card_bg'))
            .border({ width: 1, color: $r('app.color.border') })
            .alignItems(HorizontalAlign.Center)
            .margin({ bottom: 10 })
            .onClick(() => {
              this.stack.pushPathByName(it.route, null);
            })
          }, (it: FeatureItem) => it.route + '_' + it.name)
        }
        .width('100%')
        .constraintSize({ maxWidth: 720 })
        .alignSelf(ItemAlign.Center)
        .margin({ bottom: 8 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .align(Alignment.TopStart)
    .edgeEffect(EdgeEffect.None)
  }
}

/** 顶部 UTC 时钟（独立组件：每秒刷新只重建自身两行文本，不牵连首页整页） */
@Component
struct HomeUtcClock {
  @State utcTime: string = '';
  @State utcDate: string = '';
  private timerId: number = -1;

  aboutToAppear(): void {
    this.updateClock();
    this.timerId = setInterval(() => {
      this.updateClock();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private updateClock(): void {
    const now = new Date();
    this.utcTime = UtcClock.formatUtc(now);
    this.utcDate = UtcClock.formatUtcDate(now);
  }

  build() {
    Column({ space: 2 }) {
      Text('UTC ' + this.utcDate)
        .fontSize(10)
        .fontColor($r('app.color.text_tertiary'))
        .fontFamily('monospace')
      Text(this.utcTime)
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.text_primary'))
        .fontFamily('monospace')
    }
    .alignItems(HorizontalAlign.End)
  }
}