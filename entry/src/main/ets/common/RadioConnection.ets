/**
 * RadioConnection — 电台连接传输层
 * 支持三种连接方式：
 *   1. 蓝牙 SPP（@ohos.bluetooth.socket）— 无线连接蓝牙串口适配器
 *   2. USB 串口（@ohos.usbManager.serial）— OTG 线连接电台
 *   3. WiFi TCP（@ohos.net.socket）— 连接支持网络控制的电台（如 IC-705）
 *
 * 统一接口：connect() / send() / onData() / disconnect()
 */
import { CatService, CatCommand } from './CatService';
import { resolveHost } from './HttpUtil';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import netSocket from '@ohos.net.socket';
import btAccess from '@ohos.bluetooth.access';
import btSocket from '@ohos.bluetooth.socket';
import usbSerial from '@ohos.usbManager.serial';

/** 连接方式 */
export enum ConnectionType {
  BLUETOOTH = 'bluetooth',
  USB = 'usb',
  WIFI = 'wifi',
  NONE = 'none',
}

/** 连接配置 */
export interface ConnectionConfig {
  type: ConnectionType;
  // 蓝牙
  btDeviceId: string;    // 蓝牙设备 MAC 地址
  btUuid: string;        // SPP UUID（默认 00001101-0000-1000-8000-00805F9B34FB）
  // USB
  usbPortId: number;     // USB 串口端口 ID
  // WiFi
  wifiHost: string;      // 电台 IP 地址
  wifiPort: number;      // 端口（如 IC-705 默认 50001）
}

/** 连接状态回调 */
export type DataCallback = (data: Uint8Array) => void;
export type StatusCallback = (connected: boolean, message: string) => void;

export class RadioConnection {
  private static instance: RadioConnection | null = null;
  private config: ConnectionConfig = {
    type: ConnectionType.NONE,
    btDeviceId: '',
    btUuid: '00001101-0000-1000-8000-00805F9B34FB',
    usbPortId: -1,
    wifiHost: '',
    wifiPort: 50001
  };
  private connected: boolean = false;
  private dataCallback: DataCallback | null = null;
  private statusCallback: StatusCallback | null = null;
  private readBuffer: Uint8Array = new Uint8Array(0);
  // 各传输层的内部句柄
  private sppClientId: number = -1;    // 蓝牙 SPP
  private tcpSocket: netSocket.TCPSocket | null = null;  // WiFi TCP

  static getInstance(): RadioConnection {
    if (RadioConnection.instance === null) {
      RadioConnection.instance = new RadioConnection();
    }
    return RadioConnection.instance;
  }

  /** 设置数据接收回调 */
  onData(cb: DataCallback): void {
    this.dataCallback = cb;
  }

  /** 设置状态变更回调 */
  onStatus(cb: StatusCallback): void {
    this.statusCallback = cb;
  }

  /** 当前是否已连接 */
  isConnected(): boolean {
    return this.connected;
  }

  /** 获取配置 */
  getConfig(): ConnectionConfig {
    return this.config;
  }

  /** 保存配置到 preferences */
  static async saveConfig(ctx: common.UIAbilityContext, cfg: ConnectionConfig): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('radio_conn_type', cfg.type);
    await p.put('radio_bt_device', cfg.btDeviceId);
    await p.put('radio_bt_uuid', cfg.btUuid);
    await p.put('radio_usb_port', cfg.usbPortId);
    await p.put('radio_wifi_host', cfg.wifiHost);
    await p.put('radio_wifi_port', cfg.wifiPort);
    await p.flush();
  }

  /** 从 preferences 加载配置 */
  static async loadConfig(ctx: common.UIAbilityContext): Promise<ConnectionConfig> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return {
      type: p.getSync('radio_conn_type', ConnectionType.NONE) as ConnectionType,
      btDeviceId: p.getSync('radio_bt_device', '') as string,
      btUuid: p.getSync('radio_bt_uuid', '00001101-0000-1000-8000-00805F9B34FB') as string,
      usbPortId: p.getSync('radio_usb_port', -1) as number,
      wifiHost: p.getSync('radio_wifi_host', '') as string,
      wifiPort: p.getSync('radio_wifi_port', 50001) as number,
    };
  }

  /** 连接电台 */
  async connect(cfg: ConnectionConfig): Promise<boolean> {
    this.config = cfg;
    try {
      switch (cfg.type) {
        case ConnectionType.BLUETOOTH:
          return await this.connectBluetooth(cfg);
        case ConnectionType.USB:
          return await this.connectUsb(cfg);
        case ConnectionType.WIFI:
          return await this.connectWifi(cfg);
        default:
          this.notifyStatus(false, '未选择连接方式');
          return false;
      }
    } catch (e) {
      this.notifyStatus(false, '连接失败: ' + (e as Error).message);
      return false;
    }
  }

  /** 断开连接 */
  async disconnect(): Promise<void> {
    switch (this.config.type) {
      case ConnectionType.BLUETOOTH:
        await this.disconnectBluetooth();
        break;
      case ConnectionType.USB:
        await this.disconnectUsb();
        break;
      case ConnectionType.WIFI:
        await this.disconnectWifi();
        break;
    }
    this.connected = false;
    this.notifyStatus(false, '已断开');
  }

  /** 发送 CAT 命令 */
  async sendCommand(cmd: CatCommand): Promise<Uint8Array | null> {
    if (!this.connected) {
      return null;
    }
    await this.writeRaw(cmd.data);
    if (!cmd.expectReply) {
      return null;
    }
    // 等待回复（简化实现：等待 replyTimeout 后读取缓冲区）
    return this.waitForReply(cmd.replyTimeout);
  }

  /** 发送原始字节 */
  async writeRaw(data: Uint8Array): Promise<void> {
    switch (this.config.type) {
      case ConnectionType.BLUETOOTH:
        await this.btWrite(data);
        break;
      case ConnectionType.USB:
        await this.usbWrite(data);
        break;
      case ConnectionType.WIFI:
        await this.wifiWrite(data);
        break;
    }
  }

  // ==================== 蓝牙 SPP ====================

  private async connectBluetooth(cfg: ConnectionConfig): Promise<boolean> {
    try {
      // 检查蓝牙状态
      const state = btAccess.getState();
      if (state !== 2) { // 2 = STATE_ON
        btAccess.enableBluetooth();
      }

      // SPP 连接
      const sppOptions: btSocket.SppOptions = {
        uuid: cfg.btUuid,
        secure: true,
        type: btSocket.SppType.SPP_RFCOMM
      };

      this.sppClientId = await new Promise<number>((resolve, reject) => {
        btSocket.sppConnect(cfg.btDeviceId, sppOptions, (err: object, clientId: number) => {
          if (err) {
            reject(new Error('SPP 连接失败'));
          } else {
            resolve(clientId);
          }
        });
      });

      // 订阅数据接收
      btSocket.on('sppRead', this.sppClientId, (dataBuffer: ArrayBuffer) => {
        const data = new Uint8Array(dataBuffer);
        this.onDataReceived(data);
      });

      this.connected = true;
      this.notifyStatus(true, `蓝牙已连接 ${cfg.btDeviceId}`);
      return true;
    } catch (e) {
      this.notifyStatus(false, '蓝牙连接失败: ' + (e as Error).message);
      return false;
    }
  }

  private async btWrite(data: Uint8Array): Promise<void> {
    if (this.sppClientId < 0) return;
    btSocket.sppWrite(this.sppClientId, data.buffer);
  }

  private async disconnectBluetooth(): Promise<void> {
    if (this.sppClientId >= 0) {
      try {
        btSocket.off('sppRead', this.sppClientId);
        btSocket.sppCloseClientSocket(this.sppClientId);
      } catch (_e) { /* 忽略 */ }
      this.sppClientId = -1;
    }
  }

  // ==================== USB 串口 ====================

  private async connectUsb(cfg: ConnectionConfig): Promise<boolean> {
    try {
      // 检查权限
      if (!usbSerial.hasSerialRight(cfg.usbPortId)) {
        const granted = await usbSerial.requestSerialRight(cfg.usbPortId);
        if (!granted) {
          this.notifyStatus(false, 'USB 串口权限被拒绝');
          return false;
        }
      }

      // 打开串口
      usbSerial.open(cfg.usbPortId);

      // 设置波特率
      const attr: usbSerial.SerialAttribute = {
        baudRate: CatService.getInstance().getConfig().baudRate,
        dataBits: usbSerial.DataBits.DATABIT_8,
        stopBits: usbSerial.StopBits.STOPBIT_1,
        parity: usbSerial.Parity.PARITY_NONE
      };
      usbSerial.setAttribute(cfg.usbPortId, attr);

      this.connected = true;
      this.notifyStatus(true, `USB 串口已连接 (端口 ${cfg.usbPortId})`);
      return true;
    } catch (e) {
      this.notifyStatus(false, 'USB 连接失败: ' + (e as Error).message);
      return false;
    }
  }

  private async usbWrite(data: Uint8Array): Promise<void> {
    await usbSerial.write(this.config.usbPortId, data);
  }

  private async disconnectUsb(): Promise<void> {
    try {
      usbSerial.close(this.config.usbPortId);
    } catch (_e) { /* 忽略 */ }
  }

  // ==================== WiFi TCP ====================

  private async connectWifi(cfg: ConnectionConfig): Promise<boolean> {
    try {
      const tcp = netSocket.constructTCPSocketInstance();

      // netSocket 不支持域名直连，先做 DNS 解析
      const wifiIp = await resolveHost(cfg.wifiHost);
      await tcp.connect({
        address: { address: wifiIp, port: cfg.wifiPort, family: 1 },
        timeout: 5000
      });

      // 订阅数据接收
      tcp.on('message', (info: netSocket.SocketMessageInfo) => {
        const data = new Uint8Array(info.message);
        this.onDataReceived(data);
      });
      this.tcpSocket = tcp;
      this.connected = true;
      this.notifyStatus(true, `WiFi 已连接 ${cfg.wifiHost}:${cfg.wifiPort}`);
      return true;
    } catch (e) {
      this.notifyStatus(false, 'WiFi 连接失败: ' + (e as Error).message);
      return false;
    }
  }

  private async wifiWrite(data: Uint8Array): Promise<void> {
    if (this.tcpSocket === null) return;
    const buf: ArrayBuffer = new ArrayBuffer(data.byteLength);
    new Uint8Array(buf).set(data);
    await this.tcpSocket.send({ data: buf });
  }

  private async disconnectWifi(): Promise<void> {
    if (this.tcpSocket !== null) {
      try {
        await this.tcpSocket.close();
      } catch (_e) { /* 忽略 */ }
      this.tcpSocket = null;
    }
  }

  // ==================== 数据处理 ====================

  /** 收到数据时的处理 */
  private onDataReceived(data: Uint8Array): void {
    // 追加到读缓冲区
    const newBuf = new Uint8Array(this.readBuffer.length + data.length);
    newBuf.set(this.readBuffer, 0);
    newBuf.set(data, this.readBuffer.length);
    this.readBuffer = newBuf;

    // 通知回调
    if (this.dataCallback !== null) {
      this.dataCallback(data);
    }
  }

  /** 等待回复（从缓冲区读取） */
  private waitForReply(timeout: number): Promise<Uint8Array | null> {
    return new Promise<Uint8Array | null>((resolve) => {
      setTimeout(() => {
        if (this.readBuffer.length > 0) {
          const result = this.readBuffer;
          this.readBuffer = new Uint8Array(0);
          resolve(result);
        } else {
          resolve(null);
        }
      }, Math.min(timeout, 200));
    });
  }

  private notifyStatus(connected: boolean, message: string): void {
    this.connected = connected;
    if (this.statusCallback !== null) {
      this.statusCallback(connected, message);
    }
  }
}
