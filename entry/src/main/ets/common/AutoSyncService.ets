/**
 * AutoSyncService — 应用内定时云同步调度器
 *
 * 受系统后台任务限制，本调度器在应用进程存活期间按设定间隔执行同步：
 * 每分钟检查一次是否到达同步间隔；到点后将全部本地 QSO 上传到
 * LoTW / QRZ / ClubLog / Wavelog / eQSL 中已配置的平台。
 *
 * 间隔与开关保存在 Preferences（hamlink_settings）：
 *   auto_sync_enabled / auto_sync_interval_min / last_auto_sync
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DbService } from './DbService';
import { SyncService, SyncResult } from './SyncService';
import { QsoAnalyzer } from './QsoAnalyzer';

export class AutoSyncService {
  private static timerId: number = -1;
  private static ctx: common.UIAbilityContext | null = null;
  private static running: boolean = false;

  /** 应用启动时调用 */
  static async start(ctx: common.UIAbilityContext): Promise<void> {
    AutoSyncService.ctx = ctx;
    await AutoSyncService.refresh(ctx);
  }

  /** 停止计时器（应用销毁时调用） */
  static stop(): void {
    if (AutoSyncService.timerId >= 0) {
      clearInterval(AutoSyncService.timerId);
      AutoSyncService.timerId = -1;
    }
  }

  /** 配置变更后重启计时器 */
  static async refresh(ctx?: common.UIAbilityContext): Promise<void> {
    if (ctx !== undefined) {
      AutoSyncService.ctx = ctx;
    }
    AutoSyncService.stop();
    const c = AutoSyncService.ctx;
    if (c === null) {
      return;
    }
    try {
      const cfg = await SyncService.loadConfig(c);
      if (!cfg.autoSyncEnabled) {
        return;
      }
      AutoSyncService.timerId = setInterval(() => {
        AutoSyncService.tick();
      }, 60000);
      await AutoSyncService.tick();
    } catch (_e) {
      // 读取配置失败时不启动定时同步
    }
  }

  /** 每分钟检查一次是否到达同步时间 */
  private static async tick(): Promise<void> {
    const c = AutoSyncService.ctx;
    if (c === null || AutoSyncService.running) {
      return;
    }
    try {
      const cfg = await SyncService.loadConfig(c);
      if (!cfg.autoSyncEnabled) {
        return;
      }
      const p = await preferences.getPreferences(c, 'hamlink_settings');
      const last = p.getSync('last_auto_sync', 0) as number;
      const intervalMin = cfg.autoSyncIntervalMin > 0 ? cfg.autoSyncIntervalMin : 60;
      if (Date.now() - last < intervalMin * 60000) {
        return;
      }
      AutoSyncService.running = true;
      const all = await DbService.loadAllQsos(c);
      if (all.length > 0) {
        const adif = QsoAnalyzer.buildAdifEnhanced(all);
        const results = await SyncService.syncAll(cfg, adif);
        if (results.some((r: SyncResult) => r.success)) {
          await DbService.clearPendingSync(c);
        }
      }
      await p.put('last_auto_sync', Date.now());
      await p.flush();
    } catch (_e) {
      // 自动同步失败保持静默，下次间隔继续尝试
    } finally {
      AutoSyncService.running = false;
    }
  }
}
