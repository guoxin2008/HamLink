/**
 * 五路云同步页（v0.5.1 增强）
 * LoTW / QRZ Logbook / ClubLog / Wavelog / eQSL 统一配置与同步
 * 配置持久化存储，支持单独同步和一键全部同步
 */
import { SyncService, SyncConfig, SyncResult, SyncQsoItem, SyncStationInfo } from '../common/SyncService';
import { QsoAnalyzer } from '../common/QsoAnalyzer';
import { DbService } from '../common/DbService';
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { I18n } from '../common/I18n';

@Component
export struct SyncPage {
  @State cfg: SyncConfig = {
    lotwUser: '', lotwPass: '', lotwP12: '', lotwP12Pass: '',
    qrzKey: '',
    clublogEmail: '', clublogPass: '', clublogCallsign: '', clublogApi: '',
    wavelogUrl: '', wavelogKey: '', wavelogProfile: '',
    eqslUser: '', eqslPass: '',
    autoSyncEnabled: false, autoSyncIntervalMin: 60,
    realtimeClublog: false, realtimeWavelog: false
  };
  @State syncing: boolean = false;
  @State results: SyncResult[] = [];
  @State totalQso: number = 0;
  @State showLotw: boolean = false;
  @State showQrz: boolean = false;
  @State showClublog: boolean = false;
  @State showWavelog: boolean = false;
  @State showEqsl: boolean = false;
  @State certInfo: string = '';
  @State p12Loaded: boolean = false;

  aboutToAppear(): void {
    this.loadConfig();
    this.countQsos();
  }

  private async loadConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.cfg = await SyncService.loadConfig(ctx);
    this.p12Loaded = this.cfg.lotwP12 !== '';
    if (this.p12Loaded && this.cfg.lotwP12Pass !== '') {
      this.verifyCert();
    }
  }

  private async saveConfig(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    this.getUIContext().getPromptAction().showToast({ message: '配置已保存' });
  }

  private async countQsos(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      this.totalQso = all.length;
    } catch (_e) {
      this.totalQso = 0;
    }
  }

  /** 从数据库加载全部 QSO 并生成 ADIF */
  private async loadAdif(): Promise<string> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const all = await DbService.loadAllQsos(ctx);
    return QsoAnalyzer.buildAdifEnhanced(all);
  }

  /** 一键全部同步 */
  private async syncAll(): Promise<void> {
    if (this.totalQso === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '本地没有 QSO 记录' });
      return;
    }
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      // 如果已导入 .p12，准备 LoTW 签名参数（传给 syncAll 统一处理，避免重复）
      let qsos: SyncQsoItem[] | undefined = undefined;
      let station: SyncStationInfo | undefined = undefined;
      if (this.cfg.lotwP12 !== '') {
        const homeGrid = await LocationService.getHomeGrid(ctx);
        const userCall = this.cfg.lotwUser.trim().toUpperCase();
        const callSign = userCall !== '' ? userCall : 'MYCALL';
        const ent = lookupDxcc(callSign);
        station = {
          callsign: callSign,
          dxcc: ent !== null ? ent.cqZone : 0,
          grid: homeGrid,
          ituZone: ent !== null ? ent.ituZone : 0,
          cqZone: ent !== null ? ent.cqZone : 0
        };
        qsos = await this.loadQsosForLotw();
      }
      // 统一调用 syncAll，内部会根据参数决定 LoTW 签名上传还是下载确认
      this.results = await SyncService.syncAll(this.cfg, adif, qsos, station);
    } catch (e) {
      this.results.push({ success: false, message: '同步失败: ' + (e as Error).message, count: 0 });
    }
    this.syncing = false;
  }

  /** 单独同步 QRZ */
  private async syncQrzOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.qrzUpload(this.cfg.qrzKey, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
  }

  /** 单独同步 ClubLog */
  private async syncClublogOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.clublogUpload(
        this.cfg.clublogEmail, this.cfg.clublogPass,
        this.cfg.clublogCallsign, this.cfg.clublogApi, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
  }

  /** 单独同步 Wavelog */
  private async syncWavelogOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      this.results = [await SyncService.wavelogUpload(
        this.cfg.wavelogUrl, this.cfg.wavelogKey, this.cfg.wavelogProfile, adif)];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
  }

  /** 单独同步 eQSL（上传+下载） */
  private async syncEqslOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    try {
      const adif = await this.loadAdif();
      const results: SyncResult[] = [];
      results.push(await SyncService.eqslUploadOutbox(this.cfg.eqslUser, this.cfg.eqslPass, adif));
      results.push(await SyncService.eqslDownloadInbox(this.cfg.eqslUser, this.cfg.eqslPass));
      this.results = results;
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
  }

  /** 单独下载 LoTW 确认 */
  private async syncLotwOnly(): Promise<void> {
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);
    this.results = [await SyncService.lotwDownloadConfirmations(this.cfg.lotwUser, this.cfg.lotwPass)];
    this.syncing = false;
  }

  /** 导入 .p12 证书文件 */
  private async importP12(): Promise<void> {
    try {
      const filePicker = new picker.DocumentViewPicker();
      const uris: string[] = await filePicker.select({
        maxSelectNumber: 1,
        fileSuffixFilters: ['.p12,.pfx']
      });
      if (uris.length === 0) return;
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const file = fs.openSync(uris[0], fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(file.fd);
      const buf = new ArrayBuffer(stat.size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file);
      // ArrayBuffer → base64
      this.cfg.lotwP12 = this.arrayBufferToBase64(buf);
      this.p12Loaded = true;
      this.getUIContext().getPromptAction().showToast({ message: '.p12 已导入（' + stat.size + ' 字节），已保存' });
      // 自动验证证书
      this.verifyCert();
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导入失败: ' + (e as Error).message });
    }
  }

  /** 验证 .p12 证书 */
  private verifyCert(): void {
    if (this.cfg.lotwP12 === '') {
      this.certInfo = '请先导入 .p12 文件';
      return;
    }
    const r = SyncService.lotwVerifyCert(this.cfg.lotwP12, this.cfg.lotwP12Pass);
    if (r.valid) {
      this.certInfo = `✅ 证书有效\n呼号: ${r.callsign}\n有效期至: ${r.validTo}`;
    } else {
      this.certInfo = `❌ ${r.error}`;
    }
  }

  /** LoTW 签名上传 */
  private async lotwSignUpload(): Promise<void> {
    if (this.totalQso === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '本地没有 QSO 记录' });
      return;
    }
    if (this.cfg.lotwP12 === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请先导入 .p12 证书' });
      return;
    }
    this.syncing = true;
    this.results = [];
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await SyncService.saveConfig(ctx, this.cfg);

    // 获取本台信息
    const homeGrid = await LocationService.getHomeGrid(ctx);
    const userCall = this.cfg.lotwUser.trim().toUpperCase() || 'MYCALL';
    const ent = lookupDxcc(userCall);
    const station: SyncStationInfo = {
      callsign: userCall,
      dxcc: ent !== null ? ent.cqZone : 0, // DXCC entity number 简化处理
      grid: homeGrid,
      ituZone: ent !== null ? ent.ituZone : 0,
      cqZone: ent !== null ? ent.cqZone : 0
    };

    // 加载 QSO 列表
    try {
      const qsos = await this.loadQsosForLotw();
      const result = await SyncService.lotwSignAndUpload(
        this.cfg.lotwP12, this.cfg.lotwP12Pass, station, qsos
      );
      this.results = [result];
    } catch (e) {
      this.results = [{ success: false, message: (e as Error).message, count: 0 }];
    }
    this.syncing = false;
  }

  /** 加载 QSO 列表（LoTW 格式） */
  private async loadQsosForLotw(): Promise<SyncQsoItem[]> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const all = await DbService.loadAllQsos(ctx);
    const qsos: SyncQsoItem[] = [];
    for (const q of all) {
      // 转换日期格式 YYYYMMDD → YYYY-MM-DD
      let date = q.qsoDate;
      if (q.qsoDate.length === 8) {
        date = q.qsoDate.substring(0, 4) + '-' + q.qsoDate.substring(4, 6) + '-' + q.qsoDate.substring(6, 8);
      }
      // 转换时间格式 HHMMSS → HH:MM:SS
      let time = q.timeOn;
      if (q.timeOn.length === 6) {
        time = q.timeOn.substring(0, 2) + ':' + q.timeOn.substring(2, 4) + ':' + q.timeOn.substring(4, 6);
      }
      qsos.push({
        call: q.callsign,
        band: q.band || 'Other',
        mode: q.mode,
        freq: q.freq.toFixed(3),
        date: date,
        time: time
      });
    }
    return qsos;
  }

  /** ArrayBuffer → base64 */
  private arrayBufferToBase64(buf: ArrayBuffer): string {
    const bytes = new Uint8Array(buf);
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    let result = '';
    for (let i = 0; i < bytes.length; i += 3) {
      const b0 = bytes[i];
      const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0;
      const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0;
      result += chars.charAt((b0 >> 2) & 63);
      result += chars.charAt(((b0 << 4) | (b1 >> 4)) & 63);
      result += (i + 1 < bytes.length) ? chars.charAt(((b1 << 2) | (b2 >> 6)) & 63) : '=';
      result += (i + 2 < bytes.length) ? chars.charAt(b2 & 63) : '=';
    }
    return result;
  }

  @Builder
  SyncButton(text: string, color: ResourceColor, action: () => void) {
    Button(text)
      .layoutWeight(1)
      .backgroundColor(color)
      .enabled(!this.syncing)
      .onClick(() => { action(); })
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Blank()
          Text(`本地 ${this.totalQso.toString()} 条`).fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')

        // ===== 一键全部同步 =====
        Button(this.syncing ? '同步中…' : '☁ 一键全部同步')
          .width('100%')
          .height(48)
          .backgroundColor($r('app.color.accent'))
          .enabled(!this.syncing)
          .onClick(() => { this.syncAll(); })

        // ===== LoTW（.p12 签名上传 + 下载确认） =====
        Column({ space: 8 }) {
          Row() {
            Text('LoTW (ARRL)').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
              .layoutWeight(1)
            Button(this.showLotw ? '收起' : '展开')
              .height(28).fontSize(12)
              .onClick(() => { this.showLotw = !this.showLotw; })
          }
          .width('100%')

          if (this.showLotw) {
            // .p12 证书导入
            Text('🔐 LoTW 证书 (.p12)').fontSize(13).fontColor($r('app.color.text_primary'))
            Button(this.p12Loaded ? '✅ 已导入 .p12 — 点击重新导入' : '📂 导入 .p12 证书文件')
              .width('100%')
              .backgroundColor(this.p12Loaded ? $r('app.color.success_strong') : $r('app.color.fill_bg'))
              .onClick(() => { this.importP12(); })
            TextInput({ text: this.cfg.lotwP12Pass, placeholder: '.p12 密码' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.lotwP12Pass = v; })
              .width('100%')
            Button('验证证书')
              .width('100%')
              .backgroundColor($r('app.color.fill_bg'))
              .onClick(() => { this.verifyCert(); })
            if (this.certInfo !== '') {
              Text(this.certInfo).fontSize(12).fontColor($r('app.color.success')).width('100%')
            }

            Divider().color($r('app.color.border')).margin({ top: 4, bottom: 4 })

            // LoTW 账号（用于下载确认）
            Text('📥 LoTW 账号（下载确认用）').fontSize(13).fontColor($r('app.color.text_primary'))
            TextInput({ text: this.cfg.lotwUser, placeholder: 'LoTW 用户名（呼号）' })
              .onChange((v: string) => { this.cfg.lotwUser = v; })
              .width('100%')
            TextInput({ text: this.cfg.lotwPass, placeholder: 'LoTW 密码' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.lotwPass = v; })
              .width('100%')

            // 操作按钮
            this.SyncButton('🔐 签名上传到 LoTW', $r('app.color.success_strong'), () => { this.lotwSignUpload(); })
            this.SyncButton('📥 下载 LoTW 确认', $r('app.color.success'), () => { this.syncLotwOnly(); })

            Text('💡 .p12 文件从 TQSL 导出：Callsign Certificates → 右键 → Save Certificate File (.p12)')
              .fontSize(10).fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== QRZ =====
        Column({ space: 8 }) {
          Row() {
            Text('QRZ Logbook').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.purple'))
              .layoutWeight(1)
            Button(this.showQrz ? '收起' : '展开')
              .height(28).fontSize(12)
              .onClick(() => { this.showQrz = !this.showQrz; })
          }
          .width('100%')

          if (this.showQrz) {
            TextInput({ text: this.cfg.qrzKey, placeholder: 'QRZ Logbook API Key' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.qrzKey = v; })
              .width('100%')
            Text('在 QRZ.com → Logbook → Settings 获取 API Key')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
            this.SyncButton('上传到 QRZ', $r('app.color.purple'), () => { this.syncQrzOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== ClubLog =====
        Column({ space: 8 }) {
          Row() {
            Text('ClubLog').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
              .layoutWeight(1)
            Button(this.showClublog ? '收起' : '展开')
              .height(28).fontSize(12)
              .onClick(() => { this.showClublog = !this.showClublog; })
          }
          .width('100%')

          if (this.showClublog) {
            TextInput({ text: this.cfg.clublogCallsign, placeholder: '呼号' })
              .onChange((v: string) => { this.cfg.clublogCallsign = v.toUpperCase(); })
              .width('100%')
            TextInput({ text: this.cfg.clublogEmail, placeholder: 'ClubLog 注册邮箱' })
              .onChange((v: string) => { this.cfg.clublogEmail = v; })
              .width('100%')
            TextInput({ text: this.cfg.clublogPass, placeholder: 'ClubLog 密码' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.clublogPass = v; })
              .width('100%')
            TextInput({ text: this.cfg.clublogApi, placeholder: 'ClubLog API Key（可选）' })
              .onChange((v: string) => { this.cfg.clublogApi = v; })
              .width('100%')
            this.SyncButton('上传到 ClubLog', $r('app.color.warning'), () => { this.syncClublogOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== Wavelog =====
        Column({ space: 8 }) {
          Row() {
            Text('Wavelog').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.danger'))
              .layoutWeight(1)
            Button(this.showWavelog ? '收起' : '展开')
              .height(28).fontSize(12)
              .onClick(() => { this.showWavelog = !this.showWavelog; })
          }
          .width('100%')

          if (this.showWavelog) {
            TextInput({ text: this.cfg.wavelogUrl, placeholder: '站点地址，如 https://log.example.com' })
              .onChange((v: string) => { this.cfg.wavelogUrl = v; })
              .width('100%')
            TextInput({ text: this.cfg.wavelogKey, placeholder: 'API Key（读写权限）' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.wavelogKey = v; })
              .width('100%')
            TextInput({ text: this.cfg.wavelogProfile, placeholder: '电台档案 ID（可选）' })
              .type(InputType.Number)
              .onChange((v: string) => { this.cfg.wavelogProfile = v; })
              .width('100%')
            this.SyncButton('上传到 Wavelog', $r('app.color.danger'), () => { this.syncWavelogOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== eQSL =====
        Column({ space: 8 }) {
          Row() {
            Text('eQSL.cc').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.purple_light'))
              .layoutWeight(1)
            Button(this.showEqsl ? '收起' : '展开')
              .height(28).fontSize(12)
              .onClick(() => { this.showEqsl = !this.showEqsl; })
          }
          .width('100%')

          if (this.showEqsl) {
            TextInput({ text: this.cfg.eqslUser, placeholder: 'eQSL 用户名（呼号）' })
              .onChange((v: string) => { this.cfg.eqslUser = v.toUpperCase(); })
              .width('100%')
            TextInput({ text: this.cfg.eqslPass, placeholder: 'eQSL 密码' })
              .type(InputType.Password)
              .onChange((v: string) => { this.cfg.eqslPass = v; })
              .width('100%')
            Text('eQSL.cc — 全球电子 QSL 服务，上传 QSO 后对方可在线确认').fontSize(10).fontColor($r('app.color.text_secondary'))
            this.SyncButton('同步 eQSL（上传+下载）', $r('app.color.purple_light'), () => { this.syncEqslOnly(); })
          }
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== 保存配置 =====
        Button('💾 保存全部配置')
          .width('100%')
          .onClick(() => { this.saveConfig(); })

        // ===== 同步结果 =====
        if (this.results.length > 0) {
          Column({ space: 6 }) {
            Text('同步结果').fontSize(14).fontWeight(FontWeight.Bold)
            ForEach(this.results, (r: SyncResult, idx: number) => {
              Row({ space: 6 }) {
                Text(r.success ? '✅' : '❌').fontSize(14)
                Text(r.message).fontSize(12)
                  .fontColor(r.success ? $r('app.color.success') : $r('app.color.danger'))
                  .layoutWeight(1)
              }
              .width('100%')
            }, (r: SyncResult, idx: number) => idx.toString())
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function SyncBuilder() {
  NavDestination() {
    SyncPage()
  }
  .title(I18n.t('title.sync'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
