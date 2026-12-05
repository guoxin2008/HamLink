/**
 * 应用内提醒回退（v1.0.2 新增）
 * 普通应用的 reminderAgentManager 代理提醒受平台管控：
 * 未在 AGC「开放能力管理」申请「代理提醒」权益时 publishReminder 会失败（1700002）。
 * 本类提供回退方案：应用内 setTimeout 定时器 + notificationManager.publish 本地通知。
 * 注意：回退提醒仅在应用进程存活期间有效，应用被杀后不再触发。
 */
import { notificationManager } from '@kit.NotificationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'InAppReminder';

/** 应用内提醒记录（持久化到 preferences，用于应用重启后重新挂载定时器） */
export class InAppReminderRecord {
  fireAt: number = 0;
  notificationId: number = 0;
  title: string = '';
  text: string = '';

  constructor(fireAt: number, notificationId: number, title: string, text: string) {
    this.fireAt = fireAt;
    this.notificationId = notificationId;
    this.title = title;
    this.text = text;
  }
}

export class InAppReminder {
  private static timers: Map<string, number> = new Map<string, number>();

  /** 某键的定时器是否已挂载 */
  static isArmed(key: string): boolean {
    return InAppReminder.timers.has(key);
  }

  /** 挂载应用内定时提醒（重复挂载会先取消旧定时器） */
  static schedule(key: string, record: InAppReminderRecord): boolean {
    InAppReminder.cancel(key);
    const delay = record.fireAt - Date.now();
    if (delay <= 0) {
      return false;
    }
    const timerId = setTimeout(() => {
      InAppReminder.timers.delete(key);
      InAppReminder.fire(record);
    }, delay);
    InAppReminder.timers.set(key, timerId);
    return true;
  }

  /** 取消应用内定时提醒 */
  static cancel(key: string): void {
    const timerId = InAppReminder.timers.get(key);
    if (timerId !== undefined) {
      clearTimeout(timerId);
      InAppReminder.timers.delete(key);
    }
  }

  /** 到时发布本地通知 */
  private static fire(record: InAppReminderRecord): void {
    const request: notificationManager.NotificationRequest = {
      id: record.notificationId,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: record.title,
          text: record.text
        }
      }
    };
    notificationManager.publish(request).catch((e: BusinessError) => {
      hilog.error(0x0000, TAG, 'publish failed: %{public}s', e.message);
    });
  }
}
