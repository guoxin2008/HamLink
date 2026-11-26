/**
 * HamLink 首页仪表盘（v0.6）
 * 分组式功能导航：通联工具 / 观测数据 / 记录管理 / 辅助工具 / 设置
 * 通过 Navigation 路由表（router_map.json）按名称推入各功能页
 */
import { UtcClock } from '../common/UtcClock';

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
  private timerId: number = -1;
  private readonly groups: FeatureGroup[] = [
    {
      title: '通联工具',
      icon: '📡',
      items: [
        { name: '电码练习', route: 'morse', icon: '📢', desc: '摩尔斯收发训练' },
        { name: 'FT8 发送', route: 'ft8', icon: '📶', desc: '报文编码播放' },
        { name: 'FT8 接收', route: 'ft8rx', icon: '🎧', desc: '麦克风实时解码' },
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
    Scroll() {
      Column() {
        // 顶部 Hero
        Column({ space: 4 }) {
          Row({ space: 8 }) {
            Text('HamLink')
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            Text('v0.5.1')
              .fontSize(12)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.accent_soft'))
              .borderRadius(10)
              .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          }
          .width('100%')

          Text('业余无线电全能工具箱')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ bottom: 16 })

        // UTC 时钟卡
        Row() {
          Column() {
            Text('UTC 时间')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
            Text(this.utcTime)
              .fontSize(26)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .fontFamily('monospace')
          }
          .alignItems(HorizontalAlign.Start)

          Blank()

          Text(this.utcDate)
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .fontFamily('monospace')
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))
        .border({ width: 1, color: $r('app.color.border') })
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
