/**
 * UtcClock — UTC 时间工具
 * 业余无线电通联标准使用 UTC 时间
 * 提供 UTC/本地时间格式化、日期计算、太阳活动概览
 */

/** 太阳活动指数 */
export interface SolarInfo {
  sfi: number;        // 太阳通量指数 (Solar Flux Index) 70-300
  aIndex: number;     // A 指数 (行星磁振幅) 0-400
  kIndex: number;     // K 指数 (行星磁情) 0-9
  xRayClass: string;  // X 射线等级 'A','B','C','M','X'
  updateTime: string;
}

/** 时间格式化选项 */
export interface TimeFormat {
  utc: string;
  local: string;
  date: string;
  dayOfWeek: string;
}

const MONTHS: string[] = [
  'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
  'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'
];

const WEEKDAYS: string[] = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT'];

export class UtcClock {

  /** 获取当前 UTC 时间的格式化字符串 */
  static formatUtc(d: Date): string {
    const h = d.getUTCHours();
    const m = d.getUTCMinutes();
    const s = d.getUTCSeconds();
    return UtcClock.pad2(h) + ':' + UtcClock.pad2(m) + ':' + UtcClock.pad2(s);
  }

  /** 获取当前 UTC 日期（ADIF 格式: DD-MON-YYYY） */
  static formatUtcDate(d: Date): string {
    const day = d.getUTCDate();
    const month = d.getUTCMonth();
    const year = d.getUTCFullYear();
    return UtcClock.pad2(day) + '-' + MONTHS[month] + '-' + year.toString();
  }

  /** 本地时间格式化 */
  static formatLocal(d: Date): string {
    const h = d.getHours();
    const m = d.getMinutes();
    const s = d.getSeconds();
    return UtcClock.pad2(h) + ':' + UtcClock.pad2(m) + ':' + UtcClock.pad2(s);
  }

  /** 本地日期格式化 */
  static formatLocalDate(d: Date): string {
    const day = d.getDate();
    const month = d.getMonth();
    const year = d.getFullYear();
    return year.toString() + '-' + UtcClock.pad2(month + 1) + '-' + UtcClock.pad2(day);
  }

  /** 星期几（英文缩写） */
  static dayOfWeek(d: Date): string {
    return WEEKDAYS[d.getDay()];
  }

  /** 星期几（中文） */
  static dayOfWeekZh(d: Date): string {
    const zh: string[] = ['日', '一', '二', '三', '四', '五', '六'];
    return '星期' + zh[d.getDay()];
  }

  /** 综合格式化 */
  static formatAll(d: Date): TimeFormat {
    return {
      utc: UtcClock.formatUtc(d),
      local: UtcClock.formatLocal(d),
      date: UtcClock.formatUtcDate(d),
      dayOfWeek: UtcClock.dayOfWeek(d)
    };
  }

  /** ADIF 日期格式: YYYYMMDD */
  static adifDate(d: Date): string {
    const y = d.getUTCFullYear();
    const m = d.getUTCMonth() + 1;
    const day = d.getUTCDate();
    return y.toString() + UtcClock.pad2(m) + UtcClock.pad2(day);
  }

  /** ADIF 时间格式: HHMMSS */
  static adifTime(d: Date): string {
    const h = d.getUTCHours();
    const m = d.getUTCMinutes();
    const s = d.getUTCSeconds();
    return UtcClock.pad2(h) + UtcClock.pad2(m) + UtcClock.pad2(s);
  }

  /** Cabrillo 日期格式: YYYY-MM-DD */
  static cabrilloDate(d: Date): string {
    const y = d.getUTCFullYear();
    const m = d.getUTCMonth() + 1;
    const day = d.getUTCDate();
    return y.toString() + '-' + UtcClock.pad2(m) + '-' + UtcClock.pad2(day);
  }

  /** Cabrillo 时间格式: HHMM */
  static cabrilloTime(d: Date): string {
    const h = d.getUTCHours();
    const m = d.getUTCMinutes();
    return UtcClock.pad2(h) + UtcClock.pad2(m);
  }

  /** 从 ADIF 日期+时间恢复 Date */
  static parseAdif(adifDate: string, adifTime: string): Date {
    // adifDate: YYYYMMDD, adifTime: HHMMSS or HHMM
    if (adifDate.length < 8) {
      return new Date();
    }
    const y = parseInt(adifDate.substring(0, 4), 10);
    const m = parseInt(adifDate.substring(4, 6), 10) - 1;
    const d = parseInt(adifDate.substring(6, 8), 10);
    let h = 0;
    let min = 0;
    let sec = 0;
    if (adifTime.length >= 4) {
      h = parseInt(adifTime.substring(0, 2), 10);
      min = parseInt(adifTime.substring(2, 4), 10);
    }
    if (adifTime.length >= 6) {
      sec = parseInt(adifTime.substring(4, 6), 10);
    }
    return new Date(Date.UTC(y, m, d, h, min, sec));
  }

  /** 计算两个时间差（分钟） */
  static diffMinutes(a: Date, b: Date): number {
    return Math.floor((b.getTime() - a.getTime()) / 60000);
  }

  /** 是否在 UTC 时间的某个整点附近（±N秒） */
  static isNearHour(d: Date, toleranceSec: number): boolean {
    const m = d.getUTCMinutes();
    const s = d.getUTCSeconds();
    if (m === 0 && s <= toleranceSec) {
      return true;
    }
    if (m === 59 && s >= 60 - toleranceSec) {
      return true;
    }
    return false;
  }

  /** 估算日出时间（简化模型，基于经纬度和日期） */
  static sunrise(lat: number, lon: number, date: Date): Date {
    return UtcClock.calcSunEvent(lat, lon, date, true);
  }

  /** 估算日落时间 */
  static sunset(lat: number, lon: number, date: Date): Date {
    return UtcClock.calcSunEvent(lat, lon, date, false);
  }

  /** 计算日出或日落（简化算法） */
  private static calcSunEvent(lat: number, lon: number, date: Date, isRise: boolean): Date {
    const dayOfYear = Math.floor((date.getTime() - Date.UTC(date.getUTCFullYear(), 0, 0)) / 86400000);

    // 太阳偏角
    const decl = 23.45 * Math.sin(Math.PI / 180 * (360 / 365 * (dayOfYear - 81)));

    // 时角
    const latRad = lat * Math.PI / 180;
    const declRad = decl * Math.PI / 180;
    const cosH = -Math.tan(latRad) * Math.tan(declRad);

    // 极昼/极夜处理
    let hourAngle: number;
    if (cosH > 1) {
      // 极夜
      return new Date(date.getTime()); // 无日出
    } else if (cosH < -1) {
      // 极昼
      return new Date(date.getTime()); // 无日落
    } else {
      hourAngle = Math.acos(cosH) * 180 / Math.PI / 15; // 小时
    }

    // 太阳正午（UTC）
    const solarNoonUTC = 12 - lon / 15;
    let eventTimeUTC: number;
    if (isRise) {
      eventTimeUTC = solarNoonUTC - hourAngle;
    } else {
      eventTimeUTC = solarNoonUTC + hourAngle;
    }

    // 处理跨日
    while (eventTimeUTC < 0) {
      eventTimeUTC += 24;
    }
    while (eventTimeUTC >= 24) {
      eventTimeUTC -= 24;
    }

    const h = Math.floor(eventTimeUTC);
    const min = Math.floor((eventTimeUTC - h) * 60);
    const sec = Math.floor(((eventTimeUTC - h) * 60 - min) * 60);

    return new Date(Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate(), h, min, sec));
  }

  /** 太阳通量/磁情指数估算（离线模式，基于日期和历史规律） */
  static estimateSolar(date: Date): SolarInfo {
    // 太阳活动有约 11 年周期
    // 2024 年是太阳第 25 周期高峰附近
    const year = date.getUTCFullYear();
    const dayOfYear = Math.floor((date.getTime() - Date.UTC(year, 0, 0)) / 86400000);

    // 简化估算 SFI (Solar Flux Index)
    // 太阳活动高峰期 SFI 约 120-200，低峰期约 65-85
    const cyclePhase = (year - 2019) / 11; // 第25周从2019年开始
    const baseSfi = 80 + 100 * Math.sin(cyclePhase * Math.PI);
    const dailyVar = 20 * Math.sin(dayOfYear / 365 * 4 * Math.PI);
    let sfi = Math.round(baseSfi + dailyVar);
    if (sfi < 65) sfi = 65;
    if (sfi > 220) sfi = 220;

    // K 指数估算（0-9，3以下平静，5以上活跃）
    const baseK = 2 + Math.sin(dayOfYear / 365 * 2 * Math.PI);
    const k = Math.max(0, Math.min(9, Math.round(baseK)));

    // A 指数
    const a = k * k + Math.round(k * 3);

    // X 射线等级
    let xRayClass = 'B';
    if (sfi > 160) {
      xRayClass = 'C';
    }
    if (k >= 6) {
      xRayClass = 'M';
    }
    if (k >= 8) {
      xRayClass = 'X';
    }

    return {
      sfi: sfi,
      aIndex: a,
      kIndex: k,
      xRayClass: xRayClass,
      updateTime: UtcClock.formatUtc(date)
    };
  }

  /** 判断当前传播条件描述 */
  static propagationCondition(kIndex: number): string {
    if (kIndex <= 2) {
      return '极佳';
    } else if (kIndex <= 3) {
      return '良好';
    } else if (kIndex <= 4) {
      return '一般';
    } else if (kIndex <= 5) {
      return '不稳定';
    } else {
      return '差';
    }
  }

  /** 判断当前传播条件颜色 */
  static propagationColor(kIndex: number): ResourceColor {
    if (kIndex <= 2) {
      return $r('app.color.success');
    } else if (kIndex <= 3) {
      return $r('app.color.accent_light2');
    } else if (kIndex <= 4) {
      return $r('app.color.warning');
    } else if (kIndex <= 5) {
      return $r('app.color.orange');
    } else {
      return $r('app.color.danger');
    }
  }

  /** 两位补零 */
  private static pad2(n: number): string {
    if (n < 10) {
      return '0' + n.toString();
    }
    return n.toString();
  }

  /** 月份英文缩写 */
  static monthAbbr(month: number): string {
    if (month >= 0 && month < 12) {
      return MONTHS[month];
    }
    return '---';
  }
}
