/**
 * 传播预测（v0.4 增强版）
 * 数据源：hamqsl.com / NOAA SWPC
 * 增强：按频段传播预测表（基于 SFI/K 指数计算）、太阳 X 射线、地磁状况
 */
import { httpGet, extractTag } from '../common/HttpUtil';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { I18n } from '../common/I18n';

interface BandCondition {
  band: string;
  day: string;   // 白天状况
  night: string; // 夜间状况
  dayColor: ResourceColor;
  nightColor: ResourceColor;
}

/** StatCell 参数对象：@Builder 按引用传参才能响应 @State 更新 */
interface StatData {
  label: string;
  value: string;
  sub: string;
}

@Component
export struct PropagationPage {
  @State sfi: number = 0;
  @State aIdx: number = 0;
  @State kIdx: number = 0;
  @State sunspots: number = 0;
  @State updated: string = '';
  @State xray: string = '';
  @State loading: boolean = false;
  @State error: string = '';
  @State bandConditions: BandCondition[] = [];

  aboutToAppear(): void {
    this.refresh();
  }

  private async refresh(): Promise<void> {
    this.loading = true;
    this.error = '';
    try {
      const xml = await httpGet('https://www.hamqsl.com/solarxml.php');
      hilog.info(0x0000, 'Propagation', 'xml len=%{public}d, flux=%{public}s', xml.length,
        extractTag(xml, 'solarflux'));
      this.sfi = parseInt(extractTag(xml, 'solarflux') || '0');
      this.aIdx = parseInt(extractTag(xml, 'aindex') || '0');
      this.kIdx = parseFloat(extractTag(xml, 'kindex') || '0');
      this.sunspots = parseInt(extractTag(xml, 'sunspots') || '0');
      this.updated = extractTag(xml, 'updated');
      this.xray = extractTag(xml, 'xray');
      this.bandConditions = this.calcBandConditions(this.sfi, this.kIdx);
    } catch (e) {
      this.error = (e as Error).message;
      hilog.error(0x0000, 'Propagation', 'refresh failed: %{public}s', (e as Error).message);
    }
    this.loading = false;
  }

  /** 根据 SFI 和 K 指数计算各频段传播状况 */
  private calcBandConditions(sfi: number, k: number): BandCondition[] {
    const bands: BandCondition[] = [];
    const isStorm = k >= 5;
    const isDisturbed = k >= 4;
    const isStable = k < 3;

    // 低频段（夜间好）
    bands.push(this.evalBand('160m', sfi < 70 ? 'poor' : (isStable ? 'good' : (isDisturbed ? 'poor' : 'fair')),
      sfi < 70 ? 'fair' : (isStable ? 'good' : (isDisturbed ? 'poor' : 'fair'))));
    bands.push(this.evalBand('80m', isStorm ? 'poor' : 'good', isStorm ? 'fair' : 'good'));
    bands.push(this.evalBand('60m', isStorm ? 'poor' : 'good', isStorm ? 'fair' : 'good'));
    bands.push(this.evalBand('40m', isStorm ? 'fair' : 'good', isDisturbed ? 'fair' : 'good'));
    // 中频段（全天）
    bands.push(this.evalBand('30m', isDisturbed ? 'fair' : 'good', isDisturbed ? 'fair' : 'good'));
    bands.push(this.evalBand('20m', sfi < 80 ? 'fair' : 'good', sfi < 90 ? 'fair' : (isDisturbed ? 'fair' : 'good')));
    // 高频段（日间依赖 SFI）
    bands.push(this.evalBand('17m', sfi < 90 ? 'poor' : (sfi < 120 ? 'fair' : 'good'),
      sfi < 100 ? 'poor' : 'fair'));
    bands.push(this.evalBand('15m', sfi < 100 ? 'poor' : (sfi < 130 ? 'fair' : 'good'),
      sfi < 120 ? 'poor' : 'fair'));
    bands.push(this.evalBand('12m', sfi < 120 ? 'poor' : (sfi < 150 ? 'fair' : 'good'),
      sfi < 140 ? 'poor' : 'fair'));
    bands.push(this.evalBand('10m', sfi < 130 ? 'poor' : (sfi < 160 ? 'fair' : 'good'),
      sfi < 150 ? 'poor' : 'fair'));
    // VHF
    bands.push(this.evalBand('6m', sfi < 150 ? 'fair' : 'good', 'fair'));

    return bands;
  }

  private evalBand(band: string, day: string, night: string): BandCondition {
    const colorMap: Record<string, Resource> = {
      'good': $r('app.color.success'), 'fair': $r('app.color.warning'), 'poor': $r('app.color.danger')
    };
    const labelMap: Record<string, string> = {
      'good': '良好', 'fair': '一般', 'poor': '差'
    };
    return {
      band: band,
      day: labelMap[day] || day,
      night: labelMap[night] || night,
      dayColor: colorMap[day] || $r('app.color.text_secondary'),
      nightColor: colorMap[night] || $r('app.color.text_secondary')
    };
  }

  private condText(): string {
    if (this.kIdx >= 5) return '🌩 地磁暴，HF 传播严重受扰';
    if (this.kIdx >= 4) return '🌤 地磁扰动，HF 可能不稳定';
    if (this.kIdx >= 3) return '⛅ 轻微扰动，多数频段可用';
    return '☀️ 传播状况良好，抓紧上频率';
  }

  private sfiRating(): string {
    if (this.sfi >= 200) return '极佳';
    if (this.sfi >= 150) return '很好';
    if (this.sfi >= 100) return '良好';
    if (this.sfi >= 70) return '一般';
    return '较差';
  }

  @Builder
  StatCell(data: StatData) {
    Column() {
      Text(data.value)
        .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
      Text(data.label).fontSize(11).fontColor($r('app.color.text_secondary')).margin({ top: 2 })
      if (data.sub !== '') {
        Text(data.sub).fontSize(10).fontColor($r('app.color.success')).margin({ top: 1 })
      }
    }
    .layoutWeight(1)
    .padding(12)
    .backgroundColor($r('app.color.card_bg'))
    .borderRadius(10)
    .alignItems(HorizontalAlign.Center)
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Blank()
          Button(this.loading ? '…' : '刷新')
            .height(32)
            .enabled(!this.loading)
            .onClick(() => { this.refresh(); })
        }
        .width('100%')

        if (this.error !== '') {
          Text(this.error).fontColor($r('app.color.danger')).fontSize(14)
        }

        // ===== 太阳活动指标 =====
        Row({ space: 8 }) {
          this.StatCell({
            label: '太阳通量 SFI',
            value: this.sfi > 0 ? this.sfi.toString() : '-',
            sub: this.sfiRating()
          })
          this.StatCell({
            label: 'K 指数',
            value: this.kIdx > 0 ? this.kIdx.toString() : '-',
            sub: this.kIdx < 3 ? '稳定' : '扰动'
          })
        }
        .width('100%')

        Row({ space: 8 }) {
          this.StatCell({
            label: 'A 指数',
            value: this.aIdx > 0 ? this.aIdx.toString() : '-',
            sub: ''
          })
          this.StatCell({
            label: '黑子数',
            value: this.sunspots > 0 ? this.sunspots.toString() : '-',
            sub: ''
          })
        }
        .width('100%')

        if (this.xray !== '') {
          Row({ space: 8 }) {
            this.StatCell({
              label: 'X 射线',
              value: this.xray,
              sub: this.xrayClass()
            })
          }
          .width('100%')
        }

        Text(this.condText())
          .fontSize(15)
          .padding(10)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(8)
          .width('100%')

        // ===== 频段传播预测表 =====
        if (this.bandConditions.length > 0) {
          Column({ space: 8 }) {
            Text('📊 各频段传播预测').fontSize(15).fontWeight(FontWeight.Bold)
            // 表头
            Row() {
              Text('频段').fontSize(12).fontColor($r('app.color.text_secondary')).width('25%')
              Text('白天').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Center)
              Text('夜间').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1).textAlign(TextAlign.Center)
            }
            .width('100%')
            .padding({ bottom: 4 })

            ForEach(this.bandConditions, (bc: BandCondition) => {
              Row() {
                Text(bc.band).fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary')).width('25%')
                Text(bc.day).fontSize(13).fontColor(bc.dayColor).layoutWeight(1).textAlign(TextAlign.Center)
                Text(bc.night).fontSize(13).fontColor(bc.nightColor).layoutWeight(1).textAlign(TextAlign.Center)
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
              .borderRadius(6)
              .backgroundColor($r('app.color.page_bg'))
            }, (bc: BandCondition) => bc.band)
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(12)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 说明 =====
        Column({ space: 4 }) {
          Text('💡 预测依据').fontSize(12).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_secondary'))
          Text('• SFI > 150：高波段（15-10m）开放概率大')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• SFI < 70：低波段为主，高波段关闭')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• K ≥ 5：地磁暴，HF 全频段可能中断')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• 夜间 160-80m 通常好于日间，日间 20-10m 通常好于夜间')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(10)
        .alignItems(HorizontalAlign.Start)

        Text('数据源: hamqsl.com / NOAA SWPC · 更新: ' + (this.updated === '' ? '-' : this.updated))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }

  private xrayClass(): string {
    if (this.xray === '') return '';
    const c = this.xray[0];
    if (c === 'X') return '强耀斑';
    if (c === 'M') return '中等';
    if (c === 'C') return '弱';
    if (c === 'B') return '微弱';
    return '';
  }
}


@Builder
export function PropagationBuilder() {
  NavDestination() {
    PropagationPage()
  }
  .title(I18n.t('title.propagation'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
