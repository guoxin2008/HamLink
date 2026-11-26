/**
 * 地图通联页（v0.4.6 增强）
 * Canvas 绘制等距投影世界地图
 * 三层叠加显示：通联点位+大圆路径 / DX Cluster 实时 spot / 卫星轨迹
 * 图层切换控制，点击查看详情
 */
import { common } from '@kit.AbilityKit';
import { QsoFull } from '../common/QsoAnalyzer';
import { gridToLatLng, LatLng } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';
import { DbService } from '../common/DbService';
import { DxClusterService, DxSpot } from '../common/DxClusterService';
import { SatelliteService, Satellite, SatellitePosition } from '../common/SatelliteService';

// 频段颜色映射
const BAND_COLORS: Record<string, string> = {
  '160m': '#8b0000', '80m': '#e74c3c', '60m': '#e67e22',
  '40m': '#f39c12', '30m': '#daa520', '20m': '#2f81f7',
  '17m': '#00bfff', '15m': '#3fb950', '12m': '#00ced1',
  '10m': '#a371f7', '6m': '#ff00ff', '2m': '#ffffff',
  '70cm': '#ffd700', 'Other': '#8b949e'
};

// DXCC 前缀 → 大致经纬度（用于地图标注 DX spot）
const PREFIX_LATLON: Record<string, number[]> = {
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
  '9X': [-2, 29], '9Y': [11, -61], '9Z': [11, -61],
};

interface MapPoint {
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

@Component
export struct MapPage {
  @State qsos: QsoFull[] = [];
  @State homeLat: number = 39.9042;
  @State homeLon: number = 116.4074;
  @State homeGrid: string = '';
  @State selectedPoint: MapPoint | null = null;
  @State loading: boolean = true;

  // 图层开关
  @State showQso: boolean = true;
  @State showDx: boolean = true;
  @State showSat: boolean = true;
  @State selectedSat: number = 0;

  private canvasWidth: number = 0;
  private canvasHeight: number = 0;
  private allPoints: MapPoint[] = [];
  private satellites: Satellite[] = [];
  private renderSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private canvasCtx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.renderSettings);

  aboutToAppear(): void {
    this.satellites = SatelliteService.getSatellites();
    this.init();
  }

  onPageShow(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const home = await LocationService.getHomeLatLng(ctx);
    this.homeLat = home.lat;
    this.homeLon = home.lon;
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    await this.loadQsos();
  }

  private async loadQsos(): Promise<void> {
    this.loading = true;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.qsos = await DbService.loadAllQsos(ctx);
    } catch (_e) {
      this.qsos = [];
    }
    this.loading = false;
    this.redraw();
  }

  /** 等距投影：经纬度 → Canvas 坐标 */
  private project(lat: number, lon: number): MapProjectedPoint {
    const x = (lon + 180) / 360 * this.canvasWidth;
    const y = (90 - lat) / 180 * this.canvasHeight;
    return { x: x, y: y };
  }

  /** 通过呼号前缀查找大致经纬度 */
  private lookupCallLatLng(call: string): number[] | null {
    const c = call.toUpperCase().replace(/\d.*$/, '');
    // 最长前缀匹配（最多4个字符）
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

  /** 触发重绘 */
  private redraw(): void {
    if (this.canvasWidth > 0 && this.canvasHeight > 0) {
      this.drawMap(this.canvasCtx);
    }
  }

  /** Canvas 绘制 */
  private drawMap(canvas: CanvasRenderingContext2D): void {
    const w = this.canvasWidth;
    const h = this.canvasHeight;

    // 背景
    canvas.fillStyle = '#0d1117';
    canvas.fillRect(0, 0, w, h);

    // 简化大陆轮廓（多边形点列）
    this.drawContinents(canvas, w, h);

    // 经纬网格
    canvas.strokeStyle = '#21262d';
    canvas.lineWidth = 0.5;
    for (let lon = -180; lon <= 180; lon += 30) {
      const x = (lon + 180) / 360 * w;
      canvas.beginPath();
      canvas.moveTo(x, 0);
      canvas.lineTo(x, h);
      canvas.stroke();
      canvas.fillStyle = '#484f58';
      canvas.font = '9px sans-serif';
      let lonStr = lon.toString() + '°';
      canvas.fillText(lonStr, x + 2, h - 4);
    }
    for (let lat = -90; lat <= 90; lat += 30) {
      const y = (90 - lat) / 180 * h;
      canvas.beginPath();
      canvas.moveTo(0, y);
      canvas.lineTo(w, y);
      canvas.stroke();
      canvas.fillStyle = '#484f58';
      canvas.font = '9px sans-serif';
      canvas.fillText(lat.toString() + '°', 2, y - 2);
    }

    // 赤道高亮
    canvas.strokeStyle = '#30363d';
    canvas.lineWidth = 1;
    const eqY = (90 / 180) * h;
    canvas.beginPath();
    canvas.moveTo(0, eqY);
    canvas.lineTo(w, eqY);
    canvas.stroke();

    this.allPoints = [];

    // 本台位置
    const home = this.project(this.homeLat, this.homeLon);
    canvas.fillStyle = '#f85149';
    canvas.beginPath();
    canvas.arc(home.x, home.y, 5, 0, 2 * Math.PI);
    canvas.fill();
    canvas.strokeStyle = '#f85149';
    canvas.lineWidth = 1;
    canvas.beginPath();
    canvas.arc(home.x, home.y, 10, 0, 2 * Math.PI);
    canvas.stroke();
    canvas.fillStyle = '#f85149';
    canvas.font = '10px sans-serif';
    let homeLabel = '本台';
    if (this.homeGrid !== '') {
      homeLabel = this.homeGrid;
    }
    canvas.fillText(homeLabel, home.x + 12, home.y + 4);

    // === 图层1: QSO 通联点位 ===
    if (this.showQso) {
      for (const q of this.qsos) {
        let lat = q.lat;
        let lon = q.lon;
        if ((lat === 0 && lon === 0) && q.grid !== '' && q.grid.length >= 4) {
          const ll = gridToLatLng(q.grid);
          lat = ll.lat;
          lon = ll.lon;
        }
        if (lat === 0 && lon === 0) continue;

        const pt = this.project(lat, lon);
        const bandColor = '#8b949e';
        const bcKey = q.band;
        const bc = BAND_COLORS[bcKey];
        const color = bc !== undefined ? bc : bandColor;

        // 大圆路径
        canvas.strokeStyle = color;
        canvas.globalAlpha = 0.2;
        canvas.lineWidth = 1;
        canvas.beginPath();
        canvas.moveTo(home.x, home.y);
        canvas.lineTo(pt.x, pt.y);
        canvas.stroke();
        canvas.globalAlpha = 1.0;

        // QSO 点
        canvas.fillStyle = color;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, 3, 0, 2 * Math.PI);
        canvas.fill();

        this.allPoints.push({
          type: 'qso', x: pt.x, y: pt.y, lat, lon,
          label: q.callsign,
          detail: q.band + ' ' + q.mode + ' ' + q.freq.toString() + 'MHz ' + q.qsoDate,
          color: color
        });
      }
    }

    // === 图层2: DX Cluster 实时 spot ===
    if (this.showDx) {
      const spots = DxClusterService.getInstance().getSpots();
      const drawn = new Set<string>();
      for (const spot of spots) {
        // 通过呼号前缀映射坐标
        const coords = this.lookupCallLatLng(spot.dxCall);
        if (coords === null) continue;
        // 去重（同呼号只画一次）
        const key = spot.dxCall;
        if (drawn.has(key)) continue;
        drawn.add(key);

        const pt = this.project(coords[0], coords[1]);
        // 闪烁脉冲效果（基于时间戳）
        const ageSec = (Date.now() - spot.timestamp) / 1000;
        const alpha = Math.max(0.3, 1.0 - ageSec / 300); // 5 分钟内逐渐淡出

        canvas.globalAlpha = alpha;
        canvas.fillStyle = '#ff6b35';
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, 4, 0, 2 * Math.PI);
        canvas.fill();
        // 脉冲圈
        canvas.strokeStyle = '#ff6b35';
        canvas.lineWidth = 1;
        canvas.globalAlpha = alpha * 0.5;
        canvas.beginPath();
        canvas.arc(pt.x, pt.y, 8, 0, 2 * Math.PI);
        canvas.stroke();
        canvas.globalAlpha = 1.0;

        this.allPoints.push({
          type: 'dx', x: pt.x, y: pt.y, lat: coords[0], lon: coords[1],
          label: spot.dxCall,
          detail: 'DX spot: ' + (spot.frequency / 1000).toFixed(3) + 'MHz ' + spot.comment + ' (' + spot.country + ')',
          color: '#ff6b35'
        });
      }
    }

    // === 图层3: 卫星位置+轨迹 ===
    if (this.showSat && this.satellites.length > this.selectedSat) {
      const sat = this.satellites[this.selectedSat];
      const now = Date.now();
      // 绘制过去15分钟轨迹（每30秒一个点）
      canvas.strokeStyle = '#3fb950';
      canvas.globalAlpha = 0.3;
      canvas.lineWidth = 1;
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

      // 绘制未来15分钟预测轨迹
      canvas.strokeStyle = '#3fb950';
      canvas.setLineDash([3, 3]);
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

      // 当前卫星位置
      const curPos = SatelliteService.getSatellitePosition(sat, this.homeLat, this.homeLon, now);
      const satPt = this.project(curPos.lat, curPos.lon);
      // 覆盖范围圈（大致）
      canvas.strokeStyle = '#3fb950';
      canvas.globalAlpha = 0.15;
      canvas.fillStyle = '#3fb950';
      canvas.beginPath();
      canvas.arc(satPt.x, satPt.y, 6, 0, 2 * Math.PI);
      canvas.fill();
      canvas.globalAlpha = 1.0;
      canvas.strokeStyle = '#3fb950';
      canvas.lineWidth = 1.5;
      canvas.beginPath();
      canvas.arc(satPt.x, satPt.y, 12, 0, 2 * Math.PI);
      canvas.stroke();
      // 标签
      canvas.fillStyle = '#3fb950';
      canvas.font = '10px sans-serif';
      canvas.fillText('🛰' + sat.name, satPt.x + 14, satPt.y + 4);

      this.allPoints.push({
        type: 'sat', x: satPt.x, y: satPt.y, lat: curPos.lat, lon: curPos.lon,
        label: sat.name,
        detail: '高度: ' + curPos.alt.toFixed(0) + 'km 仰角: ' + curPos.elevation.toFixed(1) + '° 方位: ' + curPos.azimuth.toFixed(1) + '° 距离: ' + curPos.range.toFixed(0) + 'km',
        color: '#3fb950'
      });
    }

    // 图例
    canvas.fillStyle = '#e6edf3';
    canvas.font = '10px sans-serif';
    let qsoCount = 0;
    let dxCount = 0;
    for (const p of this.allPoints) {
      if (p.type === 'qso') qsoCount++;
      else if (p.type === 'dx') dxCount++;
    }
    let legend = 'QSO: ' + qsoCount.toString() + '  DX: ' + dxCount.toString();
    if (this.showSat) {
      legend += '  SAT: ' + (this.satellites.length > this.selectedSat ? this.satellites[this.selectedSat].name : '');
    }
    canvas.fillText(legend, 8, 16);
  }

  /** 绘制简化大陆轮廓 */
  private drawContinents(canvas: CanvasRenderingContext2D, w: number, h: number): void {
    canvas.fillStyle = '#161b22';
    // 北美
    this.drawPolygon(canvas, [
      [70, -168], [72, -130], [60, -140], [50, -125], [40, -120],
      [30, -115], [25, -110], [15, -90], [20, -80], [30, -80],
      [45, -70], [55, -60], [70, -80], [75, -100], [70, -168]
    ], w, h);
    // 南美
    this.drawPolygon(canvas, [
      [12, -75], [5, -75], [-5, -80], [-20, -70], [-35, -70],
      [-50, -70], [-55, -68], [-50, -60], [-35, -55], [-20, -40],
      [-10, -35], [0, -50], [10, -60], [12, -75]
    ], w, h);
    // 欧洲+亚洲
    this.drawPolygon(canvas, [
      [72, 5], [70, 25], [75, 60], [78, 100], [73, 140], [65, 170],
      [55, 160], [45, 140], [35, 130], [20, 110], [10, 105],
      [5, 100], [8, 80], [20, 70], [25, 60], [15, 50], [10, 40],
      [5, 30], [36, 10], [45, 5], [55, 0], [60, 5], [72, 5]
    ], w, h);
    // 非洲
    this.drawPolygon(canvas, [
      [35, -5], [30, 10], [20, 15], [10, 15], [0, 10], [-10, 12],
      [-20, 15], [-35, 20], [-35, 25], [-30, 32], [-15, 40],
      [0, 42], [15, 38], [25, 35], [35, 30], [35, -5]
    ], w, h);
    // 澳大利亚
    this.drawPolygon(canvas, [
      [-12, 130], [-15, 145], [-20, 150], [-35, 150], [-38, 145],
      [-35, 135], [-30, 120], [-22, 115], [-15, 122], [-12, 130]
    ], w, h);
  }

  /** 绘制多边形 */
  private drawPolygon(canvas: CanvasRenderingContext2D, points: number[][], w: number, h: number): void {
    canvas.beginPath();
    for (let i = 0; i < points.length; i++) {
      const lat = points[i][0];
      const lon = points[i][1];
      const x = (lon + 180) / 360 * w;
      const y = (90 - lat) / 180 * h;
      if (i === 0) {
        canvas.moveTo(x, y);
      } else {
        canvas.lineTo(x, y);
      }
    }
    canvas.closePath();
    canvas.fill();
  }

  /** 点击 Canvas 查找最近的点 */
  private onTap(x: number, y: number): void {
    let minDist = 999;
    let closest: MapPoint | null = null;
    for (const p of this.allPoints) {
      const dx = p.x - x;
      const dy = p.y - y;
      const d = Math.sqrt(dx * dx + dy * dy);
      if (d < minDist && d < 20) {
        minDist = d;
        closest = p;
      }
    }
    this.selectedPoint = closest;
  }

  build() {
    Column({ space: 10 }) {
      Row() {
        Blank()
        Button('刷新')
          .height(32)
          .onClick(() => { this.init(); })
      }
      .width('100%')

      // 图层切换
      Row({ space: 12 }) {
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showQso })
            .selectedColor($r('app.color.accent'))
            .onChange((on: boolean) => { this.showQso = on; this.redraw(); })
          Text('QSO').fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showDx })
            .selectedColor('#ff6b35')
            .onChange((on: boolean) => { this.showDx = on; this.redraw(); })
          Text('DX').fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        Row({ space: 4 }) {
          Toggle({ type: ToggleType.Checkbox, isOn: this.showSat })
            .selectedColor($r('app.color.success'))
            .onChange((on: boolean) => { this.showSat = on; this.redraw(); })
          Text('卫星').fontSize(11).fontColor($r('app.color.text_secondary'))
        }
      }
      .width('100%')

      // 卫星选择
      if (this.showSat) {
        Row({ space: 8 }) {
          Text('卫星:').fontSize(12).fontColor($r('app.color.text_secondary'))
          Select([
            { value: 'ISS' }, { value: 'SO-50' }, { value: 'AO-91' },
            { value: 'AO-92' }, { value: 'PO-101' }, { value: 'CAS-3H' },
            { value: 'CAS-4A' }, { value: 'CAS-4B' }
          ])
            .selected(this.selectedSat)
            .value(this.satellites.length > this.selectedSat ? this.satellites[this.selectedSat].name : 'ISS')
            .onSelect((idx: number) => { this.selectedSat = idx; this.redraw(); })
            .layoutWeight(1)
            .height(32)
        }
        .width('100%')
      }

      if (this.loading) {
        Text('加载中…').fontSize(14).fontColor($r('app.color.text_secondary'))
      } else {
        // 地图 Canvas
        Stack({ alignContent: Alignment.TopStart }) {
          Canvas(this.canvasCtx)
            .width('100%')
            .height('60%')
            .onReady(() => {
              this.canvasWidth = this.canvasCtx.width;
              this.canvasHeight = this.canvasCtx.height;
              if (this.canvasWidth > 0 && this.canvasHeight > 0) {
                this.drawMap(this.canvasCtx);
              }
            })
            .onTouch((e: TouchEvent) => {
              if (e.type === TouchType.Up && e.touches.length > 0) {
                this.onTap(e.touches[0].x, e.touches[0].y);
              }
            })
        }
        .width('100%')
        .backgroundColor($r('app.color.page_bg'))
        .borderRadius(12)
        .clip(true)

        // 频段图例
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(Object.keys(BAND_COLORS).slice(0, 8), (band: string) => {
            Row({ space: 4 }) {
              Circle({ width: 8, height: 8 })
                .fill(BAND_COLORS[band])
              Text(band).fontSize(10).fontColor($r('app.color.text_secondary'))
            }
            .margin({ right: 8, bottom: 4 })
          }, (band: string) => band)
        }
        .width('100%')

        // 选中点详情
        if (this.selectedPoint !== null) {
          Column({ space: 4 }) {
            Row({ space: 8 }) {
              Circle({ width: 10, height: 10 }).fill(this.selectedPoint.color)
              Text(this.selectedPoint.label)
                .fontSize(18).fontWeight(FontWeight.Bold).fontColor(this.selectedPoint.color)
            }
            Text(this.selectedPoint.detail).fontSize(12).fontColor($r('app.color.text_primary'))
            Text('坐标: ' + this.selectedPoint.lat.toFixed(2) + '°, ' + this.selectedPoint.lon.toFixed(2) + '°')
              .fontSize(11).fontColor($r('app.color.text_secondary'))
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }
      }
    }
    .padding(16)
    .width('100%')
    .height('100%')
  }
}


@Builder
export function MapBuilder() {
  NavDestination() {
    MapPage()
  }
  .title('通联地图')
}
