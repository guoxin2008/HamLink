/**
 * GridLocator — Maidenhead 网格定位数学工具
 * 四位网格（如 OM89）精度 ~100km，六位网格（如 OM89wx）精度 ~5km
 * 提供：经纬度⇄网格互转、两点距离（km）、方位角（°）
 */

/** 经纬度坐标 */
export interface LatLng {
  lat: number;
  lon: number;
}

/** 将经纬度转为 Maidenhead 网格定位（默认 6 位，可指定 4 位） */
export function latLngToGrid(lat: number, lon: number, digits: number = 6): string {
  const adjLon = lon + 180;
  const adjLat = lat + 90;

  // Field: A-R（18 格 × 20°lon, 10°lat）
  const fieldLon = Math.floor(adjLon / 20);
  const fieldLat = Math.floor(adjLat / 10);
  let grid = String.fromCharCode(65 + fieldLon) + String.fromCharCode(65 + fieldLat);

  if (digits <= 2) {
    return grid;
  }

  // Square: 0-9（10 格 × 2°lon, 1°lat）
  const sqLon = Math.floor((adjLon % 20) / 2);
  const sqLat = Math.floor(adjLat % 10);
  grid += sqLon.toString() + sqLat.toString();

  if (digits <= 4) {
    return grid;
  }

  // Subsquare: a-x（24 格 × 5'lon, 2.5'lat）
  const subLon = Math.floor(((adjLon % 20) % 2) * 12);
  const subLat = Math.floor((adjLat % 10) % 1 * 24);
  grid += String.fromCharCode(97 + subLon) + String.fromCharCode(97 + subLat);

  return grid;
}

/** 将 Maidenhead 网格定位转为经纬度（返回 subsquare 中心点） */
export function gridToLatLng(grid: string): LatLng {
  const g = grid.toUpperCase().trim();
  if (g.length < 4) {
    return { lat: 0, lon: 0 };
  }

  const fieldLon = g.charCodeAt(0) - 65;
  const fieldLat = g.charCodeAt(1) - 65;
  const sqLon = parseInt(g[2]);
  const sqLat = parseInt(g[3]);

  let lon = fieldLon * 20 + sqLon * 2;
  let lat = fieldLat * 10 + sqLat * 1;

  if (g.length >= 6) {
    const subLon = g.charCodeAt(4) - 65;
    const subLat = g.charCodeAt(5) - 65;
    lon += (subLon + 0.5) * (2 / 24);
    lat += (subLat + 0.5) * (1 / 24);
  } else {
    lon += 1; // square 中心
    lat += 0.5;
  }

  return { lat: lat - 90, lon: lon - 180 };
}

/** Haversine 公式计算两点间大圆距离（km） */
export function distanceKm(a: LatLng, b: LatLng): number {
  const R = 6371; // 地球半径 km
  const dLat = toRad(b.lat - a.lat);
  const dLon = toRad(b.lon - a.lon);
  const lat1 = toRad(a.lat);
  const lat2 = toRad(b.lat);

  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(lat1) * Math.cos(lat2) * Math.sin(dLon / 2) ** 2;
  return Math.round(2 * R * Math.asin(Math.sqrt(h)));
}

/** 计算从 a 到 b 的方位角（初始航向，0°=正北，顺时针） */
export function bearingDeg(a: LatLng, b: LatLng): number {
  const lat1 = toRad(a.lat);
  const lat2 = toRad(b.lat);
  const dLon = toRad(b.lon - a.lon);

  const y = Math.sin(dLon) * Math.cos(lat2);
  const x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon);
  let brng = (toDeg(Math.atan2(y, x)) + 360) % 360;
  return Math.round(brng);
}

/** 方位角转 8 方向文字（N/NE/E/SE/S/SW/W/NW） */
export function bearingText(deg: number): string {
  const dirs = ['N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW'];
  return dirs[Math.round(deg / 45) % 8];
}

/** 频率 MHz → 业余波段名 */
export function freqToBand(freqMHz: number): string {
  if (freqMHz >= 1.8 && freqMHz < 2.0) return '160m';
  if (freqMHz >= 3.5 && freqMHz < 4.0) return '80m';
  if (freqMHz >= 5.0 && freqMHz < 5.5) return '60m';
  if (freqMHz >= 7.0 && freqMHz < 7.3) return '40m';
  if (freqMHz >= 10.0 && freqMHz < 10.2) return '30m';
  if (freqMHz >= 14.0 && freqMHz < 14.4) return '20m';
  if (freqMHz >= 18.0 && freqMHz < 18.2) return '17m';
  if (freqMHz >= 21.0 && freqMHz < 21.5) return '15m';
  if (freqMHz >= 24.0 && freqMHz < 24.9) return '12m';
  if (freqMHz >= 28.0 && freqMHz < 30.0) return '10m';
  if (freqMHz >= 50.0 && freqMHz < 54.0) return '6m';
  if (freqMHz >= 144.0 && freqMHz < 148.0) return '2m';
  if (freqMHz >= 430.0 && freqMHz < 440.0) return '70cm';
  if (freqMHz >= 1240.0) return '23cm+';
  return 'Other';
}

function toRad(deg: number): number {
  return deg * Math.PI / 180;
}

function toDeg(rad: number): number {
  return rad * 180 / Math.PI;
}
