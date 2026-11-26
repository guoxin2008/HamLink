/**
 * BandPlanService — IARU 业余无线电频段计划
 * 覆盖 HF / VHF / UHF 全频段
 * 含频率范围、模式、功率、区域、使用说明
 */

/** 频段子类型 */
export type BandSegmentType = 'cw' | 'ssb' | 'data' | 'fm' | 'rtty' | 'psk' | 'ft8' | 'sstv' | 'am' | 'digi' | 'beacon' | 'satellite' | 'repeater' | 'simplex';

/** 频段区域 */
export type IaruRegion = 'all' | 'r1' | 'r2' | 'r3';

/** 频段子 */
export interface BandSegment {
  startFreq: number;   // MHz
  endFreq: number;     // MHz
  mode: BandSegmentType;
  label: string;
  region: IaruRegion;
  maxPower: number;    // W, 0=无限制
  note: string;
}

/** 频段定义 */
export interface Band {
  name: string;        // 如 '20m'
  startFreq: number;   // MHz
  endFreq: number;     // MHz
  category: string;    // 'HF' | 'VHF' | 'UHF' | 'SHF'
  segments: BandSegment[];
}

/** 频率查询结果 */
export interface FreqQueryResult {
  band: string;
  segment: BandSegment;
  inBand: boolean;
}

const ALL: IaruRegion = 'all';

export class BandPlanService {

  /** IARU 频段计划数据 */
  private static bands: Band[] = [
    // ============ HF ============
    {
      name: '2200m', startFreq: 0.1357, endFreq: 0.1378, category: 'HF',
      segments: [
        { startFreq: 0.1357, endFreq: 0.1360, mode: 'cw', label: 'CW', region: ALL, maxPower: 1, note: '极低频，需特殊天线' },
        { startFreq: 0.1360, endFreq: 0.1378, mode: 'data', label: '数据', region: ALL, maxPower: 1, note: 'QRSS / WSPR' }
      ]
    },
    {
      name: '630m', startFreq: 0.472, endFreq: 0.479, category: 'HF',
      segments: [
        { startFreq: 0.472, endFreq: 0.475, mode: 'cw', label: 'CW', region: ALL, maxPower: 5, note: 'WSPR 在 0.4742' },
        { startFreq: 0.475, endFreq: 0.479, mode: 'data', label: '数据', region: ALL, maxPower: 5, note: 'DGPS / WSPR' }
      ]
    },
    {
      name: '160m', startFreq: 1.800, endFreq: 2.000, category: 'HF',
      segments: [
        { startFreq: 1.800, endFreq: 1.838, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'Top Band，夜间传播好' },
        { startFreq: 1.838, endFreq: 1.840, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK' },
        { startFreq: 1.840, endFreq: 1.843, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 1500, note: '美洲 SSB' },
        { startFreq: 1.843, endFreq: 2.000, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话' }
      ]
    },
    {
      name: '80m', startFreq: 3.500, endFreq: 4.000, category: 'HF',
      segments: [
        { startFreq: 3.500, endFreq: 3.570, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 3.570, endFreq: 3.600, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK / FT8 (3.573)' },
        { startFreq: 3.600, endFreq: 3.700, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 1500, note: '美洲 SSB' },
        { startFreq: 3.700, endFreq: 3.790, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话' },
        { startFreq: 3.790, endFreq: 3.800, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'SSTV / FAX' },
        { startFreq: 3.800, endFreq: 4.000, mode: 'ssb', label: 'SSB', region: 'r1', maxPower: 1500, note: '欧洲/非洲 SSB' }
      ]
    },
    {
      name: '60m', startFreq: 5.06, endFreq: 5.45, category: 'HF',
      segments: [
        { startFreq: 5.06, endFreq: 5.45, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 100, note: '频道制：5.3305/5.3465/5.357/5.3715/5.4035 USB' }
      ]
    },
    {
      name: '40m', startFreq: 7.000, endFreq: 7.300, category: 'HF',
      segments: [
        { startFreq: 7.000, endFreq: 7.040, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 7.040, endFreq: 7.050, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'WSPR 7.0386' },
        { startFreq: 7.050, endFreq: 7.074, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK / FT8 (7.074)' },
        { startFreq: 7.074, endFreq: 7.125, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话' },
        { startFreq: 7.125, endFreq: 7.200, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 1500, note: '美洲 SSB' },
        { startFreq: 7.200, endFreq: 7.300, mode: 'ssb', label: 'SSB', region: 'r1', maxPower: 1500, note: '欧洲/非洲 SSB' }
      ]
    },
    {
      name: '30m', startFreq: 10.100, endFreq: 10.150, category: 'HF',
      segments: [
        { startFreq: 10.100, endFreq: 10.115, mode: 'cw', label: 'CW', region: ALL, maxPower: 200, note: 'CW 专区，限功率 200W' },
        { startFreq: 10.115, endFreq: 10.120, mode: 'data', label: '数据', region: ALL, maxPower: 200, note: 'RTTY / PSK' },
        { startFreq: 10.120, endFreq: 10.140, mode: 'data', label: '数据', region: ALL, maxPower: 200, note: 'FT8 (10.136) / WSPR' },
        { startFreq: 10.140, endFreq: 10.150, mode: 'data', label: '数据', region: ALL, maxPower: 200, note: 'SSTV / FAX' }
      ]
    },
    {
      name: '20m', startFreq: 14.000, endFreq: 14.350, category: 'HF',
      segments: [
        { startFreq: 14.000, endFreq: 14.040, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 14.040, endFreq: 14.070, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK' },
        { startFreq: 14.070, endFreq: 14.074, mode: 'data', label: 'FT8', region: ALL, maxPower: 1500, note: 'FT8 14.074 — 最活跃 FT8 频率' },
        { startFreq: 14.074, endFreq: 14.099, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'WSPR 14.0956 / Packet' },
        { startFreq: 14.100, endFreq: 14.100, mode: 'beacon', label: 'NCDXF', region: ALL, maxPower: 100, note: 'NCDXF/IRB 信标 14.100' },
        { startFreq: 14.100, endFreq: 14.350, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话 — 白天最佳 DX 频段' }
      ]
    },
    {
      name: '17m', startFreq: 18.068, endFreq: 18.168, category: 'HF',
      segments: [
        { startFreq: 18.068, endFreq: 18.095, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 18.095, endFreq: 18.110, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK / FT8 (18.100)' },
        { startFreq: 18.110, endFreq: 18.168, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话' }
      ]
    },
    {
      name: '15m', startFreq: 21.000, endFreq: 21.450, category: 'HF',
      segments: [
        { startFreq: 21.000, endFreq: 21.040, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 21.040, endFreq: 21.070, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK' },
        { startFreq: 21.070, endFreq: 21.074, mode: 'ft8', label: 'FT8', region: ALL, maxPower: 1500, note: 'FT8 21.074' },
        { startFreq: 21.074, endFreq: 21.150, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'Packet / WSPR 21.0946' },
        { startFreq: 21.150, endFreq: 21.450, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话 — 太阳活动高峰期极佳' }
      ]
    },
    {
      name: '12m', startFreq: 24.890, endFreq: 24.990, category: 'HF',
      segments: [
        { startFreq: 24.890, endFreq: 24.920, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 24.920, endFreq: 24.930, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK / FT8 (24.915)' },
        { startFreq: 24.930, endFreq: 24.990, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话' }
      ]
    },
    {
      name: '10m', startFreq: 28.000, endFreq: 29.700, category: 'HF',
      segments: [
        { startFreq: 28.000, endFreq: 28.070, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW 专区' },
        { startFreq: 28.070, endFreq: 28.120, mode: 'data', label: '数据', region: ALL, maxPower: 1500, note: 'RTTY / PSK / FT8 (28.074)' },
        { startFreq: 28.120, endFreq: 28.190, mode: 'beacon', label: '信标', region: ALL, maxPower: 100, note: '信标频段 28.190-28.300' },
        { startFreq: 28.190, endFreq: 28.190, mode: 'beacon', label: '信标', region: ALL, maxPower: 100, note: '信标' },
        { startFreq: 28.190, endFreq: 28.300, mode: 'beacon', label: '信标', region: ALL, maxPower: 100, note: 'NCDXF 信标区' },
        { startFreq: 28.300, endFreq: 28.500, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB 通话 — 太阳活动高峰期开通' },
        { startFreq: 28.500, endFreq: 28.600, mode: 'sstv', label: 'SSTV', region: ALL, maxPower: 1500, note: '慢扫描电视' },
        { startFreq: 28.600, endFreq: 29.300, mode: 'satellite', label: '卫星', region: ALL, maxPower: 1500, note: '卫星下行' },
        { startFreq: 29.300, endFreq: 29.510, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1500, note: 'SSB' },
        { startFreq: 29.510, endFreq: 29.520, mode: 'fm', label: 'FM', region: ALL, maxPower: 50, note: 'FM 信标' },
        { startFreq: 29.520, endFreq: 29.590, mode: 'repeater', label: '中继', region: ALL, maxPower: 50, note: 'FM 中继输入' },
        { startFreq: 29.600, endFreq: 29.700, mode: 'repeater', label: '中继', region: ALL, maxPower: 50, note: 'FM 中继输出' }
      ]
    },

    // ============ VHF ============
    {
      name: '6m', startFreq: 50.000, endFreq: 54.000, category: 'VHF',
      segments: [
        { startFreq: 50.000, endFreq: 50.100, mode: 'cw', label: 'CW', region: ALL, maxPower: 1500, note: 'CW / 信标 — 魔法频段' },
        { startFreq: 50.100, endFreq: 50.125, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'RTTY / PSK / WSPR' },
        { startFreq: 50.125, endFreq: 50.313, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 1000, note: 'SSB / FT8 (50.313)' },
        { startFreq: 50.313, endFreq: 50.323, mode: 'ft8', label: 'FT8', region: ALL, maxPower: 100, note: 'FT8 50.313 — VHF DX 核心' },
        { startFreq: 50.400, endFreq: 50.500, mode: 'fm', label: 'FM', region: ALL, maxPower: 50, note: 'FM 简易通讯' },
        { startFreq: 51.000, endFreq: 54.000, mode: 'repeater', label: '中继', region: ALL, maxPower: 50, note: 'FM 中继 / Simplex' }
      ]
    },
    {
      name: '4m', startFreq: 70.000, endFreq: 70.500, category: 'VHF',
      segments: [
        { startFreq: 70.000, endFreq: 70.090, mode: 'cw', label: 'CW', region: 'r1', maxPower: 100, note: '仅 Region 1（欧洲/非洲）' },
        { startFreq: 70.090, endFreq: 70.250, mode: 'ssb', label: 'SSB', region: 'r1', maxPower: 100, note: 'SSB / FT8 (70.154)' },
        { startFreq: 70.250, endFreq: 70.500, mode: 'fm', label: 'FM', region: 'r1', maxPower: 50, note: 'FM' }
      ]
    },
    {
      name: '2m', startFreq: 144.000, endFreq: 146.000, category: 'VHF',
      segments: [
        { startFreq: 144.000, endFreq: 144.100, mode: 'cw', label: 'CW', region: ALL, maxPower: 100, note: 'CW / 信标' },
        { startFreq: 144.100, endFreq: 144.150, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'RTTY / PSK / WSPR' },
        { startFreq: 144.150, endFreq: 144.174, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 100, note: 'SSB' },
        { startFreq: 144.174, endFreq: 144.178, mode: 'ft8', label: 'FT8', region: ALL, maxPower: 50, note: 'FT8 144.174' },
        { startFreq: 144.400, endFreq: 144.500, mode: 'fm', label: 'FM', region: ALL, maxPower: 50, note: 'FM Simplex' },
        { startFreq: 145.000, endFreq: 145.800, mode: 'repeater', label: '中继', region: ALL, maxPower: 50, note: 'FM 中继' },
        { startFreq: 145.800, endFreq: 146.000, mode: 'satellite', label: '卫星', region: ALL, maxPower: 50, note: '卫星 / ISS' }
      ]
    },
    {
      name: '1.25m', startFreq: 222.000, endFreq: 225.000, category: 'VHF',
      segments: [
        { startFreq: 222.000, endFreq: 222.025, mode: 'cw', label: 'CW', region: 'r2', maxPower: 50, note: '仅 Region 2（美洲）' },
        { startFreq: 222.025, endFreq: 223.370, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 50, note: 'SSB / CW' },
        { startFreq: 223.370, endFreq: 224.000, mode: 'fm', label: 'FM', region: 'r2', maxPower: 50, note: 'FM Simplex / 中继' }
      ]
    },

    // ============ UHF ============
    {
      name: '70cm', startFreq: 430.000, endFreq: 440.000, category: 'UHF',
      segments: [
        { startFreq: 430.000, endFreq: 432.000, mode: 'data', label: '数据', region: ALL, maxPower: 50, note: 'ATV / DMR / 数据' },
        { startFreq: 432.000, endFreq: 432.070, mode: 'cw', label: 'CW', region: ALL, maxPower: 50, note: 'CW / 信标' },
        { startFreq: 432.070, endFreq: 432.125, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 50, note: 'SSB' },
        { startFreq: 432.125, endFreq: 432.174, mode: 'ft8', label: 'FT8', region: ALL, maxPower: 20, note: 'FT8 432.174' },
        { startFreq: 433.400, endFreq: 434.000, mode: 'fm', label: 'FM', region: ALL, maxPower: 10, note: 'FM Simplex' },
        { startFreq: 434.000, endFreq: 435.000, mode: 'data', label: 'ATV', region: ALL, maxPower: 50, note: '业余电视' },
        { startFreq: 435.000, endFreq: 438.000, mode: 'satellite', label: '卫星', region: ALL, maxPower: 50, note: '卫星频段（上下行）' },
        { startFreq: 438.000, endFreq: 440.000, mode: 'repeater', label: '中继', region: ALL, maxPower: 20, note: 'FM / DMR 中继' }
      ]
    },
    {
      name: '33cm', startFreq: 902.000, endFreq: 928.000, category: 'UHF',
      segments: [
        { startFreq: 902.000, endFreq: 902.075, mode: 'cw', label: 'CW', region: 'r2', maxPower: 50, note: '仅 Region 2（美洲）' },
        { startFreq: 902.075, endFreq: 903.000, mode: 'ssb', label: 'SSB', region: 'r2', maxPower: 50, note: 'SSB / FT8 (903.174)' },
        { startFreq: 903.000, endFreq: 928.000, mode: 'repeater', label: '中继', region: 'r2', maxPower: 50, note: 'FM / DMR 中继' }
      ]
    },
    {
      name: '23cm', startFreq: 1240.000, endFreq: 1300.000, category: 'UHF',
      segments: [
        { startFreq: 1240.000, endFreq: 1243.000, mode: 'data', label: 'ATV', region: ALL, maxPower: 100, note: '业余电视' },
        { startFreq: 1243.000, endFreq: 1243.250, mode: 'cw', label: 'CW', region: ALL, maxPower: 50, note: 'CW / SSB / FT8 (1252.174)' },
        { startFreq: 1243.250, endFreq: 1260.000, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 50, note: 'SSB' },
        { startFreq: 1260.000, endFreq: 1270.000, mode: 'satellite', label: '卫星', region: ALL, maxPower: 50, note: '卫星下行' },
        { startFreq: 1270.000, endFreq: 1300.000, mode: 'repeater', label: '中继', region: ALL, maxPower: 50, note: '中继 / ATV' }
      ]
    },
    {
      name: '13cm', startFreq: 2300.000, endFreq: 2450.000, category: 'SHF',
      segments: [
        { startFreq: 2300.000, endFreq: 2304.000, mode: 'cw', label: 'CW', region: ALL, maxPower: 100, note: 'CW / SSB' },
        { startFreq: 2304.000, endFreq: 2312.000, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 100, note: 'SSB / FT8 (2304.174)' },
        { startFreq: 2312.000, endFreq: 2390.000, mode: 'data', label: 'ATV', region: ALL, maxPower: 100, note: 'ATV / 数据' },
        { startFreq: 2390.000, endFreq: 2450.000, mode: 'repeater', label: '中继', region: ALL, maxPower: 100, note: '中继 / 链路' }
      ]
    },
    {
      name: '9cm', startFreq: 3300.000, endFreq: 3500.000, category: 'SHF',
      segments: [
        { startFreq: 3300.000, endFreq: 3302.000, mode: 'cw', label: 'CW', region: ALL, maxPower: 100, note: 'CW / SSB / FT8 (3400.174)' },
        { startFreq: 3302.000, endFreq: 3400.000, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 100, note: 'SSB' },
        { startFreq: 3400.000, endFreq: 3500.000, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'ATV / 数据链路' }
      ]
    },
    {
      name: '6cm', startFreq: 5650.000, endFreq: 5925.000, category: 'SHF',
      segments: [
        { startFreq: 5650.000, endFreq: 5668.000, mode: 'cw', label: 'CW', region: ALL, maxPower: 100, note: 'CW / SSB / FT8 (5760.174)' },
        { startFreq: 5668.000, endFreq: 5760.000, mode: 'ssb', label: 'SSB', region: ALL, maxPower: 100, note: 'SSB' },
        { startFreq: 5760.000, endFreq: 5925.000, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'ATV / 数据' }
      ]
    },
    {
      name: '3cm', startFreq: 10000.000, endFreq: 10500.000, category: 'SHF',
      segments: [
        { startFreq: 10000.000, endFreq: 10368.000, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'ATV / 数据' },
        { startFreq: 10368.000, endFreq: 10370.000, mode: 'cw', label: 'CW', region: ALL, maxPower: 50, note: 'CW / SSB / FT8 (10368.174)' },
        { startFreq: 10370.000, endFreq: 10500.000, mode: 'data', label: '数据', region: ALL, maxPower: 100, note: 'ATV / 数据' }
      ]
    }
  ];

  /** 获取所有频段 */
  static getBands(): Band[] {
    return BandPlanService.bands;
  }

  /** 获取指定类别频段 */
  static getBandsByCategory(category: string): Band[] {
    const result: Band[] = [];
    for (const b of BandPlanService.bands) {
      if (b.category === category) {
        result.push(b);
      }
    }
    return result;
  }

  /** 获取所有类别 */
  static getCategories(): string[] {
    const cats: string[] = [];
    for (const b of BandPlanService.bands) {
      let found = false;
      for (const c of cats) {
        if (c === b.category) {
          found = true;
          break;
        }
      }
      if (!found) {
        cats.push(b.category);
      }
    }
    return cats;
  }

  /** 根据频率查找频段 */
  static findBand(freqMHz: number): Band | null {
    for (const b of BandPlanService.bands) {
      if (freqMHz >= b.startFreq && freqMHz <= b.endFreq) {
        return b;
      }
    }
    return null;
  }

  /** 根据频率查找具体频段子 */
  static findSegment(freqMHz: number): FreqQueryResult | null {
    const band = BandPlanService.findBand(freqMHz);
    if (!band) {
      return null;
    }
    for (const seg of band.segments) {
      if (freqMHz >= seg.startFreq && freqMHz <= seg.endFreq) {
        return { band: band.name, segment: seg, inBand: true };
      }
    }
    // 在频段范围内但不在任何子段
    return {
      band: band.name,
      segment: {
        startFreq: freqMHz,
        endFreq: freqMHz,
        mode: 'digi',
        label: '未知',
        region: 'all',
        maxPower: 0,
        note: '该频率不在标准子段内'
      },
      inBand: false
    };
  }

  /** 获取模式颜色 */
  static modeColor(mode: BandSegmentType): ResourceColor {
    switch (mode) {
      case 'cw': return $r('app.color.accent_light2');
      case 'ssb': return $r('app.color.success');
      case 'ft8': return $r('app.color.warning');
      case 'data': return $r('app.color.purple_light');
      case 'fm': return $r('app.color.danger');
      case 'rtty': return $r('app.color.purple_light');
      case 'psk': return $r('app.color.purple_light');
      case 'sstv': return $r('app.color.orange');
      case 'am': return $r('app.color.text_secondary');
      case 'beacon': return $r('app.color.orange');
      case 'satellite': return $r('app.color.purple');
      case 'repeater': return $r('app.color.danger');
      case 'digi': return $r('app.color.purple_light');
      default: return $r('app.color.text_secondary');
    }
  }

  /** 模式中文名 */
  static modeLabel(mode: BandSegmentType): string {
    const labels: Record<string, string> = {
      'cw': 'CW',
      'ssb': 'SSB',
      'data': '数据',
      'fm': 'FM',
      'rtty': 'RTTY',
      'psk': 'PSK',
      'ft8': 'FT8',
      'sstv': 'SSTV',
      'am': 'AM',
      'digi': '数字',
      'beacon': '信标',
      'satellite': '卫星',
      'repeater': '中继',
      'simplex': 'Simplex'
    };
    return labels[mode] || mode;
  }

  /** 区域中文名 */
  static regionLabel(region: IaruRegion): string {
    switch (region) {
      case 'all': return '全球';
      case 'r1': return 'R1（欧/非）';
      case 'r2': return 'R2（美洲）';
      case 'r3': return 'R3（亚/太）';
      default: return region;
    }
  }

  /** 功率格式化 */
  static powerLabel(watts: number): string {
    if (watts === 0) {
      return '无限制';
    }
    if (watts >= 1000) {
      return (watts / 1000).toFixed(0) + ' kW';
    }
    return watts.toString() + ' W';
  }

  /** 频率格式化 */
  static formatFreq(freqMHz: number): string {
    if (freqMHz >= 1000) {
      return freqMHz.toFixed(1) + ' MHz';
    } else if (freqMHz >= 100) {
      return freqMHz.toFixed(2) + ' MHz';
    } else if (freqMHz >= 10) {
      return freqMHz.toFixed(3) + ' MHz';
    } else {
      return freqMHz.toFixed(4) + ' MHz';
    }
  }
}
