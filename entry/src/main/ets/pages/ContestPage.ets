/**
 * 竞赛模式页（v0.4.7 新增）
 * 快速录入、重复警告、实时积分、倍数清单、Cabrillo 导出
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ContestService, ContestRule, ContestQso, ContestScore, ContestType, ContestSession } from '../common/ContestService';
import { LocationService } from '../common/LocationService';
import { freqToBand } from '../common/GridLocator';
import { I18n } from '../common/I18n';

const CONTEST_NAMES: string[] = ['CQ WW DX', 'ARRL DX', 'WAE DC', 'Field Day', '自定义'];
const CONTEST_TYPES: ContestType[] = ['cqww', 'arrldx', 'waedc', 'fieldday', 'custom'];
const BANDS: string[] = ['160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'];
const MODES: string[] = ['CW', 'SSB', 'FT8', 'FM', 'DIGI', 'RTTY'];

@Component
export struct ContestPage {
  @State selectedContest: number = 0;
  @State rule: ContestRule = ContestService.getRule('cqww');
  @State qsos: ContestQso[] = [];
  @State score: ContestScore = { totalQso: 0, validQso: 0, duplicates: 0, multipliers: 0, totalPoints: 0, finalScore: 0 };

  // 快速录入
  @State inputCall: string = '';
  @State inputBandIdx: number = 3;  // 默认 20m
  @State inputModeIdx: number = 1;  // 默认 SSB
  @State inputFreq: string = '14.074';
  @State rstSent: string = '59';
  @State rstRecv: string = '59';
  @State exchangeSent: string = '24';  // 默认 CQ Zone 24
  @State exchangeRecv: string = '';
  @State myCall: string = '';

  // 状态
  @State lastResult: string = '';
  @State dupWarning: boolean = false;

  // 竞赛会话管理
  @State sessions: ContestSession[] = [];
  @State activeSessionId: number = 0;
  @State sessSheetOn: boolean = false;
  @State sessName: string = '';
  @State sessTypeIdx: number = 0;
  @State sessStart: string = '';
  @State sessEnd: string = '';
  @State sessionInfo: string = '';
  private typeQsos: ContestQso[] = [];

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.myCall = await LocationService.getHomeCallsign(ctx);
    await ContestService.initContestTable(ctx);
    await ContestService.initSessionTable(ctx);
    this.sessions = await ContestService.listSessions(ctx);
    await this.reload();
    this.updateExchangeSent();
  }

  /** YYYY-MM-DD HHMM 格式化 */
  private fmtDateTime(ms: number): string {
    const d = new Date(ms);
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}${pad(d.getMinutes())}`;
  }

  /** 解析 YYYY-MM-DD HHMM（也接受 HH:MM），失败返回 0 */
  private parseDateTime(s: string): number {
    const m = s.trim().match(/^(\d{4})-(\d{1,2})-(\d{1,2})[ T](\d{1,2}):?(\d{2})$/);
    if (m === null) {
      return 0;
    }
    const d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), 0);
    return d.getTime();
  }

  /** 打开新建竞赛表单（默认当前时间 ~ +24h） */
  private openSessSheet(): void {
    const now = Date.now();
    this.sessName = this.rule.name;
    this.sessTypeIdx = this.selectedContest;
    this.sessStart = this.fmtDateTime(now);
    this.sessEnd = this.fmtDateTime(now + 24 * 3600 * 1000);
    this.sessSheetOn = true;
  }

  /** 创建竞赛会话 */
  private async createSessionFromForm(): Promise<void> {
    const name = this.sessName.trim();
    const startMs = this.parseDateTime(this.sessStart);
    const endMs = this.parseDateTime(this.sessEnd);
    if (name === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入竞赛名称' });
      return;
    }
    if (startMs === 0 || endMs === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '时间格式应为 YYYY-MM-DD HHMM' });
      return;
    }
    if (endMs <= startMs) {
      this.getUIContext().getPromptAction().showToast({ message: '结束时间必须晚于开始时间' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const type = CONTEST_TYPES[this.sessTypeIdx];
    const id = await ContestService.createSession(ctx, type, name, startMs, endMs);
    this.sessions = await ContestService.listSessions(ctx);
    this.activeSessionId = id;
    this.sessSheetOn = false;
    this.applySessionView();
    this.getUIContext().getPromptAction().showToast({ message: '竞赛已创建: ' + name });
  }

  /** 删除竞赛会话 */
  private async removeSession(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ContestService.deleteSession(ctx, id);
    if (this.activeSessionId === id) {
      this.activeSessionId = 0;
    }
    this.sessions = await ContestService.listSessions(ctx);
    this.applySessionView();
  }

  /** 选择/取消选择竞赛会话 */
  private selectSession(id: number): void {
    this.activeSessionId = this.activeSessionId === id ? 0 : id;
    this.applySessionView();
  }

  /** 依当前会话窗口过滤 QSO 并重算积分 */
  private applySessionView(): void {
    if (this.activeSessionId === 0) {
      this.qsos = this.typeQsos;
      this.score = this.computeScore(this.typeQsos);
      this.sessionInfo = '';
      return;
    }
    let sess: ContestSession | null = null;
    for (const s of this.sessions) {
      if (s.id === this.activeSessionId) {
        sess = s;
        break;
      }
    }
    if (sess === null) {
      this.qsos = this.typeQsos;
      this.score = this.computeScore(this.typeQsos);
      this.sessionInfo = '';
      return;
    }
    const filtered = ContestService.filterQsosByWindow(this.typeQsos, sess.startMs, sess.endMs);
    this.qsos = filtered;
    this.score = this.computeScore(filtered);
    this.sessionInfo = `${sess.name} · 窗口内 ${filtered.length} 条`;
  }

  /** 从 QSO 列表计算积分 */
  private computeScore(qsos: ContestQso[]): ContestScore {
    let valid = 0;
    let dups = 0;
    let mults = 0;
    let points = 0;
    for (const q of qsos) {
      if (q.duplicate) {
        dups++;
      } else {
        valid++;
        points += q.points;
      }
      if (q.multiplier) {
        mults++;
      }
    }
    const s: ContestScore = {
      totalQso: qsos.length,
      validQso: valid,
      duplicates: dups,
      multipliers: mults,
      totalPoints: points,
      finalScore: points * (mults > 0 ? mults : 1)
    };
    return s;
  }

  /** 更新发出的交换码 */
  private updateExchangeSent(): void {
    if (this.rule.exchangeType === 'cqzone') {
      this.exchangeSent = '24'; // 中国默认 CQ Zone 24
    } else if (this.rule.exchangeType === 'serial') {
      const n = this.qsos.length + 1;
      this.exchangeSent = n < 10 ? '00' + n.toString() : n < 100 ? '0' + n.toString() : n.toString();
    }
  }

  /** 切换竞赛类型 */
  private async switchContest(idx: number): Promise<void> {
    this.selectedContest = idx;
    this.rule = ContestService.getRule(CONTEST_TYPES[idx]);
    await this.reload();
    this.updateExchangeSent();
  }

  /** 重新加载 */
  private async reload(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const type = CONTEST_TYPES[this.selectedContest];
    this.typeQsos = await ContestService.loadQsos(ctx, type);
    this.applySessionView();
    this.updateExchangeSent();
  }

  /** 快速保存 */
  private async quickSave(): Promise<void> {
    if (this.inputCall.trim() === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入呼号' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const type = CONTEST_TYPES[this.selectedContest];
    const band = BANDS[this.inputBandIdx];
    const mode = MODES[this.inputModeIdx];
    const freq = parseFloat(this.inputFreq);
    const d = new Date();
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    const qsoDate = d.getFullYear().toString() + pad(d.getMonth() + 1) + pad(d.getDate());
    const timeOn = pad(d.getHours()) + pad(d.getMinutes()) + pad(d.getSeconds());

    const result = await ContestService.saveQso(ctx, this.rule, {
      contestType: type,
      callsign: this.inputCall.trim().toUpperCase(),
      band: band,
      mode: mode,
      freq: isNaN(freq) ? 0 : freq,
      qsoDate: qsoDate,
      timeOn: timeOn,
      rstSent: this.rstSent,
      rstRecv: this.rstRecv,
      exchangeSent: this.exchangeSent,
      exchangeRecv: this.exchangeRecv.trim()
    });

    // 构建结果提示
    if (result.duplicate) {
      this.dupWarning = true;
      this.lastResult = '⚠ 重复！' + this.inputCall.trim().toUpperCase() + ' 在 ' + band + ' 已通联过';
      this.getUIContext().getPromptAction().showToast({ message: '重复通联！' });
    } else if (result.multiplier) {
      this.dupWarning = false;
      this.lastResult = '★ 倍数！' + this.inputCall.trim().toUpperCase() + ' +' + result.points.toString() + '分';
      this.getUIContext().getPromptAction().showToast({ message: '新倍数！' });
    } else {
      this.dupWarning = false;
      this.lastResult = '✓ 已保存 ' + this.inputCall.trim().toUpperCase() + ' +' + result.points.toString() + '分';
    }

    // 清空输入
    this.inputCall = '';
    this.exchangeRecv = '';
    await this.reload();
  }

  /** 删除 */
  private async deleteQso(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ContestService.deleteQso(ctx, id);
    await this.reload();
  }

  /** 清空竞赛 */
  private async clearContest(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const type = CONTEST_TYPES[this.selectedContest];
    await ContestService.clearContest(ctx, type);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: '已清空' });
  }

  /** 导出 Cabrillo（当前竞赛窗口内的 QSO，标准 v3 头/UTC/kHz） */
  private async exportCabrillo(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const type = CONTEST_TYPES[this.selectedContest];
    const call = this.myCall !== '' ? this.myCall : 'MYCALL';
    if (this.qsos.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '当前没有可导出的 QSO' });
      return;
    }
    const cab = ContestService.buildCabrilloV3(this.qsos, type, call);
    const suffix = this.activeSessionId > 0 ? ('_' + this.activeSessionId.toString()) : '';
    const path = ctx.filesDir + '/contest_' + type + suffix + '.cabrillo';
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, cab);
    fs.closeSync(file);
    this.getUIContext().getPromptAction().showToast({
      message: 'Cabrillo 已导出（' + this.qsos.length.toString() + ' 条）: ' + path
    });
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Blank()
        Button('导出').height(28).fontSize(11)
          .onClick(() => { this.exportCabrillo(); })
      }
      .width('100%')

      // 竞赛选择
      Row({ space: 8 }) {
        Text('竞赛:').fontSize(12).fontColor($r('app.color.text_secondary'))
        Select(CONTEST_NAMES.map((n: string): SelectOption => { return { value: n }; }))
          .selected(this.selectedContest)
          .value(this.rule.name)
          .onSelect((idx: number) => { this.switchContest(idx); })
          .layoutWeight(1)
          .height(32)
      }
      .width('100%')

      // ===== 竞赛管理（创建/选择竞赛会话） =====
      Column({ space: 6 }) {
        Row({ space: 6 }) {
          Text('竞赛管理')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary'))
          if (this.sessionInfo !== '') {
            Text(this.sessionInfo)
              .fontSize(10)
              .fontColor($r('app.color.accent'))
              .layoutWeight(1)
              .maxLines(1)
          } else {
            Blank()
          }
          Text('＋ 新建')
            .fontSize(12)
            .fontColor($r('app.color.accent'))
            .onClick(() => {
              this.openSessSheet();
            })
        }
        .width('100%')

        if (this.sessions.length === 0) {
          Text('未创建竞赛。创建后可按起止时间归属 QSO，并导出 Cabrillo 比赛日志。')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
            .width('100%')
        } else {
          Scroll() {
            Row({ space: 6 }) {
              ForEach(this.sessions, (s: ContestSession) => {
                Row({ space: 6 }) {
                  Column({ space: 1 }) {
                    Text(s.name)
                      .fontSize(11)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.activeSessionId === s.id ? $r('app.color.accent') : $r('app.color.text_primary'))
                      .maxLines(1)
                    Text(`${this.fmtDateTime(s.startMs)} ~ ${this.fmtDateTime(s.endMs)}`)
                      .fontSize(8)
                      .fontColor($r('app.color.text_tertiary'))
                      .fontFamily('monospace')
                  }
                  .alignItems(HorizontalAlign.Start)
                  Text('×')
                    .fontSize(12)
                    .fontColor($r('app.color.danger'))
                    .onClick(() => {
                      this.removeSession(s.id);
                    })
                }
                .padding({ left: 10, right: 8, top: 6, bottom: 6 })
                .borderRadius(10)
                .backgroundColor(this.activeSessionId === s.id
                  ? $r('app.color.accent_soft') : $r('app.color.page_bg'))
                .onClick(() => {
                  this.selectSession(s.id);
                })
              }, (s: ContestSession) => s.id.toString())
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
      }
      .width('100%')
      .padding(10)
      .borderRadius(12)
      .backgroundColor($r('app.color.card_bg'))

      // 积分概览
      Row({ space: 8 }) {
        Column() {
          Text(this.score.validQso.toString()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text('有效').fontSize(9).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.score.duplicates.toString()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.danger'))
          Text('重复').fontSize(9).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.score.multipliers.toString()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
          Text('倍数').fontSize(9).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.score.totalPoints.toString()).fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
          Text('积分').fontSize(9).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        Column() {
          Text(this.score.finalScore.toString()).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.purple'))
          Text('总分').fontSize(9).fontColor($r('app.color.text_secondary'))
        }.layoutWeight(1.5).alignItems(HorizontalAlign.Center)
      }
      .width('100%')
      .padding(10)
      .backgroundColor($r('app.color.card_bg'))
      .borderRadius(10)

      // 快速录入区
      Column({ space: 8 }) {
        Text('快速录入').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

        TextInput({ text: this.inputCall, placeholder: '呼号（大写）' })
          .onChange((v: string) => { this.inputCall = v; })
          .width('100%')

        Row({ space: 8 }) {
          Select(BANDS.map((b: string): SelectOption => { return { value: b }; }))
            .selected(this.inputBandIdx)
            .value(BANDS[this.inputBandIdx])
            .onSelect((idx: number) => {
              this.inputBandIdx = idx;
              // 自动更新频率
              const freqMap: Record<string, string> = {
                '160m': '1.840', '80m': '3.550', '40m': '7.074',
                '20m': '14.074', '15m': '21.074', '10m': '28.074',
                '6m': '50.313', '2m': '144.174'
              };
              const f = freqMap[BANDS[idx]];
              this.inputFreq = f !== undefined ? f : this.inputFreq;
            })
            .layoutWeight(1).height(32)
          Select(MODES.map((m: string): SelectOption => { return { value: m }; }))
            .selected(this.inputModeIdx)
            .value(MODES[this.inputModeIdx])
            .onSelect((idx: number) => { this.inputModeIdx = idx; })
            .layoutWeight(1).height(32)
        }
        .width('100%')

        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text('发').fontSize(10).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.rstSent })
              .width(60).height(32).fontSize(12)
              .onChange((v: string) => { this.rstSent = v; })
          }
          Column({ space: 2 }) {
            Text('收').fontSize(10).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.rstRecv })
              .width(60).height(32).fontSize(12)
              .onChange((v: string) => { this.rstRecv = v; })
          }
          Column({ space: 2 }) {
            Text('交换码(发)').fontSize(10).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.exchangeSent })
              .width(70).height(32).fontSize(12)
              .onChange((v: string) => { this.exchangeSent = v; })
          }
          Column({ space: 2 }) {
            Text('交换码(收)').fontSize(10).fontColor($r('app.color.text_secondary'))
            TextInput({ text: this.exchangeRecv, placeholder: '?' })
              .width(70).height(32).fontSize(12)
              .onChange((v: string) => { this.exchangeRecv = v; })
          }
        }
        .width('100%')

        // 结果提示
        if (this.lastResult !== '') {
          Text(this.lastResult)
            .fontSize(12)
            .fontColor(this.dupWarning ? $r('app.color.danger') : $r('app.color.success'))
            .width('100%')
            .padding(8)
            .backgroundColor(this.dupWarning ? $r('app.color.danger_soft') : $r('app.color.success_soft'))
            .borderRadius(6)
        }

        Row({ space: 10 }) {
          Button('保存 QSO')
            .layoutWeight(1)
            .backgroundColor($r('app.color.success_strong'))
            .onClick(() => { this.quickSave(); })
          Button('清空')
            .layoutWeight(1)
            .backgroundColor($r('app.color.fill_bg'))
            .onClick(() => { this.clearContest(); })
        }
        .width('100%')
      }
      .width('100%')
      .padding(12)
      .backgroundColor($r('app.color.card_bg'))
      .borderRadius(10)
      .alignItems(HorizontalAlign.Start)

      // QSO 列表
      if (this.qsos.length > 0) {
        Text('通联记录（' + this.qsos.length.toString() + ' 条）')
          .fontSize(13).fontColor($r('app.color.text_secondary')).width('100%')

        List({ space: 4 }) {
          ForEach(this.qsos.slice(0, 50), (q: ContestQso) => {
            ListItem() {
              Row({ space: 6 }) {
                // 倍数标记
                if (q.multiplier) {
                  Text('★').fontSize(12).fontColor($r('app.color.warning'))
                } else if (q.duplicate) {
                  Text('×').fontSize(12).fontColor($r('app.color.danger'))
                } else {
                  Text(' ').fontSize(12)
                }
                Text(q.callsign).fontSize(13).fontWeight(FontWeight.Bold)
                  .fontColor(q.duplicate ? $r('app.color.danger') : $r('app.color.text_primary')).width(70)
                Text(q.band).fontSize(11).fontColor($r('app.color.text_secondary')).width(40)
                Text(q.mode).fontSize(11).fontColor($r('app.color.purple')).width(30)
                Text(q.exchangeRecv).fontSize(11).fontColor($r('app.color.success')).width(40)
                Text('+' + q.points.toString()).fontSize(10).fontColor($r('app.color.success')).layoutWeight(1)
                Button('×').height(20).width(20).fontSize(10)
                  .backgroundColor($r('app.color.fill_bg'))
                  .onClick(() => { this.deleteQso(q.id); })
              }
              .width('100%')
              .padding(6)
              .backgroundColor(q.duplicate ? $r('app.color.danger_soft') : $r('app.color.page_bg'))
              .borderRadius(6)
            }
          }, (q: ContestQso) => q.id.toString())
        }
        .layoutWeight(1)
        .width('100%')
      }
    }
    .padding(16)
    .width('100%')
    .height('100%')
    .bindSheet($$this.sessSheetOn, this.sessForm(), {
      height: SheetSize.MEDIUM,
      dragBar: true,
      onDisappear: () => {
        this.sessSheetOn = false;
      }
    })
  }

  /** 新建竞赛表单 */
  @Builder
  sessForm() {
    Column({ space: 10 }) {
      Row() {
        Text('新建竞赛')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Blank()
        Text('按起止时间归属 QSO')
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('类型').fontSize(12).fontColor($r('app.color.text_secondary'))
        Select(CONTEST_NAMES.map((n: string): SelectOption => { return { value: n }; }))
          .selected(this.sessTypeIdx)
          .value(CONTEST_NAMES[this.sessTypeIdx])
          .layoutWeight(1)
          .height(32)
          .onSelect((idx: number) => {
            this.sessTypeIdx = idx;
            this.sessName = ContestService.getRule(CONTEST_TYPES[idx]).name;
          })
      }
      .width('100%')

      TextInput({ text: this.sessName, placeholder: '竞赛名称' })
        .width('100%')
        .height(38)
        .backgroundColor($r('app.color.page_bg'))
        .fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_tertiary'))
        .onChange((v: string) => { this.sessName = v; })

      Row({ space: 8 }) {
        Text('开始').fontSize(12).fontColor($r('app.color.text_secondary'))
        TextInput({ text: this.sessStart, placeholder: 'YYYY-MM-DD HHMM' })
          .layoutWeight(1)
          .height(38)
          .fontFamily('monospace')
          .backgroundColor($r('app.color.page_bg'))
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_tertiary'))
          .onChange((v: string) => { this.sessStart = v; })
      }
      .width('100%')

      Row({ space: 8 }) {
        Text('结束').fontSize(12).fontColor($r('app.color.text_secondary'))
        TextInput({ text: this.sessEnd, placeholder: 'YYYY-MM-DD HHMM' })
          .layoutWeight(1)
          .height(38)
          .fontFamily('monospace')
          .backgroundColor($r('app.color.page_bg'))
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_tertiary'))
          .onChange((v: string) => { this.sessEnd = v; })
      }
      .width('100%')

      Button('创建竞赛')
        .width('100%')
        .height(42)
        .fontSize(15)
        .backgroundColor($r('app.color.accent'))
        .onClick(() => {
          this.createSessionFromForm();
        })
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 8, bottom: 20 })
  }
}


@Builder
export function ContestBuilder() {
  NavDestination() {
    ContestPage()
  }
  .title(I18n.t('title.contest'))
}
