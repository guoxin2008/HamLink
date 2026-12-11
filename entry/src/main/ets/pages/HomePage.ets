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

interface FeatureItem {
  name: string;
  route: string;
  icon: string;
  desc: string;
}

interface FeatureGroup {
  title: string;
  icon: string;
  items: FeatureItem[];
}

@Component
export struct HomePage {
  @Consume('index') stack: NavPathStack;
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State homeGrid: string = '';
  @State gridCount: number = 0;
  @State groups: FeatureGroup[] = [];
  /** 应用版本号（bundleManager 动态读取，避免硬编码漏更） */
  @State appVersion: string = '';
  /** 跟随 AppStorage('app_lang')，语言切换时重建分组标签 */
  @StorageProp('app_lang') @Watch('onLangChanged') appLang: string = 'zh';

  /** 按当前语言构建功能分组 */
  private buildGroups(): void {
    this.groups = [
      {
        title: I18n.t('home.group.tools'),
        icon: '📡',
        items: [
          { name: I18n.t('feat.morse'), route: 'morse', icon: '📢', desc: I18n.t('feat.morse.desc') },
          { name: I18n.t('feat.cwdecoder'), route: 'cwdecoder', icon: '🎧', desc: I18n.t('feat.cwdecoder.desc') },
          { name: I18n.t('feat.ft8trcv'), route: 'ft8trcv', icon: '📡', desc: I18n.t('feat.ft8trcv.desc') },
          { name: I18n.t('feat.radio'), route: 'radio', icon: '📻', desc: I18n.t('feat.radio.desc') },
          { name: I18n.t('feat.aprs'), route: 'aprs', icon: '🧭', desc: I18n.t('feat.aprs.desc') },
          { name: I18n.t('feat.sotapota'), route: 'sotapota', icon: '⛰️', desc: I18n.t('feat.sotapota.desc') }
        ]
      },
      {
        title: I18n.t('home.group.sstv'),
        icon: '📺',
        items: [
          { name: I18n.t('feat.sstvencode'), route: 'sstvencode', icon: '🖼️', desc: I18n.t('feat.sstvencode.desc') },
          { name: I18n.t('feat.sstvdecode'), route: 'sstvdecode', icon: '📷', desc: I18n.t('feat.sstvdecode.desc') },
          { name: I18n.t('feat.sstvspectrum'), route: 'sstvspectrum', icon: '📊', desc: I18n.t('feat.sstvspectrum.desc') }
        ]
      },
      {
        title: I18n.t('home.group.obs'),
        icon: '🌍',
        items: [
          { name: I18n.t('feat.dxcluster'), route: 'dxcluster', icon: '🌐', desc: I18n.t('feat.dxcluster.desc') },
          { name: I18n.t('feat.rbn'), route: 'rbn', icon: '🛰️', desc: I18n.t('feat.rbn.desc') },
          { name: I18n.t('feat.propagation'), route: 'propagation', icon: '☀️', desc: I18n.t('feat.propagation.desc') },
          { name: I18n.t('feat.satellite'), route: 'satellite', icon: '🛰️', desc: I18n.t('feat.satellite.desc') },
          { name: I18n.t('feat.contestcal'), route: 'contestcal', icon: '📅', desc: I18n.t('feat.contestcal.desc') },
          { name: I18n.t('feat.clock'), route: 'clock', icon: '🕐', desc: I18n.t('feat.clock.desc') }
        ]
      },
      {
        title: I18n.t('home.group.records'),
        icon: '📒',
        items: [
          { name: I18n.t('feat.log'), route: 'log', icon: '📖', desc: I18n.t('feat.log.desc') },
          { name: I18n.t('feat.contest'), route: 'contest', icon: '🏆', desc: I18n.t('feat.contest.desc') },
          { name: I18n.t('feat.qsl'), route: 'qsl', icon: '🖼️', desc: I18n.t('feat.qsl.desc') },
          { name: I18n.t('feat.stats'), route: 'stats', icon: '📊', desc: I18n.t('feat.stats.desc') }
        ]
      },
      {
        title: I18n.t('home.group.aux'),
        icon: '🧰',
        items: [
          { name: I18n.t('feat.callsign'), route: 'callsign', icon: '🪪', desc: I18n.t('feat.callsign.desc') },
          { name: I18n.t('feat.exam'), route: 'exam', icon: '🎓', desc: I18n.t('feat.exam.desc') },
          { name: I18n.t('feat.antenna'), route: 'antenna', icon: '📐', desc: I18n.t('feat.antenna.desc') },
          { name: I18n.t('feat.map'), route: 'map', icon: '🗺️', desc: I18n.t('feat.map.desc') },
          { name: I18n.t('feat.location'), route: 'location', icon: '📍', desc: I18n.t('feat.location.desc') },
          { name: I18n.t('feat.sync'), route: 'sync', icon: '☁️', desc: I18n.t('feat.sync.desc') },
          { name: I18n.t('feat.bandplan'), route: 'bandplan', icon: '🎚️', desc: I18n.t('feat.bandplan.desc') }
        ]
      },
      {
        title: I18n.t('home.group.settings'),
        icon: '⚙️',
        items: [
          { name: I18n.t('feat.settings'), route: 'settings', icon: '⚙️', desc: I18n.t('feat.settings.desc') }
        ]
      }
    ];
  }

  private onLangChanged(): void {
    this.buildGroups();
  }

  aboutToAppear(): void {
    this.buildGroups();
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

        // 功能分组
        ForEach(this.groups, (g: FeatureGroup) => {
          Column({ space: 10 }) {
            Row({ space: 6 }) {
              Text(g.icon)
                .fontSize(14)
              Text(g.title)
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              ForEach(g.items, (item: FeatureItem) => {
                Column({ space: 6 }) {
                  Text(item.icon)
                    .fontSize(26)
                  Text(item.name)
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text(item.desc)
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
                  this.stack.pushPathByName(item.route, null);
                })
              }, (item: FeatureItem) => item.route + '_' + item.name)
            }
            .width('100%')
          }
          .width('100%')
          .margin({ bottom: 8 })
        }, (g: FeatureGroup) => g.title)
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