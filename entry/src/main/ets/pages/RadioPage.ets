/**
 * 电台控制页 — ICOM WLAN（RS-BA1）专用
 * 通过网络连接 IC-705 / IC-9700 / IC-7610 / IC-905 等机型，
 * 提供频率 / 模式 / PTT / 数据模式控制与常用 FT8 频率、记忆频道。
 */
import { common } from '@kit.AbilityKit';
import { CatService, RadioMode, RadioConfig } from '../common/CatService';
import { IcomWlanConfig } from '../common/IcomWlanService';
import { RadioManager } from '../common/RadioManager';
import { MemoryChannelService, MemoryChannel } from '../common/MemoryChannelService';
import { I18n } from '../common/I18n';

const MODELS: string[] = CatService.modelNames();
const MODES: RadioMode[] = [
  RadioMode.LSB, RadioMode.USB, RadioMode.AM, RadioMode.CW, RadioMode.RTTY,
  RadioMode.FM, RadioMode.WFM, RadioMode.CW_R, RadioMode.RTTY_R, RadioMode.DV
];

interface RadioQuickFreq {
  label: string;
  freq: string;
}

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
  @State modelName: string = 'IC-705';
  @State civAddress: number = 0xA4;
  @State host: string = '';
  @State username: string = '';
  @State password: string = '';
  @State controlPort: string = '50001';
  @State serialPort: string = '50002';
  @State audioPort: string = '50003';
  @State showAdvanced: boolean = false;

  @State connected: boolean = false;
  @State connecting: boolean = false;
  @State statusMsg: string = '未连接';
  @State freqMHz: string = '14.074';
  @State modeIndex: number = 1;
  @State pttOn: boolean = false;
  @State dataMode: boolean = false;
  @State sMeter: number = 0;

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
  /** CAT 为实验功能，需在设置中开启 */
  @StorageProp('exp_cat_enabled') @Watch('onExpCatChanged') expCat: boolean = false;

  private mgr: RadioManager = new RadioManager();
  private uiTimer: number = -1;

  aboutToAppear(): void {
    this.loadConfigs();
    this.loadChannels();
  }

  aboutToDisappear(): void {
    if (this.uiTimer >= 0) {
      clearInterval(this.uiTimer);
      this.uiTimer = -1;
    }
  }

  /** 关闭实验开关时断开电台 */
  private onExpCatChanged(): void {
    if (!this.expCat && this.connected) {
      this.doDisconnect();
    }
  }

  private startUiTimer(): void {
    if (this.uiTimer >= 0) {
      return;
    }
    this.uiTimer = setInterval(() => {
      if (!this.connected) {
        return;
      }
      const st = this.mgr.getState();
      this.sMeter = st.sMeter;
      if (st.ptt !== this.pttOn) {
        this.pttOn = st.ptt;
      }
    }, 2000);
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg });
  }

  private async loadConfigs(): Promise<void> {
    const conn: IcomWlanConfig = await RadioManager.loadConfig(this.context());
    this.modelName = conn.model !== '' ? conn.model : 'IC-705';
    this.civAddress = conn.civAddress > 0 ? conn.civAddress : 0xA4;
    this.host = conn.host;
    this.username = conn.username;
    this.password = conn.password;
    this.controlPort = conn.controlPort.toString();
    this.serialPort = conn.serialPort.toString();
    this.audioPort = conn.audioPort.toString();
    this.mgr.setRadioConfig({ model: this.modelName, civAddress: this.civAddress });
  }

  private async loadChannels(): Promise<void> {
    this.channels = await MemoryChannelService.loadAll(this.context());
    this.updateFiltered();
  }

  private updateFiltered(): void {
    const groups = MemoryChannelService.getGroups(this.channels);
    const g = this.selectedGroup < groups.length ? groups[this.selectedGroup] : '全部';
    this.filteredChannels = MemoryChannelService.getByGroup(this.channels, g);
  }

  private onModelSelect(model: string): void {
    this.modelName = model;
    const preset = CatService.preset(model);
    this.civAddress = preset.civAddress;
    this.mgr.setRadioConfig(preset);
  }

  private buildConfig(): IcomWlanConfig {
    const ctrl = parseInt(this.controlPort, 10);
    const ser = parseInt(this.serialPort, 10);
    const aud = parseInt(this.audioPort, 10);
    return {
      host: this.host.trim(),
      username: this.username.trim(),
      password: this.password,
      model: this.modelName,
      civAddress: this.civAddress,
      controlPort: isNaN(ctrl) ? 50001 : ctrl,
      serialPort: isNaN(ser) ? 50002 : ser,
      audioPort: isNaN(aud) ? 50003 : aud
    };
  }

  private async saveConfigs(): Promise<void> {
    const cfg = this.buildConfig();
    const radio: RadioConfig = { model: cfg.model, civAddress: cfg.civAddress };
    this.mgr.setRadioConfig(radio);
    await RadioManager.saveConfig(this.context(), cfg);
    this.toast('配置已保存');
  }

  private async doConnect(): Promise<void> {
    if (this.host.trim() === '') {
      this.toast('请输入电台 IP 地址');
      return;
    }
    if (this.username.trim() === '') {
      this.toast('请输入 Network User ID');
      return;
    }
    this.connecting = true;
    this.statusMsg = '连接中…';
    await this.saveConfigs();
    const ok = await this.mgr.connect(this.buildConfig());
    this.connected = ok;
    this.connecting = false;
    if (ok) {
      this.statusMsg = '已连接';
      this.syncFromRadio();
      this.startUiTimer();
    } else {
      this.statusMsg = '连接失败';
    }
  }

  private async doDisconnect(): Promise<void> {
    await this.mgr.disconnect();
    this.connected = false;
    this.pttOn = false;
    this.statusMsg = '已断开';
  }

  private syncFromRadio(): void {
    const st = this.mgr.getState();
    if (st.frequency > 0) {
      this.freqMHz = (st.frequency / 1000000).toFixed(6);
    }
    const idx = MODES.indexOf(st.mode);
    if (idx >= 0) {
      this.modeIndex = idx;
    }
    this.sMeter = st.sMeter;
  }

  private async refreshState(): Promise<void> {
    if (!this.connected) {
      return;
    }
    await this.mgr.readFrequency();
    await this.mgr.readMode();
    await this.mgr.readSMeter();
    this.syncFromRadio();
    this.toast('已刷新电台状态');
  }

  private async applyFreq(freqMHz: number): Promise<void> {
    const freqHz = Math.round(freqMHz * 1000000);
    if (freqHz <= 0) {
      this.toast('频率无效');
      return;
    }
    const ok = await this.mgr.setFrequency(freqHz);
    if (ok) {
      this.freqMHz = freqMHz.toFixed(6);
      this.toast(`已设频率 ${freqMHz.toFixed(3)} MHz`);
    } else {
      this.toast('设置失败，请检查连接');
    }
  }

  private async applyManualFreq(): Promise<void> {
    const v = parseFloat(this.freqMHz);
    if (isNaN(v)) {
      this.toast('频率无效');
      return;
    }
    await this.applyFreq(v);
  }

  private async applyMode(): Promise<void> {
    const mode = MODES[this.modeIndex];
    const ok = await this.mgr.setMode(mode);
    this.toast(ok ? `模式已设为 ${mode}` : '设置失败');
  }

  private async togglePtt(): Promise<void> {
    if (this.pttOn) {
      await this.mgr.pttOff();
      this.pttOn = false;
    } else {
      const ok = await this.mgr.pttOn();
      this.pttOn = ok;
    }
  }

  private async toggleDataMode(): Promise<void> {
    const next = !this.dataMode;
    const ok = await this.mgr.setDataMode(next);
    if (ok) {
      this.dataMode = next;
      this.toast(next ? '数据模式已开启' : '数据模式已关闭');
    } else {
      this.toast('设置失败');
    }
  }

  // ==================== 记忆频道 ====================

  private async recallChannel(ch: MemoryChannel): Promise<void> {
    this.freqMHz = ch.freqMHz.toString();
    const modeIdx = MODES.indexOf(ch.mode as RadioMode);
    if (modeIdx >= 0) {
      this.modeIndex = modeIdx;
    }
    if (this.connected) {
      await this.mgr.setFrequency(Math.round(ch.freqMHz * 1000000));
      if (modeIdx >= 0) {
        await this.mgr.setMode(MODES[modeIdx]);
      }
      this.toast('已切换到 ' + ch.name);
    } else {
      this.toast('频道已加载（连接电台后可发送）');
    }
  }

  private openEditor(ch: MemoryChannel | null): void {
    if (ch !== null) {
      this.editingId = ch.id;
      this.editName = ch.name;
      this.editFreq = ch.freqMHz.toString();
      this.editModeIdx = Math.max(0, MODES.indexOf(ch.mode as RadioMode));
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

  private async saveChannel(): Promise<void> {
    const freq = parseFloat(this.editFreq);
    if (isNaN(freq) || freq <= 0) {
      this.toast('频率无效');
      return;
    }
    if (this.editName === '') {
      this.toast('请输入频道名称');
      return;
    }
    const groups = MemoryChannelService.getGroups(this.channels);
    const groupName = this.editGroupId < groups.length && this.editGroupId > 0 ?
      groups[this.editGroupId] : MemoryChannelService.guessGroup(MODES[this.editModeIdx].toString());
    const ch = MemoryChannelService.makeChannel(this.editName, freq, MODES[this.editModeIdx].toString());
    ch.note = this.editNote;
    ch.group = groupName;
    if (this.editingId > 0) {
      ch.id = this.editingId;
      this.channels = await MemoryChannelService.update(this.context(), ch);
    } else {
      this.channels = await MemoryChannelService.add(this.context(), ch);
    }
    this.updateFiltered();
    this.showChannelEditor = false;
    this.toast(this.editingId > 0 ? '频道已更新' : '频道已添加');
  }

  private async deleteChannel(id: number): Promise<void> {
    this.channels = await MemoryChannelService.remove(this.context(), id);
    this.updateFiltered();
    this.toast('频道已删除');
  }

  private statusColor(): ResourceColor {
    return this.connected ? $r('app.color.success') : $r('app.color.text_tertiary');
  }

  private sMeterText(): string {
    if (this.sMeter <= 9) {
      return 'S' + this.sMeter.toString();
    }
    return 'S9+' + ((this.sMeter - 9) * 10).toString();
  }

  // ==================== UI ====================

  build() {
    Stack() {
      if (this.expCat) {
        Scroll() {
          Column({ space: 12 }) {
        // ===== 顶部状态卡 =====
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text(this.connected ? '●' : '○')
              .fontSize(14)
              .fontColor(this.statusColor())
            Column({ space: 2 }) {
              Text(this.modelName)
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
              Text(this.host !== '' ? this.host : '未配置网络地址')
                .fontSize(11)
                .fontColor($r('app.color.text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            if (this.connecting) {
              LoadingProgress().width(28).height(28).color($r('app.color.accent'))
            } else if (this.connected) {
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

          Text(this.statusMsg)
            .fontSize(11)
            .fontColor($r('app.color.text_secondary'))
            .width('100%')

          // 频率大屏
          Row({ space: 8 }) {
            Column({ space: 2 }) {
              Text(this.freqMHz)
                .fontSize(34)
                .fontWeight(FontWeight.Bold)
                .fontFamily('monospace')
                .fontColor(this.connected ? $r('app.color.text_primary') : $r('app.color.text_disabled'))
              Text('MHz  ·  ' + MODES[this.modeIndex] + (this.dataMode ? '  ·  DATA' : ''))
                .fontSize(11)
                .fontColor($r('app.color.text_secondary'))
                .fontFamily('monospace')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Column({ space: 4 }) {
              Text(this.sMeterText())
                .fontSize(12)
                .fontColor($r('app.color.success'))
                .fontFamily('monospace')
              Stack({ alignContent: Alignment.Start }) {
                Column().width('100%').height(6)
                  .backgroundColor($r('app.color.fill_bg')).borderRadius(3)
                Column().width(((this.sMeter / 18) * 100).toFixed(0) + '%').height(6)
                  .backgroundColor(this.sMeter > 13 ? $r('app.color.danger') : $r('app.color.success'))
                  .borderRadius(3)
              }
              .width(72).height(6)
            }
            .alignItems(HorizontalAlign.End)
          }
          .width('100%')
          .padding({ top: 4 })
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))

        // ===== WLAN 配置 =====
        Column({ space: 10 }) {
          Row() {
            Text('ICOM WLAN')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Blank()
            Button(this.showAdvanced ? '收起' : '高级')
              .height(26).fontSize(11)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_secondary'))
              .onClick(() => { this.showAdvanced = !this.showAdvanced; })
          }
          .width('100%')

          Select(MODELS.map((m: string): SelectOption => { return { value: m }; }))
            .selected(Math.max(0, MODELS.indexOf(this.modelName)))
            .value(this.modelName)
            .onSelect((idx: number) => { this.onModelSelect(MODELS[idx]); })
            .width('100%')

          TextInput({ text: this.host, placeholder: '电台 IP 地址（如 192.168.1.50）' })
            .type(InputType.Normal)
            .onChange((v: string) => { this.host = v; })
            .width('100%')
          TextInput({ text: this.username, placeholder: 'Network User ID' })
            .onChange((v: string) => { this.username = v; })
            .width('100%')
          TextInput({ text: this.password, placeholder: 'Network Password' })
            .type(InputType.Password)
            .onChange((v: string) => { this.password = v; })
            .width('100%')

          if (this.showAdvanced) {
            Row({ space: 8 }) {
              TextInput({ text: this.controlPort, placeholder: '控制端口' })
                .type(InputType.Number)
                .onChange((v: string) => { this.controlPort = v; })
                .layoutWeight(1)
              TextInput({ text: this.serialPort, placeholder: 'CI-V 端口' })
                .type(InputType.Number)
                .onChange((v: string) => { this.serialPort = v; })
                .layoutWeight(1)
              TextInput({ text: this.audioPort, placeholder: '音频端口' })
                .type(InputType.Number)
                .onChange((v: string) => { this.audioPort = v; })
                .layoutWeight(1)
            }
            .width('100%')
            Text(`CI-V 地址: 0x${this.civAddress.toString(16).toUpperCase()}`)
              .fontSize(11).fontColor($r('app.color.warning'))
          }

          Row({ space: 8 }) {
            Button('保存配置')
              .height(34).fontSize(12)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_primary'))
              .onClick(() => { this.saveConfigs(); })
            Button(this.connected ? '重新连接' : '连接电台')
              .height(34).fontSize(12).layoutWeight(1)
              .backgroundColor($r('app.color.accent'))
              .onClick(() => { this.doConnect(); })
          }
          .width('100%')

          Text('请在电台 MENU → WLAN 中开启网络控制，并设置 Network User ID / Password')
            .fontSize(10).fontColor($r('app.color.text_tertiary'))
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== CAT 控制 =====
        Column({ space: 12 }) {
          Row() {
            Text('CAT 控制')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Blank()
            Button('刷新')
              .height(26).fontSize(11)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_secondary'))
              .onClick(() => { this.refreshState(); })
          }
          .width('100%')

          // 频率输入
          Row({ space: 8 }) {
            TextInput({ text: this.freqMHz, placeholder: '频率 MHz' })
              .type(InputType.NUMBER_DECIMAL)
              .fontFamily('monospace')
              .onChange((v: string) => { this.freqMHz = v; })
              .layoutWeight(1)
            Button('设置')
              .height(40).fontSize(12)
              .backgroundColor($r('app.color.accent'))
              .enabled(this.connected)
              .onClick(() => { this.applyManualFreq(); })
          }
          .width('100%')

          // 波段快捷
          Column({ space: 6 }) {
            Text('常用 FT8 频率')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
            Scroll() {
              Row({ space: 6 }) {
                ForEach(QUICK_FREQS, (item: RadioQuickFreq) => {
                Text(item.label)
                  .fontSize(11)
                  .fontColor(this.freqMHz === item.freq ? '#ffffff' : $r('app.color.text_secondary'))
                  .backgroundColor(this.freqMHz === item.freq ? $r('app.color.accent') : $r('app.color.fill_bg'))
                  .padding({ left: 10, right: 10, top: 5, bottom: 5 })
                  .borderRadius(10)
                  .onClick(() => {
                    if (this.connected) {
                      this.applyFreq(parseFloat(item.freq));
                    } else {
                      this.freqMHz = item.freq;
                    }
                  })
                }, (item: RadioQuickFreq) => item.label)
              }
              .width('100%')
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .edgeEffect(EdgeEffect.Spring)
            .width('100%')
            .height(32)
          }

          // 模式
          Row({ space: 8 }) {
            Select(MODES.map((m: RadioMode): SelectOption => { return { value: m.toString() }; }))
              .selected(this.modeIndex)
              .value(MODES[this.modeIndex].toString())
              .onSelect((idx: number) => { this.modeIndex = idx; })
              .layoutWeight(1)
            Button('应用')
              .height(40).fontSize(12)
              .backgroundColor($r('app.color.accent'))
              .enabled(this.connected)
              .onClick(() => { this.applyMode(); })
            Row({ space: 4 }) {
              Toggle({ type: ToggleType.Switch, isOn: this.dataMode })
                .onChange(() => { this.toggleDataMode(); })
              Text('DATA').fontSize(11).fontColor($r('app.color.text_secondary'))
            }
          }
          .width('100%')

          // PTT
          Button(this.pttOn ? '● 正在发射 — 点击停止' : 'PTT 发射')
            .width('100%')
            .height(54)
            .fontSize(16)
            .fontWeight(FontWeight.Bold)
            .backgroundColor(this.pttOn ? $r('app.color.danger') : $r('app.color.success_strong'))
            .enabled(this.connected)
            .onClick(() => { this.togglePtt(); })
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 记忆频道 =====
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('记忆频道')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
            Text(this.channels.length.toString() + ' 个')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
            Blank()
            Button('+ 新建')
              .height(26).fontSize(11)
              .backgroundColor($r('app.color.success_strong'))
              .onClick(() => { this.openEditor(null); })
          }
          .width('100%')

          Scroll() {
            Row({ space: 6 }) {
              ForEach(MemoryChannelService.getGroups(this.channels), (g: string, idx: number) => {
                Text(g)
                  .fontSize(11)
                  .fontColor(this.selectedGroup === idx ? '#ffffff' : $r('app.color.text_secondary'))
                  .backgroundColor(this.selectedGroup === idx ? $r('app.color.accent') : $r('app.color.fill_bg'))
                  .padding({ top: 4, bottom: 4, left: 10, right: 10 })
                  .borderRadius(10)
                  .onClick(() => {
                    this.selectedGroup = idx;
                    this.updateFiltered();
                  })
              }, (g: string) => g)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .width('100%')
          .height(28)

          if (this.filteredChannels.length > 0) {
            Column({ space: 6 }) {
              ForEach(this.filteredChannels, (ch: MemoryChannel) => {
                Row({ space: 8 }) {
                  Column({ space: 1 }) {
                    Text(ch.name)
                      .fontSize(13).fontColor($r('app.color.text_primary'))
                    Text(MemoryChannelService.formatFreq(ch.freqMHz) + '  ' + ch.mode +
                      (ch.band !== '---' ? '  ' + ch.band : ''))
                      .fontSize(10).fontColor($r('app.color.text_secondary'))
                      .fontFamily('monospace')
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)
                  Button('切换')
                    .height(24).fontSize(10)
                    .backgroundColor($r('app.color.accent'))
                    .onClick(() => { this.recallChannel(ch); })
                  Button('删除')
                    .height(24).fontSize(10)
                    .backgroundColor($r('app.color.danger'))
                    .onClick(() => { this.deleteChannel(ch.id); })
                }
                .width('100%')
                .padding(8)
                .backgroundColor($r('app.color.page_bg'))
                .borderRadius(8)
                .onClick(() => { this.openEditor(ch); })
              }, (ch: MemoryChannel) => ch.id.toString())
            }
          } else {
            Text('暂无频道，点击「新建」添加')
              .fontSize(11).fontColor($r('app.color.text_tertiary'))
          }

          if (this.showChannelEditor) {
            Column({ space: 8 }) {
              Text(this.editingId > 0 ? '编辑频道' : '新建频道')
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              TextInput({ text: this.editName, placeholder: '频道名称（如 20m FT8）' })
                .fontSize(12)
                .onChange((v: string) => { this.editName = v; })
              Row({ space: 8 }) {
                TextInput({ text: this.editFreq, placeholder: '频率 MHz' })
                  .type(InputType.NUMBER_DECIMAL)
                  .fontSize(12).layoutWeight(1)
                  .onChange((v: string) => { this.editFreq = v; })
                Select(MODES.map((m: RadioMode): SelectOption => { return { value: m.toString() }; }))
                  .selected(this.editModeIdx)
                  .value(MODES[this.editModeIdx].toString())
                  .onSelect((idx: number) => { this.editModeIdx = idx; })
                  .width(100)
              }
              .width('100%')
              TextInput({ text: this.editNote, placeholder: '备注（可选）' })
                .fontSize(12)
                .onChange((v: string) => { this.editNote = v; })
              Row({ space: 8 }) {
                Button('取消')
                  .height(34).fontSize(12).layoutWeight(1)
                  .backgroundColor($r('app.color.fill_bg'))
                  .fontColor($r('app.color.text_primary'))
                  .onClick(() => { this.showChannelEditor = false; })
                Button('保存')
                  .height(34).fontSize(12).layoutWeight(1)
                  .backgroundColor($r('app.color.success_strong'))
                  .onClick(() => { this.saveChannel(); })
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor($r('app.color.fill_bg'))
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(16)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        Text('⚠ 发射功能仅供持照业余无线电操作员使用，请遵守当地无线电法规')
          .fontSize(11)
          .fontColor($r('app.color.warning'))
          }
          .padding(16)
        }
        .width('100%')
        .height('100%')
      } else {
        Column({ space: 12 }) {
          Text('🧪')
            .fontSize(40)
          Text(I18n.t('cat.exp_disabled_title'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text(I18n.t('cat.exp_disabled_hint'))
            .fontSize(12).fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
        }
        .width('100%')
        .height('100%')
        .padding(24)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
  }
}

@Builder
export function RadioBuilder() {
  NavDestination() {
    RadioPage()
  }
  .title(I18n.t('title.radio'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
