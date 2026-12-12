/**
 * HamCQ 验证考试练习页（v0.7.0 新增）
 * CRAC《业余无线电台操作技术能力验证题库（2025年版）》
 * 支持 A/B/C 三类：随机练习 / 模拟考试 / 错题重练，多选题支持
 * 题库来源：HamCQ 社区开源项目（github.com/HamCQ/Exam）及
 *   xiedada05/crac-amateur-radio-exam-questions-2025-csv（WTFPL）
 */
import { common } from '@kit.AbilityKit';
import {
  ExamService,
  ExamQuestion,
  ExamHistoryRecord,
  ExamRule,
  MODE_PRACTICE,
  MODE_EXAM,
  MODE_WRONG
} from '../common/ExamService';
import { I18n } from '../common/I18n';

/** 错题回顾条目 */
class ReviewItem {
  q: ExamQuestion = new ExamQuestion();
  userAnswer: string = '';

  constructor(q: ExamQuestion, userAnswer: string) {
    this.q = q;
    this.userAnswer = userAnswer;
  }
}

/** modeCard 参数对象：@Builder 按引用传参才能响应状态变化 */
interface ModeCardData {
  mode: string;
  icon: string;
  title: string;
  desc: string;
}

@Component
export struct ExamPage {
  @State view: string = 'home';
  @State cls: string = 'A';
  @State mode: string = MODE_PRACTICE;
  @State loading: boolean = false;
  @State errorMsg: string = '';
  @State session: ExamQuestion[] = [];
  @State idx: number = 0;
  @State selected: number[] = [];
  @State revealed: boolean = false;
  @State userAnswers: number[][] = [];
  @State correctCount: number = 0;
  @State answeredCount: number = 0;
  @State elapsedSec: number = 0;
  @State wrongA: number = 0;
  @State wrongB: number = 0;
  @State wrongC: number = 0;
  @State history: ExamHistoryRecord[] = [];

  private pool: ExamQuestion[] = [];
  private poolCls: string = '';
  private timerId: number = -1;
  private sessionWrongIds: string[] = [];
  private sessionFixedIds: string[] = [];

  aboutToAppear(): void {
    this.refreshHomeData();
  }

  aboutToDisappear(): void {
    this.stopTimer();
  }

  private ctx(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async refreshHomeData(): Promise<void> {
    const c = this.ctx();
    this.wrongA = (await ExamService.getWrongIds(c, 'A')).length;
    this.wrongB = (await ExamService.getWrongIds(c, 'B')).length;
    this.wrongC = (await ExamService.getWrongIds(c, 'C')).length;
    this.history = await ExamService.getHistory(c);
  }

  private stopTimer(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
  }

  private rule(): ExamRule {
    return ExamService.getRule(this.cls);
  }

  /** 当前题目（越界时返回空题对象，避免非空断言） */
  private safeQuestion(): ExamQuestion {
    if (this.idx >= 0 && this.idx < this.session.length) {
      return this.session[this.idx];
    }
    return new ExamQuestion();
  }

  private wrongCountOf(cls: string): number {
    if (cls === 'A') {
      return this.wrongA;
    }
    if (cls === 'B') {
      return this.wrongB;
    }
    return this.wrongC;
  }

  /** 清空当前类别错题本（带确认弹窗） */
  private confirmClearWrong(): void {
    const n = this.wrongCountOf(this.cls);
    if (n === 0) {
      return;
    }
    this.getUIContext().showAlertDialog({
      message: '确定清空 ' + this.cls + ' 类错题本吗？共 ' + n.toString() + ' 题，清空后不可恢复。',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '清空',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.doClearWrong();
        }
      }
    });
  }

  private async doClearWrong(): Promise<void> {
    await ExamService.clearWrong(this.ctx(), this.cls);
    this.refreshHomeData();
  }

  private modeLabel(mode: string): string {
    if (mode === MODE_EXAM) {
      return '模拟考试';
    }
    if (mode === MODE_WRONG) {
      return '错题重练';
    }
    return '随机练习';
  }

  private optionLetter(i: number): string {
    return String.fromCharCode('A'.charCodeAt(0) + i);
  }

  private lettersOf(indices: number[]): string {
    const sorted = indices.slice().sort((a: number, b: number) => a - b);
    let s = '';
    for (const v of sorted) {
      s += this.optionLetter(v);
    }
    return s;
  }

  // ==================== 会话控制 ====================

  private async ensurePool(cls: string): Promise<ExamQuestion[]> {
    if (this.poolCls === cls && this.pool.length > 0) {
      return this.pool;
    }
    this.loading = true;
    try {
      this.pool = await ExamService.loadQuestions(this.ctx(), cls);
      this.poolCls = cls;
      this.errorMsg = '';
    } catch (_e) {
      this.pool = [];
      this.errorMsg = '题库加载失败，请重试';
    }
    this.loading = false;
    return this.pool;
  }

  private async startSession(cls: string, mode: string): Promise<void> {
    this.cls = cls;
    this.mode = mode;
    this.errorMsg = '';
    const pool = await this.ensurePool(cls);
    if (pool.length === 0) {
      return;
    }
    let session: ExamQuestion[] = [];
    if (mode === MODE_WRONG) {
      const wrongIds = await ExamService.getWrongIds(this.ctx(), cls);
      const idSet = new Set<string>(wrongIds);
      const wrongs: ExamQuestion[] = [];
      for (const q of pool) {
        if (idSet.has(q.id)) {
          wrongs.push(q);
        }
      }
      session = ExamService.sampleQuestions(wrongs, wrongs.length);
      if (session.length === 0) {
        this.errorMsg = '错题本是空的，先去做几道题吧';
        return;
      }
    } else if (mode === MODE_EXAM) {
      session = ExamService.sampleQuestions(pool, this.rule().examCount);
    } else {
      session = ExamService.sampleQuestions(pool, 30);
    }
    this.session = session;
    this.idx = 0;
    this.selected = [];
    this.revealed = false;
    this.userAnswers = [];
    for (let i = 0; i < session.length; i++) {
      this.userAnswers.push([]);
    }
    this.correctCount = 0;
    this.answeredCount = 0;
    this.elapsedSec = 0;
    this.sessionWrongIds = [];
    this.sessionFixedIds = [];
    this.view = 'quiz';
    this.stopTimer();
    this.timerId = setInterval(() => {
      this.elapsedSec++;
    }, 1000);
  }

  /** 判定选择集合是否与正确答案一致 */
  private isCorrectAnswer(sel: number[], q: ExamQuestion): boolean {
    if (sel.length !== q.answerIdx.length) {
      return false;
    }
    const a = sel.slice().sort((x: number, y: number) => x - y);
    const b = q.answerIdx.slice().sort((x: number, y: number) => x - y);
    for (let i = 0; i < a.length; i++) {
      if (a[i] !== b[i]) {
        return false;
      }
    }
    return true;
  }

  /** 练习/错题模式：提交本题答案并揭示 */
  private submitPractice(): void {
    const q = this.safeQuestion();
    if (this.revealed || this.selected.length === 0 || q.id === '') {
      return;
    }
    this.userAnswers[this.idx] = this.selected.slice();
    this.revealed = true;
    this.answeredCount++;
    const ok = this.isCorrectAnswer(this.selected, q);
    if (ok) {
      this.correctCount++;
      if (this.mode === MODE_WRONG) {
        this.sessionFixedIds.push(q.id);
      }
    } else {
      if (this.mode !== MODE_WRONG) {
        this.sessionWrongIds.push(q.id);
      }
    }
  }

  /** 考试模式：暂存本题选择 */
  private saveExamAnswer(): void {
    if (this.idx >= 0 && this.idx < this.session.length) {
      this.userAnswers[this.idx] = this.selected.slice();
    }
  }

  private optionTap(i: number): void {
    const q = this.safeQuestion();
    if (q.id === '') {
      return;
    }
    if (this.mode === MODE_EXAM) {
      this.toggleOrSelect(i, q.isMulti);
      this.saveExamAnswer();
      return;
    }
    if (this.revealed) {
      return;
    }
    if (q.isMulti) {
      this.toggleOrSelect(i, true);
    } else {
      this.selected = [i];
      this.submitPractice();
    }
  }

  /** 单选直接选中，多选切换 */
  private toggleOrSelect(i: number, multi: boolean): void {
    if (multi) {
      const pos = this.selected.indexOf(i);
      if (pos >= 0) {
        this.selected.splice(pos, 1);
      } else {
        this.selected.push(i);
      }
    } else {
      this.selected = [i];
    }
  }

  private nextQuestion(): void {
    if (this.idx < this.session.length - 1) {
      this.idx++;
      this.selected = this.userAnswers[this.idx].slice();
      this.revealed = false;
    }
  }

  private prevQuestion(): void {
    if (this.idx > 0) {
      this.idx--;
      this.selected = this.userAnswers[this.idx].slice();
      this.revealed = false;
    }
  }

  private async finishExam(): Promise<void> {
    this.saveExamAnswer();
    this.stopTimer();
    let correct = 0;
    const wrongIds: string[] = [];
    for (let i = 0; i < this.session.length; i++) {
      const q = this.session[i];
      if (this.isCorrectAnswer(this.userAnswers[i], q)) {
        correct++;
      } else {
        wrongIds.push(q.id);
      }
    }
    this.correctCount = correct;
    const c = this.ctx();
    await ExamService.addWrongIds(c, this.cls, wrongIds);
    const rec = new ExamHistoryRecord();
    rec.cls = this.cls;
    rec.mode = this.mode;
    rec.correct = correct;
    rec.total = this.session.length;
    rec.passed = correct >= this.rule().passCount;
    rec.date = this.formatNow();
    await ExamService.addHistory(c, rec);
    this.view = 'result';
    this.refreshHomeData();
  }

  private async finishPractice(): Promise<void> {
    this.stopTimer();
    const c = this.ctx();
    await ExamService.addWrongIds(c, this.cls, this.sessionWrongIds);
    await ExamService.removeWrongIds(c, this.cls, this.sessionFixedIds);
    const rec = new ExamHistoryRecord();
    rec.cls = this.cls;
    rec.mode = this.mode;
    rec.correct = this.correctCount;
    rec.total = this.answeredCount;
    rec.passed = this.answeredCount > 0 && this.correctCount === this.answeredCount;
    rec.date = this.formatNow();
    await ExamService.addHistory(c, rec);
    this.view = 'result';
    this.refreshHomeData();
  }

  private formatNow(): string {
    const d = new Date();
    const p = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return d.getFullYear().toString() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) +
      ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
  }

  private formatElapsed(): string {
    const m = Math.floor(this.elapsedSec / 60);
    const s = this.elapsedSec % 60;
    const p = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return p(m) + ':' + p(s);
  }

  private backHome(): void {
    this.stopTimer();
    this.view = 'home';
    this.session = [];
    this.refreshHomeData();
  }

  // ==================== 结果统计 ====================

  private answeredExamCount(): number {
    let n = 0;
    for (const a of this.userAnswers) {
      if (a.length > 0) {
        n++;
      }
    }
    return n;
  }

  private totalCount(): number {
    if (this.mode === MODE_EXAM) {
      return this.session.length;
    }
    return this.answeredCount;
  }

  private isPassed(): boolean {
    if (this.mode === MODE_EXAM) {
      return this.correctCount >= this.rule().passCount;
    }
    return this.answeredCount > 0 && this.correctCount === this.answeredCount;
  }

  private passedText(): string {
    if (this.mode === MODE_EXAM) {
      return this.isPassed() ? '🎉 考试通过' : '未通过';
    }
    if (this.answeredCount === 0) {
      return '练习结束';
    }
    const pct = Math.round(this.correctCount * 100 / this.answeredCount);
    return '正确率 ' + pct.toString() + '%';
  }

  /** 错题回顾列表（考试：全部错题含未答；练习：已答错的题） */
  private wrongReviewList(): ReviewItem[] {
    const list: ReviewItem[] = [];
    for (let i = 0; i < this.session.length; i++) {
      const q = this.session[i];
      const ans = this.userAnswers[i];
      if (this.mode === MODE_EXAM) {
        if (!this.isCorrectAnswer(ans, q)) {
          list.push(new ReviewItem(q, this.lettersOf(ans)));
        }
      } else {
        if (ans.length > 0 && !this.isCorrectAnswer(ans, q)) {
          list.push(new ReviewItem(q, this.lettersOf(ans)));
        }
      }
    }
    return list;
  }

  // ==================== 渲染 ====================

  /** 选项状态：0 普通 1 选中 2 正确 3 选中但错误 */
  private optionState(i: number, q: ExamQuestion): number {
    const selected = this.selected.indexOf(i) >= 0;
    if (this.mode !== MODE_EXAM && this.revealed) {
      if (q.answerIdx.indexOf(i) >= 0) {
        return 2;
      }
      if (selected) {
        return 3;
      }
      return 0;
    }
    return selected ? 1 : 0;
  }

  @Builder
  optionRow(q: ExamQuestion, i: number) {
    Row() {
      Text(this.optionLetter(i))
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.optionState(i, q) === 0 ? $r('app.color.text_secondary') : '#ffffff')
        .backgroundColor(this.optionState(i, q) === 0 ? $r('app.color.fill_bg') : $r('app.color.accent'))
        .width(24)
        .height(24)
        .textAlign(TextAlign.Center)
        .borderRadius(12)
      Text(q.options[i])
        .fontSize(14)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
        .margin({ left: 10 })
    }
    .width('100%')
    .padding(12)
    .borderRadius(10)
    .backgroundColor(
      this.optionState(i, q) === 2 ? $r('app.color.success_soft') :
        this.optionState(i, q) === 3 ? $r('app.color.danger_soft') :
          this.optionState(i, q) === 1 ? $r('app.color.accent_soft') : $r('app.color.card_bg')
    )
    .border({
      width: this.optionState(i, q) === 0 ? 1 : 1.5,
      color:
        this.optionState(i, q) === 2 ? $r('app.color.success') :
          this.optionState(i, q) === 3 ? $r('app.color.danger') :
            this.optionState(i, q) === 1 ? $r('app.color.accent') : $r('app.color.border')
    })
    .margin({ bottom: 8 })
    .onClick(() => {
      this.optionTap(i);
    })
  }

  @Builder
  homeView() {
    Scroll() {
      Column() {
        Text('业余无线电台操作技术能力验证')
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
          .margin({ top: 12, bottom: 4 })
        Text('题库：CRAC 2025 年版 · HamCQ 社区开源维护')
          .fontSize(11)
          .fontColor($r('app.color.text_tertiary'))
          .margin({ bottom: 16 })

        // 类别选择
        Row() {
          ForEach(ExamService.allRules(), (r: ExamRule) => {
            Column({ space: 4 }) {
              Text(r.cls + ' 类')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.cls === r.cls ? '#ffffff' : $r('app.color.text_primary'))
              Text('卷面 ' + r.examCount + ' 题')
                .fontSize(10)
                .fontColor(this.cls === r.cls ? '#ffffff' : $r('app.color.text_secondary'))
              Text('及格 ' + r.passCount + ' 题')
                .fontSize(10)
                .fontColor(this.cls === r.cls ? '#ffffff' : $r('app.color.text_tertiary'))
              Text('错题 ' + this.wrongCountOf(r.cls).toString())
                .fontSize(10)
                .fontColor(this.cls === r.cls ? $r('app.color.accent_soft') : $r('app.color.warning'))
            }
            .layoutWeight(1)
            .padding({ top: 12, bottom: 10 })
            .borderRadius(12)
            .backgroundColor(this.cls === r.cls ? $r('app.color.accent') : $r('app.color.card_bg'))
            .border({
              width: 1,
              color: this.cls === r.cls ? $r('app.color.accent') : $r('app.color.border')
            })
            .onClick(() => {
              this.cls = r.cls;
            })
          }, (r: ExamRule) => r.cls)
        }
        .width('100%')
        .margin({ bottom: 14 })

        if (this.errorMsg !== '') {
          Text(this.errorMsg)
            .fontSize(12)
            .fontColor($r('app.color.danger'))
            .margin({ bottom: 10 })
        }

        // 模式入口
        Column({ space: 10 }) {
          this.modeCard({ mode: MODE_PRACTICE, icon: '🎲', title: '随机练习', desc: '随机抽取 30 题，每题即时判分' })
          this.modeCard({ mode: MODE_EXAM, icon: '📝', title: '模拟考试', desc: '按真实规则组卷，交卷后统一判分' })
          this.modeCard({ mode: MODE_WRONG, icon: '🔁', title: '错题重练', desc: '重做本类错题（当前 ' + this.wrongCountOf(this.cls).toString() + ' 题）' })
          if (this.wrongCountOf(this.cls) > 0) {
            Text('🗑️ 清空本类错题本')
              .fontSize(12)
              .fontColor($r('app.color.danger'))
              .padding({ top: 4, bottom: 4 })
              .onClick(() => {
                this.confirmClearWrong();
              })
          }
        }
        .width('100%')
        .margin({ bottom: 16 })

        // 历史记录
        if (this.history.length > 0) {
          Column() {
            Text('最近记录')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .margin({ bottom: 8 })
            ForEach(this.history.slice(0, 5), (rec: ExamHistoryRecord) => {
              Row() {
                Text(rec.cls + '类')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.accent'))
                  .backgroundColor($r('app.color.accent_soft'))
                  .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                  .borderRadius(4)
                Text(this.modeLabel(rec.mode))
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .margin({ left: 8 })
                Blank()
                Text(rec.correct + '/' + rec.total)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(rec.passed ? $r('app.color.success') : $r('app.color.danger'))
                Text(rec.date)
                  .fontSize(10)
                  .fontColor($r('app.color.text_tertiary'))
                  .margin({ left: 8 })
              }
              .width('100%')
              .padding({ top: 6, bottom: 6 })
            }, (rec: ExamHistoryRecord) => rec.date + rec.cls + rec.correct.toString())
          }
          .width('100%')
          .padding(12)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .border({ width: 1, color: $r('app.color.border') })
          .margin({ bottom: 16 })
        }

        // 题库来源说明
        Column({ space: 4 }) {
          Text('题库来源')
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_secondary'))
          Text('《业余无线电台操作技术能力验证题库（2025年版）》')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
          Text('github.com/HamCQ/Exam · WTFPL 开源题库项目')
            .fontSize(10)
            .fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .padding(12)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .border({ width: 1, color: $r('app.color.border') })
        .alignItems(HorizontalAlign.Center)
      }
      .padding({ left: 16, right: 16, bottom: 24 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  modeCard(data: ModeCardData) {
    Row() {
      Text(data.icon)
        .fontSize(22)
        .margin({ right: 12 })
      Column({ space: 2 }) {
        Text(data.title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.text_primary'))
        Text(data.desc)
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text('开始 ›')
        .fontSize(12)
        .fontColor($r('app.color.accent'))
    }
    .width('100%')
    .padding(14)
    .borderRadius(12)
    .backgroundColor($r('app.color.card_bg'))
    .border({ width: 1, color: $r('app.color.border') })
    .onClick(() => {
      this.startSession(this.cls, data.mode);
    })
  }

  /** 无参数 @Builder：直接读取 this.session[this.idx]，避免传参快照导致题目不刷新 */
  @Builder
  quizBody() {
    Column() {
      Row({ space: 6 }) {
        Text(this.safeQuestion().category)
          .fontSize(10)
          .fontColor($r('app.color.accent'))
          .backgroundColor($r('app.color.accent_soft'))
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .borderRadius(4)
        if (this.safeQuestion().isMulti) {
          Text('多选')
            .fontSize(10)
            .fontColor($r('app.color.warning'))
            .backgroundColor($r('app.color.warning_soft'))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(4)
        }
        Text(this.safeQuestion().id)
          .fontSize(10)
          .fontColor($r('app.color.text_tertiary'))
      }
      .width('100%')
      .margin({ bottom: 8 })

      Text(this.safeQuestion().question)
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
        .margin({ bottom: 14 })

      ForEach(this.safeQuestion().options, (opt: string, i: number) => {
        this.optionRow(this.safeQuestion(), i)
      }, (opt: string, i: number) => this.idx.toString() + '_' + i.toString() + '_' + opt)

      // 多选题提交按钮（练习/错题模式）
      if (this.mode !== MODE_EXAM && this.safeQuestion().isMulti && !this.revealed) {
        Button('确认答案')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .backgroundColor(this.selected.length > 0 ? $r('app.color.accent') : $r('app.color.text_disabled'))
          .fontColor('#ffffff')
          .width('100%')
          .margin({ top: 4 })
          .enabled(this.selected.length > 0)
          .onClick(() => {
            this.submitPractice();
          })
      }

      // 练习模式判分结果
      if (this.mode !== MODE_EXAM && this.revealed) {
        Row({ space: 6 }) {
          Text(this.isCorrectAnswer(this.selected, this.safeQuestion()) ? '✓ 回答正确' : '✗ 回答错误')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.isCorrectAnswer(this.selected, this.safeQuestion()) ? $r('app.color.success') : $r('app.color.danger'))
          if (this.safeQuestion().isMulti) {
            Text('正确答案：' + this.lettersOf(this.safeQuestion().answerIdx))
              .fontSize(12)
              .fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')
        .margin({ top: 4, bottom: 4 })
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(14)
    .backgroundColor($r('app.color.card_bg'))
    .border({ width: 1, color: $r('app.color.border') })
  }

  @Builder
  quizView() {
    Column() {
      // 顶部状态栏
      Row() {
        Text('‹ 退出')
          .fontSize(13)
          .fontColor($r('app.color.text_secondary'))
          .onClick(() => {
            this.confirmQuit();
          })
        Blank()
        Text(this.cls + '类 · ' + this.modeLabel(this.mode))
          .fontSize(11)
          .fontColor($r('app.color.text_secondary'))
        Blank()
        if (this.mode === MODE_EXAM) {
          Text(this.formatElapsed())
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.text_primary'))
            .fontFamily('monospace')
        } else {
          Text('✓ ' + this.correctCount + ' / ' + this.answeredCount)
            .fontSize(12)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.success'))
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10, bottom: 8 })

      // 进度条
      Progress({
        value: this.mode === MODE_EXAM ? this.answeredExamCount() : this.idx + 1,
        total: this.session.length
      })
        .color($r('app.color.accent'))
        .height(4)
        .margin({ left: 16, right: 16, bottom: 4 })

      Text((this.idx + 1).toString() + ' / ' + this.session.length.toString())
        .fontSize(10)
        .fontColor($r('app.color.text_tertiary'))
        .margin({ bottom: 8 })

      Scroll() {
        Column() {
          if (this.session.length > 0) {
            this.quizBody()
          }
        }
        .padding({ left: 16, right: 16, bottom: 12 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.TopStart)

      // 底部导航
      Row() {
        if (this.mode === MODE_EXAM) {
          Button('上一题')
            .fontSize(14)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_secondary'))
            .layoutWeight(1)
            .enabled(this.idx > 0)
            .onClick(() => {
              this.prevQuestion();
            })
        }
        if (this.isLastQuestion()) {
          Button(this.mode === MODE_EXAM ? '交卷' : '完成练习')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor(this.mode === MODE_EXAM ? $r('app.color.success_strong') : $r('app.color.accent'))
            .fontColor('#ffffff')
            .layoutWeight(1)
            .margin({ left: 8 })
            .onClick(() => {
              if (this.mode === MODE_EXAM) {
                this.confirmSubmitExam();
              } else {
                this.finishPractice();
              }
            })
        } else {
          Button('下一题')
            .fontSize(14)
            .backgroundColor($r('app.color.accent'))
            .fontColor('#ffffff')
            .layoutWeight(1)
            .margin({ left: 8 })
            .onClick(() => {
              this.nextQuestion();
            })
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 12 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
  }

  @Builder
  resultView() {
    Scroll() {
      Column() {
        Text(this.passedText())
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.isPassed() ? $r('app.color.success') : $r('app.color.danger'))
          .margin({ top: 24, bottom: 4 })
        Text(this.cls + '类 · ' + this.modeLabel(this.mode))
          .fontSize(12)
          .fontColor($r('app.color.text_secondary'))
          .margin({ bottom: 16 })

        Row({ space: 10 }) {
          Column({ space: 2 }) {
            Text(this.correctCount.toString())
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.success'))
            Text('答对')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .border({ width: 1, color: $r('app.color.border') })

          Column({ space: 2 }) {
            Text((this.totalCount() - this.correctCount).toString())
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.danger'))
            Text('答错')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .border({ width: 1, color: $r('app.color.border') })

          Column({ space: 2 }) {
            Text(this.formatElapsed())
              .fontSize(24)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .fontFamily('monospace')
            Text('用时')
              .fontSize(11)
              .fontColor($r('app.color.text_secondary'))
          }
          .layoutWeight(1)
          .padding({ top: 12, bottom: 12 })
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .border({ width: 1, color: $r('app.color.border') })
        }
        .width('100%')
        .margin({ bottom: 16 })

        // 考试模式及格线提示
        if (this.mode === MODE_EXAM) {
          Text('及格线 ' + this.rule().passCount + ' 题 · ' +
            (this.isPassed() ? '恭喜通过，可申请设置 ' + this.cls + ' 类电台' : '未达及格线，继续加油'))
            .fontSize(12)
            .fontColor(this.isPassed() ? $r('app.color.success') : $r('app.color.warning'))
            .margin({ bottom: 16 })
        }

        // 错题回顾
        if (this.wrongReviewList().length > 0) {
          Column() {
            Text('错题回顾（' + this.wrongReviewList().length.toString() + '）')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.text_primary'))
              .margin({ bottom: 8 })
            ForEach(this.wrongReviewList(), (item: ReviewItem, i: number) => {
              Column({ space: 4 }) {
                Row({ space: 6 }) {
                  Text((i + 1).toString())
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                  Text(item.q.id)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .width('100%')
                Text(item.q.question)
                  .fontSize(13)
                  .fontColor($r('app.color.text_primary'))
                  .width('100%')
                Text('正确答案：' + this.lettersOf(item.q.answerIdx))
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.success'))
                Text('你的答案：' + (item.userAnswer === '' ? '未作答' : item.userAnswer))
                  .fontSize(12)
                  .fontColor($r('app.color.danger'))
              }
              .width('100%')
              .padding(10)
              .borderRadius(10)
              .backgroundColor($r('app.color.danger_soft'))
              .margin({ bottom: 8 })
              .alignItems(HorizontalAlign.Start)
            }, (item: ReviewItem) => item.q.id)
          }
          .width('100%')
          .padding(12)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .border({ width: 1, color: $r('app.color.border') })
          .margin({ bottom: 16 })
        }

        Row({ space: 10 }) {
          Button('返回')
            .fontSize(14)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .layoutWeight(1)
            .onClick(() => {
              this.backHome();
            })
          Button('再来一轮')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .backgroundColor($r('app.color.accent'))
            .fontColor('#ffffff')
            .layoutWeight(1)
            .onClick(() => {
              this.startSession(this.cls, this.mode);
            })
        }
        .width('100%')
        .margin({ bottom: 24 })
      }
      .padding({ left: 16, right: 16 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  private confirmQuit(): void {
    this.getUIContext().showAlertDialog({
      title: '退出练习',
      message: '当前进度将不会保存，确定退出吗？',
      primaryButton: {
        value: '继续答题',
        action: () => {
        }
      },
      secondaryButton: {
        value: '退出',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.backHome();
        }
      }
    });
  }

  private confirmSubmitExam(): void {
    const unanswered = this.session.length - this.answeredExamCount();
    this.getUIContext().showAlertDialog({
      title: '交卷',
      message: unanswered > 0 ? '还有 ' + unanswered.toString() + ' 题未作答，确定交卷吗？' : '确定交卷吗？',
      primaryButton: {
        value: '再检查',
        action: () => {
        }
      },
      secondaryButton: {
        value: '交卷',
        fontColor: $r('app.color.danger'),
        action: () => {
          this.finishExam();
        }
      }
    });
  }

  private isLastQuestion(): boolean {
    return this.idx >= this.session.length - 1;
  }

  build() {
    Column() {
      if (this.view === 'home') {
        this.homeView()
      } else if (this.view === 'quiz') {
        this.quizView()
      } else {
        this.resultView()
      }
    }
    .width('100%')
    .height('100%')
  }
}

@Builder
export function ExamBuilder() {
  NavDestination() {
    ExamPage()
  }
  .title(I18n.t('title.exam'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
