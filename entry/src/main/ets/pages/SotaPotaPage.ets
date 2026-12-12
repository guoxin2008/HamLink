/**
 * SOTA/POTA/IOTA 激活管理页（v0.5.1 新增）
 * 记录户外激活、查看历史、统计积分
 */
import { common } from '@kit.AbilityKit';
import { SotaPotaService, Activation, ActivationStats, ActivationType } from '../common/SotaPotaService';
import { I18n } from '../common/I18n';

@Component
export struct SotaPotaPage {
  @State activations: Activation[] = [];
  @State stats: ActivationStats = {
    totalActivations: 0, sotaCount: 0, potaCount: 0, iotaCount: 0,
    totalPoints: 0, totalQso: 0, uniqueSummits: 0
  };
  @State filterType: number = 0;  // 0=all, 1=sota, 2=pota, 3=iota
  @State showEditor: boolean = false;
  @State editType: number = 0;
  @State editRef: string = '';
  @State editName: string = '';
  @State editAltitude: string = '';
  @State editDate: string = '';
  @State editGrid: string = '';
  @State editQsoCount: string = '0';
  @State editBands: string = '';
  @State editModes: string = '';
  @State editNote: string = '';
  @State editingId: number = 0;

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SotaPotaService.initTable(ctx);
    await this.reload();
  }

  private async reload(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.activations = await SotaPotaService.loadAll(ctx);
    this.stats = await SotaPotaService.getStats(ctx);
  }

  private openEditor(act: Activation | null): void {
    if (act !== null) {
      this.editingId = act.id;
      this.editRef = act.reference;
      this.editName = act.name;
      this.editAltitude = act.summit.toString();
      this.editDate = act.activationDate;
      this.editGrid = act.grid;
      this.editQsoCount = act.qsoCount.toString();
      this.editBands = act.bands;
      this.editModes = act.modes;
      this.editNote = act.note;
      if (act.type === 'sota') this.editType = 0;
      else if (act.type === 'pota') this.editType = 1;
      else this.editType = 2;
    } else {
      this.editingId = 0;
      this.editRef = '';
      this.editName = '';
      this.editAltitude = '';
      this.editDate = SotaPotaService.todayDate();
      this.editGrid = '';
      this.editQsoCount = '0';
      this.editBands = '';
      this.editModes = '';
      this.editNote = '';
      this.editType = 0;
    }
    this.showEditor = true;
  }

  private async saveActivation(): Promise<void> {
    if (this.editRef === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请填写参考号' });
      return;
    }
    if (this.editName === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请填写名称' });
      return;
    }
    const types: ActivationType[] = ['sota', 'pota', 'iota'];
    const t = types[this.editType];
    const alt = parseFloat(this.editAltitude);
    const pts = t === 'sota' ? SotaPotaService.sotaPointsForAltitude(isNaN(alt) ? 0 : alt) : 0;
    const qso = parseInt(this.editQsoCount, 10);
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const act: Activation = {
      id: this.editingId,
      type: t,
      reference: this.editRef.toUpperCase(),
      name: this.editName,
      summit: isNaN(alt) ? 0 : alt,
      points: pts,
      activationDate: this.editDate,
      qsoCount: isNaN(qso) ? 0 : qso,
      bands: this.editBands,
      modes: this.editModes,
      grid: this.editGrid,
      lat: 0,
      lon: 0,
      note: this.editNote,
      createdAt: Date.now()
    };
    if (this.editingId > 0) {
      await SotaPotaService.update(ctx, act);
    } else {
      await SotaPotaService.add(ctx, act);
    }
    await this.reload();
    this.showEditor = false;
    this.getUIContext().getPromptAction().showToast({ message: this.editingId > 0 ? '激活已更新' : '激活已记录' });
  }

  private async deleteActivation(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SotaPotaService.remove(ctx, id);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: '已删除' });
  }

  private getFiltered(): Activation[] {
    if (this.filterType === 0) return this.activations;
    const types: ActivationType[] = ['sota', 'pota', 'iota'];
    const t = types[this.filterType - 1];
    const result: Activation[] = [];
    for (const a of this.activations) {
      if (a.type === t) {
        result.push(a);
      }
    }
    return result;
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Text('户外激活管理')
          .fontSize(11).fontColor($r('app.color.text_secondary'))

        // 统计概览
        Row({ space: 8 }) {
          this.statCard('总激活', this.stats.totalActivations.toString(), $r('app.color.text_primary'))
          this.statCard('SOTA', this.stats.sotaCount.toString(), $r('app.color.success'))
          this.statCard('POTA', this.stats.potaCount.toString(), $r('app.color.warning'))
          this.statCard('IOTA', this.stats.iotaCount.toString(), $r('app.color.accent_light'))
        }
        .width('100%')

        Row({ space: 8 }) {
          this.statCard('SOTA积分', this.stats.totalPoints.toString(), $r('app.color.success'))
          this.statCard('通联数', this.stats.totalQso.toString(), $r('app.color.warning'))
          this.statCard('独立峰/园/岛', this.stats.uniqueSummits.toString(), $r('app.color.purple'))
        }
        .width('100%')

        // 类型筛选
        Scroll() {
          Row({ space: 6 }) {
            ForEach(['全部', 'SOTA', 'POTA', 'IOTA'], (label: string, idx: number) => {
              Text(label)
                .fontSize(12)
                .fontColor(this.filterType === idx ? '#ffffff' : $r('app.color.text_secondary'))
                .backgroundColor(this.filterType === idx ? $r('app.color.success_strong') : $r('app.color.fill_bg'))
                .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                .borderRadius(12)
                .onClick(() => { this.filterType = idx; })
            }, (label: string) => label)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .width('100%')
        .height(30)

        // 新建按钮
        Button('+ 记录新激活')
          .width('100%')
          .height(40)
          .fontSize(14)
          .backgroundColor($r('app.color.success_strong'))
          .onClick(() => { this.openEditor(null); })

        // 激活列表
        if (this.getFiltered().length > 0) {
          ForEach(this.getFiltered(), (act: Activation) => {
            Column({ space: 4 }) {
              Row() {
                Text(SotaPotaService.typeLabel(act.type))
                  .fontSize(10)
                  .fontColor('#ffffff')
                  .backgroundColor(SotaPotaService.typeColor(act.type))
                  .padding({ top: 2, bottom: 2, left: 6, right: 6 })
                  .borderRadius(4)
                Text(act.reference)
                  .fontSize(14)
                  .fontWeight(FontWeight.Bold)
                  .fontColor($r('app.color.text_primary'))
                  .margin({ left: 8 })
                Text(act.name)
                  .fontSize(12)
                  .fontColor($r('app.color.text_secondary'))
                  .layoutWeight(1)
                if (act.type === 'sota' && act.points > 0) {
                  Text(act.points.toString() + '分')
                    .fontSize(11)
                    .fontColor($r('app.color.success'))
                }
              }
              .width('100%')

              Row({ space: 12 }) {
                Text(act.activationDate)
                  .fontSize(11).fontColor($r('app.color.accent_light'))
                  .fontFamily('monospace')
                Text(act.qsoCount.toString() + ' QSO')
                  .fontSize(11).fontColor($r('app.color.warning'))
                if (act.summit > 0) {
                  Text(act.summit.toString() + 'm')
                    .fontSize(11).fontColor($r('app.color.text_secondary'))
                }
                if (act.grid !== '') {
                  Text(act.grid)
                    .fontSize(11).fontColor($r('app.color.text_secondary'))
                }
              }
              .width('100%')

              if (act.bands !== '' || act.modes !== '') {
                Text((act.bands !== '' ? act.bands : '') + (act.bands !== '' && act.modes !== '' ? ' / ' : '') + (act.modes !== '' ? act.modes : ''))
                  .fontSize(10).fontColor($r('app.color.text_tertiary'))
                  .width('100%')
              }

              if (act.note !== '') {
                Text(act.note)
                  .fontSize(10).fontColor($r('app.color.text_secondary'))
                  .width('100%')
              }

              Row({ space: 8 }) {
                Button('编辑')
                  .height(24).fontSize(10)
                  .backgroundColor($r('app.color.border'))
                  .onClick(() => { this.openEditor(act); })
                Button('删除')
                  .height(24).fontSize(10)
                  .backgroundColor($r('app.color.danger'))
                  .onClick(() => { this.deleteActivation(act.id); })
              }
              .width('100%')
              .justifyContent(FlexAlign.End)
            }
            .width('100%')
            .padding(12)
            .backgroundColor($r('app.color.card_bg'))
            .borderRadius(10)
            .borderWidth(1)
            .borderColor($r('app.color.border'))
          }, (act: Activation) => act.id.toString())
        } else {
          Text('暂无激活记录，点击「记录新激活」开始')
            .fontSize(12).fontColor($r('app.color.text_tertiary'))
            .padding(16)
        }

        // 编辑器
        if (this.showEditor) {
          Column({ space: 10 }) {
            Text(this.editingId > 0 ? '编辑激活' : '记录新激活')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

            // 类型选择
            Row({ space: 8 }) {
              ForEach(['SOTA', 'POTA', 'IOTA'], (label: string, idx: number) => {
                Button(label)
                  .height(32).fontSize(12)
                  .backgroundColor(this.editType === idx ? SotaPotaService.typeColor(['sota', 'pota', 'iota'][idx] as ActivationType) : $r('app.color.fill_bg'))
                  .layoutWeight(1)
                  .onClick(() => { this.editType = idx; })
              }, (label: string) => label)
            }
            .width('100%')

            TextInput({ text: this.editRef, placeholder: '参考号（如 G/SP-001 / US-1234 / OC-016）' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onChange((v: string) => { this.editRef = v; })

            TextInput({ text: this.editName, placeholder: '名称（如 Kinder Scout）' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onChange((v: string) => { this.editName = v; })

            Row({ space: 8 }) {
              TextInput({ text: this.editAltitude, placeholder: '海拔(米)' })
                .type(InputType.Number)
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editAltitude = v; })
              TextInput({ text: this.editDate, placeholder: '日期 YYYY-MM-DD' })
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editDate = v; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ text: this.editGrid, placeholder: '网格(如 OM89)' })
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editGrid = v; })
              TextInput({ text: this.editQsoCount, placeholder: '通联数' })
                .type(InputType.Number)
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .width(100)
                .onChange((v: string) => { this.editQsoCount = v; })
            }
            .width('100%')

            Row({ space: 8 }) {
              TextInput({ text: this.editBands, placeholder: '频段(如 20m,40m)' })
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editBands = v; })
              TextInput({ text: this.editModes, placeholder: '模式(如 SSB,CW)' })
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editModes = v; })
            }
            .width('100%')

            TextInput({ text: this.editNote, placeholder: '备注' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onChange((v: string) => { this.editNote = v; })

            Row({ space: 10 }) {
              Button('取消')
                .height(36).fontSize(13)
                .backgroundColor($r('app.color.border'))
                .layoutWeight(1)
                .onClick(() => { this.showEditor = false; })
              Button('保存')
                .height(36).fontSize(13)
                .backgroundColor($r('app.color.success_strong'))
                .layoutWeight(1)
                .onClick(() => { this.saveActivation(); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(12)
        }

        Text('💡 SOTA: Summits On The Air — 山峰激活\nPOTA: Parks On The Air — 公园激活\nIOTA: Islands On The Air — 岛屿激活')
          .fontSize(10).fontColor($r('app.color.text_tertiary'))
          .padding(16)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  statCard(label: string, value: string, color: ResourceColor) {
    Column() {
      Text(label)
        .fontSize(9).fontColor($r('app.color.text_tertiary'))
      Text(value)
        .fontSize(18).fontWeight(FontWeight.Bold)
        .fontColor(color)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    .padding({ top: 10, bottom: 10 })
    .backgroundColor($r('app.color.card_bg'))
    .borderRadius(8)
  }
}


@Builder
export function SotaPotaBuilder() {
  NavDestination() {
    SotaPotaPage()
  }
  .title(I18n.t('title.sotapota'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
