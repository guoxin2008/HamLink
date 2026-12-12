/**
 * DbService — 通联数据库统一服务
 * 管理数据库初始化、schema 自动迁移、QSO 增删改查
 * 全 APP 共享单一实例，消除页面间重复代码
 */
import { relationalStore } from '@kit.ArkData';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { QsoFull } from './QsoAnalyzer';
import { freqToBand } from './GridLocator';
import { SyncService } from './SyncService';

export { QsoFull };

/** QSO 录入数据包 */
export interface QsoInput {
  callsign: string;
  freq: number;
  mode: string;
  qsoDate: string;
  timeOn: string;
  rstSent: string;
  rstRecv: string;
  grid: string;
  country: string;
  dxcc: string;
  cqZone: number;
  ituZone: number;
  name: string;
  qth: string;
  comment: string;
  lat: number;
  lon: number;
  syncLotw?: boolean;
  syncQrz?: boolean;
  syncClubLog?: boolean;
  syncWavelog?: boolean;
  syncEqsl?: boolean;
}

const DB_NAME = 'hamlink.db';
const ALL_COLUMNS = [
  'id', 'callsign', 'freq', 'band', 'mode', 'qso_date', 'time_on',
  'rst_sent', 'rst_recv', 'grid', 'country', 'dxcc', 'cq_zone', 'itu_zone',
  'name', 'qth', 'comment', 'lat', 'lon', 'sync_status',
  'sync_lotw', 'sync_qrz', 'sync_clublog', 'sync_wavelog', 'sync_eqsl'
];

export class DbService {

  /** 进程内 store 单例（schema 迁移仅首次建库时执行一次） */
  private static storePromise: Promise<relationalStore.RdbStore> | null = null;
  /** QSO 全表内存缓存（任何写操作后失效；读侧返回浅拷贝防止外部改坏缓存） */
  private static qsoCache: QsoFull[] | null = null;

  /** 获取/初始化数据库（单例，避免重复迁移） */
  static async getStore(ctx: common.UIAbilityContext): Promise<relationalStore.RdbStore> {
    if (DbService.storePromise !== null) {
      return DbService.storePromise;
    }
    DbService.storePromise = DbService.openStore(ctx);
    // 打开失败时清空单例，允许下次重试
    DbService.storePromise.catch((_e: Error): void => {
      DbService.storePromise = null;
    });
    return DbService.storePromise;
  }

  /** 真正打开数据库并执行一次性迁移 */
  private static async openStore(ctx: common.UIAbilityContext): Promise<relationalStore.RdbStore> {
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    const store = await relationalStore.getRdbStore(ctx, config);
    await DbService.migrateSchema(store);
    return store;
  }

  /** 失效 QSO 列表缓存（写操作后调用） */
  private static invalidateQsoCache(): void {
    DbService.qsoCache = null;
  }

  /** 自动迁移 schema（v0.3 基础表 → v0.4 增强表） */
  static async migrateSchema(store: relationalStore.RdbStore): Promise<void> {
    // 基础表（首次创建）
    try {
      await store.executeSql(
        `CREATE TABLE IF NOT EXISTS qso (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          callsign TEXT NOT NULL,
          freq REAL DEFAULT 0,
          mode TEXT DEFAULT '',
          qso_date TEXT DEFAULT '',
          time_on TEXT DEFAULT ''
        )`
      );
    } catch (_e) { /* 表已存在 */ }

    // v0.4 增强字段
    const cols = [
      "band TEXT", "rst_sent TEXT", "rst_recv TEXT", "grid TEXT",
      "country TEXT", "dxcc TEXT", "cq_zone INTEGER", "itu_zone INTEGER",
      "name TEXT", "qth TEXT", "comment TEXT", "lat REAL", "lon REAL",
      "sync_status TEXT", "sync_lotw TEXT", "sync_qrz TEXT",
      "sync_clublog TEXT", "sync_wavelog TEXT", "sync_eqsl TEXT"
    ];
    for (const colDef of cols) {
      const spaceIdx = colDef.indexOf(' ');
      const colName = spaceIdx >= 0 ? colDef.substring(0, spaceIdx) : colDef;
      try {
        await store.executeSql(`ALTER TABLE qso ADD COLUMN ${colDef}`);
      } catch (_e) { /* 列已存在 */ }
    }
  }

  /** 读取全部 QSO 记录（按 id 倒序，带内存缓存） */
  static async loadAllQsos(ctx: common.UIAbilityContext): Promise<QsoFull[]> {
    const cached = DbService.qsoCache;
    if (cached !== null) {
      return cached.slice();
    }
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qso');
    pred.orderByDesc('id');
    const rs = await store.query(pred, ALL_COLUMNS);
    const all: QsoFull[] = [];
    while (rs.goToNextRow()) {
      const row: Record<string, string | number> = {};
      for (const c of ALL_COLUMNS) {
        const idx = rs.getColumnIndex(c);
        if (idx >= 0) {
          try {
            row[c] = rs.getString(idx);
          } catch (_e) {
            try {
              row[c] = rs.getDouble(idx);
            } catch (_e2) {
              try {
                row[c] = rs.getLong(idx);
              } catch (_e3) {
                row[c] = '';
              }
            }
          }
        }
      }
      all.push(QsoFull.fromRow(row));
    }
    rs.close();
    DbService.qsoCache = all;
    return all.slice();
  }

  /** 插入一条 QSO */
  static async insertQso(ctx: common.UIAbilityContext, input: QsoInput): Promise<number> {
    const store = await DbService.getStore(ctx);
    const band = freqToBand(input.freq);
    const bucket: relationalStore.ValuesBucket = {
      'callsign': input.callsign,
      'freq': input.freq,
      'band': band,
      'mode': input.mode,
      'qso_date': input.qsoDate,
      'time_on': input.timeOn,
      'rst_sent': input.rstSent,
      'rst_recv': input.rstRecv,
      'grid': input.grid,
      'country': input.country,
      'dxcc': input.dxcc,
      'cq_zone': input.cqZone,
      'itu_zone': input.ituZone,
      'name': input.name,
      'qth': input.qth,
      'comment': input.comment,
      'lat': input.lat,
      'lon': input.lon,
      'sync_status': 'none',
      'sync_lotw': input.syncLotw === true ? '1' : '0',
      'sync_qrz': input.syncQrz === true ? '1' : '0',
      'sync_clublog': input.syncClubLog === true ? '1' : '0',
      'sync_wavelog': input.syncWavelog === true ? '1' : '0',
      'sync_eqsl': input.syncEqsl === true ? '1' : '0'
    };
    const id = await store.insert('qso', bucket);
    DbService.invalidateQsoCache();
    DbService.realtimeSync(ctx, input, band, id);
    await DbService.markPendingSync(ctx);
    return id;
  }

  /** 更新一条 QSO */
  static async updateQso(ctx: common.UIAbilityContext, id: number, input: QsoInput): Promise<void> {
    const store = await DbService.getStore(ctx);
    const band = freqToBand(input.freq);
    const bucket: relationalStore.ValuesBucket = {
      'callsign': input.callsign,
      'freq': input.freq,
      'band': band,
      'mode': input.mode,
      'qso_date': input.qsoDate,
      'time_on': input.timeOn,
      'rst_sent': input.rstSent,
      'rst_recv': input.rstRecv,
      'grid': input.grid,
      'country': input.country,
      'dxcc': input.dxcc,
      'cq_zone': input.cqZone,
      'itu_zone': input.ituZone,
      'name': input.name,
      'qth': input.qth,
      'comment': input.comment,
      'lat': input.lat,
      'lon': input.lon,
      'sync_lotw': input.syncLotw === true ? '1' : '0',
      'sync_qrz': input.syncQrz === true ? '1' : '0',
      'sync_clublog': input.syncClubLog === true ? '1' : '0',
      'sync_wavelog': input.syncWavelog === true ? '1' : '0',
      'sync_eqsl': input.syncEqsl === true ? '1' : '0'
    };
    const pred = new relationalStore.RdbPredicates('qso');
    pred.equalTo('id', id);
    await store.update(bucket, pred);
    DbService.invalidateQsoCache();
    await DbService.markPendingSync(ctx);
  }

  /** 删除一条 QSO */
  static async deleteQso(ctx: common.UIAbilityContext, id: number): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qso');
    pred.equalTo('id', id);
    await store.delete(pred);
    DbService.invalidateQsoCache();
    await DbService.markPendingSync(ctx);
  }

  /** 标记本地记录有变更（退出时提醒上传云端） */
  static async markPendingSync(ctx: common.UIAbilityContext): Promise<void> {
    await DbService.persistPending(ctx, true);
  }

  /** 云端同步成功，清除待上传标记 */
  static async clearPendingSync(ctx: common.UIAbilityContext): Promise<void> {
    await DbService.persistPending(ctx, false);
  }

  private static async persistPending(ctx: common.UIAbilityContext, pending: boolean): Promise<void> {
    AppStorage.setOrCreate('qso_dirty', pending);
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.put('qso_dirty', pending ? '1' : '0');
      await p.flush();
    } catch (_e) {
      // 偏好写入失败不影响本地数据
    }
  }

  /** 更新同步状态 */
  static async updateSyncStatus(ctx: common.UIAbilityContext, id: number, status: string): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qso');
    pred.equalTo('id', id);
    const bucket: relationalStore.ValuesBucket = {
      'sync_status': status
    };
    await store.update(bucket, pred);
    DbService.invalidateQsoCache();
  }

  /** 更新单条 QSO 的某个平台同步标记 */
  private static async setSyncFlag(ctx: common.UIAbilityContext, id: number, service: string, on: boolean): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qso');
    pred.equalTo('id', id);
    const bucket: relationalStore.ValuesBucket = {};
    if (service === 'clublog') {
      bucket['sync_clublog'] = on ? '1' : '0';
    } else if (service === 'wavelog') {
      bucket['sync_wavelog'] = on ? '1' : '0';
    } else if (service === 'eqsl') {
      bucket['sync_eqsl'] = on ? '1' : '0';
    } else if (service === 'lotw') {
      bucket['sync_lotw'] = on ? '1' : '0';
    } else if (service === 'qrz') {
      bucket['sync_qrz'] = on ? '1' : '0';
    }
    await store.update(bucket, pred);
    DbService.invalidateQsoCache();
  }

  /** 构造单条 QSO 的 ADIF（实时同步用） */
  private static buildSingleAdif(input: QsoInput, band: string): string {
    const parts: string[] = [];
    const call = input.callsign;
    parts.push(`<call:${call.length}>${call}`);
    const freq = input.freq.toFixed(6);
    parts.push(`<freq:${freq.length}>${freq}`);
    if (band !== '') {
      parts.push(`<band:${band.length + 1}>${band}m`);
    }
    if (input.mode !== '') {
      parts.push(`<mode:${input.mode.length}>${input.mode}`);
    }
    if (input.qsoDate !== '') {
      parts.push(`<qso_date:${input.qsoDate.length}>${input.qsoDate}`);
    }
    if (input.timeOn !== '') {
      parts.push(`<time_on:${input.timeOn.length}>${input.timeOn}`);
    }
    if (input.rstSent !== '') {
      parts.push(`<rst_sent:${input.rstSent.length}>${input.rstSent}`);
    }
    if (input.rstRecv !== '') {
      parts.push(`<rst_rcvd:${input.rstRecv.length}>${input.rstRecv}`);
    }
    if (input.grid !== '') {
      parts.push(`<gridsquare:${input.grid.length}>${input.grid}`);
    }
    if (input.country !== '') {
      parts.push(`<country:${input.country.length}>${input.country}`);
    }
    if (input.comment !== '') {
      parts.push(`<comment:${input.comment.length}>${input.comment}`);
    }
    if (input.cqZone > 0) {
      const z = input.cqZone.toString();
      parts.push(`<cqz:${z.length}>${z}`);
    }
    if (input.ituZone > 0) {
      const z = input.ituZone.toString();
      parts.push(`<ituz:${z.length}>${z}`);
    }
    parts.push('<eor>');
    return parts.join(' ') + '\r\n';
  }

  /**
   * 实时同步：若已开启 ClubLog / Wavelog 实时开关，新 QSO 保存后立即上传。
   * 失败静默，等待下一次定时或手动同步。
   */
  private static async realtimeSync(ctx: common.UIAbilityContext, input: QsoInput, band: string, id: number): Promise<void> {
    try {
      const cfg = await SyncService.loadConfig(ctx);
      if (!cfg.realtimeClublog && !cfg.realtimeWavelog) {
        return;
      }
      const adif = DbService.buildSingleAdif(input, band);
      if (cfg.realtimeClublog && cfg.clublogEmail !== '' && cfg.clublogCallsign !== '') {
        const r = await SyncService.clublogUpload(
          cfg.clublogEmail, cfg.clublogPass, cfg.clublogCallsign, cfg.clublogApi, adif);
        if (r.success) {
          await DbService.setSyncFlag(ctx, id, 'clublog', true);
        }
      }
      if (cfg.realtimeWavelog && cfg.wavelogUrl !== '' && cfg.wavelogKey !== '') {
        const r = await SyncService.wavelogUpload(
          cfg.wavelogUrl, cfg.wavelogKey, cfg.wavelogProfile, adif);
        if (r.success) {
          await DbService.setSyncFlag(ctx, id, 'wavelog', true);
        }
      }
    } catch (_e) {
      // 实时同步失败不影响本地保存
    }
  }
}
