/**
 * UTC 世界时钟页（v0.5.0 新增）
 * 业余无线电通联标准 UTC 时间显示
 * 含本地时间、日出日落、太阳活动指数、传播条件
 */
import { UtcClock, SolarInfo } from '../common/UtcClock';
import { LocationService } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

/** solarCard 参数对象：@Builder 按引用传参才能响应太阳数据刷新 */
interface SolarCardData {
  label: string;
  value: string;
  color: ResourceColor;
}

@Component
export struct ClockPage {
  @State now: Date = new Date();
  @State utcTime: string = '00:00:00';
  @State localTime: string = '00:00:00';
  @State utcDate: string = '';
  @State localDate: string = '';
  @State dayOfWeek: string = '';
  @State dayOfWeekZh: string = '';
  @State homeGrid: string = '';
  @State lat: number = 39.9042;
  @State lon: number = 116.4074;
  @State sunrise: string = '--:--';
  @State sunset: string = '--:--';
  @State solar: SolarInfo = { sfi: 0, aIndex: 0, kIndex: 0, xRayClass: '-', updateTime: '' };
  @State propCondition: string = '';
  @State propColor: ResourceColor = $r('app.color.accent_light');
  private timerId: number = -1;

  aboutToAppear(): void {
    this.update();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    LocationService.getHomeGrid(ctx).then((g: string) => {
      this.homeGrid = g;
      if (g !== '' && g.length >= 4) {
        const ll = gridToLatLng(g);
        this.lat = ll.lat;
        this.lon = ll.lon;
        this.updateSunEvents();
      }
    });
    this.timerId = setInterval(() => {
      this.update();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private update(): void {
    this.now = new Date();
    this.utcTime = UtcClock.formatUtc(this.now);
    this.localTime = UtcClock.formatLocal(this.now);
    this.utcDate = UtcClock.formatUtcDate(this.now);
    this.localDate = UtcClock.formatLocalDate(this.now);
    this.dayOfWeek = UtcClock.dayOfWeek(this.now);
    this.dayOfWeekZh = UtcClock.dayOfWeekZh(this.now);
  }

  private updateSunEvents(): void {
    const sr = UtcClock.sunrise(this.lat, this.lon, this.now);
    const ss = UtcClock.sunset(this.lat, this.lon, this.now);
    // 转为本地时间显示
    this.sunrise = UtcClock.formatLocal(sr);
    this.sunset = UtcClock.formatLocal(ss);

    // 更新太阳活动估算
    this.solar = UtcClock.estimateSolar(this.now);
    this.propCondition = UtcClock.propagationCondition(this.solar.kIndex);
    this.propColor = UtcClock.propagationColor(this.solar.kIndex);
  }

  build() {
    Scroll() {
      Column() {
        // UTC 主显示
        Column() {
          Text('UTC')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .letterSpacing(4)
          Text(this.utcTime)
            .fontSize(56)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.accent_light'))
            .fontFamily('monospace')
            .margin({ top: 4 })
          Text(this.utcDate + '  ' + this.dayOfWeek)
            .fontSize(16)
            .fontColor($r('app.color.text_primary'))
            .margin({ top: 8 })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .padding({ top: 32, bottom: 24 })
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 12 })

        // 本地时间
        Row() {
          Column() {
            Text('本地时间')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(this.localTime)
              .fontSize(28)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .fontFamily('monospace')
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          Column() {
            Text(this.dayOfWeekZh)
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
            Text(this.localDate)
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .padding({ top: 16, bottom: 16 })
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 12 })

        // 日出日落
        Row() {
          Column() {
            Text('日出')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(this.sunrise)
              .fontSize(20)
              .fontColor($r('app.color.warning'))
              .fontWeight(FontWeight.Medium)
              .fontFamily('monospace')
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)

          Column() {
            Text('日落')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(this.sunset)
              .fontSize(20)
              .fontColor($r('app.color.orange'))
              .fontWeight(FontWeight.Medium)
              .fontFamily('monospace')
              .margin({ top: 4 })
          }
          .layoutWeight(1)
          .alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .padding({ top: 16, bottom: 16 })
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 12 })

        // 太阳活动指数
        Column() {
          Text('太阳活动指数')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .margin({ bottom: 12 })

          Row() {
            this.solarCard({ label: 'SFI', value: this.solar.sfi.toString(), color: $r('app.color.accent_light') })
            this.solarCard({ label: 'K', value: this.solar.kIndex.toString(), color: this.propColor })
            this.solarCard({ label: 'A', value: this.solar.aIndex.toString(), color: $r('app.color.warning') })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceEvenly)

          Row() {
            this.solarCard({ label: 'X-Ray', value: this.solar.xRayClass, color: this.xRayColor() })
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 12 })

          // 传播条件
          Row() {
            Text('传播条件')
              .fontSize(14)
              .fontColor($r('app.color.text_secondary'))
            Text(this.propCondition)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor(this.propColor)
              .margin({ left: 8 })
          }
          .justifyContent(FlexAlign.Center)
          .margin({ top: 16 })

          Text('更新: ' + this.solar.updateTime + ' UTC')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .margin({ top: 4 })
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 12 })

        // QTH 信息
        Column() {
          Text('本台 QTH')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .margin({ bottom: 8 })
          Row() {
            Text('网格')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(this.homeGrid !== '' ? this.homeGrid : '未设置')
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .margin({ left: 8 })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          .margin({ bottom: 4 })

          Row() {
            Text('坐标')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(this.lat.toFixed(2) + '°, ' + this.lon.toFixed(2) + '°')
              .fontSize(14)
              .fontColor($r('app.color.text_primary'))
              .margin({ left: 8 })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 12 })

        // ADIF/Cabrillo 时间格式预览
        Column() {
          Text('日志时间格式')
            .fontSize(14)
            .fontColor($r('app.color.text_secondary'))
            .margin({ bottom: 8 })

          Row() {
            Text('ADIF')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(UtcClock.adifDate(this.now) + ' ' + UtcClock.adifTime(this.now))
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .fontFamily('monospace')
              .margin({ left: 8 })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
          .margin({ bottom: 4 })

          Row() {
            Text('Cabrillo')
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
            Text(UtcClock.cabrilloDate(this.now) + ' ' + UtcClock.cabrilloTime(this.now))
              .fontSize(13)
              .fontColor($r('app.color.text_primary'))
              .fontFamily('monospace')
              .margin({ left: 8 })
          }
          .width('100%')
          .justifyContent(FlexAlign.SpaceBetween)
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .margin({ bottom: 20 })
      }
      .width('100%')
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  solarCard(data: SolarCardData) {
    Column() {
      Text(data.label)
        .fontSize(11)
        .fontColor($r('app.color.text_secondary'))
      Text(data.value)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(data.color)
        .fontFamily('monospace')
        .margin({ top: 2 })
    }
    .width(80)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 12, bottom: 12 })
    .backgroundColor($r('app.color.page_bg'))
    .borderRadius(8)
  }

  private xRayColor(): ResourceColor {
    const c: string = this.solar.xRayClass;
    if (c === 'X') {
      return $r('app.color.danger');
    } else if (c === 'M') {
      return $r('app.color.orange');
    } else if (c === 'C') {
      return $r('app.color.warning');
    } else if (c === 'B') {
      return $r('app.color.accent_light2');
    }
    return $r('app.color.text_secondary');
  }
}


@Builder
export function ClockBuilder() {
  NavDestination() {
    ClockPage()
  }
  .title(I18n.t('title.clock'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
