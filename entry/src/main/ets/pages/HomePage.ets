/**
 * HamLink 首页仪表盘（v0.7）
 * Hero（含 UTC）→ 通联地图卡（wavelog 风格，WorldMapCanvas）→ 分组功能磁贴
 * 通过 Navigation 路由表（router_map.json）按名称推入各功能页
 */
import { common } from '@kit.AbilityKit';
import { UtcClock } from '../common/UtcClock';
import { QsoFull } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DbService } from '../common/DbService';
import { latLngToGrid } from '../common/GridLocator';
import { SpaceWeatherService } from '../common/SpaceWeatherService';
import { WorldMapCanvas } from '../components/WorldMap';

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
  stack: NavPathStack = new NavPathStack();
  @State utcTime: string = '';
  @State utcDate: string = '';
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State homeGrid: string = '';
  @State gridCount: number = 0;
  private timerId: number = -1;
  private readonly groups: FeatureGroup[] = [
    {
      title: '通联工具',
      icon: '📡',
      items: [
        { name: '电码练习', route: 'morse', icon: '📢', desc: '摩尔斯收发训练' },
        { name: 'CW 解码', route: 'cwdecoder', icon: '🎧', desc: '音频实时抄收' },
        { name: 'FT8 收发', route: 'ft8trcv', icon: '📡', desc: '收发一体·自动应答' },
        { name: '电台控制', route: 'radio', icon: '📻', desc: 'CAT 串口连接' },
        { name: 'APRS', route: 'aprs', icon: '🧭', desc: '位置信标与消息' },
        { name: 'SOTA/POTA', route: 'sotapota', icon: '⛰️', desc: '户外激活管理' }
      ]
    },
    {
      title: '观测数据',
      icon: '🌍',
      items: [
        { name: 'DX 集群', route: 'dxcluster', icon: '🌐', desc: '实时 Spot 信息' },
        { name: 'RBN 监测', route: 'rbn', icon: '🛰️', desc: '信号被抄收反馈' },
        { name: '传播预测', route: 'propagation', icon: '☀️', desc: 'SFI / K 指数' },
        { name: '卫星过境', route: 'satellite', icon: '🛰️', desc: '过境时间预报' },
        { name: '竞赛日历', route: 'contestcal', icon: '📅', desc: '全年赛事安排' },
        { name: '世界时钟', route: 'clock', icon: '🕐', desc: 'UTC / 日出日落' }
      ]
    },
    {
      title: '记录管理',
      icon: '📒',
      items: [
        { name: '通联日志', route: 'log', icon: '📖', desc: 'QSO 录入管理' },
        { name: '竞赛模式', route: 'contest', icon: '🏆', desc: '快速录入计分' },
        { name: 'QSL 卡片', route: 'qsl', icon: '🖼️', desc: '卡片生成导出' },
        { name: '统计分析', route: 'stats', icon: '📊', desc: '通联数据统计' }
      ]
    },
    {
      title: '辅助工具',
      icon: '🧰',
      items: [
        { name: '呼号查询', route: 'callsign', icon: '🪪', desc: '呼号数据库检索' },
        { name: '考试练习', route: 'exam', icon: '🎓', desc: 'HamCQ 验证题库' },
        { name: '天线计算', route: 'antenna', icon: '📐', desc: '振子尺寸计算' },
        { name: '通联地图', route: 'map', icon: '🗺️', desc: 'QSO 分布地图' },
        { name: '定位工具', route: 'location', icon: '📍', desc: '网格坐标定位' },
        { name: '云同步', route: 'sync', icon: '☁️', desc: 'eQSL / LOTW' },
        { name: '频段计划', route: 'bandplan', icon: '🎚️', desc: 'IARU 频段查询' }
      ]
    },
    {
      title: '设置',
      icon: '⚙️',
      items: [
        { name: '设置', route: 'settings', icon: '⚙️', desc: '本台信息 / 偏好' }
      ]
    }
  ];

  aboutToAppear(): void {
    this.updateClock();
    this.timerId = setInterval(() => {
      this.updateClock();
    }, 1000);
    this.loadMapData();
    // 静默刷新空间天气：缓存供桌面卡片读取，K ≥ 5 地磁暴时本地通知（6 小时节流）
    SpaceWeatherService.refreshSolarData(this.getUIContext().getHostContext() as common.UIAbilityContext);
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
            Text('业余无线电工具箱')
              .fontSize(22)
              .fontWeight(FontWeight.Bold)
              .maxLines(1)
              .fontColor($r('app.color.text_primary'))
            Text('v1.0.0')
              .fontSize(11)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.accent_soft'))
              .borderRadius(10)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          }

          Blank()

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
        .width('100%')
        .margin({ bottom: 14 })

        // 通联地图卡（wavelog 首页风格）
        Column({ space: 10 }) {
          Row() {
            Row({ space: 6 }) {
              Text('🗺️')
                .fontSize(14)
              Text('通联地图')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
            }
            Blank()
            Text(this.qsos.length.toString() + ' 条通联 · ' + this.gridCount.toString() + ' 个网格')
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
            homeGrid: this.homeGrid
          })
            .width('100%')
            .borderRadius(10)
            .clip(true)

          Text('展开大图 ›')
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
              }, (item: FeatureItem) => item.route)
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
    .edgeEffect(EdgeEffect.Spring)
  }
}
