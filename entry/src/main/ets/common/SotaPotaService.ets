/**
 * SotaPotaService — SOTA/POTA/IOTA 激活管理
 * 管理户外激活记录、关联QSO、计算积分
 * 数据持久化到数据库
 */
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DbService } from './DbService';

/** 激活类型 */
export type ActivationType = 'sota' | 'pota' | 'iota';

/** 激活记录 */
export interface Activation {
  id: number;
  type: ActivationType;
  reference: string;     // 参考号 如 'G/SP-001' 'US-1234' 'OC-016'
  name: string;          // 名称 如 'Kinder Scout'
  summit: number;        // 海拔(米)
  points: number;        // 积分 SOTA 1-10分
  activationDate: string; // 激活日期 YYYY-MM-DD
  qsoCount: number;       // 通联数
  bands: string;          // 使用的频段
  modes: string;          // 使用的模式
  grid: string;           // 网格定位
  lat: number;
  lon: number;
  note: string;
  createdAt: number;
}

/** 激活统计 */
export interface ActivationStats {
  totalActivations: number;
  sotaCount: number;
  potaCount: number;
  iotaCount: number;
  totalPoints: number;
  totalQso: number;
  uniqueSummits: number;
}

const TABLE_NAME: string = 'activation';

export class SotaPotaService {

  /** 初始化表 */
  static async initTable(ctx: common.UIAbilityContext): Promise<void> {
    const db: relationalStore.RdbStore = await DbService.getStore(ctx);
    const sql = `CREATE TABLE IF NOT EXISTS ${TABLE_NAME} (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      type TEXT NOT NULL,
      reference TEXT NOT NULL,
      name TEXT NOT NULL,
      summit REAL DEFAULT 0,
      points INTEGER DEFAULT 0,
      activationDate TEXT NOT NULL,
      qsoCount INTEGER DEFAULT 0,
      bands TEXT,
      modes TEXT,
      grid TEXT,
      lat REAL DEFAULT 0,
      lon REAL DEFAULT 0,
      note TEXT,
      createdAt INTEGER NOT NULL
    )`;
    await db.executeSql(sql);
  }

  /** 添加激活记录 */
  static async add(ctx: common.UIAbilityContext, act: Activation): Promise<number> {
    const db: relationalStore.RdbStore = await DbService.getStore(ctx);
    const now = Date.now();
    const sql = `INSERT INTO ${TABLE_NAME} (type, reference, name, summit, points, activationDate, qsoCount, bands, modes, grid, lat, lon, note, createdAt) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`;
    const values: relationalStore.ValuesBucket = {
      'type': act.type,
      'reference': act.reference,
      'name': act.name,
      'summit': act.summit,
      'points': act.points,
      'activationDate': act.activationDate,
      'qsoCount': act.qsoCount,
      'bands': act.bands,
      'modes': act.modes,
      'grid': act.grid,
      'lat': act.lat,
      'lon': act.lon,
      'note': act.note,
      'createdAt': now
    };
    const rowId: number = await db.insert(TABLE_NAME, values);
    return rowId;
  }

  /** 更新激活记录 */
  static async update(ctx: common.UIAbilityContext, act: Activation): Promise<void> {
    const db: relationalStore.RdbStore = await DbService.getStore(ctx);
    const sql = `UPDATE ${TABLE_NAME} SET type=?, reference=?, name=?, summit=?, points=?, activationDate=?, qsoCount=?, bands=?, modes=?, grid=?, lat=?, lon=?, note=? WHERE id=?`;
    const values: relationalStore.ValuesBucket = {
      'type': act.type,
      'reference': act.reference,
      'name': act.name,
      'summit': act.summit,
      'points': act.points,
      'activationDate': act.activationDate,
      'qsoCount': act.qsoCount,
      'bands': act.bands,
      'modes': act.modes,
      'grid': act.grid,
      'lat': act.lat,
      'lon': act.lon,
      'note': act.note
    };
    const predicates = new relationalStore.RdbPredicates(TABLE_NAME);
    predicates.equalTo('id', act.id);
    await db.update(values, predicates);
  }

  /** 删除激活记录 */
  static async remove(ctx: common.UIAbilityContext, id: number): Promise<void> {
    const db: relationalStore.RdbStore = await DbService.getStore(ctx);
    const predicates = new relationalStore.RdbPredicates(TABLE_NAME);
    predicates.equalTo('id', id);
    await db.delete(predicates);
  }

  /** 加载所有激活记录 */
  static async loadAll(ctx: common.UIAbilityContext): Promise<Activation[]> {
    const db: relationalStore.RdbStore = await DbService.getStore(ctx);
    const predicates = new relationalStore.RdbPredicates(TABLE_NAME);
    predicates.orderByDesc('activationDate');
    const cursor: relationalStore.ResultSet = await db.query(predicates, [
      'id', 'type', 'reference', 'name', 'summit', 'points',
      'activationDate', 'qsoCount', 'bands', 'modes', 'grid', 'lat', 'lon', 'note', 'createdAt'
    ]);
    const result: Activation[] = [];
    while (cursor.goToNextRow()) {
      const act: Activation = {
        id: cursor.getLong(cursor.getColumnIndex('id')),
        type: cursor.getString(cursor.getColumnIndex('type')) as ActivationType,
        reference: cursor.getString(cursor.getColumnIndex('reference')),
        name: cursor.getString(cursor.getColumnIndex('name')),
        summit: cursor.getDouble(cursor.getColumnIndex('summit')),
        points: cursor.getLong(cursor.getColumnIndex('points')),
        activationDate: cursor.getString(cursor.getColumnIndex('activationDate')),
        qsoCount: cursor.getLong(cursor.getColumnIndex('qsoCount')),
        bands: cursor.getString(cursor.getColumnIndex('bands')),
        modes: cursor.getString(cursor.getColumnIndex('modes')),
        grid: cursor.getString(cursor.getColumnIndex('grid')),
        lat: cursor.getDouble(cursor.getColumnIndex('lat')),
        lon: cursor.getDouble(cursor.getColumnIndex('lon')),
        note: cursor.getString(cursor.getColumnIndex('note')),
        createdAt: cursor.getLong(cursor.getColumnIndex('createdAt'))
      };
      result.push(act);
    }
    cursor.close();
    return result;
  }

  /** 获取统计 */
  static async getStats(ctx: common.UIAbilityContext): Promise<ActivationStats> {
    const all = await SotaPotaService.loadAll(ctx);
    let sota = 0;
    let pota = 0;
    let iota = 0;
    let totalPts = 0;
    let totalQso = 0;
    const refs: string[] = [];
    for (const a of all) {
      if (a.type === 'sota') sota++;
      else if (a.type === 'pota') pota++;
      else if (a.type === 'iota') iota++;
      totalPts += a.points;
      totalQso += a.qsoCount;
      let found = false;
      for (const r of refs) {
        if (r === a.reference) {
          found = true;
          break;
        }
      }
      if (!found) {
        refs.push(a.reference);
      }
    }
    return {
      totalActivations: all.length,
      sotaCount: sota,
      potaCount: pota,
      iotaCount: iota,
      totalPoints: totalPts,
      totalQso: totalQso,
      uniqueSummits: refs.length
    };
  }

  /** 类型标签 */
  static typeLabel(t: ActivationType): string {
    if (t === 'sota') return 'SOTA';
    if (t === 'pota') return 'POTA';
    if (t === 'iota') return 'IOTA';
    return t;
  }

  /** 类型颜色 */
  static typeColor(t: ActivationType): ResourceColor {
    if (t === 'sota') return $r('app.color.success');
    if (t === 'pota') return $r('app.color.warning');
    if (t === 'iota') return $r('app.color.accent_light2');
    return $r('app.color.text_secondary');
  }

  /** 类型中文描述 */
  static typeDesc(t: ActivationType): string {
    if (t === 'sota') return 'Summits On The Air';
    if (t === 'pota') return 'Parks On The Air';
    if (t === 'iota') return 'Islands On The Air';
    return '';
  }

  /** SOTA 积分对照（按海拔） */
  static sotaPointsForAltitude(altitudeM: number): number {
    // SOTA标准：海拔越高积分越高
    if (altitudeM >= 1500) return 10;
    if (altitudeM >= 1000) return 8;
    if (altitudeM >= 700) return 6;
    if (altitudeM >= 500) return 4;
    if (altitudeM >= 300) return 2;
    return 1;
  }

  /** 获取当天日期 YYYY-MM-DD */
  static todayDate(): string {
    const d = new Date();
    const y = d.getFullYear();
    const m = d.getMonth() + 1;
    const day = d.getDate();
    const ms = m < 10 ? '0' + m.toString() : m.toString();
    const ds = day < 10 ? '0' + day.toString() : day.toString();
    return y.toString() + '-' + ms + '-' + ds;
  }
}
