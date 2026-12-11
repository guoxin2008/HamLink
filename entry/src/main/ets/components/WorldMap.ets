/**
 * WorldMapCanvas — 可复用世界通联地图组件
 * equirectangular 投影，Canvas transform 渲染，固定 2:1 画幅
 * 交互：单指拖动平移 / 双指捏合缩放（1~10x）/ 双击放大 / 点击选中数据点
 * 图层：大陆海岸线描边 / 中国南海诸岛·九段线 / Maidenhead 网格（field 2 字符 + 高倍 4 字符 square）/
 *   已通联网格高亮 / QSO 点位 + 大圆路径（可切回直线）/ DX spot / 卫星轨迹 /
 *   昼夜晨昏线 + 太阳直射点 / 赤道·回归线·极圈
 * 性能：可见范围裁剪、大圆路径与已通联网格缓存、zoom 分级标注、恒定屏幕尺寸标记
 * 主题色运行时经 resourceManager 解析（canvas 无法直接使用 $r）
 */
import { QsoFull } from '../common/QsoAnalyzer';
import { DxSpot } from '../common/DxClusterService';
import { Satellite, SatelliteService } from '../common/SatelliteService';
import { gridToLatLng, latLngToGrid } from '../common/GridLocator';
import { WORLD_OUTLINES, SEA_OVERLAYS, CHINA_KEY_ISLANDS, NINE_DASH_LINES } from './WorldOutlineData';

/** 频段颜色映射 */
export const BAND_COLORS: Record<string, string> = {
  '160m': '#8b0000', '80m': '#e74c3c', '60m': '#e67e22',
  '40m': '#f39c12', '30m': '#daa520', '20m': '#2f81f7',
  '17m': '#00bfff', '15m': '#3fb950', '12m': '#00ced1',
  '10m': '#a371f7', '6m': '#ff00ff', '2m': '#ffffff',
  '70cm': '#ffd700', 'Other': '#8b949e'
};

/** DXCC 前缀 → 大致经纬度（用于地图标注 DX spot） */
export const PREFIX_LATLON: Record<string, number[]> = {
  'K': [39, -98], 'N': [39, -98], 'W': [39, -98], 'AA': [39, -98], 'AB': [39, -98],
  'AL': [39, -98], 'AC': [39, -98], 'AD': [39, -98], 'AE': [39, -98], 'AF': [39, -98],
  'AG': [39, -98], 'AH': [21, -157], 'KH': [21, -157], 'NH': [21, -157], 'WH': [21, -157],
  'KP': [18, -66], 'WP': [18, -66],
  'JA': [36, 138], '7J': [36, 138], '7K': [36, 138], '8N': [36, 138],
  'BY': [35, 105], 'BG': [35, 105], 'BD': [35, 105], 'BH': [35, 105], 'BA': [35, 105],
  'BV': [24, 121], 'BU': [24, 121], 'BW': [14, 121], 'BX': [22, 114],
  'VR': [22, 114], 'VS': [22, 114], 'VR2': [22, 114],
  'HS': [13, 100], 'E2': [13, 100],
  'DU': [13, 122], '4D': [13, 122], '4E': [13, 122], '4F': [13, 122], '4I': [13, 122],
  'YB': [-2, 118], '8A': [-2, 118], '8I': [-2, 118], '8J': [-2, 118],
  '9W': [3, 102], '9V': [1, 104],
  'VK': [-25, 134], 'AX': [-25, 134], 'VI': [-25, 134], 'VH': [-25, 134],
  'ZL': [-41, 174], 'ZK': [-41, 174], 'ZM': [-41, 174],
  'G': [54, -2], 'M': [54, -2], '2E': [54, -2], '2A': [54, -2], '2D': [54, -2], '2W': [54, -2],
  'GD': [53, -3], 'GW': [52, -3], 'GI': [54, -6], 'GJ': [49, -2],
  'DA': [51, 10], 'DB': [51, 10], 'DC': [51, 10], 'DD': [51, 10], 'DF': [51, 10],
  'DG': [51, 10], 'DH': [51, 10], 'DI': [51, 10], 'DJ': [51, 10], 'DK': [51, 10], 'DL': [51, 10],
  'DM': [51, 10], 'DN': [51, 10], 'DO': [51, 10], 'DP': [51, 10], 'DQ': [51, 10], 'DR': [51, 10],
  'F': [47, 2], 'TM': [47, 2], 'TH': [47, 2],
  'I': [42, 12], 'IK': [42, 12], 'IN': [42, 12], 'IQ': [42, 12], 'IR': [42, 12], 'IT': [42, 12],
  'IV': [42, 12], 'IW': [42, 12], 'IX': [42, 12], 'IY': [42, 12], 'IZ': [42, 12],
  'EA': [40, -4], 'AM': [40, -4], 'AN': [40, -4], 'AO': [40, -4], 'EH': [40, -4],
  'CT': [39, -8], 'CQ': [39, -8], 'CR': [39, -8], 'CS': [39, -8],
  'OL': [50, 15],
  'OM': [62, 15], 'SM': [62, 15], '7S': [62, 15],
  'LA': [60, 10], 'LB': [60, 10], 'LC': [60, 10], 'LD': [60, 10], 'LE': [60, 10], 'LF': [60, 10],
  'LG': [60, 10], 'LH': [60, 10], 'LI': [60, 10], 'LJ': [60, 10], 'LK': [60, 10], 'LL': [60, 10],
  'LM': [60, 10], 'LN': [60, 10], 'JW': [78, 15], 'JX': [78, 15],
  'OH': [64, 26], 'OF': [64, 26], 'OG': [64, 26], 'OI': [64, 26], 'OJ': [60, 20],
  'OZ': [56, 10], '5P': [56, 10], '5Q': [56, 10],
  'PA': [52, 5], 'PB': [52, 5], 'PC': [52, 5], 'PD': [52, 5], 'PE': [52, 5], 'PF': [52, 5],
  'PG': [52, 5], 'PH': [52, 5], 'PI': [52, 5],
  'ON': [51, 5], 'OO': [51, 5], 'OP': [51, 5], 'OQ': [51, 5], 'OR': [51, 5], 'OS': [51, 5],
  'OT': [51, 5], 'OU': [51, 5],
  'HA': [47, 19], 'HG': [47, 19],
  'SP': [52, 19], 'SN': [52, 19], 'SO': [52, 19], 'SQ': [52, 19], 'SR': [52, 19], '3Z': [52, 19],
  'UA': [56, 38], 'UB': [56, 38], 'UC': [56, 38], 'UD': [56, 38], 'UE': [56, 38], 'UF': [56, 38],
  'UG': [56, 38], 'UH': [56, 38], 'UI': [56, 38],
  'R': [56, 38], 'RA': [56, 38], 'RB': [56, 38], 'RC': [56, 38], 'RD': [56, 38], 'RE': [56, 38],
  'RF': [56, 38], 'RG': [56, 38], 'RH': [56, 38], 'RI': [56, 38], 'RJ': [56, 38], 'RK': [56, 38],
  'RL': [56, 38], 'RM': [56, 38], 'RN': [56, 38], 'RO': [56, 38], 'RP': [56, 38], 'RQ': [56, 38],
  'RR': [56, 38], 'RS': [56, 38], 'RT': [56, 38], 'RU': [56, 38], 'RV': [56, 38], 'RW': [56, 38],
  'RX': [56, 38], 'RY': [56, 38], 'RZ': [56, 38],
  'UA9': [55, 83], 'RA9': [55, 83],
  'EK': [40, 45], 'ED': [40, 45],
  '4X': [31, 35], '4Z': [31, 35],
  'JY': [32, 36],
  'OD': [34, 36], 'YK': [34, 36],
  'SU': [27, 30], '6A': [27, 30], '6B': [27, 30], 'SS': [27, 30],
  '3V': [34, 9],
  '5B': [33, 33], 'C4': [35, 33], 'H2': [35, 33], 'P3': [35, 33], 'P4': [35, 33],
  '9H': [36, 14],
  'SV': [38, 24], 'J4': [38, 24], 'SW': [38, 24],
  'TA': [39, 35], 'TB': [39, 35], 'TC': [39, 35],
  'YU': [44, 21], 'YT': [44, 21],
  'S5': [46, 15], 'OK': [50, 15],
  'OE': [47, 14], 'HB': [47, 8], 'HB9': [47, 8], 'HB0': [47, 6],
  'LX': [50, 6], 'LZ': [43, 25],
  'YO': [46, 25], 'YP': [46, 25], 'YQ': [46, 25], 'YS': [46, 25],
  'UR': [49, 32], 'US': [49, 32], 'UT': [49, 32], 'UU': [49, 32], 'UV': [49, 32], 'UW': [49, 32],
  'UX': [49, 32], 'UY': [49, 32], 'UZ': [49, 32], 'EM': [49, 32], 'EN': [49, 32], 'EO': [49, 32],
  'EU': [49, 32], 'EV': [49, 32], 'EW': [49, 32],
  '4U1U': [39, -77], '4U1I': [47, 8],
  'PP': [-10, -55], 'PQ': [-10, -55], 'PR': [-10, -55], 'PS': [-10, -55], 'PT': [-10, -55],
  'PU': [-10, -55], 'PV': [-10, -55], 'PW': [-10, -55], 'PX': [-10, -55], 'PY': [-10, -55], 'ZV': [-10, -55],
  'ZW': [-10, -55], 'ZX': [-10, -55], 'ZY': [-10, -55], 'ZZ': [-10, -55],
  'LU': [-35, -65], 'LO': [-35, -65], 'LP': [-35, -65], 'LQ': [-35, -65], 'LR': [-35, -65], 'LS': [-35, -65],
  'LT': [-35, -65], 'LV': [-35, -65], 'LW': [-35, -65], 'AY': [-35, -65], 'AZ': [-35, -65],
  'CE': [-30, -71], 'CA': [-30, -71], 'CB': [-30, -71], 'CC': [-30, -71], 'CD': [-30, -71], 'CF': [-30, -71],
  'CG': [-30, -71], 'CH': [-30, -71], 'CI': [-30, -71], 'CJ': [-30, -71], 'CK': [-30, -71],
  '3G': [-30, -71], 'XQ': [-30, -71], 'XR': [-30, -71],
  'OA': [-10, -76], 'OB': [-10, -76], 'OC': [-10, -76], '4T': [-10, -76],
  'HC': [-2, -78], 'HD': [-2, -78],
  'HK': [4, -74], 'HJ': [4, -74], '5J': [4, -74], '5K': [4, -74],
  'YV': [8, -66], 'YW': [8, -66], 'YX': [8, -66], 'YY': [8, -66], '4M': [8, -66],
  'PZ': [4, -56],
  '8R': [5, -59],
  'CO': [23, -80], 'CM': [23, -80], 'T4': [23, -80], 'CL': [23, -80],
  'HI': [18, -70], 'H8': [18, -70], 'H9': [18, -70],
  'HH': [19, -72],
  'FS': [17, -62],
  'KP4': [18, -66], 'NP4': [18, -66], 'WP4': [18, -66],
  'KP2': [18, -65], 'NP2': [18, -65], 'WP2': [18, -65],
  'JV': [64, -21], 'OX': [64, -51], 'XP': [64, -21],
  'TF': [64, -21], 'OY': [62, -7],
  '5R': [-20, 47], '6X': [-20, 47],
  '5H': [-6, 35], '5I': [-6, 35],
  '5O': [9, 8],
  '9J': [-15, 28],
  '3DA': [-29, 30], '9G': [8, -1], 'C5': [13, -16],
  'EL': [6, -23], 'D4': [16, -24],
  '5N': [9, 8],
  'ZS': [-30, 25], 'ZR': [-30, 25], 'ZT': [-30, 25], 'ZU': [-30, 25],
  'V5': [-22, 17], 'A2': [-22, 24], 'A4': [-24, 18], 'A6': [24, 54],
  'A7': [25, 51], 'A9': [26, 50], '9K': [29, 48],
  'EP': [32, 53], 'EQ': [32, 53],
  'YI': [33, 44], 'HN': [33, 44],
  '4W': [-8, 125], '8X': [-6, 106], '8Z': [24, 46],
  '7X': [28, 3], '7R': [28, 3],
  '5A': [27, 17],
  '3C': [1, 10], '3D2': [-17, 178], '3D3': [-26, 31],
  '5W': [-13, -172], '3B': [-20, 57], '3B7': [-20, 47], '3B8': [-19, 63], '3B9': [-19, 63],
  '4S': [7, 81], '4O': [42, 19], '4U': [39, -77],
  '6Y': [18, -77], '6W': [14, -14],
  '8P': [13, -59], '8Q': [4, 73], '8S': [-17, 168],
  '9A': [45, 15], '9L': [8, -13], '9M': [3, 102], '9N': [28, 84], '9U': [-3, 30],
  '9X': [-2, 29], '9Y': [11, -61], '9Z': [11, -61]
};

/** 地图上可点击的数据点（x/y 为世界坐标 px） */
export interface MapPoint {
  type: string;       // 'qso' | 'dx' | 'sat'
  x: number;
  y: number;
  lat: number;
  lon: number;
  label: string;
  detail: string;
  color: string;
}

interface MapProjectedPoint {
  x: number;
  y: number;
}

/** 可见经纬范围 */
interface VisRange {
  lonMin: number;
  lonMax: number;
  latMin: number;
  latMax: number;
}

interface LatLon {
  lat: number;
  lon: number;
}

/** 大圆路径缓存（起点→终点球面采样点） */
class GcCacheEntry {
  lats: number[] = [];
  lons: number[] = [];
}

/** ARGB int → '#rrggbb'（补零） */
function colorToHex(c: number): string {
  const v = c & 0xFFFFFF;
  let s = v.toString(16);
  while (s.length < 6) {
    s = '0' + s;
  }
  return '#' + s;
}

/** 通过呼号前缀查找大致经纬度（最长前缀匹配，最多 4 字符） */
export function lookupCallLatLng(call: string): number[] | null {
  const c = call.toUpperCase().replace(/\d.*$/, '');
  for (let len = 4; len >= 1; len--) {
    if (c.length >= len) {
      const prefix = c.substring(0, len);
      const coords = PREFIX_LATLON[prefix];
      if (coords !== undefined) {
        return coords;
      }
    }
  }
  return null;
}

/** 大圆路径球面插值（slerp），n 段采样写入 out */
function greatCircleSamples(lat1: number, lon1: number, lat2: number, lon2: number,
  n: number, out: GcCacheEntry): void {
  const r = Math.PI / 180;
  const p1 = lat1 * r;
  const l1 = lon1 * r;
  const p2 = lat2 * r;
  const l2 = lon2 * r;
  const cs = Math.sin(p1) * Math.sin(p2) + Math.cos(p1) * Math.cos(p2) * Math.cos(l2 - l1);
  const d = Math.acos(Math.min(1, Math.max(-1, cs)));
  if (d < 1e-9) {
    out.lats.push(lat1, lat2);
    out.lons.push(lon1, lon2);
    return;
  }
  const sd = Math.sin(d);
  for (let i = 0; i <= n; i++) {
    const f = i / n;
    const a = Math.sin((1 - f) * d) / sd;
    const b = Math.sin(f * d) / sd;
    const x = a * Math.cos(p1) * Math.cos(l1) + b * Math.cos(p2) * Math.cos(l2);
    const y = a * Math.cos(p1) * Math.sin(l1) + b * Math.cos(p2) * Math.sin(l2);
    const z = a * Math.sin(p1) + b * Math.sin(p2);
    out.lats.push(Math.asin(Math.min(1, Math.max(-1, z))) / r);
    out.lons.push(Math.atan2(y, x) / r);
  }
}

@Component
export struct WorldMapCanvas {
  @Prop @Watch('onDataChanged') qsos: QsoFull[] = [];
  @Prop @Watch('onDataChanged') dxSpots: DxSpot[] = [];
  @Prop @Watch('onDataChanged') showQso: boolean = true;
  @Prop @Watch('onDataChanged') showDx: boolean = false;
  @Prop @Watch('onDataChanged') showSat: boolean = false;
  @Prop @Watch('onDataChanged') selectedSat: number = 0;
  @Prop @Watch('onDataChanged') homeLat: number = 0;
  @Prop @Watch('onDataChanged') homeLon: number = 0;
  @Prop @Watch('onDataChanged') homeGrid: string = '';
  @Prop @Watch('onDataChanged') showGridLabels: boolean = true;
  @Prop @Watch('onDataChanged') showWorkedGrids: boolean = true;
  @Prop @Watch('onDataChanged') showLegend: boolean = false;
  /** QSO 路径使用大圆（false 为直线） */
  @Prop @Watch('onDataChanged') showGreatCircle: boolean = true;
  /** 昼夜晨昏线 + 太阳直射点 */
  @Prop @Watch('onDataChanged') showTerminator: boolean = true;
  /** 选中点高亮回传（999 = 无选中） */
  @Prop @Watch('onDataChanged') selLat: number = 999;
  @Prop @Watch('onDataChanged') selLon: number = 999;
  /** 自增触发视图复位 */
  @Prop @Watch('onDataChanged') resetKey: number = 0;
  /** 点击数据点回调（未命中返回 null） */
  onPointTap: (p: MapPoint | null) => void = (_p: MapPoint | null) => {};
  /** 是否开启手势交互（首页预览卡传 false：不抢占外层滚动、不逐帧重绘） */
  @Prop interactive: boolean = true;

  private satellites: Satellite[] = [];
  private allPoints: MapPoint[] = [];
  private vpWidth: number = 0;              // vp 宽（触摸换算用）
  // 世界画幅（canvas px，2:1）
  private W: number = 0;
  private H: number = 0;
  // 视图变换：缩放倍数 + 视野中心（世界 px）
  private zoom: number = 1;
  private cx: number = 0;
  private cy: number = 0;
  private viewInit: boolean = false;
  // 手势状态
  private panStartCx: number = 0;
  private panStartCy: number = 0;
  private pinchStartZoom: number = 1;
  private tapSuppress: boolean = false;
  private lastTapMs: number = 0;
  private lastTapX: number = 0;
  private lastTapY: number = 0;
  // 缓存（qsos/home 变化时重建）
  private gcCache: GcCacheEntry[] = [];
  private workedCache: Set<string> = new Set<string>();
  private termTimer: number = -1;
  /** 是否可见（可见性变化时暂停/恢复定时重绘） */
  private isVisible: boolean = true;
  // 主题色（运行时解析，深色为回退值）
  private colOcean: string = '#0c1622';
  private colLand: string = '#24374d';
  private colCoast: string = '#3d5a75';
  private colGrid: string = '#35516c';
  private colLabel: string = '#7c92ac';
  private colWorked: string = '#3fb950';
  private colDanger: string = '#f85149';
  private renderSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderSettings);

  aboutToAppear(): void {
    this.satellites = SatelliteService.getSatellites();
    this.resolveThemeColors();
    this.rebuildCaches();
    // 晨昏线随时间缓慢移动，定时刷新（离屏时跳过，避免导航栈内多个地图空转重绘）
    this.termTimer = setInterval(() => {
      if (this.showTerminator && this.isVisible) {
        this.redraw();
      }
    }, 60000);
  }

  aboutToDisappear(): void {
    if (this.termTimer >= 0) {
      clearInterval(this.termTimer);
      this.termTimer = -1;
    }
  }

  /** 解析主题 token 为 hex（canvas 不能直接使用 $r） */
  private resolveThemeColors(): void {
    const appCtx = this.getUIContext().getHostContext();
    if (appCtx === undefined || appCtx === null) {
      return;
    }
    try {
      const rm = appCtx.resourceManager;
      this.colOcean = colorToHex(rm.getColorSync($r('app.color.map_ocean').id));
      this.colLand = colorToHex(rm.getColorSync($r('app.color.map_land').id));
      this.colCoast = colorToHex(rm.getColorSync($r('app.color.map_coast').id));
      this.colGrid = colorToHex(rm.getColorSync($r('app.color.map_grid').id));
      this.colLabel = colorToHex(rm.getColorSync($r('app.color.map_label').id));
      this.colWorked = colorToHex(rm.getColorSync($r('app.color.success').id));
      this.colDanger = colorToHex(rm.getColorSync($r('app.color.danger').id));
    } catch (_e) {
      // 保留深色回退值
    }
  }

  private onDataChanged(propName: string): void {
    if (propName === 'qsos' || propName === 'homeLat' || propName === 'homeLon') {
      this.rebuildCaches();
    }
    if (propName === 'resetKey') {
      this.resetView();
      return;
    }
    this.redraw();
  }

  private resetView(): void {
    this.zoom = 1;
    if (this.W > 0) {
      this.cx = this.W / 2;
      this.cy = this.H / 2;
    }
    this.redraw();
  }

  private redraw(): void {
    if (this.canvasCtx.width > 0 && this.canvasCtx.height > 0) {
      this.drawMap(this.canvasCtx);
    }
  }

  /** 重建大圆路径与已通联网格缓存 */
  private rebuildCaches(): void {
    this.workedCache = new Set<string>();
    this.gcCache = [];
    const hasHome = !(this.homeLat === 0 && this.homeLon === 0);
    for (const q of this.qsos) {
      let g = q.grid;
      if (g.length < 4 && !(q.lat === 0 && q.lon === 0)) {
        g = latLngToGrid(q.lat, q.lon, 4);
      }
      if (g.length >= 4) {
        this.workedCache.add(g.toUpperCase().substring(0, 4));
      }
      const entry = new GcCacheEntry();
      let lat = q.lat;
      let lon = q.lon;
      if (lat === 0 && lon === 0 && q.grid !== '' && q.grid.length >= 4) {
        const ll = gridToLatLng(q.grid);
        lat = ll.lat;
        lon = ll.lon;
      }
      if (hasHome && !(lat === 0 && lon === 0)) {
        greatCircleSamples(this.homeLat, this.homeLon, lat, lon, 48, entry);
      }
      this.gcCache.push(entry);
    }
  }

  /** 等距投影：经纬度 → 世界坐标 px */
  private project(lat: number, lon: number): MapProjectedPoint {
    const x = (lon + 180) / 360 * this.W;
    const y = (90 - lat) / 180 * this.H;
    return { x: x, y: y };
  }

  /** canvas px 与 vp px 的换算系数 */
  private density(): number {
    return this.vpWidth > 0 ? this.canvasCtx.width / this.vpWidth : 1;
  }

  /** 视野钳制：不让世界画幅离开屏幕 */
  private clampView(): void {
    if (this.zoom < 1) {
      this.zoom = 1;
    }
    if (this.zoom > 10) {
      this.zoom = 10;
    }
    if (this.W <= 0 || this.H <= 0) {
      return;
    }
    const halfW = this.canvasCtx.width / (2 * this.zoom);
    const halfH = this.canvasCtx.height / (2 * this.zoom);
    if (halfW * 2 >= this.W) {
      this.cx = this.W / 2;
    } else {
      this.cx = Math.min(Math.max(this.cx, halfW), this.W - halfW);
    }
    if (halfH * 2 >= this.H) {
      this.cy = this.H / 2;
    } else {
      this.cy = Math.min(Math.max(this.cy, halfH), this.H - halfH);
    }
  }

  /** 当前可见经纬范围 */
  private visibleRange(): VisRange {
    const halfW = this.canvasCtx.width / (2 * this.zoom);
    const halfH = this.canvasCtx.height / (2 * this.zoom);
    let lonMin = (this.cx - halfW) / this.W * 360 - 180;
    let lonMax = (this.cx + halfW) / this.W * 360 - 180;
    let latMin = 90 - (this.cy + halfH) / this.H * 180;
    let latMax = 90 - (this.cy - halfH) / this.H * 180;
    if (lonMin < -180) {
      lonMin = -180;
    }
    if (lonMax > 180) {
      lonMax = 180;
    }
    if (latMin < -90) {
      latMin = -90;
    }
    if (latMax > 90) {
      latMax = 90;
    }
    return { lonMin: lonMin, lonMax: lonMax, latMin: latMin, latMax: latMax };
  }

  /** 太阳直射点（NOAA 近似公式） */
  private subsolar(nowMs: number): LatLon {
    const d = new Date(nowMs);
    const start = Date.UTC(d.getUTCFullYear(), 0, 0);
    const doy = (nowMs - start) / 86400000;
    const g = 2 * Math.PI / 365 * (doy - 1);
    const decl = 0.006918 - 0.399912 * Math.cos(g) + 0.070257 * Math.sin(g)
      - 0.006758 * Math.cos(2 * g) + 0.000907 * Math.sin(2 * g)
      - 0.002697 * Math.cos(3 * g) + 0.00148 * Math.sin(3 * g);
    const eqMin = 229.18 * (0.000075 + 0.001868 * Math.cos(g) - 0.032077 * Math.sin(g)
      - 0.014615 * Math.cos(2 * g) - 0.040849 * Math.sin(2 * g));
    const utcH = d.getUTCHours() + d.getUTCMinutes() / 60 + d.getUTCSeconds() / 3600;
    let lon = -15 * (utcH - 12) - eqMin / 4;
    lon = ((lon + 540) % 360) - 180;
    return { lat: decl * 180 / Math.PI, lon: lon };
  }

  // ==================== 手势 ====================

  private applyPan(offXVp: number, offYVp: number): void {
    if (!this.interactive) {
      return;
    }
    const d = this.density();
    this.cx = this.panStartCx - offXVp * d / this.zoom;
    this.cy = this.panStartCy - offYVp * d / this.zoom;
    this.clampView();
    this.redraw();
  }

  /** 以 (vpX, vpY) 为锚点缩放到 targetZoom */
  private zoomAt(vpX: number, vpY: number, targetZoom: number): void {
    if (this.canvasCtx.width <= 0 || this.zoom <= 0) {
      return;
    }
    const d = this.density();
    const px = vpX * d;
    const py = vpY * d;
    const tx = this.canvasCtx.width / 2 - this.cx * this.zoom;
    const ty = this.canvasCtx.height / 2 - this.cy * this.zoom;
    const wx = (px - tx) / this.zoom;
    const wy = (py - ty) / this.zoom;
    this.zoom = targetZoom;
    this.cx = wx - (px - this.canvasCtx.width / 2) / this.zoom;
    this.cy = wy - (py - this.canvasCtx.height / 2) / this.zoom;
    this.clampView();
    this.redraw();
  }

  private applyPinch(scale: number, vpX: number, vpY: number): void {
    if (!this.interactive) {
      return;
    }
    let target = this.pinchStartZoom * scale;
    if (target < 1) {
      target = 1;
    }
    if (target > 10) {
      target = 10;
    }
    this.zoomAt(vpX, vpY, target);
  }

  private applyDoubleTap(vpX: number, vpY: number): void {
    if (this.zoom >= 8) {
      this.resetView();
      return;
    }
    let target = this.zoom * 2;
    if (target > 8) {
      target = 8;
    }
    this.zoomAt(vpX, vpY, target);
  }

  /** 点击查找最近数据点（含双击放大判定） */
  private handleTap(vpX: number, vpY: number): void {
    if (!this.interactive) {
      return;
    }
    if (this.tapSuppress) {
      return;
    }
    const now = Date.now();
    const dx = vpX - this.lastTapX;
    const dy = vpY - this.lastTapY;
    if (now - this.lastTapMs < 320 && Math.sqrt(dx * dx + dy * dy) < 30) {
      this.lastTapMs = 0;
      this.applyDoubleTap(vpX, vpY);
      return;
    }
    this.lastTapMs = now;
    this.lastTapX = vpX;
    this.lastTapY = vpY;
    if (this.vpWidth <= 0 || this.W <= 0) {
      return;
    }
    const d = this.density();
    const px = vpX * d;
    const py = vpY * d;
    const tx = this.canvasCtx.width / 2 - this.cx * this.zoom;
    const ty = this.canvasCtx.height / 2 - this.cy * this.zoom;
    const wx = (px - tx) / this.zoom;
    const wy = (py - ty) / this.zoom;
    const th = 26 * d / this.zoom;
    let minDist = 1e9;
    let closest: MapPoint | null = null;
    for (const p of this.allPoints) {
      const ddx = p.x - wx;
      const ddy = p.y - wy;
      const dist = Math.sqrt(ddx * ddx + ddy * ddy);
      if (dist < minDist && dist < th) {
        minDist = dist;
        closest = p;
      }
    }
    this.onPointTap(closest);
  }

  // ==================== 绘制 ====================

  private drawMap(canvas: CanvasRenderingContext2D): void {
    const w = canvas.width;
    const h = canvas.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    this.W = h * 2 < w ? h * 2 : w;
    this.H = this.W / 2;
    if (!this.viewInit) {
      this.cx = this.W / 2;
      this.cy = this.H / 2;
      this.viewInit = true;
    }
    this.clampView();
    const u = this.W / 1000;             // 世界缩放单位
    const d = this.density();            // vp→px 系数

    // 海洋铺满画布（平移缩放后无空白边带）
    canvas.fillStyle = this.colOcean;
    canvas.fillRect(0, 0, w, h);

    canvas.save();
    canvas.setTransform(this.zoom, 0, 0, this.zoom,
      w / 2 - this.cx * this.zoom, h / 2 - this.cy * this.zoom);

    const vis = this.visibleRange();
    this.allPoints = [];

    // ===== 大陆 + 海岸线描边 =====
    canvas.fillStyle = this.colLand;
    canvas.strokeStyle = this.colCoast;
    canvas.lineWidth = Math.max(0.6, 0.8 * u) / this.zoom;
    for (const poly of WORLD_OUTLINES) {
      canvas.beginPath();
      for (let i = 0; i < poly.length; i++) {
        const p = this.project(poly[i][0], poly[i][1]);
        if (i === 0) {
          canvas.moveTo(p.x, p.y);
        } else {
          canvas.lineTo(p.x, p.y);
        }
      }
      canvas.closePath();
      canvas.fill();
      canvas.stroke();
    }
    // 内陆海覆盖层（黑海/里海/五大湖）
    canvas.fillStyle = this.colOcean;
    for (const poly of SEA_OVERLAYS) {
      canvas.beginPath();
      for (let i = 0; i < poly.length; i++) {
        const p = this.project(poly[i][0], poly[i][1]);
        if (i === 0) {
          canvas.moveTo(p.x, p.y);
        } else {
          canvas.lineTo(p.x, p.y);
        }
      }
      canvas.closePath();
      canvas.fill();
      canvas.stroke();
    }

    // ===== 中国关键岛礁（钓鱼岛/赤尾屿/西沙/南沙等，恒定屏幕尺寸） =====
    canvas.fillStyle = this.colLand;
    canvas.strokeStyle = this.colCoast;
    canvas.lineWidth = Math.max(0.5, 0.7 * u) / this.zoom;
    for (const isl of CHINA_KEY_ISLANDS) {
      if (isl[1] + 2 < vis.lonMin || isl[1] - 2 > vis.lonMax ||
        isl[0] + 2 < vis.latMin || isl[0] - 2 > vis.latMax) {
        continue;
      }
      const p = this.project(isl[0], isl[1]);
      canvas.beginPath();
      canvas.arc(p.x, p.y, Math.max(1.2, 2.2 * u) / this.zoom, 0, 2 * Math.PI);
      canvas.fill();
      canvas.stroke();
    }

    // ===== 南海九段线 =====
    canvas.strokeStyle = this.colCoast;
    canvas.lineWidth = Math.max(0.8, 1.4 * u) / this.zoom;
    for (const seg of NINE_DASH_LINES) {
      if (seg[0][1] + 3 < vis.lonMin || seg[0][1] - 3 > vis.lonMax ||
        seg[1][1] + 3 < vis.lonMin || seg[1][1] - 3 > vis.lonMax ||
        seg[0][0] + 3 < vis.latMin || seg[0][0] - 3 > vis.latMax ||
        seg[1][0] + 3 < vis.latMin || seg[1][0] - 3 > vis.latMax) {
        continue;
      }
      const p0 = this.project(seg[0][0], seg[0][1]);
      const p1 = this.project(seg[1][0], seg[1][1]);
      canvas.beginPath();
      canvas.moveTo(p0.x, p0.y);
      canvas.lineTo(p1.x, p1.y);
      canvas.stroke();
    }

    // ===== 已通联网格高亮（4 字符网格，2°×1°，视口裁剪） =====
    if (this.showWorkedGrids && this.workedCache.size > 0) {
      canvas.fillStyle = this.colWorked;
      canvas.globalAlpha = 0.22;
      for (const g of this.workedCache) {
        const fl = g.charCodeAt(0) - 65;
        const fa = g.charCodeAt(1) - 65;
        const sl = g.charCodeAt(2) - 48;
        const sa = g.charCodeAt(3) - 48;
        if (fl < 0 || fl > 17 || fa < 0 || fa > 17 || sl < 0 || sl > 9 || sa < 0 || sa > 9) {
          continue;
        }
        const lon0 = fl * 20 + sl * 2 - 180;
        const lat0 = fa * 10 + sa - 90;
        if (lon0 + 2 < vis.lonMin || lon0 > vis.lonMax || lat0 + 1 < vis.latMin || lat0 > vis.latMax) {
          continue;
        }
        const p0 = this.project(lat0 + 1, lon0);
        const p1 = this.project(lat0, lon0 + 2);
        canvas.fillRect(p0.x, p0.y, p1.x - p0.x, p1.y - p0.y);
      }
      canvas.globalAlpha = 1.0;
    }

    // ===== Maidenhead field 网格线（20°×10°，可见范围） =====
    canvas.strokeStyle = this.colGrid;
    canvas.lineWidth = Math.max(0.5, 0.6 * u) / this.zoom;
    const lonStep = Math.ceil(vis.lonMin / 20) * 20;
    for (let lon = lonStep; lon <= vis.lonMax; lon += 20) {
      const p0 = this.project(vis.latMin, lon);
      const p1 = this.project(vis.latMax, lon);
      canvas.beginPath();
      canvas.moveTo(p0.x, p0.y);
      canvas.lineTo(p1.x, p1.y);
      canvas.stroke();
    }
    const latStep = Math.ceil(vis.latMin / 10) * 10;
    for (let lat = latStep; lat <= vis.latMax; lat += 10) {
      const p0 = this.project(lat, vis.lonMin);
      const p1 = this.project(lat, vis.lonMax);
      canvas.beginPath();
      canvas.moveTo(p0.x, p0.y);
      canvas.lineTo(p1.x, p1.y);
      canvas.stroke();
    }

    // ===== 子网格线（2°×1°，高倍可见范围） =====
    if (this.zoom >= 2.5) {
      canvas.lineWidth = Math.max(0.3, 0.3 * u) / this.zoom;
      canvas.globalAlpha = 0.7;
      const sLon = Math.ceil(vis.lonMin / 2) * 2;
      for (let lon = sLon; lon <= vis.lonMax; lon += 2) {
        const p0 = this.project(vis.latMin, lon);
        const p1 = this.project(vis.latMax, lon);
        canvas.beginPath();
        canvas.moveTo(p0.x, p0.y);
        canvas.lineTo(p1.x, p1.y);
        canvas.stroke();
      }
      const sLat = Math.ceil(vis.latMin / 1) * 1;
      for (let lat = sLat; lat <= vis.latMax; lat += 1) {
        const p0 = this.project(lat, vis.lonMin);
        const p1 = this.project(lat, vis.lonMax);
        canvas.beginPath();
        canvas.moveTo(p0.x, p0.y);
        canvas.lineTo(p1.x, p1.y);
        canvas.stroke();
      }
      canvas.globalAlpha = 1.0;
    }

    // ===== 网格标注（zoom 分级：field 2 字符 / square 4 字符） =====
    if (this.showGridLabels) {
      canvas.fillStyle = this.colLabel;
      canvas.textAlign = 'center';
      if (this.zoom < 6) {
        // field 标注（zoom>2.5 后字号封顶，避免放大后过大）
        const raw = Math.max(8, this.W / 110);
        const fs = raw * Math.min(this.zoom, 1.6) / this.zoom;
        canvas.font = fs.toFixed(1) + 'px sans-serif';
        for (let fi = 0; fi < 18; fi++) {
          const lonC = fi * 20 + 10;
          if (lonC + 10 < vis.lonMin || lonC - 10 > vis.lonMax) {
            continue;
          }
          for (let fj = 0; fj < 18; fj++) {
            const latC = 90 - fj * 10 - 5;
            if (latC + 5 < vis.latMin || latC - 5 > vis.latMax) {
              continue;
            }
            const label = String.fromCharCode(65 + fi) + String.fromCharCode(65 + fj);
            const p = this.project(latC, lonC);
            canvas.fillText(label, p.x, p.y + fs * 0.35);
          }
        }
      }
      if (this.zoom >= 6) {
        // square 标注（4 字符，2°×1° 中心）
        const fs = Math.max(9, this.W / 90) / this.zoom;
        canvas.font = fs.toFixed(1) + 'px sans-serif';
        const sLon = Math.ceil((vis.lonMin + 180) / 2) * 2 - 180;
        const latTopStart = Math.ceil(90 - vis.latMax);
        const latTopEnd = Math.floor(90 - vis.latMin);
        for (let lon0 = sLon; lon0 <= vis.lonMax; lon0 += 2) {
          const fi = Math.floor((lon0 + 180) / 20);
          const sl = Math.floor((lon0 + 180) % 20 / 2);
          for (let latTop = latTopStart; latTop <= latTopEnd; latTop++) {
            const fj = Math.floor(latTop / 10);
            const sa = latTop % 10;
            const label = String.fromCharCode(65 + fi) + String.fromCharCode(65 + fj)
              + sl.toString() + sa.toString();
            const p = this.project(90 - latTop - 0.5, lon0 + 1);
            canvas.fillText(label, p.x, p.y + fs * 0.35);
          }
        }
      }
      canvas.textAlign = 'left';
    }

    // ===== 赤道（实线）/ 回归线·极圈（虚线） =====
    canvas.strokeStyle = this.colGrid;
    canvas.lineWidth = Math.max(0.5, 0.7 * u) / this.zoom;
    const eq0 = this.project(0, -180);
    const eq1 = this.project(0, 180);
    canvas.beginPath();
    canvas.moveTo(eq0.x, eq0.y);
    canvas.lineTo(eq1.x, eq1.y);
    canvas.stroke();
    canvas.setLineDash([5 * u / this.zoom, 4 * u / this.zoom]);
    canvas.globalAlpha = 0.8;
    const specials: number[] = [23.436, -23.436, 66.564, -66.564];
    for (const lat of specials) {
      const p0 = this.project(lat, -180);
      const p1 = this.project(lat, 180);
      canvas.beginPath();
      canvas.moveTo(p0.x, p0.y);
      canvas.lineTo(p1.x, p1.y);
      canvas.stroke();
    }
    canvas.setLineDash([]);
    canvas.globalAlpha = 1.0;

    // ===== 昼夜晨昏线 + 太阳直射点 =====
    if (this.showTerminator) {
      this.drawTerminator(canvas, u);
    }

    // ===== 本台标记 =====
    const hasHome = !(this.homeLat === 0 && this.homeLon === 0);
    const home = hasHome ? this.project(this.homeLat, this.homeLon) : null;
    if (hasHome && home !== null) {
      canvas.fillStyle = this.colDanger;
      canvas.beginPath();
      canvas.arc(home.x, home.y, Math.max(2, 5 * u) / this.zoom, 0, 2 * Math.PI);
      canvas.fill();
      canvas.strokeStyle = this.colDanger;
      canvas.lineWidth = Math.max(0.5, 1 * u) / this.zoom;
      canvas.beginPath();
      canvas.arc(home.x, home.y, Math.max(4, 10 * u) / this.zoom, 0, 2 * Math.PI);
      canvas.stroke();
      const hfs = Math.max(5, Math.max(9, this.W / 100)) / this.zoom;
      canvas.font = hfs.toFixed(1) + 'px sans-serif';
      canvas.fillText(this.homeGrid !== '' ? this.homeGrid : 'QTH',
        home.x + 12 * u / this.zoom, home.y + 4 * u / this.zoom);
    }

    // ===== QSO 通联点位 + 大圆路径 =====
    if (this.showQso) {
      const ptR = Math.max(2, 3 * u) / this.zoom;
      for (let qi = 0; qi < this.qsos.length; qi++) {
        const q = this.qsos[qi];
        let lat = q.lat;
        let lon = q.lon;
        if ((lat === 0 && lon === 0) && q.grid !== '' && q.grid.length >= 4) {
          const ll = gridToLatLng(q.grid);
          lat = ll.lat;
          lon = ll.lon;
        }
        if (lat === 0 && lon === 0) {
          continue;
        }
        if (lon + 2 < vis.lonMin || lon - 2 > vis.lonMax ||
          lat + 2 < vis.latMin || lat - 2 > vis.latMax) {
          continue;
        }
        const pt = this.project(lat, lon);
        const bc = BAND_COLORS[q.band];
        const color = bc !== undefined ? bc : '#8b949e';

        if (home !== null) {
          canvas.strokeStyle = color;
          canvas.globalAlpha = 0.25;
          canvas.lineWidth = Math.max(0.6, 1.2 * u) / this.zoom;
          if (this.showGreatCircle && qi < this.gcCache.length && this.gcCache[qi].lats.length > 0) {
            const gc = this.gcCache[qi];
            canvas.beginPath();
            let started = false;
            let prevLon = 0;
            for (let k = 0; k < gc.lats.length; k++) {
              const gp = this.project(gc.lats[k], gc.lons[k]);
              if (!started) {
                canvas.moveTo(gp.x, gp.y);
                started = true;
              } else if (Math.abs(gc.lons[k] - prevLon) > 180) {
                canvas.moveTo(gp.x, gp.y);
              } else {
                canvas.lineTo(gp.x, gp.y);
              }
              prevLon = gc.lons[k];
            }
            canvas.stroke();
          } else {
            canvas.beginPath();
            canvas.moveTo(home.x, home.y);
            canvas.lineTo(pt.x, pt.y);
            canvas.stroke();
          }
          canvas.globalAlpha = 1.0;
        }
        canvas.fillStyle = color;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, ptR, 0, 2 * Math.PI);
        canvas.fill();

        this.allPoints.push({
          type: 'qso', x: pt.x, y: pt.y, lat: lat, lon: lon,
          label: q.callsign,
          detail: q.band + ' ' + q.mode + ' ' + q.freq.toString() + 'MHz ' + q.qsoDate,
          color: color
        });
      }
    }

    // ===== DX Cluster 实时 spot =====
    if (this.showDx) {
      const drawn = new Set<string>();
      const dfs = Math.max(5, Math.max(9, this.W / 100)) / this.zoom;
      for (const spot of this.dxSpots) {
        const coords = lookupCallLatLng(spot.dxCall);
        if (coords === null) {
          continue;
        }
        if (drawn.has(spot.dxCall)) {
          continue;
        }
        if (coords[1] + 2 < vis.lonMin || coords[1] - 2 > vis.lonMax ||
          coords[0] + 2 < vis.latMin || coords[0] - 2 > vis.latMax) {
          continue;
        }
        drawn.add(spot.dxCall);
        const pt = this.project(coords[0], coords[1]);
        const ageSec = (Date.now() - spot.timestamp) / 1000;
        const alpha = Math.max(0.3, 1.0 - ageSec / 300);
        canvas.globalAlpha = alpha;
        canvas.fillStyle = '#ff6b35';
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, Math.max(2, 4 * u) / this.zoom, 0, 2 * Math.PI);
        canvas.fill();
        canvas.strokeStyle = '#ff6b35';
        canvas.lineWidth = Math.max(0.5, 1 * u) / this.zoom;
        canvas.globalAlpha = alpha * 0.5;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, Math.max(3, 8 * u) / this.zoom, 0, 2 * Math.PI);
        canvas.stroke();
        canvas.globalAlpha = 1.0;
        canvas.fillStyle = '#ff6b35';
        canvas.font = dfs.toFixed(1) + 'px sans-serif';
        canvas.fillText(spot.dxCall, pt.x + 10 * u / this.zoom, pt.y + 4 * u / this.zoom);

        this.allPoints.push({
          type: 'dx', x: pt.x, y: pt.y, lat: coords[0], lon: coords[1],
          label: spot.dxCall,
          detail: 'DX spot: ' + (spot.frequency / 1000).toFixed(3) + 'MHz ' + spot.comment + ' (' + spot.country + ')',
          color: '#ff6b35'
        });
      }
    }

    // ===== 卫星位置 + 轨迹 =====
    if (this.showSat && this.satellites.length > this.selectedSat) {
      const sat = this.satellites[this.selectedSat];
      const now = Date.now();
      const sfs = Math.max(5, Math.max(9, this.W / 100)) / this.zoom;
      // 过去 15 分钟轨迹（实线）
      canvas.strokeStyle = '#3fb950';
      canvas.globalAlpha = 0.3;
      canvas.lineWidth = Math.max(0.6, 1 * u) / this.zoom;
      canvas.beginPath();
      let started = false;
      let prevLon = 0;
      for (let t = now - 15 * 60 * 1000; t <= now; t += 30000) {
        const pos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, t);
        const pt = this.project(pos.lat, pos.lon);
        if (!started) {
          canvas.moveTo(pt.x, pt.y);
          started = true;
        } else if (Math.abs(pos.lon - prevLon) > 180) {
          canvas.moveTo(pt.x, pt.y);
        } else {
          canvas.lineTo(pt.x, pt.y);
        }
        prevLon = pos.lon;
      }
      canvas.stroke();
      canvas.globalAlpha = 1.0;
      // 未来 15 分钟预测（虚线）
      canvas.strokeStyle = '#3fb950';
      canvas.setLineDash([3 * u / this.zoom, 3 * u / this.zoom]);
      canvas.globalAlpha = 0.2;
      canvas.beginPath();
      started = false;
      for (let t = now; t <= now + 15 * 60 * 1000; t += 30000) {
        const pos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, t);
        const pt = this.project(pos.lat, pos.lon);
        if (!started) {
          canvas.moveTo(pt.x, pt.y);
          started = true;
        } else if (Math.abs(pos.lon - prevLon) > 180) {
          canvas.moveTo(pt.x, pt.y);
        } else {
          canvas.lineTo(pt.x, pt.y);
        }
        prevLon = pos.lon;
      }
      canvas.stroke();
      canvas.setLineDash([]);
      canvas.globalAlpha = 1.0;
      // 当前位置
      const curPos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, now);
      const satPt = this.project(curPos.lat, curPos.lon);
      canvas.strokeStyle = '#3fb950';
      canvas.globalAlpha = 0.15;
      canvas.fillStyle = '#3fb950';
      canvas.beginPath();
      canvas.arc(satPt.x, satPt.y, Math.max(2, 6 * u) / this.zoom, 0, 2 * Math.PI);
      canvas.fill();
      canvas.globalAlpha = 1.0;
      canvas.lineWidth = Math.max(0.6, 1.5 * u) / this.zoom;
      canvas.beginPath();
      canvas.arc(satPt.x, satPt.y, Math.max(4, 12 * u) / this.zoom, 0, 2 * Math.PI);
      canvas.stroke();
      canvas.fillStyle = '#3fb950';
      canvas.font = sfs.toFixed(1) + 'px sans-serif';
      canvas.fillText('🛰' + sat.name, satPt.x + 14 * u / this.zoom, satPt.y + 4 * u / this.zoom);

      this.allPoints.push({
        type: 'sat', x: satPt.x, y: satPt.y, lat: curPos.lat, lon: curPos.lon,
        label: sat.name,
        detail: '高度: ' + curPos.alt.toFixed(0) + 'km 仰角: ' + curPos.elevation.toFixed(1) +
          '° 方位: ' + curPos.azimuth.toFixed(1) + '° 距离: ' + curPos.range.toFixed(0) + 'km',
        color: '#3fb950'
      });
    }

    // ===== 选中点高亮 =====
    if (this.selLat >= -90 && this.selLat <= 90 && this.selLon >= -180 && this.selLon <= 180) {
      const sp = this.project(this.selLat, this.selLon);
      const ringR = Math.max(5, 12 * u) / this.zoom;
      canvas.strokeStyle = '#000000';
      canvas.globalAlpha = 0.5;
      canvas.lineWidth = Math.max(1.5, 3 * u) / this.zoom;
      canvas.beginPath();
      canvas.arc(sp.x, sp.y, ringR, 0, 2 * Math.PI);
      canvas.stroke();
      canvas.globalAlpha = 1.0;
      canvas.strokeStyle = '#ffffff';
      canvas.lineWidth = Math.max(1, 1.5 * u) / this.zoom;
      canvas.beginPath();
      canvas.arc(sp.x, sp.y, ringR, 0, 2 * Math.PI);
      canvas.stroke();
    }

    canvas.restore();

    // ===== 屏幕空间覆盖层 =====
    // 纬线名称（左缘）
    const latNames: string[] = ['赤道', '北回归线', '南回归线', '北极圈', '南极圈'];
    const latVals: number[] = [0, 23.436, -23.436, 66.564, -66.564];
    const nameFs = Math.max(9, 10 * d);
    canvas.font = nameFs.toFixed(1) + 'px sans-serif';
    canvas.fillStyle = this.colLabel;
    canvas.shadowColor = '#000000';
    canvas.shadowBlur = 4 * d;
    for (let i = 0; i < 5; i++) {
      const wy = this.project(latVals[i], 0).y;
      const sy = (wy - this.cy) * this.zoom + h / 2;
      if (sy >= 0 && sy <= h) {
        canvas.fillText(latNames[i], 6 * d, sy - 4 * d);
      }
    }
    canvas.shadowBlur = 0;

    // 图例
    if (this.showLegend) {
      let qsoCount = 0;
      let dxCount = 0;
      for (const p of this.allPoints) {
        if (p.type === 'qso') {
          qsoCount++;
        } else if (p.type === 'dx') {
          dxCount++;
        }
      }
      const legendFs = Math.max(9, 10 * d);
      canvas.font = legendFs.toFixed(1) + 'px sans-serif';
      let legend = 'QSO: ' + qsoCount.toString() + '  DX: ' + dxCount.toString();
      if (this.showSat && this.satellites.length > this.selectedSat) {
        legend += '  SAT: ' + this.satellites[this.selectedSat].name;
      }
      legend += '  ×' + this.zoom.toFixed(1);
      canvas.fillText(legend, 8 * d, 16 * d);
    }
  }

  /** 昼夜晨昏线（夜半球填充 + 晨昏线 + 太阳直射点） */
  private drawTerminator(canvas: CanvasRenderingContext2D, u: number): void {
    const sun = this.subsolar(Date.now());
    const r = Math.PI / 180;
    let decl = sun.lat * r;
    if (Math.abs(decl) < 1e-5) {
      decl = decl >= 0 ? 1e-5 : -1e-5;
    }
    // 夜半球多边形（晨昏线 + 夜侧极点闭合）
    canvas.beginPath();
    for (let i = -60; i <= 60; i++) {
      const lon = i * 3;
      const lat = Math.atan(-Math.cos((lon - sun.lon) * r) / Math.tan(decl)) / r;
      const p = this.project(lat, lon);
      if (i === -60) {
        canvas.moveTo(p.x, p.y);
      } else {
        canvas.lineTo(p.x, p.y);
      }
    }
    const poleLat = decl > 0 ? -90 : 90;
    const pEnd = this.project(poleLat, 180);
    canvas.lineTo(pEnd.x, pEnd.y);
    const pStart = this.project(poleLat, -180);
    canvas.lineTo(pStart.x, pStart.y);
    canvas.closePath();
    canvas.fillStyle = '#02060c';
    canvas.globalAlpha = 0.32;
    canvas.fill();
    canvas.globalAlpha = 1.0;
    // 晨昏线描边
    canvas.beginPath();
    for (let i = -60; i <= 60; i++) {
      const lon = i * 3;
      const lat = Math.atan(-Math.cos((lon - sun.lon) * r) / Math.tan(decl)) / r;
      const p = this.project(lat, lon);
      if (i === -60) {
        canvas.moveTo(p.x, p.y);
      } else {
        canvas.lineTo(p.x, p.y);
      }
    }
    canvas.strokeStyle = this.colLabel;
    canvas.lineWidth = Math.max(0.6, 1.2 * u) / this.zoom;
    canvas.globalAlpha = 0.5;
    canvas.stroke();
    canvas.globalAlpha = 1.0;
    // 太阳直射点
    const sp = this.project(sun.lat, sun.lon);
    canvas.fillStyle = '#f5c542';
    canvas.beginPath();
    canvas.arc(sp.x, sp.y, Math.max(2, 4 * u) / this.zoom, 0, 2 * Math.PI);
    canvas.fill();
    canvas.strokeStyle = '#f5c542';
    canvas.globalAlpha = 0.4;
    canvas.beginPath();
    canvas.arc(sp.x, sp.y, Math.max(4, 9 * u) / this.zoom, 0, 2 * Math.PI);
    canvas.stroke();
    canvas.globalAlpha = 1.0;
    const sfs = Math.max(5, Math.max(9, this.W / 100)) / this.zoom;
    canvas.font = sfs.toFixed(1) + 'px sans-serif';
    canvas.fillText('☀', sp.x + 6 * u / this.zoom, sp.y + sfs * 0.35);
  }

  build() {
    Canvas(this.canvasCtx)
      .width('100%')
      .aspectRatio(2)
      .onReady(() => {
        this.resolveThemeColors();
        this.redraw();
      })
      .onAreaChange((oldArea: Area, newArea: Area) => {
        const wv = newArea.width;
        if (typeof wv === 'number') {
          this.vpWidth = wv;
        }
        // 仅尺寸变化时重绘；滚动只改变位置，位置变化不得触发全量重绘（否则每帧重绘导致滚动卡死）
        if (oldArea.width !== newArea.width || oldArea.height !== newArea.height) {
          this.redraw();
        }
      })
      .onVisibleAreaChange([0.0, 1.0], (visible: boolean, _ratio: number) => {
        // 仅记录可见性用于定时器节流；不在滚动进出视口时触发重绘（避免滚动卡顿）
        this.isVisible = visible;
      })
      .gesture(GestureGroup(GestureMode.Exclusive,
        PinchGesture({ fingers: 2 })
          .onActionStart((_e: GestureEvent) => {
            this.pinchStartZoom = this.zoom;
            this.tapSuppress = true;
          })
          .onActionUpdate((e: GestureEvent) => {
            this.applyPinch(e.scale, e.pinchCenterX, e.pinchCenterY);
          }),
        PanGesture({ fingers: 1, distance: 5 })
          .onActionStart((_e: GestureEvent) => {
            this.panStartCx = this.cx;
            this.panStartCy = this.cy;
            this.tapSuppress = true;
          })
          .onActionUpdate((e: GestureEvent) => {
            this.applyPan(e.offsetX, e.offsetY);
          })
      ))
      .onTouch((e: TouchEvent) => {
        if (e.type === TouchType.Down) {
          this.tapSuppress = false;
        } else if (e.type === TouchType.Up && e.touches.length > 0) {
          this.handleTap(e.touches[0].x, e.touches[0].y);
        }
      })
      // 预览态（interactive=false）：不参与命中测试，触摸直接交给外层滚动容器，
      // 避免地图 Pan 手势抢占页面滑动并触发逐帧全量重绘
      .hitTestBehavior(this.interactive ? HitTestMode.Default : HitTestMode.None)
  }
}
