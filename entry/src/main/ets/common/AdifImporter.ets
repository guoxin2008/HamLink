/**
 * AdifImporter — 标准 ADIF 2.x / 3.x 文件导入器
 * 解析 .adi / .adif 文件，提取 QSO 记录批量导入本地数据库
 * 支持去重检查（呼号+频率+日期+时间）
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { relationalStore } from '@kit.ArkData';
import { DbService, QsoInput } from './DbService';
import { lookupDxcc } from './DxccDatabase';
import { gridToLatLng, freqToBand } from './GridLocator';

/** ADIF 解析结果 */
export interface AdifParseResult {
  total: number;
  imported: number;
  skipped: number;
  errors: string[];
}

/** ADIF 记录（单条 QSO 的字段集合） */
export interface AdifRecord {
  call: string;
  freq: string;
  band: string;
  mode: string;
  qsoDate: string;
  timeOn: string;
  rstSent: string;
  rstRecv: string;
  grid: string;
  country: string;
  name: string;
  qth: string;
  comment: string;
  cqZone: string;
  ituZone: string;
}

export class AdifImporter {

  /** 从文件路径导入 ADIF */
  static async importFromFile(ctx: common.UIAbilityContext, filePath: string): Promise<AdifParseResult> {
    const errors: string[] = [];
    let total = 0;
    let imported = 0;
    let skipped = 0;

    try {
      const file = fs.openSync(filePath, fs.OpenMode.READ_ONLY);
      const stat = fs.statSync(filePath);
      const size = stat.size;
      const buf = new ArrayBuffer(size);
      fs.readSync(file.fd, buf);
      fs.closeSync(file);

      const text = AdifImporter.bytesToString(new Uint8Array(buf));
      const records = AdifImporter.parseAdifText(text);

      total = records.length;

      for (const rec of records) {
        try {
          const input = AdifImporter.recordToInput(rec);
          // 去重检查
          const exists = await AdifImporter.checkDuplicate(ctx, input);
          if (exists) {
            skipped++;
            continue;
          }
          await DbService.insertQso(ctx, input);
          imported++;
        } catch (e) {
          errors.push(`记录 ${total}: ${(e as Error).message}`);
        }
      }
    } catch (e) {
      errors.push('文件读取失败: ' + (e as Error).message);
    }

    return { total, imported, skipped, errors };
  }

  /** 解析 ADIF 文本为记录列表 */
  static parseAdifText(text: string): AdifRecord[] {
    const records: AdifRecord[] = [];
    // ADIF 记录以 <eor> 分隔，头部在第一条 <eoh> 之前
    let content = text;
    const eohIdx = content.toLowerCase().indexOf('<eoh>');
    if (eohIdx >= 0) {
      content = content.substring(eohIdx + 5);
    }

    // 按 <eor> 分割记录（大小写不敏感，手动查找）
    const lowerContent = content.toLowerCase();
    const parts: string[] = [];
    let startIdx = 0;
    const eorTag = '<eor>';
    let eorIdx = lowerContent.indexOf(eorTag);
    while (eorIdx >= 0) {
      parts.push(content.substring(startIdx, eorIdx));
      startIdx = eorIdx + eorTag.length;
      eorIdx = lowerContent.indexOf(eorTag, startIdx);
    }
    parts.push(content.substring(startIdx));
    for (const part of parts) {
      const trimmed = part.trim();
      if (trimmed === '') continue;
      const rec = AdifImporter.parseRecord(trimmed);
      if (rec !== null && rec.call !== '') {
        records.push(rec);
      }
    }
    return records;
  }

  /** 解析单条 ADIF 记录 */
  static parseRecord(text: string): AdifRecord | null {
    const fields = AdifImporter.extractFields(text);
    if (fields.size === 0) return null;

    const get = (key: string): string => {
      const v = fields.get(key.toLowerCase());
      return v !== undefined ? v : '';
    };

    const call = get('call');
    if (call === '') return null;

    return {
      call: call.toUpperCase(),
      freq: get('freq'),
      band: get('band'),
      mode: get('mode'),
      qsoDate: get('qso_date'),
      timeOn: get('time_on'),
      rstSent: get('rst_sent'),
      rstRecv: get('rst_recv'),
      grid: get('gridsquare'),
      country: get('country'),
      name: get('name'),
      qth: get('qth'),
      comment: get('comment'),
      cqZone: get('cqz'),
      ituZone: get('ituz')
    };
  }

  /** 提取 ADIF 字段：<fieldname:len>value */
  static extractFields(text: string): Map<string, string> {
    const fields = new Map<string, string>();
    let pos = 0;
    while (pos < text.length) {
      const lt = text.indexOf('<', pos);
      if (lt < 0) break;
      const gt = text.indexOf('>', lt);
      if (gt < 0) break;

      const tag = text.substring(lt + 1, gt).toLowerCase();
      // tag 格式: fieldname:len 或 fieldname:type:len
      const colonIdx = tag.indexOf(':');
      if (colonIdx < 0) {
        pos = gt + 1;
        continue;
      }
      const fieldName = tag.substring(0, colonIdx);
      const rest = tag.substring(colonIdx + 1);
      // 可能是 "len" 或 "type:len"
      let lenStr = rest;
      const lastColon = rest.lastIndexOf(':');
      if (lastColon >= 0) {
        lenStr = rest.substring(lastColon + 1);
      }
      const fieldLen = parseInt(lenStr);
      if (isNaN(fieldLen) || fieldLen <= 0) {
        pos = gt + 1;
        continue;
      }
      const value = text.substring(gt + 1, gt + 1 + fieldLen);
      fields.set(fieldName, value);
      pos = gt + 1 + fieldLen;
    }
    return fields;
  }

  /** 将 ADIF 记录转换为 QsoInput */
  static recordToInput(rec: AdifRecord): QsoInput {
    // 频率：ADIF 用 MHz
    let freq = 0;
    if (rec.freq !== '') {
      freq = parseFloat(rec.freq);
      if (isNaN(freq)) freq = 0;
    }

    // 日期格式：ADIF 是 YYYYMMDD，数据库也存 YYYYMMDD
    let qsoDate = rec.qsoDate;
    if (qsoDate.length === 8 && qsoDate.indexOf('-') < 0) {
      qsoDate = qsoDate; // 保持 YYYYMMDD
    }

    // 时间格式：ADIF 是 HHMMSS 或 HHMM，统一为 HHMMSS
    let timeOn = rec.timeOn;
    if (timeOn.length === 4) {
      timeOn = timeOn + '00';
    }

    // 自动补全 DXCC
    let country = rec.country;
    let dxcc = '';
    let cqZone = parseInt(rec.cqZone);
    let ituZone = parseInt(rec.ituZone);

    if (cqZone === undefined || isNaN(cqZone)) cqZone = 0;
    if (ituZone === undefined || isNaN(ituZone)) ituZone = 0;

    const ent = lookupDxcc(rec.call);
    if (ent !== null) {
      if (country === '') country = ent.name;
      dxcc = ent.name;
      if (cqZone === 0) cqZone = ent.cqZone;
      if (ituZone === 0) ituZone = ent.ituZone;
    }

    // 网格坐标转经纬度
    let lat = 0;
    let lon = 0;
    if (rec.grid !== '') {
      const ll = gridToLatLng(rec.grid);
      if (ll !== null) {
        lat = ll.lat;
        lon = ll.lon;
      }
    }

    return {
      callsign: rec.call,
      freq: freq,
      mode: rec.mode !== '' ? rec.mode.toUpperCase() : '',
      qsoDate: qsoDate,
      timeOn: timeOn,
      rstSent: rec.rstSent !== '' ? rec.rstSent : '59',
      rstRecv: rec.rstRecv !== '' ? rec.rstRecv : '59',
      grid: rec.grid,
      country: country,
      dxcc: dxcc,
      cqZone: cqZone,
      ituZone: ituZone,
      name: rec.name,
      qth: rec.qth,
      comment: rec.comment,
      lat: lat,
      lon: lon
    };
  }

  /** 去重检查：呼号+频率+日期+时间完全一致 */
  static async checkDuplicate(ctx: common.UIAbilityContext, input: QsoInput): Promise<boolean> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qso');
    pred.equalTo('callsign', input.callsign);
    pred.equalTo('freq', input.freq);
    pred.equalTo('qso_date', input.qsoDate);
    pred.equalTo('time_on', input.timeOn);
    const rs = await store.query(pred, ['id']);
    const has = rs.goToNextRow();
    rs.close();
    return has;
  }

  /** Uint8Array 转 string（UTF-8 手动解码） */
  static bytesToString(bytes: Uint8Array): string {
    let result = '';
    let i = 0;
    while (i < bytes.length) {
      const b = bytes[i];
      if (b < 0x80) {
        result += String.fromCharCode(b);
        i++;
      } else if (b < 0xC0) {
        i++; // 无效字节，跳过
      } else if (b < 0xE0) {
        const c = ((b & 0x1F) << 6) | (bytes[i + 1] & 0x3F);
        result += String.fromCharCode(c);
        i += 2;
      } else if (b < 0xF0) {
        const c = ((b & 0x0F) << 12) | ((bytes[i + 1] & 0x3F) << 6) | (bytes[i + 2] & 0x3F);
        result += String.fromCharCode(c);
        i += 3;
      } else {
        const c = ((b & 0x07) << 18) | ((bytes[i + 1] & 0x3F) << 12) | ((bytes[i + 2] & 0x3F) << 6) | (bytes[i + 3] & 0x3F);
        // 超出 BMP，用代理对
        const cp = c - 0x10000;
        result += String.fromCharCode(0xD800 + (cp >> 10), 0xDC00 + (cp & 0x3FF));
        i += 4;
      }
    }
    return result;
  }
}
