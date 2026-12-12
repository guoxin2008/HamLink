/**
 * 竞赛日历页（v0.5.1 新增）
 * 内置全年主要业余无线电竞赛日程
 * 显示日期、模式、频段、Cabrillo格式、规则链接
 * v0.7.2：支持开赛前 30 分钟本地提醒（按 00:00 UTC 估算，应用退出后仍有效）
 */
import { ContestReminderService } from '../common/ContestReminderService';
import { common } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

/** 竞赛事件 */
interface ContestEvent {
  name: string;
  startDate: string;    // MM-DD（月-日，如 01-25 表示1月25日）
  duration: number;     // 持续小时
  mode: string;         // CW / SSB / DIGI / Mixed
  bands: string;        // 频段概述
  sponsor: string;      // 主办方
  cabrilloType: string; // Cabrillo 竞赛类型代码
  weekend: string;      // 第几个周末 如 '1月第4周末'
  note: string;
}

/** 全年竞赛日程（按月份排序） */
const CONTESTS: ContestEvent[] = [
  // ===== 1月 =====
  { name: 'ARRL RTTY Roundup', startDate: '01-04', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-RTTY', weekend: '1月第1周末', note: 'RTTY 模式，DX + W/VE' },
  { name: 'EuroBull', startDate: '01-05', duration: 3, mode: 'CW', bands: '160m', sponsor: 'AGCW', cabrilloType: 'AGCW-EU', weekend: '1月第1周末', note: '160m CW 短时竞赛' },
  { name: 'Hungarian DX Contest', startDate: '01-11', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'MRARCSZ', cabrilloType: 'HADX', weekend: '1月第2周末', note: '匈牙利 DX 竞赛' },
  { name: 'North American QSO Party (SSB)', startDate: '01-18', duration: 12, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'NCJ', cabrilloType: 'NAQP-SSB', weekend: '1月第3周末', note: 'NAQP SSB，100W 限功率' },
  { name: 'CQ WW 160m Contest (CW)', startDate: '01-25', duration: 48, mode: 'CW', bands: '160m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-160-CW', weekend: '1月第4周末', note: '160m CW — Top Band 圣杯' },

  // ===== 2月 =====
  { name: 'CQ WW WPX Contest (SSB)', startDate: '02-08', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-WPX-SSB', weekend: '2月第2周末', note: 'WPX SSB — 通联不同前缀' },
  { name: 'ARRL International DX Contest (CW)', startDate: '02-15', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-DX-CW', weekend: '2月第3周末', note: 'ARRL DX CW — W/VE vs DX' },
  { name: 'North American QSO Party (CW)', startDate: '02-22', duration: 12, mode: 'CW', bands: 'HF 160-10m', sponsor: 'NCJ', cabrilloType: 'NAQP-CW', weekend: '2月第4周末', note: 'NAQP CW，100W 限功率' },

  // ===== 3月 =====
  { name: 'ARRL International DX Contest (SSB)', startDate: '03-01', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-DX-SSB', weekend: '3月第1周末', note: 'ARRL DX SSB — 最大 SSB 竞赛' },
  { name: 'Bermuda Contest', startDate: '03-08', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'BARS', cabrilloType: 'BERMUDA', weekend: '3月第2周末', note: '百慕大竞赛' },
  { name: 'Russian DX Contest', startDate: '03-15', duration: 48, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'RDXC', weekend: '3月第3周末', note: '俄罗斯 DX 竞赛' },
  { name: 'CQ WW WPX Contest (CW)', startDate: '03-22', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-WPX-CW', weekend: '3月第4周末', note: 'WPX CW — 通联不同前缀' },
  { name: 'SP DX Contest', startDate: '03-29', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'PZK', cabrilloType: 'SP-DX', weekend: '3月第5周末', note: '波兰 DX 竞赛' },

  // ===== 4月 =====
  { name: 'Japan International DX Contest (CW)', startDate: '04-05', duration: 33, mode: 'CW', bands: 'HF 160-10m', sponsor: 'JARL', cabrilloType: 'JIDX-CW', weekend: '4月第1周末', note: '日本国际 DX CW' },
  { name: 'CQ MM DX Contest', startDate: '04-12', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-MM', weekend: '4月第2周末', note: 'CQ 超距离竞赛' },
  { name: 'EU Spring Sprint (CW)', startDate: '04-16', duration: 4, mode: 'CW', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: '4月第3周末', note: '欧洲春季冲刺 CW' },

  // ===== 5月 =====
  { name: 'Volta RTTY DX Contest', startDate: '05-03', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'ARI', cabrilloType: 'VOLTA-RTTY', weekend: '5月第1周末', note: '意大利 RTTY 竞赛' },
  { name: 'CQ-M International DX Contest', startDate: '05-10', duration: 48, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'CQ-M', weekend: '5月第2周末', note: 'CQ-M 国际 DX 竞赛' },
  { name: 'EU Spring Sprint (SSB)', startDate: '05-14', duration: 4, mode: 'SSB', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: '5月第3周末', note: '欧洲春季冲刺 SSB' },
  { name: 'EU Spring Sprint (CW)', startDate: '05-21', duration: 4, mode: 'CW', bands: 'HF 80-10m', sponsor: 'HA', cabrilloType: 'EU-SPRINT', weekend: '5月第3周末', note: '欧洲春季冲刺 CW II' },

  // ===== 6月 =====
  { name: 'ARRL Field Day', startDate: '06-21', duration: 24, mode: 'Mixed', bands: 'HF+VHF 160-2m', sponsor: 'ARRL', cabrilloType: 'ARRL-FD', weekend: '6月第4周末', note: '户外日 — 最受欢迎的 ARRL 竞赛' },
  { name: 'Marconi Memorial HF Contest', startDate: '06-14', duration: 24, mode: 'CW', bands: 'HF 80-10m', sponsor: 'ARI', cabrilloType: 'MARCONI', weekend: '6月第2周末', note: '马可尼纪念 CW 竞赛' },

  // ===== 7月 =====
  { name: 'IARU HF World Championship', startDate: '07-12', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'IARU', cabrilloType: 'IARU-HF', weekend: '7月第2周末', note: 'IARU 世界锦标赛 — 通联 HQ 台倍数' },
  { name: 'Russian Radio Team Championship', startDate: '07-19', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'SRR', cabrilloType: 'RRTC', weekend: '7月第3周末', note: '俄罗斯无线电团队锦标赛' },

  // ===== 8月 =====
  { name: 'European HF Championship', startDate: '08-02', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'DARC', cabrilloType: 'EU-HF', weekend: '8月第1周末', note: '欧洲 HF 锦标赛' },
  { name: 'WCARS / ARRL Rookie Roundup (SSB)', startDate: '08-17', duration: 6, mode: 'SSB', bands: 'HF 80-10m', sponsor: 'ARRL', cabrilloType: 'ARRL-ROOKIE', weekend: '8月第3周末', note: '新手竞赛 SSB' },
  { name: 'SARTG RTTY Contest', startDate: '08-30', duration: 24, mode: 'DIGI', bands: 'HF 160-10m', sponsor: 'SARTG', cabrilloType: 'SARTG-RTTY', weekend: '8月第5周末', note: 'SARTG RTTY 竞赛' },

  // ===== 9月 =====
  { name: 'South American DX Contest', startDate: '09-06', duration: 24, mode: 'Mixed', bands: 'HF 160-10m', sponsor: 'RCEA/LRA', cabrilloType: 'SADC', weekend: '9月第1周末', note: '南美 DX 竞赛' },
  { name: 'CQ WW DX Contest (RTTY)', startDate: '09-27', duration: 48, mode: 'DIGI', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-RTTY', weekend: '9月第4周末', note: 'CQ WW RTTY — 全球最大 RTTY 竞赛' },

  // ===== 10月 =====
  { name: 'Oceania DX Contest (SSB)', startDate: '10-04', duration: 24, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'WIA', cabrilloType: 'OCEANIA-SSB', weekend: '10月第1周末', note: '大洋洲 DX SSB' },
  { name: 'Oceania DX Contest (CW)', startDate: '10-05', duration: 24, mode: 'CW', bands: 'HF 160-10m', sponsor: 'WIA', cabrilloType: 'OCEANIA-CW', weekend: '10月第1周末', note: '大洋洲 DX CW' },
  { name: 'Makrothen RTTY Contest', startDate: '10-11', duration: 24, mode: 'DIGI', bands: 'HF 80-10m', sponsor: 'Makrothen', cabrilloType: 'MAKROTHEN', weekend: '10月第2周末', note: 'Makrothen RTTY' },
  { name: 'CQ WW DX Contest (SSB)', startDate: '10-25', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-SSB', weekend: '10月第4周末', note: 'CQ WW SSB — 全球最大业余无线电竞赛！' },

  // ===== 11月 =====
  { name: 'CQ WW DX Contest (CW)', startDate: '11-22', duration: 48, mode: 'CW', bands: 'HF 160-10m', sponsor: 'CQ Magazine', cabrilloType: 'CQ-WW-CW', weekend: '11月第4周末', note: 'CQ WW CW — 全球最大 CW 竞赛！' },
  { name: 'Japan International DX Contest (SSB)', startDate: '11-08', duration: 33, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'JARL', cabrilloType: 'JIDX-SSB', weekend: '11月第2周末', note: '日本国际 DX SSB' },
  { name: 'Worked All Europe (WAE) DX Contest (SSB)', startDate: '11-15', duration: 48, mode: 'SSB', bands: 'HF 160-10m', sponsor: 'DARC', cabrilloType: 'WAE-SSB', weekend: '11月第3周末', note: 'WAE SSB — 欧洲特殊 QTC 机制' },

  // ===== 12月 =====
  { name: 'ARRL 10m Contest', startDate: '12-13', duration: 48, mode: 'Mixed', bands: '10m', sponsor: 'ARRL', cabrilloType: 'ARRL-10', weekend: '12月第2周末', note: 'ARRL 10m — 太阳活动高峰期极佳' },
  { name: 'Russian 160m Contest', startDate: '12-20', duration: 24, mode: 'Mixed', bands: '160m', sponsor: 'SRR', cabrilloType: 'RUS-160', weekend: '12月第3周末', note: '俄罗斯 160m 竞赛' },
  { name: 'Stew Perry Topband Distance Challenge', startDate: '12-27', duration: 24, mode: 'CW', bands: '160m', sponsor: 'FISTS', cabrilloType: 'STEW-PERRY', weekend: '12月第4周末', note: 'Stew Perry 160m 距离竞赛' },
];

/** 模式颜色 */
function modeColor(mode: string): ResourceColor {
  if (mode === 'CW') return $r('app.color.accent_light2');
  if (mode === 'SSB') return $r('app.color.success');
  if (mode === 'DIGI') return $r('app.color.warning');
  return $r('app.color.purple_light');
}

/** 月份中文名 */
const MONTH_ZH: string[] = ['全部', '1月', '2月', '3月', '4月', '5月', '6月', '7月', '8月', '9月', '10月', '11月', '12月'];

@Component
export struct ContestCalendarPage {
  @State selectedMonth: number = 0;  // 0=全部
  @State filteredContests: ContestEvent[] = [];
  @State reminderNames: string[] = [];

  aboutToAppear(): void {
    this.filterContests();
    this.loadReminderStates();
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  /** 恢复已设提醒状态 */
  private async loadReminderStates(): Promise<void> {
    const names: string[] = [];
    for (const c of CONTESTS) {
      if (await ContestReminderService.isScheduled(this.ctx(), c.name)) {
        names.push(c.name);
      }
    }
    this.reminderNames = names;
  }

  private hasReminder(name: string): boolean {
    return this.reminderNames.indexOf(name) >= 0;
  }

  /** 设置/取消竞赛开赛提醒 */
  private async toggleReminder(c: ContestEvent): Promise<void> {
    if (this.hasReminder(c.name)) {
      await ContestReminderService.cancel(this.ctx(), c.name);
      this.reminderNames = this.reminderNames.filter((n: string): boolean => n !== c.name);
      this.getUIContext().getPromptAction().showToast({ message: '已取消「' + c.name + '」的提醒' });
      return;
    }
    const r = await ContestReminderService.schedule(this.ctx(), c.name, c.startDate, c.duration);
    if (r === 0) {
      this.reminderNames.push(c.name);
      this.getUIContext().getPromptAction().showToast({
        message: '已设置提醒：开赛前 30 分钟（按 ' + c.startDate + ' 00:00 UTC 估算）'
      });
    } else if (r === 1) {
      this.getUIContext().getPromptAction().showToast({ message: '该竞赛即将开始或已开始，无需提醒' });
    } else if (r === 2) {
      this.getUIContext().getPromptAction().showToast({ message: '通知未开启，请在系统设置中允许本应用通知' });
    } else if (r === 3) {
      this.reminderNames.push(c.name);
      this.getUIContext().getPromptAction().showToast({ message: '已设置应用内提醒（应用运行期间有效）' });
    } else {
      this.getUIContext().getPromptAction().showToast({ message: '提醒设置失败，请稍后重试' });
    }
  }

  private filterContests(): void {
    if (this.selectedMonth === 0) {
      this.filteredContests = CONTESTS;
    } else {
      const monthStr = (this.selectedMonth < 10 ? '0' + this.selectedMonth.toString() : this.selectedMonth.toString()) + '-';
      const result: ContestEvent[] = [];
      for (const c of CONTESTS) {
        if (c.startDate.startsWith(monthStr)) {
          result.push(c);
        }
      }
      this.filteredContests = result;
    }
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // 标题
        Row() {
          Blank()
          Text(this.filteredContests.length.toString() + ' 场')
            .fontSize(12)
            .fontColor($r('app.color.text_secondary'))
            .margin({ left: 8 })
        }
        .width('100%')
        .padding({ left: 16, top: 12, bottom: 4 })

        // 月份选择
        Scroll() {
          Row({ space: 6 }) {
            ForEach(MONTH_ZH, (m: string, idx: number) => {
              Text(m)
                .fontSize(12)
                .fontColor(this.selectedMonth === idx ? '#ffffff' : $r('app.color.text_secondary'))
                .backgroundColor(this.selectedMonth === idx ? $r('app.color.success_strong') : $r('app.color.fill_bg'))
                .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                .borderRadius(12)
                .onClick(() => {
                  this.selectedMonth = idx;
                  this.filterContests();
                })
            }, (m: string) => m)
          }
          .padding({ left: 16, right: 16 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(32)

        // 竞赛列表
        Column({ space: 8 }) {
          ForEach(this.filteredContests, (c: ContestEvent, idx: number) => {
            Column({ space: 4 }) {
              Row() {
                Text(c.name)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .layoutWeight(1)
                Text(this.hasReminder(c.name) ? '🔔' : '🔕')
                  .fontSize(15)
                  .fontColor(this.hasReminder(c.name)
                    ? $r('app.color.accent') : $r('app.color.text_disabled'))
                  .width(26)
                  .textAlign(TextAlign.Center)
                  .onClick(() => {
                    this.toggleReminder(c);
                  })
                Text(c.mode)
                  .fontSize(10)
                  .fontColor('#ffffff')
                  .backgroundColor(modeColor(c.mode))
                  .padding({ top: 2, bottom: 2, left: 6, right: 6 })
                  .borderRadius(4)
              }
              .width('100%')

              Row({ space: 12 }) {
                Column() {
                  Text('开始')
                    .fontSize(9).fontColor($r('app.color.text_tertiary'))
                  Text(c.startDate)
                    .fontSize(12).fontColor($r('app.color.accent_light'))
                    .fontFamily('monospace')
                }
                Column() {
                  Text('时长')
                    .fontSize(9).fontColor($r('app.color.text_tertiary'))
                  Text(c.duration.toString() + 'h')
                    .fontSize(12).fontColor($r('app.color.warning'))
                }
                Column() {
                  Text('频段')
                    .fontSize(9).fontColor($r('app.color.text_tertiary'))
                  Text(c.bands)
                    .fontSize(11).fontColor($r('app.color.text_secondary'))
                }
                Column() {
                  Text('主办方')
                    .fontSize(9).fontColor($r('app.color.text_tertiary'))
                  Text(c.sponsor)
                    .fontSize(11).fontColor($r('app.color.text_secondary'))
                }
              }
              .width('100%')

              Row({ space: 8 }) {
                Text(c.weekend)
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
                Text('Cabrillo: ' + c.cabrilloType)
                  .fontSize(10).fontColor($r('app.color.text_tertiary'))
                  .fontFamily('monospace')
              }
              .width('100%')

              if (c.note !== '') {
                Text(c.note)
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(10)
            .borderWidth(1)
            .borderColor($r('app.color.border'))
          }, (c: ContestEvent) => c.name + c.startDate)
        }
        .padding({ left: 16, right: 16, bottom: 20 })
      }
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function ContestCalendarBuilder() {
  NavDestination() {
    ContestCalendarPage()
  }
  .title(I18n.t('title.contestcal'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
