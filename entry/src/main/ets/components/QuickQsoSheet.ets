/**
 * QuickQsoSheet — QSO 快捷记录浮窗
 * 悬浮按钮 + 半模态表单：在数字通联 / CW 解码 / 卫星通联等实时场景中随手记录一条日志
 * 保存时自动补全：日期时间、DXCC/CQ/ITU 分区、网格经纬度
 */
import { common } from '@kit.AbilityKit';
import { DbService, QsoInput } from '../common/DbService';
import { gridToLatLng } from '../common/GridLocator';
import { lookupDxcc } from '../common/DxccDatabase';

const QQ_MODE_OPTIONS: string[] = ['FT8', 'FT4', 'FT2', 'CW', 'SSB', 'FM', 'SSTV', '其他'];

function qqPad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

@Component
export struct QuickQsoSheet {
  /** 预填模式（如 FT8 / CW / FM） */
  @Prop presetMode: string = 'SSB';
  /** 预填频率 MHz（0 表示留空手填） */
  @Prop presetFreq: number = 0;
  /** 预填呼号（如正在通联的对象） */
  @Prop presetCall: string = '';
  /** 预填备注（如 卫星名称 / 频段说明） */
  @Prop presetComment: string = '';
  /** 悬浮按钮主色（跟随宿主页面风格） */
  @Prop accentColor: string = '#22d3ee';

  @State sheetOn: boolean = false;
  @State qqCall: string = '';
  @State qqFreq: string = '';
  @State qqModeIdx: number = 4;
  @State qqRstSent: string = '59';
  @State qqRstRecv: string = '59';
  @State qqGrid: string = '';
  @State qqNote: string = '';
  @State qqSaving: boolean = false;

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private openSheet(): void {
    this.qqCall = this.presetCall;
    this.qqFreq = this.presetFreq > 0 ? this.presetFreq.toString() : '';
    const mi = QQ_MODE_OPTIONS.indexOf(this.presetMode);
    this.qqModeIdx = mi >= 0 ? mi : 4;
    this.qqNote = this.presetComment;
    this.qqRstSent = '59';
    this.qqRstRecv = '59';
    this.qqGrid = '';
    this.sheetOn = true;
  }

  private async saveQso(): Promise<void> {
    const cs = this.qqCall.trim().toUpperCase();
    if (cs === '') {
      this.toast('请输入对方呼号');
      return;
    }
    const freqNum = Number(this.qqFreq);
    const freqVal = Number.isNaN(freqNum) ? 0 : freqNum;
    const ent = lookupDxcc(cs);
    let lat = 0;
    let lon = 0;
    if (this.qqGrid.length >= 4) {
      try {
        const ll = gridToLatLng(this.qqGrid);
        lat = ll.lat;
        lon = ll.lon;
      } catch (_e) {
        // 非法网格忽略
      }
    }
    const d = new Date();
    const input: QsoInput = {
      callsign: cs,
      freq: freqVal,
      mode: QQ_MODE_OPTIONS[this.qqModeIdx],
      qsoDate: `${d.getFullYear()}${qqPad2(d.getMonth() + 1)}${qqPad2(d.getDate())}`,
      timeOn: `${qqPad2(d.getHours())}${qqPad2(d.getMinutes())}${qqPad2(d.getSeconds())}`,
      rstSent: this.qqRstSent,
      rstRecv: this.qqRstRecv,
      grid: this.qqGrid.toUpperCase(),
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: '',
      qth: '',
      comment: this.qqNote,
      lat: lat,
      lon: lon
    };
    this.qqSaving = true;
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await DbService.insertQso(ctx, input);
      this.toast(`已记录 QSO: ${cs}`);
      this.sheetOn = false;
    } catch (e) {
      this.toast('保存失败: ' + (e as Error).message);
    } finally {
      this.qqSaving = false;
    }
  }

  @Builder
  qqForm() {
    Column({ space: 10 }) {
      Row() {
        Text('快速记录 QSO')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#e8eef6')
        Blank()
        Text(`${new Date().getHours().toString().padStart(2, '0')}:` +
          `${new Date().getMinutes().toString().padStart(2, '0')} · 自动时间`)
          .fontSize(10)
          .fontColor('#8ea3ba')
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.qqCall, placeholder: '对方呼号（必填）' })
          .layoutWeight(1)
          .height(40)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .placeholderColor('#5c7189')
          .fontFamily('monospace')
          .onChange((v: string) => { this.qqCall = v; })
        Select(QQ_MODE_OPTIONS.map((m: string): SelectOption => {
          const o: SelectOption = { value: m };
          return o;
        }))
          .selected(this.qqModeIdx)
          .value(QQ_MODE_OPTIONS[this.qqModeIdx])
          .height(40)
          .width(110)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .onSelect((idx: number) => { this.qqModeIdx = idx; })
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.qqFreq, placeholder: '频率 MHz（如 14.074）' })
          .layoutWeight(1)
          .height(40)
          .type(InputType.NUMBER_DECIMAL)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .placeholderColor('#5c7189')
          .fontFamily('monospace')
          .onChange((v: string) => { this.qqFreq = v; })
        TextInput({ text: this.qqGrid, placeholder: '网格（如 PM01）' })
          .width(140)
          .height(40)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .placeholderColor('#5c7189')
          .fontFamily('monospace')
          .onChange((v: string) => { this.qqGrid = v; })
      }
      .width('100%')

      Row({ space: 8 }) {
        TextInput({ text: this.qqRstSent, placeholder: 'RST 发' })
          .layoutWeight(1)
          .height(40)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .placeholderColor('#5c7189')
          .fontFamily('monospace')
          .onChange((v: string) => { this.qqRstSent = v; })
        TextInput({ text: this.qqRstRecv, placeholder: 'RST 收' })
          .layoutWeight(1)
          .height(40)
          .backgroundColor('#1a2634')
          .fontColor('#e8eef6')
          .placeholderColor('#5c7189')
          .fontFamily('monospace')
          .onChange((v: string) => { this.qqRstRecv = v; })
      }
      .width('100%')

      TextInput({ text: this.qqNote, placeholder: '备注（卫星名 / 设备 / 天线等）' })
        .width('100%')
        .height(40)
        .backgroundColor('#1a2634')
        .fontColor('#e8eef6')
        .placeholderColor('#5c7189')
        .onChange((v: string) => { this.qqNote = v; })

      Button(this.qqSaving ? '保存中…' : '保存到日志')
        .width('100%')
        .height(44)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .backgroundColor('#34d399')
        .fontColor('#08121b')
        .enabled(!this.qqSaving)
        .onClick(() => {
          this.saveQso();
        })
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 8, bottom: 20 })
    .backgroundColor('#121b26')
  }

  build() {
    Button('📝')
      .fontSize(20)
      .width(52)
      .height(52)
      .borderRadius(26)
      .backgroundColor(this.accentColor)
      .fontColor('#08121b')
      .shadow({ radius: 14, color: '#40000000', offsetY: 4 })
      .onClick(() => {
        this.openSheet();
      })
      .bindSheet($$this.sheetOn, this.qqForm(), {
        height: SheetSize.MEDIUM,
        dragBar: true,
        backgroundColor: '#121b26',
        onDisappear: () => {
          this.sheetOn = false;
        }
      })
  }
}
