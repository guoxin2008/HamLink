/**
 * WorldMapCanvas — 可复用世界通联地图组件
 * equirectangular 投影，Canvas 绘制，固定 2:1 宽高比（letterbox 兜底）
 * 图层：Maidenhead field 网格+标注 / 已通联网格高亮 / QSO 点位+路径 / DX spot / 卫星轨迹
 * 主题色运行时经 resourceManager 解析（canvas 无法直接使用 $r）
 */
import { QsoFull } from '../common/QsoAnalyzer';
import { DxSpot } from '../common/DxClusterService';
import { Satellite, SatelliteService } from '../common/SatelliteService';
import { gridToLatLng, latLngToGrid } from '../common/GridLocator';
import { WORLD_OUTLINES, SEA_OVERLAYS } from './WorldOutlineData';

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
  'UG': [56, 38], 'UH': [56, 38], 'UI': [56, 38], 'R': [56, 38], 'RA': [56, 38], 'RB': [56, 38],
  'RC': [56, 38], 'RD': [56, 38], 'RE': [56, 38], 'RF': [56, 38], 'RG': [56, 38], 'RH': [56, 38],
  'RI': [56, 38], 'RJ': [56, 38], 'RK': [56, 38], 'RL': [56, 38], 'RM': [56, 38], 'RN': [56, 38],
  'RO': [56, 38], 'RP': [56, 38], 'RQ': [56, 38], 'RR': [56, 38], 'RS': [56, 38], 'RT': [56, 38],
  'RU': [56, 38], 'RV': [56, 38], 'RW': [56, 38], 'RX': [56, 38], 'RY': [56, 38], 'RZ': [56, 38],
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

/** 地图上可点击的数据点 */
export interface MapPoint {
  type: string;       // 'qso' | 'dx' | 'sat'
  x: number;          // canvas px
  y: number;          // canvas px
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
  /** 点击数据点回调（未命中返回 null） */
  onPointTap: (p: MapPoint | null) => void = (_p: MapPoint | null) => {};

  private satellites: Satellite[] = [];
  private allPoints: MapPoint[] = [];
  private vpWidth: number = 0;   // vp 宽（触摸换算用）
  // 当前绘制几何（px）
  private mapW: number = 0;
  private mapH: number = 0;
  private mapOffX: number = 0;
  private mapOffY: number = 0;
  // 主题色（运行时解析，深色为回退值）
  private colCard: string = '#161b22';
  private colOcean: string = '#0c1622';
  private colLand: string = '#24374d';
  private colGrid: string = '#35516c';
  private colLabel: string = '#7c92ac';
  private colWorked: string = '#3fb950';
  private colDanger: string = '#f85149';
  private renderSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderSettings);

  aboutToAppear(): void {
    this.satellites = SatelliteService.getSatellites();
    this.resolveThemeColors();
  }

  /** 解析主题 token 为 hex（canvas 不能直接使用 $r） */
  private resolveThemeColors(): void {
    const appCtx = this.getUIContext().getHostContext();
    if (appCtx === undefined || appCtx === null) {
      return;
    }
    try {
      const rm = appCtx.resourceManager;
      this.colCard = colorToHex(rm.getColorSync($r('app.color.card_bg').id));
      this.colOcean = colorToHex(rm.getColorSync($r('app.color.map_ocean').id));
      this.colLand = colorToHex(rm.getColorSync($r('app.color.map_land').id));
      this.colGrid = colorToHex(rm.getColorSync($r('app.color.map_grid').id));
      this.colLabel = colorToHex(rm.getColorSync($r('app.color.map_label').id));
      this.colWorked = colorToHex(rm.getColorSync($r('app.color.success').id));
      this.colDanger = colorToHex(rm.getColorSync($r('app.color.danger').id));
    } catch (_e) {
      // 保留深色回退值
    }
  }

  private onDataChanged(_propName: string): void {
    this.redraw();
  }

  private redraw(): void {
    if (this.canvasCtx.width > 0 && this.canvasCtx.height > 0) {
      this.drawMap(this.canvasCtx);
    }
  }

  /** 等距投影：经纬度 → canvas px */
  private project(lat: number, lon: number): MapProjectedPoint {
    const x = this.mapOffX + (lon + 180) / 360 * this.mapW;
    const y = this.mapOffY + (90 - lat) / 180 * this.mapH;
    return { x: x, y: y };
  }

  private drawMap(canvas: CanvasRenderingContext2D): void {
    const w = canvas.width;
    const h = canvas.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    // letterbox：绘制区保持 2:1，居中
    this.mapW = h * 2 < w ? h * 2 : w;
    this.mapH = this.mapW / 2;
    this.mapOffX = (w - this.mapW) / 2;
    this.mapOffY = (h - this.mapH) / 2;
    const u = this.mapW / 1000; // 缩放单位

    // 背景（letterbox 边带）
    canvas.fillStyle = this.colCard;
    canvas.fillRect(0, 0, w, h);
    // 海洋
    canvas.fillStyle = this.colOcean;
    canvas.fillRect(this.mapOffX, this.mapOffY, this.mapW, this.mapH);

    // 大陆
    canvas.fillStyle = this.colLand;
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
    }

    // 已通联网格高亮（4 字符网格，2°×1°）
    if (this.showWorkedGrids && this.qsos.length > 0) {
      const worked = new Set<string>();
      for (const q of this.qsos) {
        let g = q.grid;
        if (g.length < 4 && !(q.lat === 0 && q.lon === 0)) {
          g = latLngToGrid(q.lat, q.lon, 4);
        }
        if (g.length >= 4) {
          worked.add(g.toUpperCase().substring(0, 4));
        }
      }
      canvas.fillStyle = this.colWorked;
      canvas.globalAlpha = 0.22;
      for (const g of worked) {
        const fl = g.charCodeAt(0) - 65;
        const fa = g.charCodeAt(1) - 65;
        const sl = g.charCodeAt(2) - 48;
        const sa = g.charCodeAt(3) - 48;
        if (fl < 0 || fl > 17 || fa < 0 || fa > 17 || sl < 0 || sl > 9 || sa < 0 || sa > 9) {
          continue;
        }
        const lon0 = fl * 20 + sl * 2 - 180;
        const lat0 = fa * 10 + sa - 90;
        const p0 = this.project(lat0 + 1, lon0);
        const p1 = this.project(lat0, lon0 + 2);
        canvas.fillRect(p0.x, p0.y, p1.x - p0.x, p1.y - p0.y);
      }
      canvas.globalAlpha = 1.0;
    }

    // Maidenhead field 网格线（20°×10°，18×18）
    canvas.strokeStyle = this.colGrid;
    canvas.lineWidth = Math.max(0.5, 0.6 * u);
    for (let i = 0; i <= 18; i++) {
      const x = this.mapOffX + i / 18 * this.mapW;
      canvas.beginPath();
      canvas.moveTo(x, this.mapOffY);
      canvas.lineTo(x, this.mapOffY + this.mapH);
      canvas.stroke();
      const y = this.mapOffY + i / 18 * this.mapH;
      canvas.beginPath();
      canvas.moveTo(this.mapOffX, y);
      canvas.lineTo(this.mapOffX + this.mapW, y);
      canvas.stroke();
    }

    // field 标注（2 字符，每格中心）
    if (this.showGridLabels && this.mapW >= 480) {
      const fs = Math.max(8, Math.round(this.mapW / 110));
      canvas.fillStyle = this.colLabel;
      canvas.font = fs.toString() + 'px sans-serif';
      canvas.textAlign = 'center';
      for (let fi = 0; fi < 18; fi++) {
        for (let fj = 0; fj < 18; fj++) {
          const label = String.fromCharCode(65 + fi) + String.fromCharCode(65 + fj);
          const x = this.mapOffX + (fi + 0.5) / 18 * this.mapW;
          const y = this.mapOffY + (fj + 0.5) / 18 * this.mapH + fs * 0.35;
          canvas.fillText(label, x, y);
        }
      }
      canvas.textAlign = 'left';
    }

    this.allPoints = [];
    const hasHome = !(this.homeLat === 0 && this.homeLon === 0);
    const home = hasHome ? this.project(this.homeLat, this.homeLon) : null;

    // 本台标记
    if (hasHome && home !== null) {
      canvas.fillStyle = this.colDanger;
      canvas.beginPath();
      canvas.arc(home.x, home.y, 5 * u, 0, 2 * Math.PI);
      canvas.fill();
      canvas.strokeStyle = this.colDanger;
      canvas.lineWidth = Math.max(1, u);
      canvas.beginPath();
      canvas.arc(home.x, home.y, 10 * u, 0, 2 * Math.PI);
      canvas.stroke();
      const labelFs = Math.max(9, Math.round(this.mapW / 100));
      canvas.font = labelFs.toString() + 'px sans-serif';
      canvas.fillText(this.homeGrid !== '' ? this.homeGrid : 'QTH', home.x + 12 * u, home.y + 4 * u);
    }

    // QSO 通联点位 + 路径
    if (this.showQso) {
      const labelFs = Math.max(9, Math.round(this.mapW / 100));
      for (const q of this.qsos) {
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
        const pt = this.project(lat, lon);
        const bc = BAND_COLORS[q.band];
        const color = bc !== undefined ? bc : '#8b949e';

        if (home !== null) {
          canvas.strokeStyle = color;
          canvas.globalAlpha = 0.2;
          canvas.lineWidth = Math.max(1, u);
          canvas.beginPath();
          canvas.moveTo(home.x, home.y);
          canvas.lineTo(pt.x, pt.y);
          canvas.stroke();
          canvas.globalAlpha = 1.0;
        }
        canvas.fillStyle = color;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, Math.max(2, 3 * u), 0, 2 * Math.PI);
        canvas.fill();

        this.allPoints.push({
          type: 'qso', x: pt.x, y: pt.y, lat: lat, lon: lon,
          label: q.callsign,
          detail: q.band + ' ' + q.mode + ' ' + q.freq.toString() + 'MHz ' + q.qsoDate,
          color: color
        });
      }
      if (this.allPoints.length > 0) {
        canvas.font = labelFs.toString() + 'px sans-serif';
      }
    }

    // DX Cluster 实时 spot
    if (this.showDx) {
      const drawn = new Set<string>();
      const labelFs = Math.max(9, Math.round(this.mapW / 100));
      canvas.font = labelFs.toString() + 'px sans-serif';
      for (const spot of this.dxSpots) {
        const coords = lookupCallLatLng(spot.dxCall);
        if (coords === null) {
          continue;
        }
        if (drawn.has(spot.dxCall)) {
          continue;
        }
        drawn.add(spot.dxCall);
        const pt = this.project(coords[0], coords[1]);
        const ageSec = (Date.now() - spot.timestamp) / 1000;
        const alpha = Math.max(0.3, 1.0 - ageSec / 300);
        canvas.globalAlpha = alpha;
        canvas.fillStyle = '#ff6b35';
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, Math.max(3, 4 * u), 0, 2 * Math.PI);
        canvas.fill();
        canvas.strokeStyle = '#ff6b35';
        canvas.lineWidth = Math.max(1, u);
        canvas.globalAlpha = alpha * 0.5;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, Math.max(6, 8 * u), 0, 2 * Math.PI);
        canvas.stroke();
        canvas.globalAlpha = 1.0;
        canvas.fillStyle = '#ff6b35';
        canvas.fillText(spot.dxCall, pt.x + 10 * u, pt.y + 4 * u);

        this.allPoints.push({
          type: 'dx', x: pt.x, y: pt.y, lat: coords[0], lon: coords[1],
          label: spot.dxCall,
          detail: 'DX spot: ' + (spot.frequency / 1000).toFixed(3) + 'MHz ' + spot.comment + ' (' + spot.country + ')',
          color: '#ff6b35'
        });
      }
    }

    // 卫星位置 + 轨迹
    if (this.showSat && this.satellites.length > this.selectedSat) {
      const sat = this.satellites[this.selectedSat];
      const now = Date.now();
      const labelFs = Math.max(9, Math.round(this.mapW / 100));
      // 过去 15 分钟轨迹（实线）
      canvas.strokeStyle = '#3fb950';
      canvas.globalAlpha = 0.3;
      canvas.lineWidth = Math.max(1, u);
      canvas.beginPath();
      let started = false;
      for (let t = now - 15 * 60 * 1000; t <= now; t += 30000) {
        const pos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, t);
        const pt = this.project(pos.lat, pos.lon);
        if (!started) {
          canvas.moveTo(pt.x, pt.y);
          started = true;
        } else {
          canvas.lineTo(pt.x, pt.y);
        }
      }
      canvas.stroke();
      canvas.globalAlpha = 1.0;
      // 未来 15 分钟预测（虚线）
      canvas.strokeStyle = '#3fb950';
      canvas.setLineDash([3 * u, 3 * u]);
      canvas.globalAlpha = 0.2;
      canvas.beginPath();
      started = false;
      for (let t = now; t <= now + 15 * 60 * 1000; t += 30000) {
        const pos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, t);
        const pt = this.project(pos.lat, pos.lon);
        if (!started) {
          canvas.moveTo(pt.x, pt.y);
          started = true;
        } else {
          canvas.lineTo(pt.x, pt.y);
        }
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
      canvas.arc(satPt.x, satPt.y, Math.max(4, 6 * u), 0, 2 * Math.PI);
      canvas.fill();
      canvas.globalAlpha = 1.0;
      canvas.lineWidth = Math.max(1, 1.5 * u);
      canvas.beginPath();
      canvas.arc(satPt.x, satPt.y, Math.max(8, 12 * u), 0, 2 * Math.PI);
      canvas.stroke();
      canvas.fillStyle = '#3fb950';
      canvas.font = labelFs.toString() + 'px sans-serif';
      canvas.fillText('🛰' + sat.name, satPt.x + 14 * u, satPt.y + 4 * u);

      this.allPoints.push({
        type: 'sat', x: satPt.x, y: satPt.y, lat: curPos.lat, lon: curPos.lon,
        label: sat.name,
        detail: '高度: ' + curPos.alt.toFixed(0) + 'km 仰角: ' + curPos.elevation.toFixed(1) + '° 方位: ' + curPos.azimuth.toFixed(1) + '° 距离: ' + curPos.range.toFixed(0) + 'km',
        color: '#3fb950'
      });
    }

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
      const legendFs = Math.max(9, Math.round(this.mapW / 100));
      canvas.fillStyle = this.colLabel;
      canvas.font = legendFs.toString() + 'px sans-serif';
      let legend = 'QSO: ' + qsoCount.toString() + '  DX: ' + dxCount.toString();
      if (this.showSat && this.satellites.length > this.selectedSat) {
        legend += '  SAT: ' + this.satellites[this.selectedSat].name;
      }
      canvas.fillText(legend, 8 * u, 16 * u);
    }
  }

  /** 点击查找最近数据点（vp → px 换算） */
  private handleTap(vpX: number, vpY: number): void {
    if (this.vpWidth <= 0) {
      return;
    }
    const scale = this.canvasCtx.width / this.vpWidth;
    const x = vpX * scale;
    const y = vpY * scale;
    let minDist = 1e9;
    let closest: MapPoint | null = null;
    for (const p of this.allPoints) {
      const dx = p.x - x;
      const dy = p.y - y;
      const d = Math.sqrt(dx * dx + dy * dy);
      if (d < minDist && d < 24 * scale) {
        minDist = d;
        closest = p;
      }
    }
    this.onPointTap(closest);
  }

  build() {
    Canvas(this.canvasCtx)
      .width('100%')
      .aspectRatio(2)
      .onReady(() => {
        this.resolveThemeColors();
        this.redraw();
      })
      .onAreaChange((_oldArea: Area, newArea: Area) => {
        const wv = newArea.width;
        if (typeof wv === 'number') {
          this.vpWidth = wv;
        }
        this.redraw();
      })
      .onTouch((e: TouchEvent) => {
        if (e.type === TouchType.Up && e.touches.length > 0) {
          this.handleTap(e.touches[0].x, e.touches[0].y);
        }
      })
  }
}
