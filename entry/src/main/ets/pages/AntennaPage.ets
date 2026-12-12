/**
 * 天线计算器页（v0.7.1 新增）
 * 输入频率或选择波段，计算常见业余天线的振子尺寸：
 * 半波偶极 / 倒 V / 1-4 波垂直 GP / 5-8 波垂直 / 2 单元八木
 * 公式含 0.95 缩短因子（末端效应），结果仅供参考，实际制作需修剪调整
 */
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

/** 波段快捷项 */
class BandPreset {
  name: string;
  freq: number;

  constructor(name: string, freq: number) {
    this.name = name;
    this.freq = freq;
  }
}

/** 光速换算：C(MHz·m) = 299.792458 */
const C = 299.792458;

/** dimRow 参数对象：@Builder 按引用传参才能响应频率变化 */
interface DimData {
  label: string;
  m: number;
}

@Component
export struct AntennaPage {
  @State freqText: string = '14.05';

  private bands: BandPreset[] = [
    new BandPreset('160m', 1.8), new BandPreset('80m', 3.5), new BandPreset('40m', 7.0),
    new BandPreset('30m', 10.1), new BandPreset('20m', 14.05), new BandPreset('17m', 18.068),
    new BandPreset('15m', 21.0), new BandPreset('12m', 24.89), new BandPreset('10m', 28.5),
    new BandPreset('6m', 50.0), new BandPreset('2m', 144.0), new BandPreset('70cm', 435.0)
  ];

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 解析频率（MHz），非法时返回 0 */
  private freq(): number {
    const v = Number(this.freqText);
    if (!isFinite(v) || v < 0.1 || v > 3000) {
      return 0;
    }
    return v;
  }

  /** 当前选中波段索引（未匹配返回 -1） */
  private activeBandIdx(): number {
    const f = this.freq();
    for (let i = 0; i < this.bands.length; i++) {
      if (Math.abs(this.bands[i].freq - f) < 0.001) {
        return i;
      }
    }
    return -1;
  }

  // ==================== 尺寸计算（单位：米） ====================

  private fullWave(): number {
    return C / this.freq();
  }

  /** 半波偶极总长（0.95 末端效应） */
  private dipoleTotal(): number {
    return 143 / this.freq();
  }

  /** 倒 V 总长（约 120° 顶角，略短） */
  private invertedVTotal(): number {
    return 140 / this.freq();
  }

  /** 1/4 波垂直振子 */
  private quarterVertical(): number {
    return 71.5 / this.freq();
  }

  /** 地网单根长度（约比振子长 5%） */
  private radialLen(): number {
    return 75 / this.freq();
  }

  /** 5/8 波垂直长度 */
  private fiveEighth(): number {
    return 178 / this.freq();
  }

  /** 八木反射器（比有源振子长 5%） */
  private yagiReflector(): number {
    return 150 / this.freq();
  }

  /** 八木引向器（比有源振子短 5%） */
  private yagiDirector(): number {
    return 136 / this.freq();
  }

  /** 2 单元八木横担（约 0.15λ） */
  private yagiBoom(): number {
    return 0.15 * this.fullWave();
  }

  // ==================== 格式化 ====================

  /** 米 → 两位小数字符串 */
  private fmtM(m: number): string {
    return m.toFixed(2) + ' m';
  }

  /** 米 → 英尺+英寸 */
  private fmtEn(m: number): string {
    const totalIn = m / 0.0254;
    const ft = Math.floor(totalIn / 12);
    const inch = Math.round(totalIn % 12);
    return ft.toString() + '′' + inch.toString() + '″';
  }

  @Builder
  dimRow(data: DimData) {
    Row() {
      Text(data.label)
        .fontSize(13)
        .fontColor($r('app.color.text_secondary'))
        .layoutWeight(1)
      Text(this.fmtM(data.m))
        .fontSize(14)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.accent'))
      Text(this.fmtEn(data.m))
        .fontSize(11)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ left: 8 })
        .width(74)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }

  @Builder
  antennaCard(icon: string, title: string, formula: string) {
    Column({ space: 2 }) {
      Row({ space: 6 }) {
        Text(icon)
          .fontSize(16)
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .layoutWeight(1)
        Text(formula)
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .margin({ bottom: 2 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ===== 频率输入 =====
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text('工作频率')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
            TextInput({ text: this.freqText, placeholder: 'MHz' })
              .type(InputType.NUMBER_DECIMAL)
              .fontSize(16)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.accent'))
              .backgroundColor($r('app.color.page_bg'))
              .width(130)
              .onChange((v: string) => {
                this.freqText = v;
              })
            Text('MHz')
              .fontSize(13)
              .fontColor($r('app.color.text_secondary'))
            Blank()
            if (this.freq() > 0) {
              Text('λ ≈ ' + this.fmtM(this.fullWave()))
                .fontSize(12)
                .fontColor($r('app.color.purple'))
            }
          }
          .width('100%')

          // 波段快捷选择
          Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start }) {
            ForEach(this.bands, (b: BandPreset, i: number) => {
              Text(b.name)
                .fontSize(12)
                .fontColor(this.activeBandIdx() === i ? '#ffffff' : $r('app.color.text_secondary'))
                .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                .borderRadius(12)
                .backgroundColor(this.activeBandIdx() === i
                  ? $r('app.color.accent') : $r('app.color.page_bg'))
                .border({ width: 1, color: $r('app.color.border') })
                .margin({ right: 6, bottom: 6, top: 2 })
                .onClick(() => {
                  this.freqText = b.freq.toString();
                })
            }, (b: BandPreset) => b.name)
          }
          .width('100%')

          if (this.freq() === 0) {
            Text('请输入 0.1 – 3000 MHz 范围内的频率')
              .fontSize(12)
              .fontColor($r('app.color.danger'))
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        if (this.freq() > 0) {
          // ===== 波长参考 =====
          Column({ space: 2 }) {
            this.antennaCard('📏', '波长参考', 'λ = 299.79 / f')
        this.dimRow({ label: '全波长 λ', m: this.fullWave() })
        this.dimRow({ label: '半波长 λ/2', m: this.fullWave() / 2 })
        this.dimRow({ label: '四分之一波长 λ/4', m: this.fullWave() / 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))

          // ===== 半波偶极 =====
          Column({ space: 2 }) {
            this.antennaCard('➖', '半波偶极天线 Dipole', 'L = 143 / f')
        this.dimRow({ label: '总长', m: this.dipoleTotal() })
        this.dimRow({ label: '单臂振子（×2）', m: this.dipoleTotal() / 2 })
            Text('· 水平架设，中心馈电，离地高度 ≥ λ/4 效果最佳')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 倒 V =====
          Column({ space: 2 }) {
            this.antennaCard('🔻', '倒 V 天线 Inverted-V', 'L = 140 / f')
        this.dimRow({ label: '总长', m: this.invertedVTotal() })
        this.dimRow({ label: '单臂振子（×2）', m: this.invertedVTotal() / 2 })
            Text('· 顶角 90°–120°，馈点挂最高处，仅需一棵树/一根杆')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 1/4 波垂直 GP =====
          Column({ space: 2 }) {
            this.antennaCard('📡', '1/4 波垂直天线 GP', 'L = 71.5 / f')
        this.dimRow({ label: '垂直振子', m: this.quarterVertical() })
        this.dimRow({ label: '地网单根（×4 根）', m: this.radialLen() })
            Text('· 地网 45° 下倾可改善匹配与低仰角辐射')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 5/8 波垂直 =====
          Column({ space: 2 }) {
            this.antennaCard('📶', '5/8 波垂直天线', 'L = 178 / f')
            this.dimRow({ label: '振子长度', m: this.fiveEighth() })
            Text('· 低仰角增益优于 1/4 波，底端需加匹配线圈')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 2 单元八木 =====
          Column({ space: 2 }) {
            this.antennaCard('🏹', '2 单元八木 Yagi', '0.15λ 横担')
        this.dimRow({ label: '有源振子（折合振子）', m: this.dipoleTotal() })
        this.dimRow({ label: '反射器（+5%）', m: this.yagiReflector() })
        this.dimRow({ label: '引向器（-5%）', m: this.yagiDirector() })
        this.dimRow({ label: '横担长度', m: this.yagiBoom() })
            Text('· 增益约 4–5 dBd，方向性明显，适合定点通联')
              .fontSize(11)
              .fontColor($r('app.color.text_tertiary'))
              .margin({ top: 4 })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)

          // ===== 说明 =====
          Column({ space: 4 }) {
            Text('💡 制作提示')
              .fontSize(13)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.warning'))
            Text('· 公式含 0.95 缩短因子（末端效应），实际长度受离地高度、线径、周围环境影响')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
            Text('· 建议下料时每端预留 3%–5% 长度，架设后用驻波表修剪到最低 SWR')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
            Text('· 倒 V / 偶极的谐振频率对振子末端最敏感，修剪时两端对称进行')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .padding(14)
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
export function AntennaBuilder() {
  NavDestination() {
    AntennaPage()
  }
  .title(I18n.t('title.antenna'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
