/**
 * 电台控制页（v0.4.3 新增）
 * 三种连接方式（蓝牙/USB/WiFi）+ CAT 控制频率/模式/PTT
 * 支持 Icom/Yaesu/Kenwood/Elecraft/Xiegu 主流电台
 */
import { common } from '@kit.AbilityKit';
import { CatService, RadioBrand, RadioMode, RadioConfig } from '../common/CatService';
import { RadioConnection, ConnectionType, ConnectionConfig } from '../common/RadioConnection';
import { RadioManager, RadioAllConfigs } from '../common/RadioManager';
import { MemoryChannelService, MemoryChannel } from '../common/MemoryChannelService';
import { I18n } from '../common/I18n';

const MODES: string[] = ['LSB', 'USB', 'CW', 'FM', 'AM', 'RTTY', 'DIGI', 'PSK'];
const PRESET_MODELS: string[] = Object.keys(CatService.PRESETS);

interface RadioConnTypeOption {
  type: ConnectionType;
  label: string;
  icon: string;
}

interface RadioQuickFreq {
  label: string;
  freq: string;
}

const CONN_TYPE_OPTIONS: RadioConnTypeOption[] = [
  { type: ConnectionType.BLUETOOTH, label: '蓝牙', icon: '📶' },
  { type: ConnectionType.USB, label: 'USB', icon: '🔌' },
  { type: ConnectionType.WIFI, label: 'WiFi', icon: '📡' }
];

const QUICK_FREQS: RadioQuickFreq[] = [
  { label: '160m', freq: '1.840' },
  { label: '80m', freq: '3.573' },
  { label: '40m', freq: '7.074' },
  { label: '30m', freq: '10.136' },
  { label: '20m', freq: '14.074' },
  { label: '17m', freq: '18.100' },
  { label: '15m', freq: '21.074' },
  { label: '12m', freq: '24.915' },
  { label: '10m', freq: '28.074' },
  { label: '6m', freq: '50.313' },
];

@Component
export struct RadioPage {
  // 电台配置
  @State selectedModel: string = 'IC-7300';
  @State radioBrand: string = CatService.brandLabel(RadioBrand.ICOM);
  @State civAddress: number = 0x94;
  @State baudRate: number = 19200;

  // 连接配置
  @State connType: ConnectionType = ConnectionType.NONE;
  @State btDeviceId: string = '';
  @State wifiHost: string = '';
  @State wifiPort: string = '50001';

  // 状态
  @State connected: boolean = false;
  @State statusMsg: string = '未连接';
  @State freqMHz: string = '14.074';
  @State modeIndex: number = 1; // USB
  @State pttOn: boolean = false;
  @State showConnDetail: boolean = false;

  private mgr: RadioManager = new RadioManager();

  // 记忆频道
  @State channels: MemoryChannel[] = [];
  @State selectedGroup: number = 0;
  @State showChannelEditor: boolean = false;
  @State editName: string = '';
  @State editFreq: string = '';
  @State editModeIdx: number = 1;
  @State editNote: string = '';
  @State editGroupId: number = 0;
  @State editingId: number = 0;
  @State filteredChannels: MemoryChannel[] = [];

  aboutToAppear(): void {
    this.loadConfigs();
    this.loadChannels();
  }

  private async loadConfigs(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const all: RadioAllConfigs = await RadioManager.loadAllConfigs(ctx);
    const radio: RadioConfig = all.radio;
    const conn: ConnectionConfig = all.conn;
    this.selectedModel = radio.model;
    this.civAddress = radio.civAddress;
    this.baudRate = radio.baudRate;
    this.radioBrand = CatService.brandLabel(radio.brand);
    this.connType = conn.type;
    this.btDeviceId = conn.btDeviceId;
    this.wifiHost = conn.wifiHost;
    this.wifiPort = conn.wifiPort.toString();
  }

  private async loadChannels(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.channels = await MemoryChannelService.loadAll(ctx);
    this.updateFiltered();
  }

  private updateFiltered(): void {
    const groups = MemoryChannelService.getGroups(this.channels);
    const g = this.selectedGroup < groups.length ? groups[this.selectedGroup] : '全部';
    this.filteredChannels = MemoryChannelService.getByGroup(this.channels, g);
  }

  /** 切换到记忆频道 */
  private async recallChannel(ch: MemoryChannel): Promise<void> {
    this.freqMHz = ch.freqMHz.toString();
    const modeIdx = MODES.indexOf(ch.mode);
    if (modeIdx >= 0) {
      this.modeIndex = modeIdx;
    }
    if (this.connected) {
      const freqHz = Math.round(ch.freqMHz * 1000000);
      await this.mgr.setFrequency(freqHz);
      const mode = ch.mode as RadioMode;
      await this.mgr.setMode(mode);
      this.getUIContext().getPromptAction().showToast({ message: '已切换到 ' + ch.name });
    } else {
      this.getUIContext().getPromptAction().showToast({ message: '频道已加载（连接电台后可发送）' });
    }
  }

  /** 打开频道编辑器（新建或编辑） */
  private openEditor(ch: MemoryChannel | null): void {
    if (ch !== null) {
      this.editingId = ch.id;
      this.editName = ch.name;
      this.editFreq = ch.freqMHz.toString();
      this.editModeIdx = Math.max(0, MODES.indexOf(ch.mode));
      this.editNote = ch.note;
    } else {
      this.editingId = 0;
      this.editName = '';
      this.editFreq = this.freqMHz;
      this.editModeIdx = this.modeIndex;
      this.editNote = '';
    }
    this.showChannelEditor = true;
  }

  /** 保存频道 */
  private async saveChannel(): Promise<void> {
    const freq = parseFloat(this.editFreq);
    if (isNaN(freq) || freq <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '频率无效' });
      return;
    }
    if (this.editName === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入频道名称' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const groups = MemoryChannelService.getGroups(this.channels);
    const groupName = this.editGroupId < groups.length && this.editGroupId > 0 ? groups[this.editGroupId] : MemoryChannelService.guessGroup(MODES[this.editModeIdx]);
    const ch = MemoryChannelService.makeChannel(this.editName, freq, MODES[this.editModeIdx]);
    ch.note = this.editNote;
    ch.group = groupName;
    if (this.editingId > 0) {
      ch.id = this.editingId;
      this.channels = await MemoryChannelService.update(ctx, ch);
    } else {
      this.channels = await MemoryChannelService.add(ctx, ch);
    }
    this.updateFiltered();
    this.showChannelEditor = false;
    this.getUIContext().getPromptAction().showToast({ message: this.editingId > 0 ? '频道已更新' : '频道已添加' });
  }

  /** 删除频道 */
  private async deleteChannel(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.channels = await MemoryChannelService.remove(ctx, id);
    this.updateFiltered();
    this.getUIContext().getPromptAction().showToast({ message: '频道已删除' });
  }

  /** 选择电台型号时自动更新配置 */
  private onModelSelect(model: string): void {
    this.selectedModel = model;
    const preset = CatService.PRESETS[model];
    if (preset !== undefined) {
      this.civAddress = preset.civAddress;
      this.baudRate = preset.baudRate;
      this.radioBrand = CatService.brandLabel(preset.brand);
      this.mgr.setRadioConfig(preset);
    }
  }

  private async saveConfigs(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const preset = CatService.PRESETS[this.selectedModel];
    const radio: RadioConfig = {
      brand: preset !== undefined ? preset.brand : RadioBrand.ICOM,
      model: this.selectedModel,
      civAddress: this.civAddress,
      baudRate: this.baudRate
    };
    const portNum = parseInt(this.wifiPort, 10);
    const conn: ConnectionConfig = {
      type: this.connType,
      btDeviceId: this.btDeviceId,
      btUuid: '00001101-0000-1000-8000-00805F9B34FB',
      usbPortId: -1,
      wifiHost: this.wifiHost,
      wifiPort: isNaN(portNum) ? 50001 : portNum
    };
    this.mgr.setRadioConfig(radio);
    await RadioManager.saveAllConfigs(ctx, radio, conn);
    this.getUIContext().getPromptAction().showToast({ message: '配置已保存' });
  }

  private async doConnect(): Promise<void> {
    await this.saveConfigs();
    const portNum = parseInt(this.wifiPort, 10);
    const conn: ConnectionConfig = {
      type: this.connType,
      btDeviceId: this.btDeviceId,
      btUuid: '00001101-0000-1000-8000-00805F9B34FB',
      usbPortId: -1,
      wifiHost: this.wifiHost,
      wifiPort: isNaN(portNum) ? 50001 : portNum
    };
    this.statusMsg = '连接中…';
    const ok = await this.mgr.connect(conn);
    this.connected = ok;
    if (ok) {
      // 尝试读取当前频率
      const freq = await this.mgr.readFrequency();
      if (freq > 0) {
        this.freqMHz = (freq / 1000000).toFixed(6);
      }
    }
  }

  private async doDisconnect(): Promise<void> {
    await this.mgr.disconnect();
    this.connected = false;
    this.pttOn = false;
    this.statusMsg = '已断开';
  }

  private async setFreq(): Promise<void> {
    const freqHz = Math.round(parseFloat(this.freqMHz) * 1000000);
    if (isNaN(freqHz) || freqHz <= 0) {
      this.getUIContext().getPromptAction().showToast({ message: '频率无效' });
      return;
    }
    const ok = await this.mgr.setFrequency(freqHz);
    this.getUIContext().getPromptAction().showToast({ message: ok ? `频率已设为 ${this.freqMHz} MHz` : '设置失败' });
  }

  private async setMode(): Promise<void> {
    const mode = MODES[this.modeIndex] as RadioMode;
    const ok = await this.mgr.setMode(mode);
    this.getUIContext().getPromptAction().showToast({ message: ok ? `模式已设为 ${mode}` : '设置失败' });
  }

  private async togglePTT(): Promise<void> {
    if (this.pttOn) {
      await this.mgr.pttOff();
      this.pttOn = false;
    } else {
      await this.mgr.pttOn();
      this.pttOn = true;
    }
  }

  /** 连接方式标签 */
  private connTypeLabel(t: ConnectionType): string {
    const map: Record<string, string> = {
      'bluetooth': '蓝牙',
      'usb': 'USB',
      'wifi': 'WiFi',
      'none': '未选择'
    };
    return map[t] || t;
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // ===== 连接状态 =====
        Row({ space: 10 }) {
          Text(this.connected ? '● 已连接' : '○ 未连接')
            .fontSize(14)
            .fontColor(this.connected ? $r('app.color.success') : $r('app.color.text_secondary'))
            .layoutWeight(1)
          if (this.connected) {
            Button('断开')
              .height(32).fontSize(12)
              .backgroundColor($r('app.color.danger'))
              .onClick(() => { this.doDisconnect(); })
          } else {
            Button('连接')
              .height(32).fontSize(12)
              .backgroundColor($r('app.color.accent'))
              .onClick(() => { this.doConnect(); })
          }
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(10)

        Text(this.statusMsg).fontSize(12).fontColor($r('app.color.text_secondary'))

        // ===== 电台型号选择 =====
        Column({ space: 10 }) {
          Text('电台型号')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Select(PRESET_MODELS.map((m: string): SelectOption => { return { value: m }; }))
            .selected(Math.max(0, PRESET_MODELS.indexOf(this.selectedModel)))
            .value(this.selectedModel)
            .onSelect((idx: number) => {
              this.onModelSelect(PRESET_MODELS[idx]);
            })
            .width('100%')

          Row({ space: 12 }) {
            Text(`品牌: ${this.radioBrand}`).fontSize(12).fontColor($r('app.color.success'))
            Text(`CI-V: 0x${this.civAddress.toString(16).toUpperCase()}`).fontSize(12).fontColor($r('app.color.warning'))
            Text(`波特率: ${this.baudRate}`).fontSize(12).fontColor($r('app.color.purple'))
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 连接方式选择 =====
        Column({ space: 10 }) {
          Text('连接方式')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 8 }) {
            ForEach(CONN_TYPE_OPTIONS, (item: RadioConnTypeOption) => {
              Button(`${item.icon} ${item.label}`)
                .height(36).fontSize(12)
                .backgroundColor(this.connType === item.type ? $r('app.color.accent') : $r('app.color.fill_bg'))
                .borderColor(this.connType === item.type ? $r('app.color.accent') : $r('app.color.border'))
                .borderWidth(1)
                .layoutWeight(1)
                .onClick(() => { this.connType = item.type; })
            }, (item: RadioConnTypeOption) => item.type)
          }
          .width('100%')

          // 蓝牙配置
          if (this.connType === ConnectionType.BLUETOOTH) {
            TextInput({ text: this.btDeviceId, placeholder: '蓝牙设备 MAC 地址（如 11:22:33:44:55:66）' })
              .onChange((v: string) => { this.btDeviceId = v; })
              .width('100%')
            Text('需要先在系统设置中配对蓝牙串口适配器').fontSize(11).fontColor($r('app.color.text_secondary'))
          }

          // WiFi 配置
          if (this.connType === ConnectionType.WIFI) {
            Row({ space: 10 }) {
              TextInput({ text: this.wifiHost, placeholder: '电台 IP 地址' })
                .onChange((v: string) => { this.wifiHost = v; })
                .layoutWeight(1)
              TextInput({ text: this.wifiPort, placeholder: '端口' })
                .type(InputType.Number)
                .onChange((v: string) => { this.wifiPort = v; })
                .width(80)
            }
            .width('100%')
            Text('IC-705 默认端口 50001，确保手机和电台在同一 WiFi 网络').fontSize(11).fontColor($r('app.color.text_secondary'))
          }

          // USB 说明
          if (this.connType === ConnectionType.USB) {
            Text('通过 OTG 线连接电台 USB 口，插入后会自动请求权限').fontSize(11).fontColor($r('app.color.text_secondary'))
            Text('推荐使用 CDC-ACM 类设备（如 IC-7300/IC-705 内置声卡）').fontSize(11).fontColor($r('app.color.text_secondary'))
          }

          Button('保存配置')
            .height(32).fontSize(12)
            .backgroundColor($r('app.color.success_strong'))
            .onClick(() => { this.saveConfigs(); })
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== CAT 控制（连接后可用） =====
        if (this.connected) {
          Column({ space: 10 }) {
            Text('CAT 控制')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

            // 频率控制
            Row({ space: 10 }) {
              TextInput({ text: this.freqMHz, placeholder: '频率 MHz' })
                .type(InputType.NUMBER_DECIMAL)
                .onChange((v: string) => { this.freqMHz = v; })
                .layoutWeight(1)
              Button('设置')
                .height(36).fontSize(12)
                .backgroundColor($r('app.color.accent'))
                .onClick(() => { this.setFreq(); })
            }
            .width('100%')

            // 模式控制
            Row({ space: 10 }) {
              Select(MODES.map((m: string): SelectOption => { return { value: m }; }))
                .selected(this.modeIndex)
                .value(MODES[this.modeIndex])
                .onSelect((idx: number) => { this.modeIndex = idx; })
                .layoutWeight(1)
              Button('设置')
                .height(36).fontSize(12)
                .backgroundColor($r('app.color.accent'))
                .onClick(() => { this.setMode(); })
            }
            .width('100%')

            // PTT 控制
            Button(this.pttOn ? '🔴 PTT ON — 点击停止发射' : 'PTT 发射')
              .width('100%')
              .height(48)
              .fontSize(16)
              .backgroundColor(this.pttOn ? $r('app.color.danger') : $r('app.color.success_strong'))
              .onClick(() => { this.togglePTT(); })
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 快速频率按钮 =====
        if (this.connected) {
          Column({ space: 8 }) {
            Text('常用 FT8 频率')
              .fontSize(13).fontColor($r('app.color.text_secondary'))
            Row({ space: 6 }) {
              ForEach(QUICK_FREQS, (item: RadioQuickFreq) => {
                Button(item.label)
                  .height(28).fontSize(11)
                  .backgroundColor(this.freqMHz === item.freq ? $r('app.color.accent') : $r('app.color.fill_bg'))
                  .onClick(() => {
                    this.freqMHz = item.freq;
                    this.setFreq();
                  })
              }, (item: RadioQuickFreq) => item.label)
            }
            .width('100%')
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 记忆频道 =====
        Column({ space: 10 }) {
          Row() {
            Text('记忆频道')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text(this.channels.length.toString() + ' 个')
              .fontSize(12).fontColor($r('app.color.text_secondary'))
              .margin({ left: 8 })
            Blank()
            Button('+ 新建')
              .height(28).fontSize(11)
              .backgroundColor($r('app.color.success_strong'))
              .onClick(() => { this.openEditor(null); })
          }
          .width('100%')

          // 分组选择
          Scroll() {
            Row({ space: 6 }) {
              ForEach(MemoryChannelService.getGroups(this.channels), (g: string, idx: number) => {
                Text(g)
                  .fontSize(12)
                  .fontColor(this.selectedGroup === idx ? '#ffffff' : $r('app.color.text_secondary'))
                  .backgroundColor(this.selectedGroup === idx ? $r('app.color.accent') : $r('app.color.fill_bg'))
                  .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                  .borderRadius(12)
                  .onClick(() => {
                    this.selectedGroup = idx;
                    this.updateFiltered();
                  })
              }, (g: string) => g)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .height(30)

          // 频道列表
          if (this.filteredChannels.length > 0) {
            Column({ space: 4 }) {
              ForEach(this.filteredChannels, (ch: MemoryChannel) => {
                Row({ space: 8 }) {
                  Column() {
                    Text(ch.name)
                      .fontSize(13).fontColor($r('app.color.text_primary'))
                    Text(MemoryChannelService.formatFreq(ch.freqMHz) + '  ' + ch.mode + (ch.band !== '---' ? '  ' + ch.band : ''))
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                      .fontFamily('monospace')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (ch.note !== '') {
                    Text(ch.note)
                      .fontSize(10).fontColor($r('app.color.text_tertiary'))
                      .maxLines(1)
                  }

                  Button('切换')
                    .height(24).fontSize(10)
                    .backgroundColor($r('app.color.accent'))
                    .onClick(() => { this.recallChannel(ch); })

                  Button('编辑')
                    .height(24).fontSize(10)
                    .backgroundColor($r('app.color.border'))
                    .onClick(() => { this.openEditor(ch); })

                  Button('删除')
                    .height(24).fontSize(10)
                    .backgroundColor($r('app.color.danger'))
                    .onClick(() => { this.deleteChannel(ch.id); })
                }
                .width('100%')
                .padding(8)
                .backgroundColor($r('app.color.page_bg'))
                .borderRadius(6)
              }, (ch: MemoryChannel) => ch.id.toString())
            }
          } else {
            Text('暂无频道，点击「新建」添加')
              .fontSize(12).fontColor($r('app.color.text_tertiary'))
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 频道编辑器（模态） =====
        if (this.showChannelEditor) {
          Column({ space: 10 }) {
            Text(this.editingId > 0 ? '编辑频道' : '新建频道')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

            TextInput({ text: this.editName, placeholder: '频道名称（如 20m FT8）' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onChange((v: string) => { this.editName = v; })

            Row({ space: 8 }) {
              TextInput({ text: this.editFreq, placeholder: '频率 MHz' })
                .type(InputType.NUMBER_DECIMAL)
                .fontSize(13)
                .backgroundColor($r('app.color.fill_bg'))
                .fontColor($r('app.color.text_primary'))
                .layoutWeight(1)
                .onChange((v: string) => { this.editFreq = v; })
              Select(MODES.map((m: string): SelectOption => { return { value: m }; }))
                .selected(this.editModeIdx)
                .value(MODES[this.editModeIdx])
                .onSelect((idx: number) => { this.editModeIdx = idx; })
                .width(90)
            }
            .width('100%')

            TextInput({ text: this.editNote, placeholder: '备注（可选）' })
              .fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onChange((v: string) => { this.editNote = v; })

            Row({ space: 10 }) {
              Button('取消')
                .height(36).fontSize(13)
                .backgroundColor($r('app.color.border'))
                .layoutWeight(1)
                .onClick(() => { this.showChannelEditor = false; })
              Button('保存')
                .height(36).fontSize(13)
                .backgroundColor($r('app.color.success_strong'))
                .layoutWeight(1)
                .onClick(() => { this.saveChannel(); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
        }

        Text('⚠ 发射功能仅供持照业余无线电操作员使用，请遵守当地无线电法规')
          .fontSize(11).fontColor($r('app.color.warning'))
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }
}


@Builder
export function RadioBuilder() {
  NavDestination() {
    RadioPage()
  }
  .title(I18n.t('title.radio'))
}
