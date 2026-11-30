/**
 * DxClusterService — DX Cluster 实时 spot 服务
 * 通过 TCP 连接 DX Cluster 服务器，接收全球稀有台 spot
 *
 * 常用服务器：
 *   dxsummit.fi:8000        (Finland, 全球覆盖)
 *   dxc.oi6fe.eu:8000       (Europe)
 *   k1ttt.net:7373          (USA)
 *
 * spot 格式：
 *   DX de BG1ABC:     14074.0  JA1XYZ      FT8 -12dB      1932Z
 *   → spotter=BG1ABC, freq=14074.0kHz, dxCall=JA1XYZ, comment=FT8 -12dB, time=1932Z
 */
import netSocket from '@ohos.net.socket';
import { resolveHost, friendlyNetError } from './HttpUtil';
import { lookupDxcc, DxccEntity } from './DxccDatabase';
import { gridToLatLng, distanceKm, bearingDeg, bearingText, freqToBand } from './GridLocator';

/** DX Cluster spot 数据 */
export interface DxSpot {
  spotter: string;       // 发 spot 的人
  frequency: number;     // 频率 kHz
  dxCall: string;        // 被 spotted 的呼号
  comment: string;       // 备注
  time: string;          // UTC 时间 HHMMZ
  band: string;          // 频段（自动计算）
  country: string;       // DXCC 国家（自动匹配）
  continent: string;     // 大洲
  cqZone: number;        // CQ 分区
  timestamp: number;     // 接收时间戳（ms）
}

/** 连接状态回调 */
export type SpotCallback = (spots: DxSpot[]) => void;
export type ClusterStatusCallback = (connected: boolean, message: string) => void;

/** 预设服务器 */
export interface ClusterServer {
  name: string;
  host: string;
  port: number;
}

export class DxClusterService {
  private static instance: DxClusterService | null = null;
  private tcp: netSocket.TCPSocket | null = null;
  private connected: boolean = false;
  private loginSent: boolean = false;
  private spots: DxSpot[] = [];
  private maxSpots: number = 200;
  private spotCb: SpotCallback | null = null;
  private statusCb: ClusterStatusCallback | null = null;
  private recvBuffer: string = '';

  /** 预设服务器列表（NC7J / K1TTT 已在中国大陆网络环境实测可达） */
  static readonly SERVERS: ClusterServer[] = [
    { name: 'NC7J (USA)', host: 'dxc.nc7j.com', port: 7300 },
    { name: 'K1TTT (USA)', host: 'k1ttt.net', port: 7373 },
    { name: 'IZ1CCE (Italy)', host: 'iz1cce.hamradio.si', port: 8000 },
    { name: 'OI6FE DX Cluster', host: 'dxc.oi6fe.eu', port: 8000 },
  ];

  static getInstance(): DxClusterService {
    if (DxClusterService.instance === null) {
      DxClusterService.instance = new DxClusterService();
    }
    return DxClusterService.instance;
  }

  onSpot(cb: SpotCallback): void {
    this.spotCb = cb;
  }

  onStatus(cb: ClusterStatusCallback): void {
    this.statusCb = cb;
  }

  isConnected(): boolean {
    return this.connected;
  }

  getSpots(): DxSpot[] {
    return this.spots;
  }

  /** 连接到 DX Cluster 服务器 */
  async connect(host: string, port: number, callsign: string): Promise<boolean> {
    if (this.connected) {
      await this.disconnect();
    }
    this.recvBuffer = '';
    this.loginSent = false;
    try {
      this.tcp = netSocket.constructTCPSocketInstance();
      this.tcp.on('message', (info: netSocket.SocketMessageInfo) => {
        const text = this.decodeBuffer(info.message);
        this.recvBuffer += text;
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
      const ip = await resolveHost(host);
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

  /** 处理接收缓冲区 */
  private processBuffer(callsign: string): void {
    // 按行分割
    let idx: number;
    while ((idx = this.recvBuffer.indexOf('\n')) >= 0) {
      const line = this.recvBuffer.substring(0, idx).replace(/\r/g, '').trim();
      this.recvBuffer = this.recvBuffer.substring(idx + 1);
      if (line === '') continue;
      this.processLine(line, callsign);
    }
  }

  /** 处理单行数据 */
  private processLine(line: string, callsign: string): void {
    // 检查是否需要登录
    if (!this.loginSent && (line.includes('login:') || line.includes('Login:') || line.includes('Please enter'))) {
      this.sendData(callsign + '\n');
      this.loginSent = true;
      return;
    }

    // 解析 spot 行
    if (line.startsWith('DX de ')) {
      const spot = this.parseSpot(line);
      if (spot !== null) {
        this.addSpot(spot);
      }
      return;
    }

    // 忽略其他类型的消息（系统信息、WWV 等）
  }

  /** 解析 spot 行 */
  private parseSpot(line: string): DxSpot | null {
    // 格式: DX de BG1ABC:     14074.0  JA1XYZ      FT8 -12dB      1932Z
    // 手动解析（不使用正则）
    const trimmed = line.trim();
    if (!trimmed.startsWith('DX de ')) {
      return null;
    }

    // 提取 spotter: "DX de " 后到 ":" 之前
    let rest = trimmed.substring(7); // 跳过 "DX de "
    const colonIdx = rest.indexOf(':');
    if (colonIdx < 0) {
      return null;
    }
    const spotter = rest.substring(0, colonIdx).trim();
    rest = rest.substring(colonIdx + 1).trim();

    if (spotter === '' || rest === '') {
      return null;
    }

    // 按空格分割剩余部分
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

    if (tokens.length < 3) {
      return null;
    }

    // tokens[0] = 频率, tokens[1] = DX呼号, 最后一个是时间(XXXX Z 或 XXXXZ)
    const freq = parseFloat(tokens[0]);
    if (isNaN(freq)) {
      return null;
    }
    const dxCall = tokens[1];

    // 时间在最后一个 token（格式 1932Z 或 1932 Z）
    const lastToken = tokens[tokens.length - 1];
    let time = '';
    let comment = '';

    // 检查最后一个token是否是时间（以Z结尾或就是Z）
    if (lastToken.endsWith('Z') && lastToken.length >= 5) {
      time = lastToken;
      // 注释是中间部分
      if (tokens.length > 3) {
        const commentParts: string[] = [];
        for (let i = 2; i < tokens.length - 1; i++) {
          commentParts.push(tokens[i]);
        }
        comment = commentParts.join(' ');
      }
    } else if (lastToken === 'Z' && tokens.length >= 4) {
      // 时间在倒数第二个token
      const timeToken = tokens[tokens.length - 2];
      if (timeToken.length === 4 && !isNaN(parseInt(timeToken, 10))) {
        time = timeToken + 'Z';
        if (tokens.length > 4) {
          const commentParts: string[] = [];
          for (let i = 2; i < tokens.length - 2; i++) {
            commentParts.push(tokens[i]);
          }
          comment = commentParts.join(' ');
        }
      }
    } else {
      // 无法识别时间格式
      comment = '';
      time = '';
      // 将所有额外token作为注释
      if (tokens.length > 2) {
        const commentParts: string[] = [];
        for (let i = 2; i < tokens.length; i++) {
          commentParts.push(tokens[i]);
        }
        comment = commentParts.join(' ');
      }
    }

    return this.buildSpot(spotter, freq, dxCall, comment, time);
  }

  /** 构建 spot 对象（自动填充 DXCC/频段等信息） */
  private buildSpot(spotter: string, freq: number, dxCall: string, comment: string, time: string): DxSpot {
    const freqMHz = freq / 1000;
    const band = freqToBand(freqMHz);
    const ent = lookupDxcc(dxCall);
    return {
      spotter: spotter,
      frequency: freq,
      dxCall: dxCall,
      comment: comment,
      time: time,
      band: band,
      country: ent !== null ? ent.name : '',
      continent: ent !== null ? ent.continent : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      timestamp: Date.now()
    };
  }

  /** 添加 spot 到列表 */
  private addSpot(spot: DxSpot): void {
    // 去重：同一呼号+频率在 60 秒内只保留最新
    this.spots = this.spots.filter((s: DxSpot) => {
      return !(s.dxCall === spot.dxCall && Math.abs(s.frequency - spot.frequency) < 0.5 && Date.now() - s.timestamp < 60000);
    });
    this.spots.unshift(spot);
    // 限制列表大小
    if (this.spots.length > this.maxSpots) {
      this.spots = this.spots.slice(0, this.maxSpots);
    }
    // 通知回调
    if (this.spotCb !== null) {
      this.spotCb(this.spots);
    }
  }

  /** 发送数据 */
  private async sendData(data: string): Promise<void> {
    if (this.tcp === null) return;
    const bytes = this.stringToBytes(data);
    await this.tcp.send({
      data: bytes.buffer as ArrayBuffer
    }).catch((_e: object) => { /* 忽略发送错误 */ });
  }

  /** 解码接收到的数据（手动 UTF-8 解码） */
  private decodeBuffer(buffer: ArrayBuffer): string {
    const bytes = new Uint8Array(buffer);
    let result = '';
    for (let i = 0; i < bytes.length; i++) {
      const b = bytes[i];
      if (b < 128) {
        result += String.fromCharCode(b);
      } else if (b < 224) {
        // 2-byte UTF-8
        if (i + 1 < bytes.length) {
          const c = ((b & 31) << 6) | (bytes[i + 1] & 63);
          result += String.fromCharCode(c);
          i++;
        }
      } else if (b < 240) {
        // 3-byte UTF-8
        if (i + 2 < bytes.length) {
          const c = ((b & 15) << 12) | ((bytes[i + 1] & 63) << 6) | (bytes[i + 2] & 63);
          result += String.fromCharCode(c);
          i += 2;
        }
      } else {
        // 4-byte UTF-8 → 简化处理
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

  /** 发送自定义命令（如 set filters） */
  async sendCommand(cmd: string): Promise<void> {
    await this.sendData(cmd + '\n');
  }

  /** 设置频段过滤器（如 SET/FILTER BAND 20m） */
  async setBandFilter(band: string): Promise<void> {
    if (band === 'ALL') {
      await this.sendData('CLEAR/FILTER\n');
    } else {
      await this.sendData('SET/FILTER BAND ' + band + '\n');
    }
  }

  /** 按频段筛选 spot */
  filterByBand(band: string): DxSpot[] {
    if (band === 'ALL') return this.spots;
    return this.spots.filter((s: DxSpot) => s.band === band);
  }

  /** 按呼号搜索 spot */
  searchByCall(query: string): DxSpot[] {
    const q = query.toUpperCase();
    return this.spots.filter((s: DxSpot) =>
      s.dxCall.includes(q) || s.spotter.includes(q) || s.country.includes(q));
  }

  /** 获取最近的稀有台 spot（DXCC 实体数少或距离远的） */
  getRareSpots(): DxSpot[] {
    return this.spots.filter((s: DxSpot) => {
      // 稀有台通常有备注或来自少见的大洲
      return s.continent !== '' && (s.continent === 'AF' || s.continent === 'OC' || s.continent === 'SA');
    });
  }

  private notifyStatus(connected: boolean, message: string): void {
    this.connected = connected;
    if (this.statusCb !== null) {
      this.statusCb(connected, message);
    }
  }
}
