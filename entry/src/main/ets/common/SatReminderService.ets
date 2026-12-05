/**
 * 卫星过境提醒服务（v0.7.1 新增）
 * 基于 reminderAgentManager 后台代理提醒：应用退出/被杀后系统仍按时提醒
 * 提醒触发时间 = AOS 前 5 分钟
 * v1.0.2：代理提醒受管控失败时自动回退为应用内定时提醒（应用存活期间有效）
 */
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { InAppReminder, InAppReminderRecord } from './InAppReminder';

/** 提前提醒分钟数 */
const LEAD_MINUTES = 5;
const TAG = 'SatReminder';

export class SatReminderService {
  /** 检查某次过境是否已设置提醒（应用内回退提醒会顺带重新挂载定时器） */
  static async isScheduled(ctx: common.UIAbilityContext, aosTimestamp: number): Promise<boolean> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync(SatReminderService.key(aosTimestamp), '') as string;
    if (raw === '') {
      return false;
    }
    SatReminderService.rearmIfInApp(SatReminderService.key(aosTimestamp), raw);
    return true;
  }

  /**
   * 设置过境提醒
   * @returns 0=代理提醒成功 1=距过境不足提前量 2=通知未开启 3=已回退为应用内提醒 4=设置失败
   */
  static async schedule(ctx: common.UIAbilityContext, satName: string, aosTimestamp: number,
    maxElevation: number, durationSec: number): Promise<number> {
    const fireAt = aosTimestamp - LEAD_MINUTES * 60 * 1000;
    if (fireAt <= Date.now()) {
      return 1;
    }
    // 确保通知开关已授权（仅首次弹窗）
    let notifEnabled = true;
    try {
      const enabled = await notificationManager.isNotificationEnabled();
      if (!enabled) {
        await notificationManager.requestEnableNotification(ctx);
      }
      notifEnabled = await notificationManager.isNotificationEnabled();
    } catch (e) {
      hilog.error(0x0000, TAG, 'requestEnableNotification failed: %{public}s', (e as Error).message);
      notifEnabled = false;
    }
    if (!notifEnabled) {
      return 2;
    }
    const title = '🛰️ ' + satName + ' 即将过境';
    const content = '约 ' + LEAD_MINUTES.toString() + ' 分钟后 AOS · 最大仰角 ' + maxElevation.toString()
      + '° · 持续约 ' + Math.round(durationSec / 60).toString() + ' 分钟';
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
      title: title,
      content: content,
      notificationId: Math.floor(aosTimestamp / 60000) % 100000,
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION
    };
    const notificationId = Math.floor(aosTimestamp / 60000) % 100000;
    try {
      const id = await reminderAgentManager.publishReminder(cal);
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.put(SatReminderService.key(aosTimestamp), id.toString());
      await p.flush();
      return 0;
    } catch (e) {
      hilog.error(0x0000, TAG, 'publishReminder failed: %{public}s', (e as Error).message);
      // 代理提醒被管控（1700002 配额为 0）等场景：回退为应用内定时提醒
      const record = new InAppReminderRecord(fireAt, notificationId, title, content);
      if (InAppReminder.schedule(SatReminderService.key(aosTimestamp), record)) {
        const p = await preferences.getPreferences(ctx, 'hamlink_settings');
        await p.put(SatReminderService.key(aosTimestamp), JSON.stringify(record));
        await p.flush();
        return 3;
      }
      return 4;
    }
  }

  /** 取消过境提醒 */
  static async cancel(ctx: common.UIAbilityContext, aosTimestamp: number): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync(SatReminderService.key(aosTimestamp), '') as string;
    if (raw !== '') {
      InAppReminder.cancel(SatReminderService.key(aosTimestamp));
      if (SatReminderService.isAgentId(raw)) {
        try {
          await reminderAgentManager.cancelReminder(Number(raw));
        } catch (_e) {
          // 提醒可能已触发或被系统清理，忽略
        }
      }
      await p.delete(SatReminderService.key(aosTimestamp));
      await p.flush();
    }
  }

  /** 存储值是否为代理提醒 ID（纯数字） */
  private static isAgentId(raw: string): boolean {
    return raw.length > 0 && !isNaN(Number(raw));
  }

  /** 存储值为应用内提醒记录时重新挂载定时器（应用重启后恢复） */
  private static rearmIfInApp(key: string, raw: string): void {
    if (SatReminderService.isAgentId(raw)) {
      return;
    }
    try {
      const record = JSON.parse(raw) as InAppReminderRecord;
      if (record.fireAt > Date.now()) {
        InAppReminder.schedule(key, record);
      }
    } catch (_e) {
      // 记录损坏，忽略
    }
  }

  /**
   * 提醒键：AOS 按分钟取整。
   * 过境预测的 AOS 毫秒值在两次计算间存在秒级漂移，用原始毫秒做 key 会导致
   * 重新预测后已设提醒匹配不上（铃铛状态丢失、重复设提醒），取整到分钟可稳定匹配。
   */
  private static key(aosTimestamp: number): string {
    return 'sat_reminder_' + Math.round(aosTimestamp / 60000).toString();
  }
}
