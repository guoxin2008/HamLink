/**
 * 卫星过境提醒服务（v0.7.1 新增）
 * 基于 reminderAgentManager 后台代理提醒：应用退出/被杀后系统仍按时提醒
 * 提醒触发时间 = AOS 前 5 分钟
 */
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 提前提醒分钟数 */
const LEAD_MINUTES = 5;
const TAG = 'SatReminder';

export class SatReminderService {
  /** 检查某次过境是否已设置提醒 */
  static async isScheduled(ctx: common.UIAbilityContext, aosTimestamp: number): Promise<boolean> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return p.getSync(SatReminderService.key(aosTimestamp), '') !== '';
  }

  /**
   * 设置过境提醒
   * @returns 0=成功 1=距过境不足提前量 2=通知未授权/提醒失败
   */
  static async schedule(ctx: common.UIAbilityContext, satName: string, aosTimestamp: number,
    maxElevation: number, durationSec: number): Promise<number> {
    const fireAt = aosTimestamp - LEAD_MINUTES * 60 * 1000;
    if (fireAt <= Date.now()) {
      return 1;
    }
    // 确保通知开关已授权（仅首次弹窗）
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        await notificationManager.requestEnableNotification(ctx);
      }
    } catch (e) {
      hilog.error(0x0000, TAG, 'requestEnableNotification failed: %{public}s', (e as Error).message);
    }
    const d = new Date(fireAt);
    const dateTime: reminderAgentManager.LocalDateTime = {
      year: d.getFullYear(),
      month: d.getMonth() + 1,
      day: d.getDate(),
      hour: d.getHours(),
      minute: d.getMinutes(),
      second: d.getSeconds()
    };
    const cal: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: dateTime,
      title: '🛰️ ' + satName + ' 即将过境',
      content: '约 ' + LEAD_MINUTES.toString() + ' 分钟后 AOS · 最大仰角 ' + maxElevation.toString()
        + '° · 持续约 ' + Math.round(durationSec / 60).toString() + ' 分钟',
      notificationId: Math.floor(aosTimestamp / 60000) % 100000,
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION
    };
    try {
      const id = await reminderAgentManager.publishReminder(cal);
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.put(SatReminderService.key(aosTimestamp), id.toString());
      await p.flush();
      return 0;
    } catch (e) {
      hilog.error(0x0000, TAG, 'publishReminder failed: %{public}s', (e as Error).message);
      return 2;
    }
  }

  /** 取消过境提醒 */
  static async cancel(ctx: common.UIAbilityContext, aosTimestamp: number): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync(SatReminderService.key(aosTimestamp), '') as string;
    if (raw !== '') {
      try {
        await reminderAgentManager.cancelReminder(Number(raw));
      } catch (_e) {
        // 提醒可能已触发或被系统清理，忽略
      }
      await p.delete(SatReminderService.key(aosTimestamp));
      await p.flush();
    }
  }

  private static key(aosTimestamp: number): string {
    return 'sat_reminder_' + aosTimestamp.toString();
  }
}
