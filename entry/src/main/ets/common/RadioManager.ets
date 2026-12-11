/**
 * RadioManager — ICOM WLAN 电台控制协调器
 * 组合 CatService（CI-V 编解码）与 IcomWlanService（RS-BA1 传输），提供：
 *   setFrequency / setMode / pttOn / pttOff / readFrequency / getState / autoPoll
 */
import { CatService, RadioConfig, RadioMode, RadioState, CatCommand } from './CatService';
import { IcomWlanService, IcomWlanConfig } from './IcomWlanService';
import { common } from '@kit.AbilityKit';

export class RadioManager {
  private cat: CatService = CatService.getInstance();
  private wlan: IcomWlanService = IcomWlanService.getInstance();
  private state: RadioState = {
    frequency: 14074000,
    mode: RadioMode.USB,
    ptt: false,
    power: 100,
    sMeter: 0,
    swr: 1,
    connected: false
  };
  private pollTimer: number = -1;

  setRadioConfig(config: RadioConfig): void {
    this.cat.setConfig(config);
  }

  getRadioConfig(): RadioConfig {
    return this.cat.getConfig();
  }

  /** 连接电台 */
  async connect(cfg: IcomWlanConfig): Promise<boolean> {
    this.cat.setConfig({ model: cfg.model, civAddress: cfg.civAddress });
    this.wlan.onStatus((connected: boolean, message: string) => {
      this.state.connected = connected;
    });
    const ok = await this.wlan.connect(cfg);
    this.state.connected = ok;
    if (ok) {
      this.startPolling();
      const freq = await this.readFrequency();
      if (freq > 0) {
        this.state.frequency = freq;
      }
      await this.readMode();
    }
    return ok;
  }

  async disconnect(): Promise<void> {
    this.stopPolling();
    await this.wlan.disconnect();
    this.state.connected = false;
  }

  /** 设置频率 */
  async setFrequency(freqHz: number): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    const cmd = this.cat.encodeSetFrequency(freqHz);
    const ok = await this.wlan.sendCiv(cmd.data);
    if (ok) {
      this.state.frequency = freqHz;
    }
    return ok;
  }

  /** 设置模式 */
  async setMode(mode: RadioMode): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    const cmd = this.cat.encodeSetMode(mode);
    const ok = await this.wlan.sendCiv(cmd.data);
    if (ok) {
      this.state.mode = mode;
    }
    return ok;
  }

  /** 开关数据模式（FT8 建议开启） */
  async setDataMode(enable: boolean): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    const cmd = this.cat.encodeSetDataMode(enable);
    return await this.wlan.sendCiv(cmd.data);
  }

  /** PTT 开 */
  async pttOn(): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    const cmd = this.cat.encodePttOn();
    await this.wlan.sendCiv(cmd.data);
    this.state.ptt = true;
    return true;
  }

  /** PTT 关 */
  async pttOff(): Promise<boolean> {
    if (!this.state.connected) {
      return false;
    }
    const cmd = this.cat.encodePttOff();
    await this.wlan.sendCiv(cmd.data);
    this.state.ptt = false;
    return true;
  }

  /** 读取电台频率 */
  async readFrequency(): Promise<number> {
    if (!this.state.connected) {
      return this.state.frequency;
    }
    const cmd = this.cat.encodeGetFrequency();
    const reply = await this.wlan.transceive(cmd.data, 0x25, cmd.replyTimeout);
    if (reply !== null) {
      const freq = this.cat.parseFrequency(reply);
      if (freq > 0) {
        this.state.frequency = freq;
        return freq;
      }
    }
    return this.state.frequency;
  }

  /** 读取模式 */
  async readMode(): Promise<RadioMode> {
    if (!this.state.connected) {
      return this.state.mode;
    }
    const cmd = this.cat.encodeGetMode();
    const reply = await this.wlan.transceive(cmd.data, 0x26, cmd.replyTimeout);
    if (reply !== null) {
      this.state.mode = this.cat.parseMode(reply);
    }
    return this.state.mode;
  }

  /** 读取 PTT 状态 */
  async readPtt(): Promise<boolean> {
    if (!this.state.connected) {
      return this.state.ptt;
    }
    const cmd = this.cat.encodeGetPtt();
    const reply = await this.wlan.transceive(cmd.data, 0x1C, cmd.replyTimeout);
    if (reply !== null) {
      this.state.ptt = this.cat.parsePtt(reply);
    }
    return this.state.ptt;
  }

  /** 读取 S 表 */
  async readSMeter(): Promise<number> {
    if (!this.state.connected) {
      return 0;
    }
    const cmd: CatCommand = this.cat.encodeGetSMeter();
    const reply = await this.wlan.transceive(cmd.data, 0x15, cmd.replyTimeout);
    if (reply !== null) {
      this.state.sMeter = this.cat.parseSMeter(reply);
    }
    return this.state.sMeter;
  }

  /** 读取功率 */
  async readPower(): Promise<number> {
    if (!this.state.connected) {
      return 0;
    }
    const cmd: CatCommand = this.cat.encodeGetPower();
    const reply = await this.wlan.transceive(cmd.data, 0x14, cmd.replyTimeout);
    if (reply !== null) {
      this.state.power = this.cat.parsePower(reply);
    }
    return this.state.power;
  }

  getState(): RadioState {
    return this.state;
  }

  isConnected(): boolean {
    return this.wlan.isConnected();
  }

  /** 订阅 WLAN 音频（12kHz 单声道） */
  onAudio(cb: (pcm: Int16Array) => void): void {
    this.wlan.onAudio(cb);
  }

  /** 开始轮询频率 / 信号强度 */
  private startPolling(): void {
    this.stopPolling();
    this.pollTimer = setInterval(() => {
      if (this.state.connected && !this.state.ptt) {
        this.readFrequency();
        this.readSMeter();
      }
    }, 3000);
  }

  private stopPolling(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  // ==================== 配置持久化 ====================

  static async loadConfig(ctx: common.UIAbilityContext): Promise<IcomWlanConfig> {
    return await IcomWlanService.loadConfig(ctx);
  }

  static async saveConfig(ctx: common.UIAbilityContext, cfg: IcomWlanConfig): Promise<void> {
    await IcomWlanService.saveConfig(ctx, cfg);
  }
}
