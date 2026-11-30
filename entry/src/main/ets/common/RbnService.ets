/**
 * RbnService — Reverse Beacon Network 实时信号监测服务（v0.7.3 新增）
 * 通过 TCP 连接 RBN 侦听网络，实时接收全球 CW/RTTY Skimmer 的 spot
 * 用于评估自己的信号被哪些侦听台抄收（天线效果/传播评估）
 *
 * 服务器：
 *   telnet.reversebeacon.net:7300  (CW)
 *   telnet.reversebeacon.net:7373  (RTTY)
 *
 * spot 格式：
 *   DX de W3AA-#:      14026.1  BA4SD          CW  12 dB  25 WPM  CQ              1234Z
 *   → spotter=W3AA(skimmer), freq=14026.1kHz, dxCall=BA4SD, mode=CW, snr=12dB, wpm=25, msg=CQ
 */
import netSocket from '@ohos.net.socket';
import { resolveHost, friendlyNetError } from './HttpUtil';
import { lookupDxcc } from './DxccDatabase';
import { freqToBand } from './GridLocator';

/** RBN spot 数据 */
export interface RbnSpot {
  spotter: string;       // 侦听台（skimmer，-# 表示接收机序号）
  frequency: number;     // 频率 kHz
  dxCall: string;        // 被抄收的呼号
  mode: string;          // CW / RTTY
  snrDb: number;         // 信噪比 dB
  wpm: number;           // 发报速度
  message: string;       // CQ / TEST 等
  time: string;          // UTC 时间 HHMMZ
  band: string;          // 频段
  spotterCountry: string; // 侦听台国家
  timestamp: number;     // 接收时间戳（ms）
}

export type RbnSpotCallback = (spots: RbnSpot[]) => void;
export type RbnStatusCallback = (connected: boolean, message: string) => void;

/** RBN 服务器 */
export interface RbnServer {
  name: string;
  host: string;
  port: number;
}

export class RbnService {
  private static instance: RbnService | null = null;
  private tcp: netSocket.TCPSocket | null = null;
  private connected: boolean = false;
  private loginSent: boolean = false;
  private spots: RbnSpot[] = [];
  private maxSpots: number = 300;
  private spotCb: RbnSpotCallback | null = null;
  private statusCb: RbnStatusCallback | null = null;
  private recvBuffer: string = '';

  /** 服务器：CW / RTTY */
  static readonly SERVERS: RbnServer[] = [
    { name: 'CW Skimmer', host: 'telnet.reversebeacon.net', port: 7300 },
    { name: 'RTTY Skimmer', host: 'telnet.reversebeacon.net', port: 7373 }
  ];

  static getInstance(): RbnService {
    if (RbnService.instance === null) {
      RbnService.instance = new RbnService();
    }
    return RbnService.instance;
  }

  onSpot(cb: RbnSpotCallback): void {
    this.spotCb = cb;
  }

  onStatus(cb: RbnStatusCallback): void {
    this.statusCb = cb;
  }

  isConnected(): boolean {
    return this.connected;
  }

  getSpots(): RbnSpot[] {
    return this.spots;
  }

  /** 连接 RBN 服务器 */
  async connect(host: string, port: number, callsign: string): Promise<boolean> {
    if (this.connected) {
      await this.disconnect();
    }
    this.recvBuffer = '';
    this.loginSent = false;
    try {
      this.tcp = netSocket.constructTCPSocketInstance();
      this.tcp.on('message', (info: netSocket.SocketMessageInfo) => {
        this.recvBuffer += this.decodeBuffer(info.message);
        this.processBuffer(callsign);
      });
      this.tcp.on('close', () => {
        this.connected = false;
        this.notifyStatus(false, '连接已关闭');
      });
      this.tcp.on('connect', () => {
        this.connected = true;
        this.notifyStatus(true, '已连接 ' + host + ':' + port.toString());
      });

      // netSocket 不支持域名直连，先做 DNS 解析
      let ip: string;
      try {
        ip = await resolveHost(host);
      } catch (dnsErr) {
        this.notifyStatus(false, 'DNS 解析失败: ' + (dnsErr as Error).message);
        return false;
      }
      await this.tcp.connect({
        address: { address: ip, port: port, family: 1 },
        timeout: 10000
      });
      return true;
    } catch (e) {
      this.notifyStatus(false, friendlyNetError(e as Error));
      return false;
    }
  }

  /** 断开连接 */
  async disconnect(): Promise<void> {
    if (this.tcp !== null) {
      try {
        this.tcp.off('message');
        this.tcp.off('close');
        this.tcp.off('connect');
        await this.tcp.close();
      } catch (_e) { /* 忽略 */ }
      this.tcp = null;
    }
    this.connected = false;
    this.loginSent = false;
    this.notifyStatus(false, '已断开');
  }

  /** 处理接收缓冲区：按行分割 */
  private processBuffer(callsign: string): void {
    let idx: number;
    while ((idx = this.recvBuffer.indexOf('\n')) >= 0) {
      const line = this.recvBuffer.substring(0, idx).replace(/\r/g, '').trim();
      this.recvBuffer = this.recvBuffer.substring(idx + 1);
      if (line === '') {
        continue;
      }
      this.processLine(line, callsign);
    }
  }

  /** 处理单行数据 */
  private processLine(line: string, callsign: string): void {
    if (!this.loginSent && (line.includes('login:') || line.includes('Login:') || line.includes('call'))) {
      this.sendData(callsign + '\n');
      this.loginSent = true;
      return;
    }
    if (line.startsWith('DX de ')) {
      const spot = this.parseSpot(line);
      if (spot !== null) {
        this.addSpot(spot);
      }
    }
    // 其余为欢迎/系统信息，忽略
  }

  /** 解析 spot 行 */
  private parseSpot(line: string): RbnSpot | null {
    const trimmed = line.trim();
    if (!trimmed.startsWith('DX de ')) {
      return null;
    }
    // 提取 skimmer 呼号："DX de " 后到 ":" 之前
    let rest = trimmed.substring(7);
    const colonIdx = rest.indexOf(':');
    if (colonIdx < 0) {
      return null;
    }
    const spotter = rest.substring(0, colonIdx).trim();
    rest = rest.substring(colonIdx + 1).trim();
    if (spotter === '' || rest === '') {
      return null;
    }

    // 按空白分割 token
    const tokens: string[] = [];
    let current = '';
    for (let i = 0; i < rest.length; i++) {
      const c = rest.charAt(i);
      if (c === ' ' || c === '\t') {
        if (current.length > 0) {
          tokens.push(current);
          current = '';
        }
      } else {
        current += c;
      }
    }
    if (current.length > 0) {
      tokens.push(current);
    }
    if (tokens.length < 4) {
      return null;
    }

    const freq = parseFloat(tokens[0]);
    if (isNaN(freq)) {
      return null;
    }
    const dxCall = tokens[1];
    const mode = tokens[2];

    // 从后往前：最后一个以 Z 结尾且长度 ≥5 的是时间
    let time = '';
    let endIdx = tokens.length;
    const lastToken = tokens[tokens.length - 1];
    if (lastToken.endsWith('Z') && lastToken.length >= 5) {
      time = lastToken;
      endIdx = tokens.length - 1;
    }

    // 中间部分：snr ... dB ... wpm ... WPM ... msg
    let snrDb = 0;
    let wpm = 0;
    let message = '';
    let msgStart = -1;
    for (let i = 3; i < endIdx; i++) {
      const t = tokens[i];
      if (t === 'dB') {
        if (i > 3) {
          snrDb = parseInt(tokens[i - 1]);
        }
      } else if (t === 'WPM') {
        if (i > 3) {
          wpm = parseInt(tokens[i - 1]);
        }
      } else if (msgStart < 0 && t !== 'dB' && t !== 'WPM' && !this.isSpeedToken(t)) {
        // SNR/WPM 数值后的第一个非数值 token 开始是消息
        const prev = i > 0 ? tokens[i - 1] : '';
        const prev2 = i > 1 ? tokens[i - 2] : '';
        if (prev === 'WPM' || prev2 === 'WPM') {
          msgStart = i;
          message = t;
        }
      }
    }
    // 消息可能占多个 token（如 "CQ DX"）
    if (msgStart >= 0) {
      for (let i = msgStart + 1; i < endIdx; i++) {
        if (tokens[i] !== 'dB' && tokens[i] !== 'WPM') {
          message += ' ' + tokens[i];
        }
      }
    }

    return this.buildSpot(spotter, freq, dxCall, mode, snrDb, wpm, message.trim(), time);
  }

  /** 是否为纯数值 token（可能属于 SNR/WPM） */
  private isSpeedToken(t: string): boolean {
    if (t.length === 0) {
      return false;
    }
    for (let i = 0; i < t.length; i++) {
      const c = t.charAt(i);
      if (c < '0' || c > '9') {
        return false;
      }
    }
    return true;
  }

  /** 构建 spot 对象 */
  private buildSpot(spotter: string, freq: number, dxCall: string, mode: string,
    snrDb: number, wpm: number, message: string, time: string): RbnSpot {
    const band = freqToBand(freq / 1000);
    const ent = lookupDxcc(spotter);
    return {
      spotter: spotter,
      frequency: freq,
      dxCall: dxCall,
      mode: mode,
      snrDb: snrDb,
      wpm: wpm,
      message: message,
      time: time,
      band: band,
      spotterCountry: ent !== null ? ent.name : '',
      timestamp: Date.now()
    };
  }

  /** 添加 spot（同 skimmer+呼号+频率 90 秒内去重，保留 SNR 最新的） */
  private addSpot(spot: RbnSpot): void {
    this.spots = this.spots.filter((s: RbnSpot) => {
      return !(s.dxCall === spot.dxCall && s.spotter === spot.spotter
        && Math.abs(s.frequency - spot.frequency) < 0.5 && Date.now() - s.timestamp < 90000);
    });
    this.spots.unshift(spot);
    if (this.spots.length > this.maxSpots) {
      this.spots = this.spots.slice(0, this.maxSpots);
    }
    if (this.spotCb !== null) {
      this.spotCb(this.spots);
    }
  }

  /** 统计最近 N 分钟内某呼号被抄收的次数与平均 SNR */
  static statsFor(spots: RbnSpot[], callsign: string, minutes: number): Record<string, number> {
    const cs = callsign.toUpperCase();
    const since = Date.now() - minutes * 60000;
    let count = 0;
    let snrSum = 0;
    let best = -99;
    for (const s of spots) {
      if (s.dxCall === cs && s.timestamp >= since) {
        count++;
        snrSum += s.snrDb;
        if (s.snrDb > best) {
          best = s.snrDb;
        }
      }
    }
    const result: Record<string, number> = {
      'count': count,
      'avgSnr': count > 0 ? Math.round(snrSum / count) : 0,
      'bestSnr': best
    };
    return result;
  }

  private async sendData(data: string): Promise<void> {
    if (this.tcp === null) {
      return;
    }
    const bytes = this.stringToBytes(data);
    await this.tcp.send({
      data: bytes.buffer as ArrayBuffer
    }).catch((_e: object) => { /* 忽略发送错误 */ });
  }

  /** 解码接收数据（手动 UTF-8 解码） */
  private decodeBuffer(buffer: ArrayBuffer): string {
    const bytes = new Uint8Array(buffer);
    let result = '';
    for (let i = 0; i < bytes.length; i++) {
      const b = bytes[i];
      if (b < 128) {
        result += String.fromCharCode(b);
      } else if (b < 224) {
        if (i + 1 < bytes.length) {
          const c = ((b & 31) << 6) | (bytes[i + 1] & 63);
          result += String.fromCharCode(c);
          i++;
        }
      } else if (b < 240) {
        if (i + 2 < bytes.length) {
          const c = ((b & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63);
          result += String.fromCharCode(c);
          i += 2;
        }
      } else {
        result += '?';
        i += 3;
      }
    }
    return result;
  }

  /** 字符串 → Uint8Array（手动 UTF-8 编码） */
  private stringToBytes(str: string): Uint8Array {
    const bytes: number[] = [];
    for (let i = 0; i < str.length; i++) {
      const c = str.charCodeAt(i);
      if (c < 128) {
        bytes.push(c);
      } else if (c < 2048) {
        bytes.push(192 | (c >> 6));
        bytes.push(128 | (c & 63));
      } else {
        bytes.push(224 | (c >> 12));
        bytes.push(128 | ((c >> 6) & 63));
        bytes.push(128 | (c & 63));
      }
    }
    return new Uint8Array(bytes);
  }

  private notifyStatus(connected: boolean, message: string): void {
    this.connected = connected;
    if (this.statusCb !== null) {
      this.statusCb(connected, message);
    }
  }
}
