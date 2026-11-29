/**
 * 空间天气警报服务（v0.7.2 新增）
 * 打开应用时静默检查 hamqsl/NOAA SWPC 数据：
 * K 指数 ≥ 5（地磁暴级别）时发布本地通知，6 小时内不重复告警
 */
import { httpGet, extractTag } from './HttpUtil';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 地磁暴告警阈值（NOAA G1 级风暴对应 Kp=5） */
const ALERT_K_THRESHOLD = 5;
/** 重复告警最小间隔（毫秒） */
const ALERT_INTERVAL_MS = 6 * 3600 * 1000;
const TAG = 'SpaceWeather';

export class SpaceWeatherService {
  /** 检查空间天气并在地磁暴时告警（静默失败，不阻塞调用方） */
  static async checkStormAlert(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const xml = await httpGet('https://www.hamqsl.com/solarxml.php', 10000);
      const k = parseFloat(extractTag(xml, 'k_index') || '0');
      if (k >= ALERT_K_THRESHOLD) {
        const a = extractTag(xml, 'a_index') || '-';
        await SpaceWeatherService.alert(ctx, k, a);
      }
    } catch (e) {
      hilog.debug(0x0000, TAG, 'checkStormAlert skipped: %{public}s', (e as Error).message);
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
