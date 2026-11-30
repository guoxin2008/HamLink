/**
 * AprsService — APRS (Automatic Packet Reporting System) 服务
 * 通过 APRS-IS TCP 连接收发位置信标、消息、对象
 * 解析标准 APRS 数据包格式
 */
import { socket } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { gridToLatLng } from './GridLocator';
import { resolveHost } from './HttpUtil';

/** APRS 位置信息 */
export interface AprsPosition {
  callsign: string;
  lat: number;
  lon: number;
  symbol: string;     // APRS 符号代码
  comment: string;
  altitude: number;   // 米
  speed: number;      // km/h
  course: number;     // 度
  timestamp: number;
  rawPacket: string;
}

/** APRS 消息 */
export interface AprsMessage {
  from: string;     // 发送方呼号
  to: string;       // 接收方呼号
  text: string;     // 消息内容
  msgNo: string;    // 消息编号
  timestamp: number;
}

/** APRS 站点 */
export interface AprsStation {
  callsign: string;
  position: AprsPosition | null;
  lastHeard: number;  // 最后听到时间
  packets: number;    // 收到包数
  isDirect: boolean;  // 是否直跳
  path: string;
}

/** 连接状态 */
export type AprsStatus = 'disconnected' | 'connecting' | 'connected' | 'error';

/** 默认 APRS-IS 服务器列表 */
const APRS_SERVERS: string[] = [
  'rotate.aprs.net',
  'china.aprs.net',
  'japan.aprs.net',
  'noam.aprs.net'
];
const APRS_PORT: number = 14580;

export class AprsService {
  private socket: socket.TCPSocket | null = null;
  private status: AprsStatus = 'disconnected';
  private callsign: string = '';
  private passcode: number = -1;  // APRS-IS passcode, -1 = 只读
  private server: string = APRS_SERVERS[0];
  private filter: string = '';
  private recvBuffer: string = '';

  /** 状态回调 */
  private onStatusChange: ((s: AprsStatus) => void) | null = null;
  /** 位置回调 */
  private onPosition: ((pos: AprsPosition) => void) | null = null;
  /** 消息回调 */
  private onMessage: ((msg: AprsMessage) => void) | null = null;

  /** 已知站点缓存 */
  private stations: Map<string, AprsStation> = new Map();

  /** 设置回调 */
  setCallbacks(
    onStatus: (s: AprsStatus) => void,
    onPos: (p: AprsPosition) => void,
    onMsg: (m: AprsMessage) => void
  ): void {
    this.onStatusChange = onStatus;
    this.onPosition = onPos;
    this.onMessage = onMsg;
  }

  /** 获取状态 */
  getStatus(): AprsStatus {
    return this.status;
  }

  /** 获取站点列表 */
  getStations(): AprsStation[] {
    const arr: AprsStation[] = [];
    this.stations.forEach((s: AprsStation) => {
      arr.push(s);
    });
    return arr;
  }

  /** 设置呼号和passcode */
  setCallsign(call: string, passcode: number): void {
    this.callsign = call.toUpperCase();
    this.passcode = passcode;
  }

  /** 设置服务器 */
  setServer(server: string): void {
    this.server = server;
  }

  /** 设置过滤器 */
  setFilter(filter: string): void {
    this.filter = filter;
  }

  /** 获取服务器列表 */
  static getServers(): string[] {
    return APRS_SERVERS;
  }

  /** 连接 APRS-IS */
  async connect(): Promise<boolean> {
    if (this.status === 'connected' || this.status === 'connecting') {
      return true;
    }
    this.status = 'connecting';
    if (this.onStatusChange !== null) {
      this.onStatusChange('connecting');
    }

    try {
      this.socket = socket.constructTCPSocketInstance();
      // netSocket 不支持域名直连，先做 DNS 解析
      const serverIp = await resolveHost(this.server);
      const option: socket.TCPConnectOptions = {
        address: { address: serverIp, port: APRS_PORT, family: 1 },
        timeout: 10000
      };
      await this.socket.connect(option);
      this.status = 'connected';
      if (this.onStatusChange !== null) {
        this.onStatusChange('connected');
      }

      // 发送登录验证
      const loginLine = this.buildLoginLine();
      this.sendRaw(loginLine);

      // 监听数据
      this.socket.on('message', (data: socket.SocketMessageInfo) => {
        this.onDataReceived(data);
      });

      return true;
    } catch (e) {
      this.status = 'error';
      if (this.onStatusChange !== null) {
        this.onStatusChange('error');
      }
      return false;
    }
  }

  /** 断开连接 */
  async disconnect(): Promise<void> {
    if (this.socket !== null) {
      try {
        this.socket.off('message');
        await this.socket.close();
      } catch (e) {
        // 忽略关闭错误
      }
      this.socket = null;
    }
    this.status = 'disconnected';
    if (this.onStatusChange !== null) {
      this.onStatusChange('disconnected');
    }
  }

  /** 构建登录行 */
  private buildLoginLine(): string {
    // user CALLSIGN pass PASSCODE vers HamLink 0.5.0 filter FILTER
    let line: string = 'user ' + this.callsign;
    if (this.passcode >= 0) {
      line += ' pass ' + this.passcode.toString();
    } else {
      line += ' pass -1';
    }
    line += ' vers HamLink 0.5.0';
    if (this.filter !== '') {
      line += ' filter ' + this.filter;
    }
    line += '\r\n';
    return line;
  }

  /** 发送原始数据 */
  private async sendRaw(data: string): Promise<void> {
    if (this.socket === null || this.status !== 'connected') {
      return;
    }
    // 手动编码 UTF-8 → ArrayBuffer
    const bytes: number[] = [];
    for (let i = 0; i < data.length; i++) {
      const c = data.charCodeAt(i);
      if (c < 128) {
        bytes.push(c);
      } else if (c < 2048) {
        bytes.push(0xc0 | (c >> 6));
        bytes.push(0x80 | (c & 0x3f));
      } else if (c < 65536) {
        bytes.push(0xe0 | (c >> 12));
        bytes.push(0x80 | ((c >> 6) & 0x3f));
        bytes.push(0x80 | (c & 0x3f));
      }
    }
    const buf = new Uint8Array(bytes.length);
    for (let i = 0; i < bytes.length; i++) {
      buf[i] = bytes[i];
    }
    await this.socket.send({ data: buf.buffer });
  }

  /** 接收数据 */
  private onDataReceived(data: socket.SocketMessageInfo): void {
    // 手动解码 UTF-8
    const bytes = new Uint8Array(data.message);
    let text = '';
    for (let i = 0; i < bytes.length; i++) {
      text += String.fromCharCode(bytes[i]);
    }
    this.recvBuffer += text;

    // 按行处理
    while (true) {
      const idx = this.recvBuffer.indexOf('\n');
      if (idx < 0) {
        break;
      }
      let line = this.recvBuffer.substring(0, idx);
      this.recvBuffer = this.recvBuffer.substring(idx + 1);
      // 去除 \r
      if (line.endsWith('\r')) {
        line = line.substring(0, line.length - 1);
      }
      if (line.length > 0) {
        this.processLine(line);
      }
    }
  }

  /** 处理一行数据 */
  private processLine(line: string): void {
    // APRS-IS 数据格式: :source>path:data  或  #status
    if (line.startsWith('#')) {
      // 服务器状态消息，忽略
      return;
    }

    // 解析源呼号
    const gtIdx = line.indexOf('>');
    if (gtIdx < 0) {
      return;
    }
    const srcCall = line.substring(0, gtIdx).trim();
    let rest = line.substring(gtIdx + 1);

    // 分离路径和数据
    const colonIdx = rest.indexOf(':');
    if (colonIdx < 0) {
      return;
    }
    const path = rest.substring(0, colonIdx);
    const data = rest.substring(colonIdx + 1);

    // 更新站点缓存
    this.updateStation(srcCall, path);

    // 根据数据类型解析
    if (data.length === 0) {
      return;
    }

    const dataType = data.charAt(0);

    // 位置报告 (! = 实时位置, = = 实时位置含时间, / = 带时间戳位置, @ = 消息位置, > = 状态, : = 消息)
    if (dataType === '!' || dataType === '=' || dataType === '/' || dataType === '@') {
      const pos = AprsService.parsePosition(srcCall, data);
      if (pos !== null) {
        this.updateStationPosition(srcCall, pos);
        if (this.onPosition !== null) {
          this.onPosition(pos);
        }
      }
    } else if (dataType === ':') {
      const msg = AprsService.parseMessage(srcCall, data);
      if (msg !== null) {
        if (this.onMessage !== null) {
          this.onMessage(msg);
        }
      }
    } else if (dataType === ';') {
      // 对象
      const pos = AprsService.parseObject(srcCall, data);
      if (pos !== null) {
        this.updateStationPosition(srcCall, pos);
        if (this.onPosition !== null) {
          this.onPosition(pos);
        }
      }
    } else if (dataType === '>') {
      // 状态报告
      this.updateStationStatus(srcCall, data.substring(1));
    }
  }

  /** 解析位置报告 */
  static parsePosition(callsign: string, data: string): AprsPosition | null {
    // 格式: =DDMM.hhN/DDDMM.hhWsymbolTablesymbol comment
    // 或: =/HHMMSS/DDMM.hhN/DDDMM.hhW-Phaser
    let body = data;
    let timestamp = Date.now();

    // 带时间戳的位置 (/ 或 @)
    if (body.charAt(0) === '/' || body.charAt(0) === '@') {
      // 时间戳 6 或 7 字符后跟 z/h/
      if (body.length < 8) {
        return null;
      }
      body = body.substring(7); // 跳过类型+时间戳
    } else {
      body = body.substring(1); // 跳过 ! 或 =
    }

    // 位置格式: DDMM.hhN/DDDMM.hhW
    // 北纬: DDMM.hh (8字符)
    // 经度: DDDMM.hh (9字符)
    if (body.length < 19) {
      return null;
    }

    const latStr = body.substring(0, 7);
    const latDir = body.charAt(7);
    const symTable = body.charAt(8);
    const lonStr = body.substring(9, 18);
    const lonDir = body.charAt(18);
    const symCode = body.charAt(19);

    const lat = AprsService.parseLat(latStr, latDir);
    const lon = AprsService.parseLon(lonStr, lonDir);

    if (lat === null || lon === null) {
      return null;
    }

    const comment = body.length > 20 ? body.substring(20) : '';
    const symbol = symTable + symCode;

    // 解析高度和速度（从comment中）
    let altitude = 0;
    let speed = 0;
    let course = 0;

    // 高度格式 /A=00123
    const altIdx = comment.indexOf('/A=');
    if (altIdx >= 0 && altIdx + 8 <= comment.length) {
      const altStr = comment.substring(altIdx + 3, altIdx + 8);
      altitude = parseInt(altStr, 10) * 0.3048; // 英尺转米
    }

    // 速度和方向格式: /course/speed（在comment开头）
    // CSE/SPD 格式: DDD/DDD
    if (comment.length >= 7 && comment.charAt(0) >= '0' && comment.charAt(0) <= '9' && comment.charAt(3) === '/') {
      const cseStr = comment.substring(0, 3);
      const spdStr = comment.substring(4, 7);
      const cseVal = parseInt(cseStr, 10);
      const spdVal = parseInt(spdStr, 10);
      if (!isNaN(cseVal) && !isNaN(spdVal)) {
        course = cseVal;
        speed = spdVal * 1.852; // 节转 km/h
      }
    }

    return {
      callsign: callsign,
      lat: lat,
      lon: lon,
      symbol: symbol,
      comment: comment,
      altitude: altitude,
      speed: speed,
      course: course,
      timestamp: timestamp,
      rawPacket: data
    };
  }

  /** 解析消息 */
  static parseMessage(from: string, data: string): AprsMessage | null {
    // 格式: :ADDRESSEE:text
    if (data.length < 10) {
      return null;
    }
    // 跳过冒号
    const body = data.substring(1);
    // 接收方呼号 9 字符（补空格）
    const toCall = body.substring(0, 9).trim();
    const rest = body.substring(9);
    // 消息编号 {{数字}}
    let msgNo = '';
    let text = rest;
    const braceIdx = rest.lastIndexOf('{');
    if (braceIdx >= 0) {
      msgNo = rest.substring(braceIdx + 1).trim();
      text = rest.substring(0, braceIdx).trim();
    }

    return {
      from: from,
      to: toCall,
      text: text,
      msgNo: msgNo,
      timestamp: Date.now()
    };
  }

  /** 解析对象 */
  static parseObject(callsign: string, data: string): AprsPosition | null {
    // 格式: ;OBJECTNAME*DDMM.hhN/DDDMM.hhW-symbol comment
    if (data.length < 31) {
      return null;
    }
    // 跳过 ; 和 9 字符对象名 + 1 字符状态(*或_)
    const body = data.substring(11); // 跳过 ; + 9字符名 + 1字符状态
    // 此时是位置格式
    return AprsService.parsePosition(callsign, '=' + body);
  }

  /** 解析纬度: DDMM.hhN */
  private static parseLat(str: string, dir: string): number | null {
    if (str.length !== 7) {
      return null;
    }
    const dd = parseInt(str.substring(0, 2), 10);
    const mm = parseFloat(str.substring(2, 4) + '.' + str.substring(5, 7));
    if (isNaN(dd) || isNaN(mm)) {
      return null;
    }
    let lat = dd + mm / 60;
    if (dir === 'S') {
      lat = -lat;
    } else if (dir !== 'N') {
      return null;
    }
    return lat;
  }

  /** 解析经度: DDDMM.hhE */
  private static parseLon(str: string, dir: string): number | null {
    if (str.length !== 8) {
      return null;
    }
    const ddd = parseInt(str.substring(0, 3), 10);
    const mm = parseFloat(str.substring(3, 5) + '.' + str.substring(6, 8));
    if (isNaN(ddd) || isNaN(mm)) {
      return null;
    }
    let lon = ddd + mm / 60;
    if (dir === 'W') {
      lon = -lon;
    } else if (dir !== 'E') {
      return null;
    }
    return lon;
  }

  /** 更新站点信息 */
  private updateStation(call: string, path: string): void {
    let st = this.stations.get(call);
    if (st === undefined) {
      st = {
        callsign: call,
        position: null,
        lastHeard: Date.now(),
        packets: 1,
        isDirect: this.isDirectPath(path),
        path: path
      };
      this.stations.set(call, st);
    } else {
      st.lastHeard = Date.now();
      st.packets++;
      st.isDirect = this.isDirectPath(path);
      st.path = path;
    }
  }

  /** 更新站点位置 */
  private updateStationPosition(call: string, pos: AprsPosition): void {
    let st = this.stations.get(call);
    if (st === undefined) {
      st = {
        callsign: call,
        position: pos,
        lastHeard: Date.now(),
        packets: 1,
        isDirect: false,
        path: ''
      };
      this.stations.set(call, st);
    } else {
      st.position = pos;
      st.lastHeard = Date.now();
    }
  }

  /** 更新站点状态 */
  private updateStationStatus(call: string, status: string): void {
    let st = this.stations.get(call);
    if (st === undefined) {
      st = {
        callsign: call,
        position: null,
        lastHeard: Date.now(),
        packets: 1,
        isDirect: false,
        path: ''
      };
      this.stations.set(call, st);
    }
    if (st.position === null) {
      st.position = {
        callsign: call,
        lat: 0,
        lon: 0,
        symbol: '',
        comment: status,
        altitude: 0,
        speed: 0,
        course: 0,
        timestamp: Date.now(),
        rawPacket: '>' + status
      };
    } else {
      st.position.comment = status;
    }
  }

  /** 判断是否直跳路径（无 WIDE 数字中继） */
  private isDirectPath(path: string): boolean {
    if (path.indexOf('TCPIP') >= 0) {
      return false;
    }
    if (path.indexOf('WIDE') >= 0 || path.indexOf('WIDE2') >= 0) {
      return false;
    }
    return true;
  }

  /** 发送位置信标 */
  async sendPositionBeacon(lat: number, lon: number, comment: string, symbolTable: string, symbolCode: string): Promise<boolean> {
    if (this.callsign === '' || this.status !== 'connected') {
      return false;
    }
    // 格式: CALLSIGN>APZHLN,TCPIP*:=DDMM.hhN/DDDMM.hhW-symbol comment
    const latStr = AprsService.formatLat(lat);
    const lonStr = AprsService.formatLon(lon);
    const beacon = '=' + latStr + symbolTable + lonStr + symbolCode + comment;
    const packet = this.callsign + '>APZHLN,TCPIP*:' + beacon + '\r\n';
    await this.sendRaw(packet);
    return true;
  }

  /** 发送网格信标 */
  async sendGridBeacon(grid: string, comment: string): Promise<boolean> {
    if (this.callsign === '' || this.status !== 'connected') {
      return false;
    }
    // 从网格推算经纬度
    const ll = gridToLatLng(grid);
    return this.sendPositionBeacon(ll.lat, ll.lon, comment, '/', '-');
  }

  /** 发送状态消息 */
  async sendStatus(text: string): Promise<boolean> {
    if (this.callsign === '' || this.status !== 'connected') {
      return false;
    }
    const packet = this.callsign + '>APZHLN,TCPIP*:>' + text + '\r\n';
    await this.sendRaw(packet);
    return true;
  }

  /** 发送 APRS 消息 */
  async sendTextMessage(toCall: string, text: string): Promise<boolean> {
    if (this.callsign === '' || this.status !== 'connected') {
      return false;
    }
    // 接收方呼号补空格到 9 字符
    let padded = toCall;
    while (padded.length < 9) {
      padded += ' ';
    }
    const msgNo = Date.now().toString().substring(8);
    const packet = this.callsign + '>APZHLN,TCPIP*::' + padded + ':' + text + '{' + msgNo + '\r\n';
    await this.sendRaw(packet);
    return true;
  }

  /** 格式化纬度为 APRS 格式: DDMM.hhN */
  static formatLat(lat: number): string {
    const dir = lat >= 0 ? 'N' : 'S';
    const absLat = Math.abs(lat);
    const dd = Math.floor(absLat);
    const mm = (absLat - dd) * 60;
    const mmStr = AprsService.formatDMS(mm);
    const ddStr = dd < 10 ? '0' + dd.toString() : dd.toString();
    return ddStr + mmStr + dir;
  }

  /** 格式化经度为 APRS 格式: DDDMM.hhE */
  static formatLon(lon: number): string {
    const dir = lon >= 0 ? 'E' : 'W';
    const absLon = Math.abs(lon);
    const ddd = Math.floor(absLon);
    const mm = (absLon - ddd) * 60;
    const mmStr = AprsService.formatDMS(mm);
    let dddStr = ddd.toString();
    while (dddStr.length < 3) {
      dddStr = '0' + dddStr;
    }
    return dddStr + mmStr + dir;
  }

  /** 格式化分度数为 MM.hh */
  private static formatDMS(minutes: number): string {
    const mm = Math.floor(minutes);
    const hh = Math.round((minutes - mm) * 100);
    const mmStr = mm < 10 ? '0' + mm.toString() : mm.toString();
    const hhStr = hh < 10 ? '0' + hh.toString() : hh.toString();
    return mmStr + '.' + hhStr;
  }

  /** 计算 APRS-IS passcode（基于呼号的哈希算法） */
  static calculatePasscode(callsign: string): number {
    // 去除 SSID
    let call = callsign.toUpperCase();
    const dashIdx = call.indexOf('-');
    if (dashIdx >= 0) {
      call = call.substring(0, dashIdx);
    }
    // 补齐到 10 字符
    while (call.length < 10) {
      call += '\0';
    }
    let hash = 0x73e2;
    let i = 0;
    while (i < 10) {
      hash ^= call.charCodeAt(i) << 8;
      if (i + 1 < call.length) {
        hash ^= call.charCodeAt(i + 1);
      }
      i += 2;
    }
    hash = hash & 0x7fff;
    return hash;
  }

  /** 清空站点缓存 */
  clearStations(): void {
    this.stations.clear();
  }

  /** 格式化时间显示 */
  static formatLastHeard(timestamp: number): string {
    const diff = Math.floor((Date.now() - timestamp) / 1000);
    if (diff < 60) {
      return diff + '秒前';
    } else if (diff < 3600) {
      return Math.floor(diff / 60) + '分钟前';
    } else if (diff < 86400) {
      return Math.floor(diff / 3600) + '小时前';
    } else {
      return Math.floor(diff / 86400) + '天前';
    }
  }
}
