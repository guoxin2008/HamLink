/**
 * RadioManager — 电台控制协调器
 * 管理 CatService + RadioConnection，提供高级 API：
 *   setFrequency / setMode / pttOn / pttOff / getState / autoPoll
 *
 * FT8 自动通联流程：
 *   到达时隙 → pttOn() → 延迟 → 播放 FT8 音频 → pttOff() → 自动记录 QSO
 */
import { CatService, RadioConfig, RadioBrand, RadioMode, RadioState } from './CatService';
import { RadioConnection, ConnectionType, ConnectionConfig } from './RadioConnection';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

/** 电台与连接配置组合 */
export interface RadioAllConfigs {
  radio: RadioConfig;
  conn: ConnectionConfig;
}

export class RadioManager {
  private cat: CatService = CatService.getInstance();
  private conn: RadioConnection = RadioConnection.getInstance();
  private state: RadioState = {
    frequency: 14074000,
    mode: RadioMode.USB,
    ptt: false,
    power: 0,
    connected: false
  };
  private pollTimer: number = -1;

  /** 初始化电台配置 */
  setRadioConfig(config: RadioConfig): void {
    this.cat.setConfig(config);
  }

  /** 获取当前电台配置 */
  getRadioConfig(): RadioConfig {
    return this.cat.getConfig();
  }

  /** 连接电台 */
  async connect(connCfg: ConnectionConfig): Promise<boolean> {
    this.conn.onData((data: Uint8Array) => {
      // 数据由 sendCommand 内部处理，这里仅做日志
    });
    this.conn.onStatus((connected: boolean, message: string) => {
      this.state.connected = connected;
    });
    const ok = await this.conn.connect(connCfg);
    if (ok) {
      // 启动自动轮询
      this.startPolling();
    }
    return ok;
  }

  /** 断开 */
  async disconnect(): Promise<void> {
    this.stopPolling();
    await this.conn.disconnect();
    this.state.connected = false;
  }

  /** 设置频率 */
  async setFrequency(freqHz: number): Promise<boolean> {
    const cmd = this.cat.encodeSetFrequency(freqHz);
    const reply = await this.conn.sendCommand(cmd);
    if (reply !== null) {
      this.state.frequency = freqHz;
      return true;
    }
    return false;
  }

  /** 设置模式 */
  async setMode(mode: RadioMode): Promise<boolean> {
    const cmd = this.cat.encodeSetMode(mode);
    const reply = await this.conn.sendCommand(cmd);
    if (reply !== null) {
      this.state.mode = mode;
      return true;
    }
    return false;
  }

  /** PTT 开 */
  async pttOn(): Promise<boolean> {
    const cmd = this.cat.encodePttOn();
    await this.conn.sendCommand(cmd);
    this.state.ptt = true;
    return true;
  }

  /** PTT 关 */
  async pttOff(): Promise<boolean> {
    const cmd = this.cat.encodePttOff();
    await this.conn.sendCommand(cmd);
    this.state.ptt = false;
    return true;
  }

  /** 读取电台频率 */
  async readFrequency(): Promise<number> {
    const cmd = this.cat.encodeGetFrequency();
    const reply = await this.conn.sendCommand(cmd);
    if (reply !== null) {
      const freq = this.cat.parseFrequency(reply);
      if (freq > 0) {
        this.state.frequency = freq;
      }
      return freq;
    }
    return this.state.frequency;
  }

  /** 获取当前状态 */
  getState(): RadioState {
    return this.state;
  }

  /** 是否已连接 */
  isConnected(): boolean {
    return this.conn.isConnected();
  }

  /** 启动自动轮询（每 2 秒读取频率/模式） */
  private startPolling(): void {
    this.stopPolling();
    this.pollTimer = setInterval(() => {
      if (this.conn.isConnected() && !this.state.ptt) {
        this.readFrequency();
      }
    }, 2000);
  }

  private stopPolling(): void {
    if (this.pollTimer >= 0) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  /**
   * FT8 自动通联流程
   * 1. PTT 开 → 2. 延迟 200ms → 3. 播放 FT8 音频（12.6s）→ 4. PTT 关
   * 调用者需在播放完成后记录 QSO
   */
  async autoTxSequence(playAudio: () => Promise<void>, txDelayMs: number = 200): Promise<boolean> {
    try {
      // 1. PTT 开
      await this.pttOn();
      // 2. 延迟（等电台切换到 TX 稳定）
      await new Promise<void>((resolve) => setTimeout(resolve, txDelayMs));
      // 3. 播放音频
      await playAudio();
      // 4. PTT 关
      await this.pttOff();
      return true;
    } catch (e) {
      // 确保异常时也关闭 PTT
      await this.pttOff();
      return false;
    }
  }

  /** 加载已保存的电台和连接配置 */
  static async loadAllConfigs(ctx: common.UIAbilityContext): Promise<RadioAllConfigs> {
    const conn = await RadioConnection.loadConfig(ctx);
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const radio: RadioConfig = {
      brand: p.getSync('radio_brand', RadioBrand.ICOM) as RadioBrand,
      model: p.getSync('radio_model', 'IC-7300') as string,
      civAddress: p.getSync('radio_civ_addr', 0x94) as number,
      baudRate: p.getSync('radio_baud', 19200) as number
    };
    return { radio: radio, conn: conn };
  }

  /** 保存电台和连接配置 */
  static async saveAllConfigs(ctx: common.UIAbilityContext, radio: RadioConfig, conn: ConnectionConfig): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('radio_brand', radio.brand);
    await p.put('radio_model', radio.model);
    await p.put('radio_civ_addr', radio.civAddress);
    await p.put('radio_baud', radio.baudRate);
    await p.flush();
    await RadioConnection.saveConfig(ctx, conn);
  }
}
