/**
 * 统计分析页（v0.4.2 优化版）
 * 使用 DbService 统一数据库服务
 * 通联数据全景仪表盘：最远距离/DXCC/VUCC/Band-Mode 矩阵/大洲分布/CQ 分区
 */
import { common } from '@kit.AbilityKit';
import { QsoAnalyzer, QsoFull, QsoStats, QsoAnDxccCount, QsoAnGridCount } from '../common/QsoAnalyzer';
import { LocationService } from '../common/LocationService';
import { DxccEntity } from '../common/DxccDatabase';
import { DbService } from '../common/DbService';
import { I18n } from '../common/I18n';

@Component
export struct StatsPage {
  @State stats: QsoStats | null = null;
  @State homeGrid: string = '';
  @State loading: boolean = true;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    await this.loadStats();
  }

  onPageShow(): void {
    this.loadStats();
  }

  private async loadStats(): Promise<void> {
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      if (all.length > 0) {
        this.stats = QsoAnalyzer.analyze(all, this.homeGrid);
      } else {
        this.stats = null;
      }
    } catch (e) {
      this.stats = null;
    }
    this.loading = false;
  }

  @Builder
  StatCard(title: string, value: string, sub: string, color: ResourceColor) {
    Column() {
      Text(value)
        .fontSize(28).fontWeight(FontWeight.Bold).fontColor(color)
      Text(title).fontSize(12).fontColor($r('app.color.text_secondary')).margin({ top: 4 })
      if (sub !== '') {
        Text(sub).fontSize(10).fontColor($r('app.color.text_secondary')).margin({ top: 2 })
      }
    }
    .layoutWeight(1)
    .padding(16)
    .backgroundColor($r('app.color.card_bg'))
    .borderRadius(12)
    .alignItems(HorizontalAlign.Center)
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private sortedModes(): string[] {
    if (this.stats === null) {
      return [];
    }
    return Array.from(this.stats.modeStats.keys()).sort();
  }

  private bandModeCount(band: string, mode: string): number {
    if (this.stats === null) {
      return 0;
    }
    const modeMap = this.stats.bandModeMatrix.get(band);
    if (modeMap === undefined) {
      return 0;
    }
    const cnt = modeMap.get(mode);
    return cnt !== undefined ? cnt : 0;
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Blank()
          Button('刷新')
            .height(32)
            .onClick(() => { this.loadStats(); })
        }
        .width('100%')

        if (this.loading) {
          Text('加载中…').fontSize(14).fontColor($r('app.color.text_secondary')).margin({ top: 40 })
        } else if (this.stats === null) {
          Column({ space: 8 }) {
            Text('📭').fontSize(48)
            Text('暂无通联数据').fontSize(16).fontColor($r('app.color.text_secondary'))
            Text('先在日志页录入 QSO，或从 Wavelog 同步导入').fontSize(12).fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .margin({ top: 60 })
          .alignItems(HorizontalAlign.Center)
        } else {
          // 核心指标卡片
          Row({ space: 10 }) {
            this.StatCard('总通联', this.stats.totalQso.toString(), '', $r('app.color.accent'))
            this.StatCard('DXCC 实体', this.stats.uniqueDxccCount.toString(), `/${this.stats.uniqueCountries.length} 国家`, $r('app.color.purple'))
          }
          .width('100%')

          Row({ space: 10 }) {
            this.StatCard('VUCC 四位网格', this.stats.uniqueGrids4.toString(), '', $r('app.color.success'))
            this.StatCard('六位网格', this.stats.uniqueGrids6.toString(), '', $r('app.color.warning'))
          }
          .width('100%')

          // 最远通联
          if (this.stats.maxDistance !== null) {
            Column({ space: 6 }) {
              Text('🏆 最远通联').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              Text(this.stats.maxDistance.callsign)
                .fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
              Row({ space: 8 }) {
                Text(`${this.stats.maxDistance.distanceKm} km`)
                  .fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
                Text(`${this.stats.maxDistance.bearing}° ${this.stats.maxDistance.bearingText}`)
                  .fontSize(14).fontColor($r('app.color.text_secondary'))
              }
              if (this.stats.maxDistance.grid !== '') {
                Text(`📍 ${this.stats.maxDistance.grid} · ${this.stats.maxDistance.country}`)
                  .fontSize(12).fontColor($r('app.color.text_secondary'))
              }
              Text(`${this.stats.maxDistance.band} · ${this.stats.maxDistance.mode} · ${this.stats.maxDistance.date}`)
                .fontSize(12).fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .padding(16)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // 大洲分布
          if (this.stats.continentStats.size > 0) {
            Column({ space: 8 }) {
              Text('🌍 大洲分布').fontSize(15).fontWeight(FontWeight.Bold)
              ForEach(Array.from(this.stats.continentStats.entries()).sort((a, b) => b[1] - a[1]),
                (item: [string, number]) => {
                  Row() {
                    Text(this.continentLabel(item[0]))
                      .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    Text(item[1].toString())
                      .fontSize(13).fontColor($r('app.color.text_secondary'))
                  }
                  .width('100%')
                }, (item: [string, number]) => item[0])
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Band × Mode 矩阵
          if (this.stats.bandModeMatrix.size > 0) {
            Column({ space: 8 }) {
              Text('📊 频段 × 模式矩阵').fontSize(15).fontWeight(FontWeight.Bold)
              Row() {
                Text('Band').fontSize(10).fontColor($r('app.color.text_secondary')).width('20%')
                ForEach(this.sortedModes(), (m: string) => {
                  Text(m).fontSize(10).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Center)
                }, (m: string) => m)
                Text('合计').fontSize(10).fontColor($r('app.color.text_secondary')).width('15%').textAlign(TextAlign.Center)
              }
              .width('100%')
              ForEach(Array.from(this.stats.bandStats.keys()).sort(), (band: string) => {
                Row() {
                  Text(band).fontSize(11).fontColor($r('app.color.text_primary')).width('20%')
                  ForEach(this.sortedModes(), (m: string) => {
                    Text(this.bandModeCount(band, m) > 0 ? this.bandModeCount(band, m).toString() : '-')
                      .fontSize(11)
                      .fontColor(this.bandModeCount(band, m) > 0 ? $r('app.color.success') : $r('app.color.text_tertiary'))
                      .layoutWeight(1)
                      .textAlign(TextAlign.Center)
                  }, (m: string) => m)
                  Text(this.stats!.bandStats.get(band)!.toString())
                    .fontSize(11).fontColor($r('app.color.warning')).width('15%').textAlign(TextAlign.Center)
                }
                .width('100%')
                .padding({ top: 4, bottom: 4 })
              }, (band: string) => band)
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Top DXCC
          if (this.stats.topDxcc.length > 0) {
            Column({ space: 8 }) {
              Text('🏆 DXCC Top 10').fontSize(15).fontWeight(FontWeight.Bold)
              ForEach(this.stats.topDxcc, (item: QsoAnDxccCount, idx: number) => {
                Row() {
                  Text(`${(idx + 1).toString()}. ${item.entity.flag} ${item.entity.name}`)
                    .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                  Text(`${item.count} 次`).fontSize(13).fontColor($r('app.color.purple'))
                }
                .width('100%')
              }, (item: QsoAnDxccCount) => item.entity.name)
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // Top 网格
          if (this.stats.topGrids.length > 0) {
            Column({ space: 8 }) {
              Text('📍 网格 Top 10').fontSize(15).fontWeight(FontWeight.Bold)
              ForEach(this.stats.topGrids, (item: QsoAnGridCount, idx: number) => {
                Row() {
                  Text(`${(idx + 1).toString()}. ${item.grid}`)
                    .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                  Text(`${item.count} 次`).fontSize(13).fontColor($r('app.color.success'))
                }
                .width('100%')
              }, (item: QsoAnGridCount) => item.grid)
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }

          // CQ 分区
          if (this.stats.cqZoneStats.size > 0) {
            Column({ space: 8 }) {
              Text('🗺 CQ 分区分布').fontSize(15).fontWeight(FontWeight.Bold)
              ForEach(Array.from(this.stats.cqZoneStats.entries()).sort((a, b) => a[0] - b[0]),
                (item: [number, number]) => {
                  Row() {
                    Text(`CQ ${this.pad2(item[0])}`)
                      .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
                    Text(`${item[1]} 次`).fontSize(13).fontColor($r('app.color.text_secondary'))
                  }
                  .width('100%')
                }, (item: [number, number]) => item[0].toString())
            }
            .width('100%')
            .padding(14)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }

  private continentLabel(code: string): string {
    const map: Record<string, string> = {
      'AS': '亚洲',
      'EU': '欧洲',
      'NA': '北美',
      'SA': '南美',
      'AF': '非洲',
      'OC': '大洋洲'
    };
    return map[code] || code;
  }
}


@Builder
export function StatsBuilder() {
  NavDestination() {
    StatsPage()
  }
  .title(I18n.t('title.stats'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
