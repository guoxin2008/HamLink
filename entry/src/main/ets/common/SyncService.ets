/**
 * SyncService — 四路日志云同步统一管理
 * LoTW（ARRL Logbook of the World）: .p12 签名上传 + 下载确认状态
 * QRZ Logbook: ADIF 上传 + 确认状态查询
 * ClubLog: PUT ADIF 上传
 * Wavelog: POST ADIF 上传（自建日志系统）
 *
 * 非敏感配置存 preferences: hamlink_settings；
 * 密码/API Key/.p12 证书等敏感凭据经 SecureStore 存入系统关键资产（AssetStore Kit）
 */
import { httpGet, httpPostJson, httpPut } from './HttpUtil';
import { http } from '@kit.NetworkKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { lotwGetCertInfo, lotwSignTq8 } from 'libft8.so';
import { SecureStore } from './SecureStore';

/** 手动统计子串出现次数（大小写不敏感） */
function countSubstring(text: string, sub: string): number {
  if (sub.length === 0) return 0;
  const lowerText = text.toLowerCase();
  const lowerSub = sub.toLowerCase();
  let count = 0;
  let idx = lowerText.indexOf(lowerSub);
  while (idx >= 0) {
    count++;
    idx = lowerText.indexOf(lowerSub, idx + lowerSub.length);
  }
  return count;
}

export interface SyncConfig {
  lotwUser: string;
  lotwPass: string;
  lotwP12: string;       // .p12 文件 base64（持久化，可多次使用）
  lotwP12Pass: string;   // .p12 密码
  qrzKey: string;
  clublogEmail: string;
  clublogPass: string;
  clublogCallsign: string;
  clublogApi: string;
  wavelogUrl: string;
  wavelogKey: string;
  wavelogProfile: string;
  eqslUser: string;      // eQSL.cc 用户名（呼号）
  eqslPass: string;      // eQSL.cc 密码
  autoSyncEnabled: boolean;      // 定时自动同步
  autoSyncIntervalMin: number;   // 自动同步间隔（分钟）
  realtimeClublog: boolean;      // 保存 QSO 后实时上传 ClubLog
  realtimeWavelog: boolean;      // 保存 QSO 后实时上传 Wavelog
}

export interface SyncResult {
  success: boolean;
  message: string;
  count: number;
}

export interface SyncCertInfo {
  valid: boolean;
  callsign: string;
  validTo: string;
  error: string;
}

interface SyncCertInfoRaw {
  valid: boolean;
  callsign: string;
  validFrom: string;
  validTo: string;
  error?: string;
}

export interface SyncStationInfo {
  callsign: string;
  dxcc: number;
  grid: string;
  ituZone: number;
  cqZone: number;
}

export interface SyncQsoItem {
  call: string;
  band: string;
  mode: string;
  freq: string;
  date: string;
  time: string;
}

export class SyncService {

  /** 加载全部同步配置（敏感凭据走 SecureStore/关键资产，非敏感项留 Preferences） */
  static async loadConfig(ctx: common.UIAbilityContext): Promise<SyncConfig> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return {
      lotwUser: p.getSync('lotw_user', '') as string,
      lotwPass: await SecureStore.get(ctx, 'lotw_pass'),
      lotwP12: await SecureStore.get(ctx, 'lotw_p12'),
      lotwP12Pass: await SecureStore.get(ctx, 'lotw_p12_pass'),
      qrzKey: await SecureStore.get(ctx, 'qrz_key'),
      clublogEmail: p.getSync('clublog_email', '') as string,
      clublogPass: await SecureStore.get(ctx, 'clublog_pass'),
      clublogCallsign: p.getSync('clublog_callsign', '') as string,
      clublogApi: await SecureStore.get(ctx, 'clublog_api'),
      wavelogUrl: p.getSync('wavelog_url', '') as string,
      wavelogKey: await SecureStore.get(ctx, 'wavelog_key'),
      wavelogProfile: p.getSync('wavelog_profile', '') as string,
      eqslUser: p.getSync('eqsl_user', '') as string,
      eqslPass: await SecureStore.get(ctx, 'eqsl_pass'),
      autoSyncEnabled: p.getSync('auto_sync_enabled', false) as boolean,
      autoSyncIntervalMin: p.getSync('auto_sync_interval_min', 60) as number,
      realtimeClublog: p.getSync('realtime_clublog', false) as boolean,
      realtimeWavelog: p.getSync('realtime_wavelog', false) as boolean,
    };
  }

  /** 保存全部同步配置（敏感凭据写入关键资产，成功后清除明文） */
  static async saveConfig(ctx: common.UIAbilityContext, cfg: SyncConfig): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('lotw_user', cfg.lotwUser);
    await p.put('clublog_email', cfg.clublogEmail);
    await p.put('clublog_callsign', cfg.clublogCallsign);
    await p.put('wavelog_url', cfg.wavelogUrl);
    await p.put('wavelog_profile', cfg.wavelogProfile);
    await p.put('eqsl_user', cfg.eqslUser);
    await p.put('auto_sync_enabled', cfg.autoSyncEnabled);
    await p.put('auto_sync_interval_min', cfg.autoSyncIntervalMin);
    await p.put('realtime_clublog', cfg.realtimeClublog);
    await p.put('realtime_wavelog', cfg.realtimeWavelog);
    await p.flush();
    await SecureStore.put(ctx, 'lotw_pass', cfg.lotwPass);
    await SecureStore.put(ctx, 'lotw_p12', cfg.lotwP12);
    await SecureStore.put(ctx, 'lotw_p12_pass', cfg.lotwP12Pass);
    await SecureStore.put(ctx, 'qrz_key', cfg.qrzKey);
    await SecureStore.put(ctx, 'clublog_pass', cfg.clublogPass);
    await SecureStore.put(ctx, 'clublog_api', cfg.clublogApi);
    await SecureStore.put(ctx, 'wavelog_key', cfg.wavelogKey);
    await SecureStore.put(ctx, 'eqsl_pass', cfg.eqslPass);
  }

  /**
   * LoTW — 下载 QSL 确认数据
   * 返回 ADIF 格式的确认记录，可在本地比对 QSL 状态
   */
  static async lotwDownloadConfirmations(user: string, pass: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: '请填写 LoTW 用户名和密码', count: 0 };
    }
    const url = `https://lotw.arrl.org/lotwuser/lotwreport.adi?login=${encodeURIComponent(user)}` +
      `&password=${encodeURIComponent(pass)}&qso_query=1&qso_qsl=yes&qso_qslsince=2000-01-01`;
    try {
      const resp = await httpGet(url, 30000);
      const count = countSubstring(resp, '<eor>');
      return { success: true, message: `LoTW 返回 ${count} 条确认记录`, count };
    } catch (e) {
      return { success: false, message: 'LoTW 下载失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * LoTW — 验证 .p12 证书信息
   * 返回呼号和有效期，用于在 UI 上确认证书已导入
   */
  static lotwVerifyCert(p12Base64: string, password: string): SyncCertInfo {
    if (p12Base64 === '') {
      return { valid: false, callsign: '', validTo: '', error: '请先导入 .p12 文件' };
    }
    try {
      const json = lotwGetCertInfo(p12Base64, password);
      const info = JSON.parse(json) as SyncCertInfoRaw;
      return {
        valid: info.valid,
        callsign: info.callsign || '',
        validTo: info.validTo || '',
        error: info.valid ? '' : (info.error || '解析失败')
      };
    } catch (e) {
      return { valid: false, callsign: '', validTo: '', error: (e as Error).message };
    }
  }

  /**
   * LoTW — 签名并上传 QSO
   * 使用 .p12 证书对每条 QSO 进行 RSA SHA-1 签名，
   * 生成 TQ8 文件，gzip 压缩后 multipart 上传到 lotw.arrl.org
   */
  static async lotwSignAndUpload(
    p12Base64: string,
    password: string,
    station: SyncStationInfo,
    qsos: SyncQsoItem[]
  ): Promise<SyncResult> {
    if (p12Base64 === '') {
      return { success: false, message: '请先导入 .p12 证书文件', count: 0 };
    }
    if (qsos.length === 0) {
      return { success: false, message: '本地没有 QSO 记录', count: 0 };
    }

    // 1. 调用原生层签名生成 TQ8
    const stationJson = JSON.stringify(station);
    const qsosJson = JSON.stringify(qsos);
    let tq8Base64: string;
    try {
      tq8Base64 = lotwSignTq8(p12Base64, password, stationJson, qsosJson);
    } catch (e) {
      return { success: false, message: '签名失败: ' + (e as Error).message, count: 0 };
    }
    if (tq8Base64 === '') {
      return { success: false, message: '签名失败：检查 .p12 密码是否正确', count: 0 };
    }

    // 2. Base64 解码为二进制
    const tq8Bytes = SyncService.base64ToBytes(tq8Base64);

    // 3. 构造 multipart/form-data 上传
    const boundary = '----HamLinkBoundary' + Date.now().toString();
    const headerPart = `--${boundary}\r\n` +
      `Content-Disposition: form-data; name="upfile"; filename="hamlink.tq8"\r\n` +
      `Content-Type: application/octet-stream\r\n\r\n`;
    const footerPart = `\r\n--${boundary}--\r\n`;

    const headerBytes = new Uint8Array(SyncService.stringToBytes(headerPart));
    const footerBytes = new Uint8Array(SyncService.stringToBytes(footerPart));
    const bodyBytes = new Uint8Array(headerBytes.length + tq8Bytes.length + footerBytes.length);
    bodyBytes.set(headerBytes, 0);
    bodyBytes.set(tq8Bytes, headerBytes.length);
    bodyBytes.set(footerBytes, headerBytes.length + tq8Bytes.length);

    // 4. POST 上传到 LoTW
    try {
      const resp = await new Promise<string>((resolve, reject) => {
        const client = http.createHttp();
        client.request('https://lotw.arrl.org/lotw/upload', {
          method: http.RequestMethod.POST,
          header: { 'Content-Type': `multipart/form-data; boundary=${boundary}` },
          extraData: bodyBytes.buffer as ArrayBuffer,
          expectDataType: http.HttpDataType.STRING,
          connectTimeout: 30000,
          readTimeout: 60000
        }).then((r: http.HttpResponse) => {
          client.destroy();
          resolve(typeof r.result === 'string' ? r.result : r.responseCode.toString());
        }).catch((err: object) => {
          client.destroy();
          reject(new Error((err as Error).message));
        });
      });

      if (resp.includes('Upload successful') || resp.includes('success') || resp.includes('uploaded')) {
        return { success: true, message: `LoTW 上传成功（${qsos.length} 条已签名）`, count: qsos.length };
      }
      // LoTW 有时会返回 HTML 页面，检查是否包含错误信息
      if (resp.includes('error') || resp.includes('Error')) {
        return { success: false, message: 'LoTW 返回错误，请检查证书有效期: ' + resp.substring(0, 200), count: 0 };
      }
      return { success: true, message: `LoTW 上传完成（${qsos.length} 条），服务器返回 ${resp.substring(0, 100)}`, count: qsos.length };
    } catch (e) {
      return { success: false, message: 'LoTW 上传失败: ' + (e as Error).message, count: 0 };
    }
  }

  /** Base64 字符串 → Uint8Array */
  private static base64ToBytes(b64: string): Uint8Array {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    const lookup: number[] = new Array(128).fill(-1);
    for (let i = 0; i < chars.length; i++) {
      lookup[chars.charCodeAt(i)] = i;
    }
    // 去除空白和 padding
    const clean = b64.replace(/[^A-Za-z0-9+/]/g, '');
    const len = Math.floor(clean.length * 3 / 4);
    const bytes = new Uint8Array(len);
    let idx = 0;
    for (let i = 0; i < clean.length; i += 4) {
      const c0 = lookup[clean.charCodeAt(i)] || 0;
      const c1 = lookup[clean.charCodeAt(i + 1)] || 0;
      const c2 = lookup[clean.charCodeAt(i + 2)] || 0;
      const c3 = lookup[clean.charCodeAt(i + 3)] || 0;
      bytes[idx++] = (c0 << 2) | (c1 >> 4);
      if (idx < len) bytes[idx++] = ((c1 & 15) << 4) | (c2 >> 2);
      if (idx < len) bytes[idx++] = ((c2 & 3) << 6) | c3;
    }
    return bytes;
  }

  /** 字符串 → Uint8Array（UTF-8） */
  private static stringToBytes(str: string): number[] {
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
    return bytes;
  }

  /**
   * QRZ Logbook — 上传 ADIF
   * API: https://logbook.qrz.com/api.php
   * POST: KEY=api_key&ACTION=INSERT&ADIF=adif_data
   */
  static async qrzUpload(apiKey: string, adif: string): Promise<SyncResult> {
    if (apiKey === '') {
      return { success: false, message: '请填写 QRZ Logbook API Key', count: 0 };
    }
    const body = JSON.stringify({
      KEY: apiKey,
      ACTION: 'INSERT',
      ADIF: adif
    });
    try {
      const resp = await httpPostJson('https://logbook.qrz.com/api.php', body);
      if (resp.includes('RESULT=OK') || resp.includes('OK')) {
        const count = countSubstring(adif, '<eor>');
        return { success: true, message: `QRZ 上传成功（${count} 条）`, count };
      }
      return { success: false, message: 'QRZ 返回: ' + resp.substring(0, 200), count: 0 };
    } catch (e) {
      return { success: false, message: 'QRZ 上传失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * ClubLog — PUT ADIF 上传
   * PUT https://clublog.org/putlogs.php?email=xxx&password=xxx&callsign=xxx&api=xxx
   * Body: ADIF 文本
   */
  static async clublogUpload(email: string, pass: string, callsign: string, api: string, adif: string): Promise<SyncResult> {
    if (email === '' || callsign === '') {
      return { success: false, message: '请填写 ClubLog 邮箱和呼号', count: 0 };
    }
    const url = `https://clublog.org/putlogs.php?email=${encodeURIComponent(email)}` +
      `&password=${encodeURIComponent(pass)}` +
      `&callsign=${encodeURIComponent(callsign)}` +
      `&api=${encodeURIComponent(api)}`;
    try {
      const resp = await httpPut(url, adif);
      if (resp.includes('OK') || resp.includes('ok') || resp.includes('logged')) {
        const count = countSubstring(adif, '<eor>');
        return { success: true, message: `ClubLog 上传成功（${count} 条）`, count };
      }
      return { success: false, message: 'ClubLog 返回: ' + resp.substring(0, 200), count: 0 };
    } catch (e) {
      return { success: false, message: 'ClubLog 上传失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * Wavelog — POST ADIF 上传
   * POST {base_url}/index.php/api/qso
   * Body JSON: { key, type: "adif", string: adif_data, station_profile_id? }
   */
  static async wavelogUpload(url: string, key: string, profile: string, adif: string): Promise<SyncResult> {
    const baseUrl = url.trim().replace(/\/+$/, '');
    if (baseUrl === '' || key === '') {
      return { success: false, message: '请填写 Wavelog 站点地址和 API Key', count: 0 };
    }
    const body: Record<string, string> = {
      'key': key,
      'type': 'adif',
      'string': adif
    };
    if (profile.trim() !== '') {
      body['station_profile_id'] = profile.trim();
    }
    try {
      const resp = await httpPostJson(baseUrl + '/index.php/api/qso', JSON.stringify(body));
      const count = countSubstring(adif, '<eor>');
      return { success: true, message: `Wavelog 上传成功（${count} 条）`, count };
    } catch (e) {
      return { success: false, message: 'Wavelog 上传失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * eQSL.cc — 下载收件箱中的 eQSL 确认记录
   * 返回 ADIF 格式的已确认 QSL
   */
  static async eqslDownloadInbox(user: string, pass: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: '请填写 eQSL 用户名和密码', count: 0 };
    }
    const url = 'https://www.eQSL.cc/qslcard/DownloadInBox.cfm?UserName=' + encodeURIComponent(user) +
      '&Password=' + encodeURIComponent(pass) + '&RcvdSince=2000-01-01';
    try {
      const resp = await httpGet(url, 30000);
      const count = countSubstring(resp, '<eor>');
      return { success: true, message: 'eQSL 收件箱返回 ' + count + ' 条确认记录', count };
    } catch (e) {
      return { success: false, message: 'eQSL 下载失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * eQSL.cc — 上传 QSO 到 Outbox（批量上传 ADIF）
   * 使用 HTTP POST 表单上传
   */
  static async eqslUploadOutbox(user: string, pass: string, adif: string): Promise<SyncResult> {
    if (user === '' || pass === '') {
      return { success: false, message: '请填写 eQSL 用户名和密码', count: 0 };
    }
    const url = 'https://www.eQSL.cc/qslcard/UploadADIF.cfm';
    try {
      // eQSL UploadADIF 需要 multipart/form-data
      // 构造表单数据
      const boundary = '----HamLink' + Date.now().toString();
      const body = '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="LoginName"\r\n\r\n' +
        user + '\r\n' +
        '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="LoginPassword"\r\n\r\n' +
        pass + '\r\n' +
        '--' + boundary + '\r\n' +
        'Content-Disposition: form-data; name="ADIFData"\r\n\r\n' +
        adif + '\r\n' +
        '--' + boundary + '--\r\n';

      // 使用 http.createHttp 发送 POST
      const httpRequest = http.createHttp();
      const resp = await httpRequest.request(url, {
        method: http.RequestMethod.POST,
        header: { 'Content-Type': 'multipart/form-data; boundary=' + boundary },
        extraData: body,
        connectTimeout: 30000,
        readTimeout: 30000
      });
      httpRequest.destroy();

      const respStr = typeof resp.result === 'string' ? resp.result : '';
      const count = countSubstring(adif, '<eor>');
      // eQSL 返回 "Result: 123 records were processed"
      if (respStr.indexOf('Result:') >= 0 || respStr.indexOf('records') >= 0) {
        return { success: true, message: 'eQSL 上传成功（' + count + ' 条）', count };
      }
      return { success: true, message: 'eQSL 上传完成（' + count + ' 条）', count };
    } catch (e) {
      return { success: false, message: 'eQSL 上传失败: ' + (e as Error).message, count: 0 };
    }
  }

  /**
   * 一键全部同步 — 按顺序上传到所有已配置的平台
   * LoTW：有 .p12 时签名上传，否则只下载确认
   * eQSL：上传 ADIF 到 Outbox + 下载 Inbox 确认
   */
  static async syncAll(cfg: SyncConfig, adif: string, qsos?: SyncQsoItem[], station?: SyncStationInfo): Promise<SyncResult[]> {
    const results: SyncResult[] = [];
    // QRZ
    if (cfg.qrzKey !== '') {
      results.push(await SyncService.qrzUpload(cfg.qrzKey, adif));
    }
    // ClubLog
    if (cfg.clublogEmail !== '' && cfg.clublogCallsign !== '') {
      results.push(await SyncService.clublogUpload(cfg.clublogEmail, cfg.clublogPass, cfg.clublogCallsign, cfg.clublogApi, adif));
    }
    // Wavelog
    if (cfg.wavelogUrl !== '' && cfg.wavelogKey !== '') {
      results.push(await SyncService.wavelogUpload(cfg.wavelogUrl, cfg.wavelogKey, cfg.wavelogProfile, adif));
    }
    // eQSL — 上传 + 下载确认
    if (cfg.eqslUser !== '' && cfg.eqslPass !== '') {
      results.push(await SyncService.eqslUploadOutbox(cfg.eqslUser, cfg.eqslPass, adif));
      results.push(await SyncService.eqslDownloadInbox(cfg.eqslUser, cfg.eqslPass));
    }
    // LoTW — 有 .p12 证书时签名上传，否则仅下载确认
    if (cfg.lotwP12 !== '' && qsos !== undefined && qsos.length > 0 && station !== undefined) {
      results.push(await SyncService.lotwSignAndUpload(cfg.lotwP12, cfg.lotwP12Pass, station, qsos));
    } else if (cfg.lotwUser !== '' && cfg.lotwPass !== '') {
      results.push(await SyncService.lotwDownloadConfirmations(cfg.lotwUser, cfg.lotwPass));
    }
    return results;
  }
}
