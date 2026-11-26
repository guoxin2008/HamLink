/**
 * SatelliteService — 业余卫星过境预报
 * 内置常见业余卫星 TLE 数据，简化开普勒轨道模型计算位置和过境
 *
 * 核心算法：
 *   1. TLE → 轨道六根数（倾角/升交点/偏心率/近地点幅角/平近点角/平均运动）
 *   2. 开普勒方程迭代求解偏近点角
 *   3. 地心惯性坐标 → 大地坐标（经纬度/高度）
 *   4. 相对观测者计算仰角/方位角
 *   5. 时间步进扫描找过境窗口
 */
import { httpGet } from './HttpUtil';

/** 卫星信息 */
export interface Satellite {
  name: string;
  noradId: number;
  uplink: string;       // 上行频率
  downlink: string;     // 下行频率
  mode: string;         // 模式 (FM/USB/CW/Linear)
  tleLine1: string;
  tleLine2: string;
}

/** 过境预报 */
export interface SatellitePass {
  aosTime: string;      // AOS 时间 (可读)
  aosTimestamp: number; // AOS 时间戳 (ms)
  losTime: string;      // LOS 时间
  losTimestamp: number; // LOS 时间戳
  maxElevation: number; // 最大仰角 (度)
  aosAzimuth: number;   // AOS 方位角
  losAzimuth: number;   // LOS 方位角
  maxAzimuth: number;   // 最大仰角时方位角
  duration: number;     // 持续时间 (秒)
}

/** 卫星当前位置 */
export interface SatellitePosition {
  lat: number;          // 纬度
  lon: number;          // 经度
  alt: number;          // 高度 (km)
  azimuth: number;      // 方位角 (度，相对观测者)
  elevation: number;    // 仰角 (度，相对观测者)
  range: number;        // 距离 (km)
  rangeRate: number;    // 径向速度 (km/s)，负=接近，正=远离
}

/** 多普勒频偏计算结果 */
export interface DopplerResult {
  uplinkShift: number;       // 上行频偏 (Hz)
  downlinkShift: number;     // 下行频偏 (Hz)
  correctedUplink: number;   // 修正后上行频率 (Hz)
  correctedDownlink: number; // 修正后下行频率 (Hz)
  rangeRate: number;         // 径向速度 (m/s)
  dopplerFactor: number;     // 多普勒系数 (Δf/f)
}

/** TLE 解析结果 */
interface TleElements {
  inclination: number;    // 倾角 (rad)
  raan: number;           // 升交点经度 (rad)
  eccentricity: number;   // 偏心率
  argPerigee: number;     // 近地点幅角 (rad)
  meanAnomaly: number;    // 平近点角 (rad)
  meanMotion: number;     // 平均运动 (rev/day)
  epoch: number;          // 历元 (Julian Day)
}

/** 卫星地心坐标 */
interface SatGeoPos {
  lat: number;          // 纬度 (rad)
  lon: number;          // 经度 (rad)
  alt: number;          // 高度 (km)
}

/** 相对观测者的方位/仰角/距离 */
interface SatAzElRange {
  azimuth: number;      // 方位角 (度)
  elevation: number;    // 仰角 (度)
  range: number;        // 距离 (km)
}

/** 地球常数 */
const EARTH_RADIUS = 6371.0;          // km
const EARTH_MU = 398600.4418;         // km³/s²
const EARTH_ROTATION_RATE = 7.2921159e-5; // rad/s
const J2000 = 2451545.0;              // Julian Day 2000.0

/** 内置业余卫星数据 */
const BUILTIN_SATELLITES: Satellite[] = [
  {
    name: 'ISS (ZARYA)',
    noradId: 25544,
    uplink: '145.990 MHz FM (PL 67.0)',
    downlink: '145.800 MHz FM',
    mode: 'FM',
    tleLine1: '1 25544U 98067A   24320.50000000  .00016717  00000-0  10270-3 0  9999',
    tleLine2: '2 25544  51.6400 208.9000 0006700 130.0000 325.0000 15.50000000100000'
  },
  {
    name: 'SO-50 (SAUDISAT-1C)',
    noradId: 27959,
    uplink: '145.850 MHz FM (PL 67.0)',
    downlink: '436.795 MHz FM',
    mode: 'FM',
    tleLine1: '1 27959U 03049D   24320.50000000  .00000123  00000-0  00000-0 0  9990',
    tleLine2: '2 27959  64.5500 350.0000 0078000 340.0000 020.0000 14.80000000 00000'
  },
  {
    name: 'AO-91 (FOX-1B)',
    noradId: 43017,
    uplink: '435.250 MHz FM (PL 67.0)',
    downlink: '145.960 MHz FM',
    mode: 'FM',
    tleLine1: '1 43017U 17074A   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 43017  29.4600 300.0000 0034000 200.0000 160.0000 14.70000000 00000'
  },
  {
    name: 'AO-92 (FOX-1D)',
    noradId: 43137,
    uplink: '435.350 MHz FM (PL 67.0)',
    downlink: '145.880 MHz FM',
    mode: 'FM',
    tleLine1: '1 43137U 18004A   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 43137  29.4600 310.0000 0034000 210.0000 150.0000 14.70000000 00000'
  },
  {
    name: 'PO-101 (DIWATA-2B)',
    noradId: 43678,
    uplink: '145.900 MHz FM (PL 141.3)',
    downlink: '145.900 MHz FM',
    mode: 'FM',
    tleLine1: '1 43678U 18074B   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 43678  34.7000 280.0000 0045000 190.0000 170.0000 14.50000000 00000'
  },
  {
    name: 'CAS-3H (LILACSAT-2)',
    noradId: 40908,
    uplink: '144.350 MHz USB',
    downlink: '437.200 MHz USB',
    mode: 'Linear',
    tleLine1: '1 40908U 15049K   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 40908  97.6000 260.0000 0012000 180.0000 180.0000 15.10000000 00000'
  },
  {
    name: 'CAS-4A',
    noradId: 42761,
    uplink: '435.420 MHz USB',
    downlink: '145.915 MHz USB',
    mode: 'Linear',
    tleLine1: '1 42761U 17028A   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 42761  43.0000 290.0000 0023000 170.0000 190.0000 14.90000000 00000'
  },
  {
    name: 'CAS-4B',
    noradId: 42762,
    uplink: '435.400 MHz USB',
    downlink: '145.920 MHz USB',
    mode: 'Linear',
    tleLine1: '1 42762U 17028B   24320.50000000  .00001234  00000-0  00000-0 0  9990',
    tleLine2: '2 42762  43.0000 300.0000 0023000 180.0000 180.0000 14.90000000 00000'
  },
];

export class SatelliteService {

  /** 获取内置卫星列表 */
  static getSatellites(): Satellite[] {
    return BUILTIN_SATELLITES;
  }

  /** 从 celestrak.org 更新 TLE */
  static async updateTle(noradId: number): Promise<string | null> {
    const url = `https://celestrak.org/NORAD/elements/gp.php?CATNR=${noradId}&FORMAT=TLE`;
    try {
      const resp = await httpGet(url, 15000);
      const lines = resp.trim().split('\n');
      if (lines.length >= 3) {
        return lines[1].trim() + '\n' + lines[2].trim();
      }
      return null;
    } catch (_e) {
      return null;
    }
  }

  /** 解析 TLE 为轨道根数 */
  static parseTle(tle1: string, tle2: string): TleElements {
    // 第一行：历元
    const epochYear = parseInt(tle1.substring(18, 20), 10);
    const epochDay = parseFloat(tle1.substring(20, 32));
    const fullYear = epochYear < 57 ? 2000 + epochYear : 1900 + epochYear;
    const epoch = SatelliteService.dateToJulian(fullYear, 1, 1) + epochDay - 1;

    // 第二行：轨道六根数
    const inclination = SatelliteService.degToRad(parseFloat(tle2.substring(8, 16)));
    const raan = SatelliteService.degToRad(parseFloat(tle2.substring(17, 25)));
    const eccentricity = parseFloat('0.' + tle2.substring(26, 33).trim());
    const argPerigee = SatelliteService.degToRad(parseFloat(tle2.substring(34, 42)));
    const meanAnomaly = SatelliteService.degToRad(parseFloat(tle2.substring(43, 51)));
    const meanMotion = parseFloat(tle2.substring(52, 63));

    return { inclination, raan, eccentricity, argPerigee, meanAnomaly, meanMotion, epoch };
  }

  /** 计算卫星当前位置（相对观测者） */
  static getSatellitePosition(
    sat: Satellite,
    observerLat: number,
    observerLon: number,
    atTime: number = Date.now()
  ): SatellitePosition {
    const tle = SatelliteService.parseTle(sat.tleLine1, sat.tleLine2);
    const pos = SatelliteService.computeSatPos(tle, atTime);
    // 转换为相对观测者的仰角/方位角
    const obsRad = SatelliteService.degToRad(observerLat);
    const azEl = SatelliteService.toAzEl(pos.lat, pos.lon, pos.alt, obsRad, SatelliteService.degToRad(observerLon));

    // 计算径向速度：用前后各 0.5 秒的位置差分
    const dt = 1000; // 1 秒前后
    const posBefore = SatelliteService.computeSatPos(tle, atTime - dt);
    const azElBefore = SatelliteService.toAzEl(posBefore.lat, posBefore.lon, posBefore.alt, obsRad, SatelliteService.degToRad(observerLon));
    const posAfter = SatelliteService.computeSatPos(tle, atTime + dt);
    const azElAfter = SatelliteService.toAzEl(posAfter.lat, posAfter.lon, posAfter.alt, obsRad, SatelliteService.degToRad(observerLon));
    // 径向速度 = (距离变化) / (时间变化)，单位 km/s
    const rangeRate = (azElAfter.range - azElBefore.range) / 2.0;

    return {
      lat: SatelliteService.radToDeg(pos.lat),
      lon: SatelliteService.radToDeg(pos.lon),
      alt: pos.alt,
      azimuth: azEl.azimuth,
      elevation: azEl.elevation,
      range: azEl.range,
      rangeRate: rangeRate
    };
  }

  /** 计算多普勒频偏 */
  static calcDoppler(
    sat: Satellite,
    observerLat: number,
    observerLon: number,
    atTime: number = Date.now()
  ): DopplerResult {
    const pos = SatelliteService.getSatellitePosition(sat, observerLat, observerLon, atTime);
    // 径向速度 m/s（负 = 接近，频率升高）
    const vRadial = pos.rangeRate * 1000;
    const c = 299792458; // 光速 m/s
    const dopplerFactor = -vRadial / c; // 接近时为正（频率升高）

    // 解析上下行频率
    const uplinkHz = SatelliteService.parseFreqHz(sat.uplink);
    const downlinkHz = SatelliteService.parseFreqHz(sat.downlink);

    const uplinkShift = uplinkHz * dopplerFactor;
    const downlinkShift = downlinkHz * dopplerFactor;

    return {
      uplinkShift: uplinkShift,
      downlinkShift: downlinkShift,
      correctedUplink: uplinkHz + uplinkShift,
      correctedDownlink: downlinkHz + downlinkShift,
      rangeRate: vRadial,
      dopplerFactor: dopplerFactor
    };
  }

  /** 将频率字符串（如 "435.250 MHz"）解析为 Hz */
  static parseFreqHz(freqStr: string): number {
    const s = freqStr.toLowerCase().replace('mhz', '').replace('hz', '').trim();
    const mhz = parseFloat(s);
    if (isNaN(mhz)) return 0;
    return mhz * 1000000;
  }

  /** 预测未来 24 小时内的过境 */
  static predictPasses(
    sat: Satellite,
    observerLat: number,
    observerLon: number,
    minElevation: number = 5,
    hoursAhead: number = 24
  ): SatellitePass[] {
    const passes: SatellitePass[] = [];
    const startTime = Date.now();
    const endTime = startTime + hoursAhead * 3600 * 1000;
    const stepMs = 30 * 1000; // 30 秒步进

    let inPass = false;
    let passStart = 0;
    let maxEl = 0;
    let maxElTime = 0;
    let aosAz = 0;
    let prevEl = -1;

    for (let t = startTime; t < endTime; t += stepMs) {
      const pos = SatelliteService.getSatellitePosition(sat, observerLat, observerLon, t);
      const el = pos.elevation;

      if (!inPass && el >= minElevation && prevEl < minElevation) {
        // AOS
        inPass = true;
        passStart = t;
        maxEl = el;
        maxElTime = t;
        aosAz = pos.azimuth;
      }

      if (inPass) {
        if (el > maxEl) {
          maxEl = el;
          maxElTime = t;
        }
        if (el < minElevation && prevEl >= minElevation) {
          // LOS
          inPass = false;
          const losPos = SatelliteService.getSatellitePosition(sat, observerLat, observerLon, t);
          const maxPos = SatelliteService.getSatellitePosition(sat, observerLat, observerLon, maxElTime);
          passes.push({
            aosTime: SatelliteService.formatTime(passStart),
            aosTimestamp: passStart,
            losTime: SatelliteService.formatTime(t),
            losTimestamp: t,
            maxElevation: Math.round(maxEl),
            aosAzimuth: Math.round(aosAz),
            losAzimuth: Math.round(losPos.azimuth),
            maxAzimuth: Math.round(maxPos.azimuth),
            duration: Math.round((t - passStart) / 1000)
          });
        }
      }
      prevEl = el;
    }

    return passes;
  }

  // ==================== 内部轨道计算 ====================

  /** 计算卫星地心坐标 */
  private static computeSatPos(tle: TleElements, atTime: number): SatGeoPos {
    // 从历元到现在的时间（天）
    const currentJd = SatelliteService.msToJulian(atTime);
    const elapsedDays = currentJd - tle.epoch;

    // 平均运动 → 角速度 (rad/min)
    const n = tle.meanMotion * 2 * Math.PI / 1440; // rad/min
    // 当前平近点角
    const M = tle.meanAnomaly + n * elapsedDays * 1440;
    // 求解开普勒方程：E - e*sin(E) = M
    let E = M;
    for (let i = 0; i < 10; i++) {
      const delta = (E - tle.eccentricity * Math.sin(E) - M) / (1 - tle.eccentricity * Math.cos(E));
      E -= delta;
      if (Math.abs(delta) < 1e-8) break;
    }
    // 真近点角
    const trueAnomaly = 2 * Math.atan2(
      Math.sqrt(1 + tle.eccentricity) * Math.sin(E / 2),
      Math.sqrt(1 - tle.eccentricity) * Math.cos(E / 2)
    );
    // 轨道半径
    const a = Math.pow(EARTH_MU / Math.pow(n / 60, 2), 1 / 3); // 半长轴 (km)
    const r = a * (1 - tle.eccentricity * Math.cos(E));
    // 轨道平面坐标
    const xOrb = r * Math.cos(trueAnomaly);
    const yOrb = r * Math.sin(trueAnomaly);
    // 旋转到惯性坐标（升交点 + 倾角 + 近地点幅角）
    const cosW = Math.cos(tle.argPerigee);
    const sinW = Math.sin(tle.argPerigee);
    const cosO = Math.cos(tle.raan);
    const sinO = Math.sin(tle.raan);
    const cosI = Math.cos(tle.inclination);
    const sinI = Math.sin(tle.inclination);
    // 近地点幅角旋转
    const xP = xOrb * cosW - yOrb * sinW;
    const yP = xOrb * sinW + yOrb * cosW;
    // 升交点 + 倾角旋转
    const xI = xP * cosO - yP * cosI * sinO;
    const yI = xP * sinO + yP * cosI * cosO;
    const zI = yP * sinI;
    // 地球自转修正（惯性 → 大地）
    const gmst = SatelliteService.calcGmst(currentJd); // 格林尼治恒星时
    const lon = Math.atan2(yI, xI) - gmst;
    const lat = Math.atan2(zI, Math.sqrt(xI * xI + yI * yI));
    const alt = r - EARTH_RADIUS;
    // 规范经度到 [-π, π]
    let normLon = lon;
    while (normLon > Math.PI) normLon -= 2 * Math.PI;
    while (normLon < -Math.PI) normLon += 2 * Math.PI;
    return { lat, lon: normLon, alt };
  }

  /** 计算方位角和仰角 */
  private static toAzEl(
    satLat: number, satLon: number, satAlt: number,
    obsLat: number, obsLon: number
  ): SatAzElRange {
    const satR = EARTH_RADIUS + satAlt;
    // 地心坐标
    const obsX = EARTH_RADIUS * Math.cos(obsLat) * Math.cos(obsLon);
    const obsY = EARTH_RADIUS * Math.cos(obsLat) * Math.sin(obsLon);
    const obsZ = EARTH_RADIUS * Math.sin(obsLat);
    const satX = satR * Math.cos(satLat) * Math.cos(satLon);
    const satY = satR * Math.cos(satLat) * Math.sin(satLon);
    const satZ = satR * Math.sin(satLat);
    // 相对位置
    const dx = satX - obsX;
    const dy = satY - obsY;
    const dz = satZ - obsZ;
    // 旋转到观测者局部坐标（东/北/上）
    const sinLat = Math.sin(obsLat);
    const cosLat = Math.cos(obsLat);
    const sinLon = Math.sin(obsLon);
    const cosLon = Math.cos(obsLon);
    const east = -sinLon * dx + cosLon * dy;
    const north = -sinLat * cosLon * dx - sinLat * sinLon * dy + cosLat * dz;
    const up = cosLat * cosLon * dx + cosLat * sinLon * dy + sinLat * dz;
    const range = Math.sqrt(dx * dx + dy * dy + dz * dz);
    const elevation = Math.atan2(up, Math.sqrt(east * east + north * north));
    let azimuth = Math.atan2(east, north);
    if (azimuth < 0) azimuth += 2 * Math.PI;
    return { azimuth: SatelliteService.radToDeg(azimuth), elevation: SatelliteService.radToDeg(elevation), range };
  }

  // ==================== 工具方法 ====================

  private static degToRad(deg: number): number {
    return deg * Math.PI / 180;
  }

  private static radToDeg(rad: number): number {
    return rad * 180 / Math.PI;
  }

  private static dateToJulian(year: number, month: number, day: number): number {
    if (month <= 2) {
      year -= 1;
      month += 12;
    }
    const a = Math.floor(year / 100);
    const b = 2 - a + Math.floor(a / 4);
    return Math.floor(365.25 * (year + 4716)) + Math.floor(30.6001 * (month + 1)) + day + b - 1524.5;
  }

  private static msToJulian(ms: number): number {
    return J2000 + ms / 86400000;
  }

  /** 格林尼治恒星时（简化） */
  private static calcGmst(jd: number): number {
    const t = (jd - J2000) / 36525;
    let gmst = 280.46061837 + 360.98564736629 * (jd - J2000) + 0.000387933 * t * t - t * t * t / 38710000;
    gmst = gmst % 360;
    if (gmst < 0) gmst += 360;
    return SatelliteService.degToRad(gmst);
  }

  /** 格式化时间 */
  private static formatTime(ms: number): string {
    const d = new Date(ms);
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`;
  }

  /** 方位角转文字 */
  static azimuthText(az: number): string {
    const dirs = ['北', '东北', '东', '东南', '南', '西南', '西', '西北', '北'];
    return dirs[Math.round(az / 45)];
  }
}
