/**
 * 空间天气服务（v0.7.2 新增，v0.8.0 重构）
 * 拉取 hamqsl/NOAA SWPC 太阳活动数据：
 * - 解析 SFI/K/A 指数、黑子数、地磁场状态并缓存到 Preferences（供桌面卡片读取）
 * - K 指数 ≥ 5（地磁暴级别）时发布本地通知，6 小时内不重复告警
 * - 将最新数据推送到已添加的桌面服务卡片（HamLinkCard）
 * 注意：hamqsl XML 标签为 solarflux/kindex/aindex（无下划线）
 */
import { httpGet, extractTag } from './HttpUtil';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { BusinessError } from '@kit.BasicServicesKit';

/** 地磁暴告警阈值（NOAA G1 级风暴对应 Kp=5） */
const ALERT_K_THRESHOLD = 5;
/** 重复告警最小间隔（毫秒） */
const ALERT_INTERVAL_MS = 6 * 3600 * 1000;
const TAG = 'SpaceWeather';
/** 缓存 key（hamlink_settings preferences 内） */
const CACHE_KEY = 'solar_cache';

/** 太阳活动数据 */
export class SolarData {
  /** 太阳通量 SFI */
  sfi: string = '--';
  /** K 指数 */
  k: string = '-';
  /** A 指数 */
  a: string = '-';
  /** 黑子数 */
  sunspots: string = '--';
  /** 地磁场状态（QUIET/ACTIVE/STORM 等） */
  geoField: string = '';
  /** 数据更新时间 HH:mm（本地时间） */
  updated: string = '--:--';
}

/** 从 hamqsl XML 解析出太阳数据 */
export function parseSolarXml(xml: string): SolarData {
  const data = new SolarData();
  data.sfi = extractTag(xml, 'solarflux') || '--';
  data.k = extractTag(xml, 'kindex') || '-';
  data.a = extractTag(xml, 'aindex') || '-';
  data.sunspots = extractTag(xml, 'sunspots') || '--';
  data.geoField = extractTag(xml, 'geomagfield') || '';
  const d = new Date();
  const hh = d.getHours().toString().padStart(2, '0');
  const mm = d.getMinutes().toString().padStart(2, '0');
  data.updated = hh + ':' + mm;
  return data;
}

export class SpaceWeatherService {
  /** 拉取最新太阳数据：缓存 + 地磁暴告警 + 推送桌面卡片（静默失败，不阻塞调用方） */
  static async refreshSolarData(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const xml = await httpGet('https://www.hamqsl.com/solarxml.php', 10000);
      const data = parseSolarXml(xml);
      await SpaceWeatherService.saveCache(ctx, data);
      // 地磁暴告警
      const kNum = parseFloat(data.k);
      if (!Number.isNaN(kNum) && kNum >= ALERT_K_THRESHOLD) {
        await SpaceWeatherService.alert(ctx, kNum, data.a);
      }
      // 推送到桌面卡片
      await SpaceWeatherService.pushToWidgets(ctx, data);
    } catch (e) {
      hilog.debug(0x0000, TAG, 'refreshSolarData skipped: %{public}s', (e as Error).message);
    }
  }

  /** 拉取最新数据并写入缓存（不告警，供卡片侧使用） */
  static async fetchAndCache(ctx: common.Context): Promise<SolarData | null> {
    try {
      const xml = await httpGet('https://www.hamqsl.com/solarxml.php', 8000);
      const data = parseSolarXml(xml);
      await SpaceWeatherService.saveCache(ctx, data);
      return data;
    } catch (e) {
      hilog.debug(0x0000, TAG, 'fetchAndCache failed: %{public}s', (e as Error).message);
      return null;
    }
  }

  /** 读取缓存数据（无缓存返回占位值） */
  static async getCache(ctx: common.Context): Promise<SolarData> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      const raw = p.getSync(CACHE_KEY, '') as string;
      if (raw === '') {
        return new SolarData();
      }
      const obj = JSON.parse(raw) as Record<string, string>;
      const data = new SolarData();
      const sfi = obj['sfi'];
      const k = obj['k'];
      const a = obj['a'];
      const sunspots = obj['sunspots'];
      const geo = obj['geoField'];
      const updated = obj['updated'];
      if (sfi !== undefined) { data.sfi = sfi; }
      if (k !== undefined) { data.k = k; }
      if (a !== undefined) { data.a = a; }
      if (sunspots !== undefined) { data.sunspots = sunspots; }
      if (geo !== undefined) { data.geoField = geo; }
      if (updated !== undefined) { data.updated = updated; }
      return data;
    } catch (e) {
      hilog.debug(0x0000, TAG, 'getCache failed: %{public}s', (e as Error).message);
      return new SolarData();
    }
  }

  /** 写入缓存 */
  static async saveCache(ctx: common.Context, data: SolarData): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.put(CACHE_KEY, JSON.stringify(data));
      await p.flush();
    } catch (e) {
      hilog.debug(0x0000, TAG, 'saveCache failed: %{public}s', (e as Error).message);
    }
  }

  /** 把数据转成卡片可用的 Record */
  static toRecord(data: SolarData): Record<string, string> {
    return {
      'sfi': data.sfi,
      'kIndex': data.k,
      'aIndex': data.a,
      'sunspots': data.sunspots,
      'geoField': data.geoField,
      'updated': data.updated
    };
  }

  /** 推送数据到所有已添加的 HamLinkCard 桌面卡片（formId 列表由 WidgetAbility 维护） */
  static async pushToWidgets(ctx: common.Context, data: SolarData): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      const raw = p.getSync('widget_form_ids', '') as string;
      if (raw === '') {
        return;
      }
      const formObj = formBindingData.createFormBindingData(SpaceWeatherService.toRecord(data));
      const parts = raw.split(',');
      for (const id of parts) {
        if (id !== '') {
          formProvider.updateForm(id, formObj).catch((err: BusinessError) => {
            hilog.warn(0x0000, TAG, 'updateForm failed: %{public}s', err.message);
          });
        }
      }
    } catch (e) {
      hilog.debug(0x0000, TAG, 'pushToWidgets failed: %{public}s', (e as Error).message);
    }
  }

  private static async alert(ctx: common.UIAbilityContext, k: number, aIndex: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const last = Number(p.getSync('solar_alert_last', '0') as string);
    if (Date.now() - last < ALERT_INTERVAL_MS) {
      return;
    }
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        await notificationManager.requestEnableNotification(ctx);
      }
    } catch (e) {
      hilog.error(0x0000, TAG, 'requestEnableNotification failed: %{public}s', (e as Error).message);
      return;
    }
    const req: notificationManager.NotificationRequest = {
      id: 2001,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: '🌩️ 地磁暴警报 K=' + Math.round(k).toString(),
          text: 'K 指数达到 ' + Math.round(k).toString() + '（A=' + aIndex + '），HF 传播可能严重受扰',
          additionalText: '打开 HamLink「传播预测」查看各频段状况'
        }
      }
    };
    try {
      await notificationManager.publish(req);
      await p.put('solar_alert_last', Date.now().toString());
      await p.flush();
    } catch (e) {
      hilog.error(0x0000, TAG, 'publish failed: %{public}s', (e as Error).message);
    }
  }
}
