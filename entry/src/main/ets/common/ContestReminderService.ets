/**
 * 竞赛开始提醒服务（v0.7.2 新增）
 * 基于 reminderAgentManager 后台代理提醒：应用退出/被杀后系统仍按时提醒
 * 竞赛日程仅含 MM-DD，开始时刻按 00:00 UTC 估算，提前 30 分钟提醒
 */
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { notificationManager } from '@kit.NotificationKit';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 提前提醒分钟数 */
const LEAD_MINUTES = 30;
const TAG = 'ContestReminder';

export class ContestReminderService {
  /** 检查某竞赛是否已设置提醒 */
  static async isScheduled(ctx: common.UIAbilityContext, contestName: string): Promise<boolean> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return p.getSync(ContestReminderService.key(contestName), '') !== '';
  }

  /**
   * 设置竞赛开始提醒
   * @param startDate MM-DD 格式
   * @returns 0=成功 1=即将开始或已开始 2=参数/系统失败
   */
  static async schedule(ctx: common.UIAbilityContext, contestName: string,
    startDate: string, durationHours: number): Promise<number> {
    const parts = startDate.split('-');
    const month = Number(parts[0]);
    const day = Number(parts[1]);
    if (month < 1 || month > 12 || day < 1 || day > 31) {
      return 2;
    }
    const now = new Date();
    const leadMs = LEAD_MINUTES * 60 * 1000;
    // 下一次该日期 00:00 UTC（今年已过则取明年）
    let startMs = Date.UTC(now.getUTCFullYear(), month - 1, day, 0, 0, 0);
    if (startMs - leadMs <= Date.now()) {
      startMs = Date.UTC(now.getUTCFullYear() + 1, month - 1, day, 0, 0, 0);
    }
    const fireAt = startMs - leadMs;
    if (fireAt <= Date.now()) {
      return 1;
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
      title: '🏁 ' + contestName + ' 即将开始',
      content: '约 ' + LEAD_MINUTES.toString() + ' 分钟后开始（按 ' + startDate
        + ' 00:00 UTC 估算）· 持续 ' + durationHours.toString() + ' 小时',
      notificationId: Math.floor(startMs / 60000) % 100000,
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION
    };
    try {
      const id = await reminderAgentManager.publishReminder(cal);
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.put(ContestReminderService.key(contestName), id.toString());
      await p.flush();
      return 0;
    } catch (e) {
      hilog.error(0x0000, TAG, 'publishReminder failed: %{public}s', (e as Error).message);
      return 2;
    }
  }

  /** 取消竞赛提醒 */
  static async cancel(ctx: common.UIAbilityContext, contestName: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const raw = p.getSync(ContestReminderService.key(contestName), '') as string;
    if (raw !== '') {
      try {
        await reminderAgentManager.cancelReminder(Number(raw));
      } catch (_e) {
        // 提醒可能已触发或被系统清理，忽略
      }
      await p.delete(ContestReminderService.key(contestName));
      await p.flush();
    }
  }

  private static key(contestName: string): string {
    return 'contest_reminder_' + contestName;
  }
}
