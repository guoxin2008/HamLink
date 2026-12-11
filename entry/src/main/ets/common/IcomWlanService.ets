/**
 * IcomWlanService — ICOM 电台 WLAN（RS-BA1 / Network）控制服务
 *
 * 只保留 ICOM 网络控制，替代原蓝牙 / USB / TCP 多协议实现。
 * 协议要点（参考 kappanhang / wfview 的公开实现）：
 *   控制端口 50001：pkt3/pkt4 探测 → pkt6 就绪 → login(0x80 包) → auth → 申请串口/音频
 *   串口端口 50002：CI-V 帧通过 pkt0 数据包传输（0xC1 封装）
 *   音频端口 50003：48kHz 立体声 PCM，下混 + 降采样到 12kHz 单声道供 FT8 解码
 *
 * 所有 UDP 包统一 16 字节头：
 *   [长度 4 LE][类型 2 LE][序号 2 LE][本地 SID 4 BE][远端 SID 4 BE][payload]
 */
import { socket } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { SecureStore } from './SecureStore';

const CONTROL_PORT = 50001;
const SERIAL_PORT = 50002;
const AUDIO_PORT = 50003;
const AUDIO_SAMPLE_RATE = 48000;

/** WLAN 连接配置 */
export interface IcomWlanConfig {
  host: string;          // 电台 IP
  username: string;      // 电台 Network User ID
  password: string;      // 电台 Network Password
  model: string;         // 机型（用于握手与 CI-V 地址）
  civAddress: number;    // CI-V 地址
  controlPort: number;
  serialPort: number;
  audioPort: number;
}

export type WlanStatusCallback = (connected: boolean, message: string) => void;
export type WlanCivCallback = (frame: Uint8Array) => void;
export type WlanAudioCallback = (pcm12k: Int16Array) => void;

/** passcode 混淆表（字符 32..126） */
const PASSCODE_TABLE: number[] = [
  0x47, 0x5d, 0x4c, 0x42, 0x66, 0x20, 0x23, 0x46, 0x4e, 0x57, 0x45, 0x3d, 0x67, 0x76, 0x60, 0x41,
  0x62, 0x39, 0x59, 0x2d, 0x68, 0x7e, 0x7c, 0x65, 0x7d, 0x49, 0x29, 0x72, 0x73, 0x78, 0x21, 0x6e,
  0x5a, 0x5e, 0x4a, 0x3e, 0x71, 0x2c, 0x2a, 0x54, 0x3c, 0x3a, 0x63, 0x4f, 0x43, 0x75, 0x27, 0x79,
  0x5b, 0x35, 0x70, 0x48, 0x6b, 0x56, 0x6f, 0x34, 0x32, 0x6c, 0x30, 0x61, 0x6d, 0x7b, 0x2f, 0x4b,
  0x64, 0x38, 0x2b, 0x2e, 0x50, 0x40, 0x3f, 0x55, 0x33, 0x37, 0x25, 0x77, 0x24, 0x26, 0x74, 0x6a,
  0x28, 0x53, 0x4d, 0x69, 0x22, 0x5c, 0x44, 0x31, 0x36, 0x58, 0x3b, 0x7a, 0x51, 0x5f, 0x52
];

/** 文本口令混淆（与电台端一致的 passcode 算法） */
function passcode(text: string): Uint8Array {
  const out = new Uint8Array(16);
  const len = Math.min(text.length, 16);
  for (let i = 0; i < len; i++) {
    let p = text.charCodeAt(i) + i;
    if (p > 126) {
      p = 32 + p % 127;
    }
    if (p < 32) {
      p = 32;
    }
    out[i] = PASSCODE_TABLE[p - 32];
  }
  return out;
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve) => {
    setTimeout(resolve, ms);
  });
}

function writeU32Le(out: Uint8Array, off: number, v: number): void {
  out[off] = v & 0xFF;
  out[off + 1] = (v >> 8) & 0xFF;
  out[off + 2] = 0;
  out[off + 3] = 0;
}

function writeSidBe(out: Uint8Array, off: number, v: number): void {
  out[off] = Math.floor(v / 16777216) % 256;
  out[off + 1] = Math.floor(v / 65536) % 256;
  out[off + 2] = Math.floor(v / 256) % 256;
  out[off + 3] = v % 256;
}

function readU32Be(data: Uint8Array, off: number): number {
  return data[off] * 16777216 + data[off + 1] * 65536 + data[off + 2] * 256 + data[off + 3];
}

function readU16Le(data: Uint8Array, off: number): number {
  return data[off] + data[off + 1] * 256;
}

function startsWith(data: Uint8Array, prefix: number[]): boolean {
  if (data.length < prefix.length) {
    return false;
  }
  for (let i = 0; i < prefix.length; i++) {
    if (data[i] !== prefix[i]) {
      return false;
    }
  }
  return true;
}

function modelBytes(model: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < 8; i++) {
    out.push(i < model.length ? model.charCodeAt(i) & 0xFF : 0);
  }
  return out;
}

/** 单条 UDP 流（控制 / 串口 / 音频），承担探测、心跳、分包与重传 */
class WlanStream {
  readonly name: string;
  readonly localPort: number;
  readonly remoteHost: string;
  readonly remotePort: number;
  private sock: socket.UDPSocket | null = null;
  localSid: number = 0;
  remoteSid: number = 0;
  private txSeq: number = 1;
  private innerSeq: number = 1;
  private pkt7Seq: number = 1;
  private pkt7InnerSeq: number = 0x8304;
  private rxQueue: Uint8Array[] = [];
  private txBuf: TxEntry[] = [];
  private idleTimer: number = -1;
  private pingTimer: number = -1;
  private closed: boolean = false;
  onPacket: ((pkt: Uint8Array) => void) | null = null;

  constructor(name: string, localPort: number, host: string, remotePort: number) {
    this.name = name;
    this.localPort = localPort;
    this.remoteHost = host;
    this.remotePort = remotePort;
    this.localSid = (Math.floor(Math.random() * 0x00FFFFFF) + 1) & 0x00FFFFFF;
    this.localSid = this.localSid * 256 + (localPort & 0xFF);
  }

  async open(): Promise<boolean> {
    try {
      const udp = socket.constructUDPSocketInstance();
      udp.on('message', (info: socket.SocketMessageInfo) => {
        this.handleMessage(info);
      });
      await udp.bind({ address: '0.0.0.0', port: this.localPort });
      this.sock = udp;
      return true;
    } catch (e) {
      const err = e as BusinessError;
      throw new Error(this.name + ' 端口绑定失败: ' + err.message);
    }
  }

  private handleMessage(info: socket.SocketMessageInfo): void {
    if (this.closed) {
      return;
    }
    const data = new Uint8Array(info.message);
    if (data.length === 21 && data[1] === 0x00 && data[2] === 0x00 && data[3] === 0x00 &&
      data[4] === 0x07 && data[5] === 0x00) {
      this.handlePing(data);
      return;
    }
    if (data.length === 16 && data[4] === 0x01 && data[5] === 0x00) {
      this.retransmit(readU16Le(data, 6));
      return;
    }
    if (data.length >= 20 && data[4] === 0x18 && data[5] === 0x01) {
      this.handleRetransmitRanges(data);
      return;
    }
    if (this.rxQueue.length >= 96) {
      this.rxQueue.shift();
    }
    this.rxQueue.push(data);
    if (this.onPacket !== null) {
      this.onPacket(data);
    }
  }

  private handlePing(data: Uint8Array): void {
    if (data[16] === 0x00) {
      this.sendPingReply([data[17], data[18], data[19], data[20]], readU16Le(data, 6));
    }
  }

  private sendPingReply(replyId: number[], seq: number): void {
    const pkt = this.build(0x07, seq, [0x01, replyId[0], replyId[1], replyId[2], replyId[3]]);
    this.send(pkt);
  }

  private retransmit(seq: number): void {
    for (let i = 0; i < this.txBuf.length; i++) {
      if (this.txBuf[i].seq === seq) {
        this.send(this.txBuf[i].data);
        this.send(this.txBuf[i].data);
        return;
      }
    }
  }

  private handleRetransmitRanges(data: Uint8Array): void {
    let off = 16;
    while (off + 4 <= data.length) {
      const start = readU16Le(data, off);
      const end = readU16Le(data, off + 2);
      for (let s = start; s <= end; s++) {
        this.retransmit(s);
      }
      off += 4;
    }
  }

  build(type: number, seq: number, extra: number[]): Uint8Array {
    const total = 16 + extra.length;
    const out = new Uint8Array(total);
    writeU32Le(out, 0, total);
    out[4] = type & 0xFF;
    out[5] = (type >> 8) & 0xFF;
    out[6] = seq & 0xFF;
    out[7] = (seq >> 8) & 0xFF;
    writeSidBe(out, 8, this.localSid);
    writeSidBe(out, 12, this.remoteSid);
    for (let i = 0; i < extra.length; i++) {
      out[16 + i] = extra[i];
    }
    return out;
  }

  async send(pkt: Uint8Array): Promise<void> {
    if (this.sock === null) {
      return;
    }
    const buf: ArrayBuffer = new ArrayBuffer(pkt.byteLength);
    new Uint8Array(buf).set(pkt);
    try {
      await this.sock.send({
        data: buf,
        address: { address: this.remoteHost, port: this.remotePort, family: 1 }
      });
    } catch (e) {
      // 网络瞬时错误忽略，等待下一次心跳
    }
  }

  async sendTracked(pkt: Uint8Array): Promise<void> {
    pkt[6] = this.txSeq & 0xFF;
    pkt[7] = (this.txSeq >> 8) & 0xFF;
    const entry = new TxEntry();
    entry.seq = this.txSeq & 0xFFFF;
    entry.data = pkt;
    this.txBuf.push(entry);
    if (this.txBuf.length > 64) {
      this.txBuf.shift();
    }
    this.txSeq = (this.txSeq + 1) & 0xFFFF;
    await this.send(pkt);
  }

  nextInnerSeq(): number {
    const v = this.innerSeq;
    this.innerSeq = (this.innerSeq + 1) & 0xFFFF;
    return v;
  }

  /** pkt3/pkt4/pkt6 探测握手 */
  async handshake(): Promise<boolean> {
    const p3 = this.build(0x03, 0, []);
    await this.send(p3);
    await this.send(p3);
    const p4 = await this.waitFor(16, [0x10, 0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00], 1500);
    if (p4 === null) {
      return false;
    }
    this.remoteSid = readU32Be(p4, 8);
    const p6 = this.build(0x06, 1, []);
    await this.send(p6);
    await this.send(p6);
    const p6r = await this.waitFor(16, [0x10, 0x00, 0x00, 0x00, 0x06, 0x00, 0x01, 0x00], 1500);
    return p6r !== null;
  }

  async waitFor(len: number, prefix: number[], timeoutMs: number): Promise<Uint8Array | null> {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline && !this.closed) {
      for (let i = 0; i < this.rxQueue.length; i++) {
        const q = this.rxQueue[i];
        if ((len < 0 || q.length === len) && startsWith(q, prefix)) {
          this.rxQueue.splice(i, 1);
          return q;
        }
      }
      await sleep(15);
    }
    return null;
  }

  async waitAnyLength(len: number, timeoutMs: number): Promise<Uint8Array | null> {
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline && !this.closed) {
      for (let i = 0; i < this.rxQueue.length; i++) {
        if (this.rxQueue[i].length === len) {
          const q = this.rxQueue[i];
          this.rxQueue.splice(i, 1);
          return q;
        }
      }
      await sleep(15);
    }
    return null;
  }

  startPing(firstSeq: number): void {
    this.pkt7Seq = firstSeq;
    if (this.pingTimer >= 0) {
      return;
    }
    this.pingTimer = setInterval(() => {
      const id: number[] = [Math.floor(Math.random() * 256), this.pkt7InnerSeq & 0xFF,
        (this.pkt7InnerSeq >> 8) & 0xFF, 0x06];
      this.pkt7InnerSeq = (this.pkt7InnerSeq + 1) & 0xFFFF;
      const pkt = this.build(0x07, this.pkt7Seq, [0x00, id[0], id[1], id[2], id[3]]);
      this.pkt7Seq = (this.pkt7Seq + 1) & 0xFFFF;
      this.send(pkt);
    }, 3000);
  }

  startIdle(): void {
    if (this.idleTimer >= 0) {
      return;
    }
    this.idleTimer = setInterval(() => {
      const pkt = this.build(0x00, 0, []);
      this.sendTracked(pkt);
    }, 200);
  }

  async stop(): Promise<void> {
    this.closed = true;
    if (this.idleTimer >= 0) {
      clearInterval(this.idleTimer);
      this.idleTimer = -1;
    }
    if (this.pingTimer >= 0) {
      clearInterval(this.pingTimer);
      this.pingTimer = -1;
    }
    if (this.remoteSid !== 0) {
      const disc = this.build(0x05, 0, []);
      await this.send(disc);
      await this.send(disc);
    }
    if (this.sock !== null) {
      try {
        this.sock.off('message');
        await this.sock.close();
      } catch (e) {
        // 忽略关闭异常
      }
      this.sock = null;
    }
    this.rxQueue = [];
    this.txBuf = [];
  }
}

class TxEntry {
  seq: number = 0;
  data: Uint8Array = new Uint8Array(0);
}

export class IcomWlanService {
  private static instance: IcomWlanService | null = null;
  private control: WlanStream | null = null;
  private serial: WlanStream | null = null;
  private audio: WlanStream | null = null;
  private connected: boolean = false;
  private config: IcomWlanConfig | null = null;
  private statusCb: WlanStatusCallback | null = null;
  private civCb: WlanCivCallback | null = null;
  private audioCb: WlanAudioCallback | null = null;
  private civQueue: Uint8Array[] = [];
  private authId: Uint8Array = new Uint8Array(6);
  private a8Id: Uint8Array = new Uint8Array(16);
  private gotA8: boolean = false;
  private rxPhase: number = 0;
  private audioFrames: number = 0;

  static getInstance(): IcomWlanService {
    if (IcomWlanService.instance === null) {
      IcomWlanService.instance = new IcomWlanService();
    }
    return IcomWlanService.instance;
  }

  onStatus(cb: WlanStatusCallback): void {
    this.statusCb = cb;
  }

  onCiv(cb: WlanCivCallback): void {
    this.civCb = cb;
  }

  onAudio(cb: WlanAudioCallback): void {
    this.audioCb = cb;
  }

  isConnected(): boolean {
    return this.connected;
  }

  getConfig(): IcomWlanConfig | null {
    return this.config;
  }

  private notify(connected: boolean, message: string): void {
    this.connected = connected;
    if (this.statusCb !== null) {
      this.statusCb(connected, message);
    }
  }

  /** 建立 WLAN 连接（完整握手） */
  async connect(cfg: IcomWlanConfig): Promise<boolean> {
    if (this.connected) {
      await this.disconnect();
    }
    this.config = cfg;
    this.gotA8 = false;
    this.authId = new Uint8Array(6);
    this.a8Id = new Uint8Array(16);
    try {
      this.notify(false, '连接控制端口…');
      this.control = new WlanStream('control', cfg.controlPort, cfg.host, cfg.controlPort);
      this.control.onPacket = (pkt: Uint8Array) => {
        this.handleControlPacket(pkt);
      };
      await this.control.open();
      if (!await this.control.handshake()) {
        await this.cleanupStreams();
        this.notify(false, '电台无响应，请检查 IP 与网络');
        return false;
      }
      this.notify(false, '登录中…');
      if (!await this.login()) {
        await this.cleanupStreams();
        return false;
      }
      this.notify(false, '申请音频/串口通道…');
      if (!await this.requestSerialAudio()) {
        await this.cleanupStreams();
        this.notify(false, '串口通道申请失败');
        return false;
      }
      this.notify(false, '打开 CI-V 通道…');
      if (!await this.openSerial()) {
        await this.cleanupStreams();
        this.notify(false, 'CI-V 通道打开失败');
        return false;
      }
      await this.openAudio();
      this.notify(true, `已连接 ${cfg.model} @ ${cfg.host}`);
      return true;
    } catch (e) {
      await this.cleanupStreams();
      this.notify(false, '连接失败: ' + (e as Error).message);
      return false;
    }
  }

  /** 登录：发送 0x80 登录包，校验回复，完成两次 auth */
  private async login(): Promise<boolean> {
    const st = this.control;
    const cfg = this.config;
    if (st === null || cfg === null) {
      return false;
    }
    const extra = this.emptyExtra(112);
    extra[3] = 0x70;
    extra[4] = 0x01;
    extra[10] = Math.floor(Math.random() * 256);
    extra[11] = Math.floor(Math.random() * 256);
    const user = passcode(cfg.username);
    const pass = passcode(cfg.password);
    for (let i = 0; i < 16; i++) {
      extra[48 + i] = user[i];
      extra[64 + i] = pass[i];
    }
    const pc = [0x69, 0x63, 0x6f, 0x6d, 0x2d, 0x70, 0x63, 0x00]; // icom-pc
    for (let i = 0; i < 8; i++) {
      extra[80 + i] = pc[i];
    }
    // 登录包使用 inner seq 0，后续 auth 从 1 开始
    const seq = st.nextInnerSeq();
    extra[7] = seq & 0xFF;
    extra[8] = (seq >> 8) & 0xFF;
    await st.sendTracked(st.build(0x00, 0, extra));

    const reply = await st.waitFor(96, [0x60, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x00], 2500);
    if (reply === null) {
      this.notify(false, '登录超时');
      return false;
    }
    if (reply[48] === 0xFF && reply[49] === 0xFF && reply[50] === 0xFF && reply[51] === 0xFE) {
      this.notify(false, '用户名或密码错误');
      return false;
    }
    for (let i = 0; i < 6; i++) {
      this.authId[i] = reply[26 + i];
    }
    st.startPing(2);
    // 第一次 auth（magic 0x02）
    await st.sendTracked(this.buildAuth(st, 0x02));
    st.startIdle();
    // 第二次 auth（magic 0x05）
    await st.sendTracked(this.buildAuth(st, 0x05));
    if (!await this.waitAuthOk(st)) {
      this.notify(false, '鉴权失败，请重启电台后重试');
      return false;
    }
    return true;
  }

  private async waitAuthOk(st: WlanStream): Promise<boolean> {
    const deadline = Date.now() + 3500;
    while (Date.now() < deadline) {
      const r = await st.waitFor(64, [0x40, 0x00, 0x00, 0x00, 0x00, 0x00], 400);
      if (r !== null && r[21] === 0x05) {
        return true;
      }
    }
    return false;
  }

  private buildAuth(st: WlanStream, magic: number): Uint8Array {
    const extra = this.emptyExtra(48);
    extra[3] = 0x30;
    extra[4] = 0x01;
    extra[5] = magic;
    const seq = st.nextInnerSeq();
    extra[7] = seq & 0xFF;
    extra[8] = (seq >> 8) & 0xFF;
    for (let i = 0; i < 6; i++) {
      extra[10 + i] = this.authId[i];
    }
    return st.build(0x00, 0, extra);
  }

  /** 申请串口 + 音频通道，等待 0x90 回复 */
  private async requestSerialAudio(): Promise<boolean> {
    const st = this.control;
    const cfg = this.config;
    if (st === null || cfg === null) {
      return false;
    }
    if (!this.gotA8) {
      const a8 = await st.waitFor(168, [0xa8, 0x00, 0x00, 0x00, 0x00, 0x00], 2000);
      if (a8 !== null) {
        for (let i = 0; i < 16; i++) {
          this.a8Id[i] = a8[66 + i];
        }
        this.gotA8 = true;
      }
    }
    const extra = this.emptyExtra(128);
    extra[3] = 0x80;
    extra[4] = 0x01;
    extra[5] = 0x03;
    const seq = st.nextInnerSeq();
    extra[7] = seq & 0xFF;
    extra[8] = (seq >> 8) & 0xFF;
    for (let i = 0; i < 6; i++) {
      extra[10 + i] = this.authId[i];
    }
    for (let i = 0; i < 16; i++) {
      extra[16 + i] = this.a8Id[i];
    }
    const mb = modelBytes(cfg.model);
    for (let i = 0; i < 8; i++) {
      extra[48 + i] = mb[i];
    }
    const user = passcode(cfg.username);
    for (let i = 0; i < 16; i++) {
      extra[80 + i] = user[i];
    }
    const rate = AUDIO_SAMPLE_RATE;
    extra[96] = 0x01;
    extra[97] = 0x01;
    extra[98] = 0x04;
    extra[99] = 0x04;
    extra[100] = 0x00;
    extra[101] = 0x00;
    extra[102] = (rate >> 8) & 0xFF;
    extra[103] = rate & 0xFF;
    extra[104] = 0x00;
    extra[105] = 0x00;
    extra[106] = (rate >> 8) & 0xFF;
    extra[107] = rate & 0xFF;
    extra[108] = 0x00;
    extra[109] = 0x00;
    extra[110] = (cfg.serialPort >> 8) & 0xFF;
    extra[111] = cfg.serialPort & 0xFF;
    extra[112] = 0x00;
    extra[113] = 0x00;
    extra[114] = (cfg.audioPort >> 8) & 0xFF;
    extra[115] = cfg.audioPort & 0xFF;
    extra[118] = 0x00;
    extra[119] = 0xC8;
    extra[120] = 0x01;
    await st.sendTracked(st.build(0x00, 0, extra));

    const reply = await st.waitFor(144, [0x90, 0x00, 0x00, 0x00, 0x00, 0x00], 4000);
    if (reply === null) {
      return false;
    }
    return reply[96] === 1;
  }

  /** 打开 CI-V 串口流 */
  private async openSerial(): Promise<boolean> {
    const cfg = this.config;
    if (cfg === null) {
      return false;
    }
    const st = new WlanStream('serial', cfg.serialPort, cfg.host, cfg.serialPort);
    st.onPacket = (pkt: Uint8Array) => {
      this.handleSerialPacket(pkt);
    };
    await st.open();
    if (!await st.handshake()) {
      return false;
    }
    st.startPing(1);
    st.startIdle();
    const openExtra = [0xc0, 0x01, 0x00, 0x00, 0x00, 0x05];
    await st.sendTracked(st.build(0x00, 0, openExtra));
    await sleep(200);
    this.serial = st;
    return true;
  }

  /** 打开音频流（仅接收；失败不影响 CAT 控制） */
  private async openAudio(): Promise<void> {
    const cfg = this.config;
    if (cfg === null) {
      return;
    }
    try {
      const st = new WlanStream('audio', cfg.audioPort, cfg.host, cfg.audioPort);
      st.onPacket = (pkt: Uint8Array) => {
        this.handleAudioPacket(pkt);
      };
      await st.open();
      if (await st.handshake()) {
        st.startPing(1);
        this.audio = st;
      } else {
        await st.stop();
      }
    } catch (e) {
      this.audio = null;
    }
  }

  private handleControlPacket(pkt: Uint8Array): void {
    if (pkt.length === 168 && startsWith(pkt, [0xa8, 0x00, 0x00, 0x00, 0x00, 0x00])) {
      for (let i = 0; i < 16; i++) {
        this.a8Id[i] = pkt[66 + i];
      }
      this.gotA8 = true;
    }
  }

  private handleSerialPacket(pkt: Uint8Array): void {
    if (pkt.length >= 22 && pkt[16] === 0xc1 && (pkt[0] - 0x15) === pkt[17]) {
      const civ = pkt.slice(21);
      if (this.civQueue.length >= 32) {
        this.civQueue.shift();
      }
      this.civQueue.push(civ);
      if (this.civCb !== null) {
        this.civCb(civ);
      }
    }
  }

  private handleAudioPacket(pkt: Uint8Array): void {
    if (pkt.length < 580) {
      return;
    }
    const isLong = pkt[0] === 0x6c && pkt[1] === 0x05;
    const isShort = pkt[0] === 0x44 && pkt[1] === 0x02;
    if (!isLong && !isShort) {
      return;
    }
    if (pkt.length <= 24) {
      return;
    }
    const raw = pkt.slice(24);
    if (raw.byteLength % 2 !== 0) {
      return;
    }
    const stereo = new Int16Array(raw.buffer);
    this.downmix(stereo);
  }

  /** 48kHz 立体声 → 12kHz 单声道 */
  private downmix(stereo: Int16Array): void {
    const frames = Math.floor(stereo.length / 2);
    if (frames === 0) {
      return;
    }
    const out = new Int16Array(Math.ceil(frames / 4) + 1);
    let n = 0;
    for (let i = 0; i < frames; i++) {
      const mixed = Math.round((stereo[i * 2] + stereo[i * 2 + 1]) / 2);
      if (this.rxPhase === 0) {
        out[n] = mixed;
        n++;
      }
      this.rxPhase = (this.rxPhase + 1) % 4;
    }
    if (n > 0 && this.audioCb !== null) {
      this.audioCb(out.slice(0, n));
    }
  }

  /** 发送 CI-V 帧（自动切片到 80 字节以内） */
  async sendCiv(frame: Uint8Array): Promise<boolean> {
    const st = this.serial;
    if (st === null || !this.connected) {
      return false;
    }
    let offset = 0;
    while (offset < frame.length) {
      const len = Math.min(80, frame.length - offset);
      const payload: number[] = [0xc1, len, 0x00, 0x00, 0x00];
      const seq = st.nextInnerSeq();
      payload[3] = (seq >> 8) & 0xFF;
      payload[4] = seq & 0xFF;
      for (let i = 0; i < len; i++) {
        payload.push(frame[offset + i]);
      }
      await st.sendTracked(st.build(0x00, 0, payload));
      offset += len;
      if (offset < frame.length) {
        await sleep(20);
      }
    }
    return true;
  }

  /** 发送 CI-V 并等待指定命令的回复 */
  async transceive(frame: Uint8Array, expectCmd: number, timeoutMs: number): Promise<Uint8Array | null> {
    this.civQueue = [];
    const ok = await this.sendCiv(frame);
    if (!ok) {
      return null;
    }
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      for (let i = 0; i < this.civQueue.length; i++) {
        const f = this.civQueue[i];
        const start = findFrameStart(f);
        if (start >= 0 && start + 4 < f.length && f[start + 4] === expectCmd) {
          this.civQueue.splice(i, 1);
          return f;
        }
      }
      await sleep(20);
    }
    return null;
  }

  async disconnect(): Promise<void> {
    await this.cleanupStreams();
    this.notify(false, '已断开');
  }

  private async cleanupStreams(): Promise<void> {
    const streams: WlanStream[] = [];
    if (this.audio !== null) {
      streams.push(this.audio);
      this.audio = null;
    }
    if (this.serial !== null) {
      streams.push(this.serial);
      this.serial = null;
    }
    if (this.control !== null) {
      streams.push(this.control);
      this.control = null;
    }
    for (let i = 0; i < streams.length; i++) {
      await streams[i].stop();
    }
    this.connected = false;
    this.civQueue = [];
  }

  private emptyExtra(len: number): number[] {
    const arr: number[] = [];
    for (let i = 0; i < len; i++) {
      arr.push(0);
    }
    return arr;
  }

  // ==================== 配置持久化 ====================

  static async saveConfig(ctx: common.UIAbilityContext, cfg: IcomWlanConfig): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('radio_wlan_host', cfg.host);
    await p.put('radio_wlan_user', cfg.username);
    await p.put('radio_wlan_model', cfg.model);
    await p.put('radio_wlan_civ', cfg.civAddress);
    await p.put('radio_wlan_control_port', cfg.controlPort);
    await p.put('radio_wlan_serial_port', cfg.serialPort);
    await p.put('radio_wlan_audio_port', cfg.audioPort);
    await p.flush();
    await SecureStore.put(ctx, 'radio_wlan_password', cfg.password);
  }

  static async loadConfig(ctx: common.UIAbilityContext): Promise<IcomWlanConfig> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const password = await SecureStore.get(ctx, 'radio_wlan_password');
    return {
      host: p.getSync('radio_wlan_host', '') as string,
      username: p.getSync('radio_wlan_user', '') as string,
      password: password,
      model: p.getSync('radio_wlan_model', 'IC-705') as string,
      civAddress: p.getSync('radio_wlan_civ', 0xA4) as number,
      controlPort: p.getSync('radio_wlan_control_port', CONTROL_PORT) as number,
      serialPort: p.getSync('radio_wlan_serial_port', SERIAL_PORT) as number,
      audioPort: p.getSync('radio_wlan_audio_port', AUDIO_PORT) as number
    };
  }
}

function findFrameStart(data: Uint8Array): number {
  for (let i = 0; i < data.length - 4; i++) {
    if (data[i] === 0xFE && data[i + 1] === 0xFE) {
      return i;
    }
  }
  return -1;
}
