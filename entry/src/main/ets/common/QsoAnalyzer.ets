/**
 * QsoAnalyzer — 通联数据统计分析引擎
 * 计算：最远通联距离、DXCC 实体数、VUCC 网格数、
 *       按频段/模式/国家/CQ 分区统计、Band×Mode 矩阵
 */
import { gridToLatLng, distanceKm, bearingDeg, freqToBand, bearingText, LatLng } from './GridLocator';
import { lookupDxcc, DxccEntity } from './DxccDatabase';

/** 增强的 QSO 记录（含网格、国家等字段） */
export class QsoFull {
  id: number = 0;
  callsign: string = '';
  freq: number = 0;
  band: string = '';
  mode: string = '';
  qsoDate: string = '';
  timeOn: string = '';
  rstSent: string = '';
  rstRecv: string = '';
  grid: string = '';
  country: string = '';
  dxcc: string = '';
  cqZone: number = 0;
  ituZone: number = 0;
  name: string = '';
  qth: string = '';
  comment: string = '';
  lat: number = 0;
  lon: number = 0;
  syncStatus: string = '';
  syncLotw: boolean = false;
  syncQrz: boolean = false;
  syncClubLog: boolean = false;
  syncWavelog: boolean = false;
  syncEqsl: boolean = false;

  /** 从数据库行构造，缺失字段安全默认 */
  static fromRow(row: Record<string, string | number>): QsoFull {
    const q = new QsoFull();
    q.id = (row['id'] as number) || 0;
    q.callsign = (row['callsign'] as string) || '';
    q.freq = parseFloat(String(row['freq'] || '0'));
    q.band = (row['band'] as string) || freqToBand(q.freq);
    q.mode = (row['mode'] as string) || '';
    q.qsoDate = (row['qso_date'] as string) || '';
    q.timeOn = (row['time_on'] as string) || '';
    q.rstSent = (row['rst_sent'] as string) || '';
    q.rstRecv = (row['rst_recv'] as string) || '';
    q.grid = (row['grid'] as string) || '';
    q.country = (row['country'] as string) || '';
    q.dxcc = (row['dxcc'] as string) || '';
    q.cqZone = parseInt(String(row['cq_zone'] || '0'));
    q.ituZone = parseInt(String(row['itu_zone'] || '0'));
    q.name = (row['name'] as string) || '';
    q.qth = (row['qth'] as string) || '';
    q.comment = (row['comment'] as string) || '';
    q.lat = parseFloat(String(row['lat'] || '0'));
    q.lon = parseFloat(String(row['lon'] || '0'));
    q.syncStatus = (row['sync_status'] as string) || '';
    q.syncLotw = String(row['sync_lotw'] || '0') === '1';
    q.syncQrz = String(row['sync_qrz'] || '0') === '1';
    q.syncClubLog = String(row['sync_clublog'] || '0') === '1';
    q.syncWavelog = String(row['sync_wavelog'] || '0') === '1';
    q.syncEqsl = String(row['sync_eqsl'] || '0') === '1';
    return q;
  }
}

/** 单条通联的距离信息 */
export interface QsoDistance {
  callsign: string;
  grid: string;
  distanceKm: number;
  bearing: number;
  bearingText: string;
  country: string;
  band: string;
  mode: string;
  date: string;
}

export interface QsoAnDxccCount {
  entity: DxccEntity;
  count: number;
}

export interface QsoAnGridCount {
  grid: string;
  count: number;
}

/** 统计结果 */
export interface QsoStats {
  totalQso: number;
  maxDistance: QsoDistance | null;
  uniqueDxccCount: number;
  uniqueGrids4: number;
  uniqueGrids6: number;
  uniqueCountries: string[];
  uniqueDxccEntities: DxccEntity[];
  uniqueGrids4List: string[];
  bandModeMatrix: Map<string, Map<string, number>>;
  bandStats: Map<string, number>;
  modeStats: Map<string, number>;
  cqZoneStats: Map<number, number>;
  continentStats: Map<string, number>;
  topDxcc: QsoAnDxccCount[];
  topGrids: QsoAnGridCount[];
}

export class QsoAnalyzer {

  /** 分析全部 QSO 记录，返回统计结果 */
  static analyze(qsos: QsoFull[], homeGrid: string): QsoStats {
    const home: LatLng = gridToLatLng(homeGrid || 'JN58qm'); // 默认欧洲中心
    let maxDist: QsoDistance | null = null;
    const countries = new Set<string>();
    const dxccMap = new Map<string, DxccEntity>();
    const grids4 = new Set<string>();
    const grids6 = new Set<string>();
    const bandMode = new Map<string, Map<string, number>>();
    const bandCount = new Map<string, number>();
    const modeCount = new Map<string, number>();
    const cqZoneCount = new Map<number, number>();
    const continentCount = new Map<string, number>();
    const dxccFreq = new Map<string, number>();
    const gridFreq = new Map<string, number>();

    for (const q of qsos) {
      // 距离计算
      if (q.grid !== '' && q.grid.length >= 4) {
        const target: LatLng = gridToLatLng(q.grid);
        const dist = distanceKm(home, target);
        const brng = bearingDeg(home, target);

        grids4.add(q.grid.substring(0, 4).toUpperCase());
        if (q.grid.length >= 6) {
          grids6.add(q.grid.substring(0, 6).toUpperCase());
        }

        const gridKey = q.grid.substring(0, 4).toUpperCase();
        gridFreq.set(gridKey, (gridFreq.get(gridKey) || 0) + 1);

        if (maxDist === null || dist > maxDist.distanceKm) {
          maxDist = {
            callsign: q.callsign,
            grid: q.grid,
            distanceKm: dist,
            bearing: brng,
            bearingText: bearingText(brng),
            country: q.country,
            band: q.band,
            mode: q.mode,
            date: q.qsoDate
          };
        }
      }

      // DXCC / 国家
      const country = q.country || 'Unknown';
      countries.add(country);

      const dxccEnt = lookupDxcc(q.callsign);
      if (dxccEnt !== null) {
        dxccMap.set(dxccEnt.name, dxccEnt);
        dxccFreq.set(dxccEnt.name, (dxccFreq.get(dxccEnt.name) || 0) + 1);
        continentCount.set(dxccEnt.continent, (continentCount.get(dxccEnt.continent) || 0) + 1);
        cqZoneCount.set(dxccEnt.cqZone, (cqZoneCount.get(dxccEnt.cqZone) || 0) + 1);
      }

      // Band/Mode 矩阵
      const band = q.band || freqToBand(q.freq);
      bandCount.set(band, (bandCount.get(band) || 0) + 1);
      modeCount.set(q.mode, (modeCount.get(q.mode) || 0) + 1);

      if (!bandMode.has(band)) {
        bandMode.set(band, new Map<string, number>());
      }
      const modeMap = bandMode.get(band)!;
      modeMap.set(q.mode, (modeMap.get(q.mode) || 0) + 1);
    }

    // Top DXCC（按 QSO 数降序，取前 10）
    const topDxcc: QsoAnDxccCount[] = [];
    dxccFreq.forEach((cnt: number, name: string) => {
      const ent = dxccMap.get(name);
      if (ent) {
        topDxcc.push({ entity: ent, count: cnt });
      }
    });
    topDxcc.sort((a, b) => b.count - a.count);

    // Top Grids（按 QSO 数降序，取前 10）
    const topGrids: QsoAnGridCount[] = [];
    gridFreq.forEach((cnt: number, g: string) => {
      topGrids.push({ grid: g, count: cnt });
    });
    topGrids.sort((a, b) => b.count - a.count);

    const dxccEntities = Array.from(dxccMap.values());

    return {
      totalQso: qsos.length,
      maxDistance: maxDist,
      uniqueDxccCount: dxccEntities.length,
      uniqueGrids4: grids4.size,
      uniqueGrids6: grids6.size,
      uniqueCountries: Array.from(countries).sort(),
      uniqueDxccEntities: dxccEntities,
      uniqueGrids4List: Array.from(grids4).sort(),
      bandModeMatrix: bandMode,
      bandStats: bandCount,
      modeStats: modeCount,
      cqZoneStats: cqZoneCount,
      continentStats: continentCount,
      topDxcc: topDxcc.slice(0, 10),
      topGrids: topGrids.slice(0, 10),
    };
  }

  /** 生成增强版 ADIF（含网格、国家、RST 等全部字段） */
  static buildAdifEnhanced(qsos: QsoFull[]): string {
    let text = 'HamLink ADIF export\r\n<adif_ver:5>3.1.4\r\n<programid:7>HamLink\r\n<eoh>\r\n';
    for (const q of qsos) {
      const parts: string[] = [];
      const call = q.callsign;
      parts.push(`<call:${call.length}>${call}`);

      const freqMHz = q.freq.toFixed(6);
      parts.push(`<freq:${freqMHz.length}>${freqMHz}`);

      if (q.band !== '') {
        parts.push(`<band:${(q.band.length + 1).toString()}>${q.band}m`);
      }
      if (q.mode !== '') {
        parts.push(`<mode:${q.mode.length}>${q.mode}`);
      }
      if (q.qsoDate !== '') {
        parts.push(`<qso_date:${q.qsoDate.length}>${q.qsoDate}`);
      }
      if (q.timeOn !== '') {
        parts.push(`<time_on:${q.timeOn.length}>${q.timeOn}`);
      }
      if (q.rstSent !== '') {
        parts.push(`<rst_sent:${q.rstSent.length}>${q.rstSent}`);
      }
      if (q.rstRecv !== '') {
        parts.push(`<rst_rcvd:${q.rstRecv.length}>${q.rstRecv}`);
      }
      if (q.grid !== '') {
        parts.push(`<gridsquare:${q.grid.length}>${q.grid}`);
      }
      if (q.country !== '') {
        parts.push(`<country:${q.country.length}>${q.country}`);
      }
      if (q.name !== '') {
        parts.push(`<name:${q.name.length}>${q.name}`);
      }
      if (q.qth !== '') {
        parts.push(`<qth:${q.qth.length}>${q.qth}`);
      }
      if (q.comment !== '') {
        parts.push(`<comment:${q.comment.length}>${q.comment}`);
      }
      if (q.cqZone > 0) {
        const z = q.cqZone.toString();
        parts.push(`<cqz:${z.length}>${z}`);
      }
      if (q.ituZone > 0) {
        const z = q.ituZone.toString();
        parts.push(`<ituz:${z.length}>${z}`);
      }
      parts.push('<eor>');
      text += parts.join(' ') + '\r\n';
    }
    return text;
  }
}
