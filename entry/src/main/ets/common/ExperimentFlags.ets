/**
 * ExperimentFlags — 实验功能开关
 *
 * 目前包含：CAT 电台控制（WLAN / CI-V）。
 * 开关持久化在 preferences('hamlink_settings')，同时写入 AppStorage('exp_cat_enabled')，
 * 页面通过 @StorageProp / @StorageLink 即时响应。
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

export class ExperimentFlags {
  private static readonly STORE: string = 'hamlink_settings';
  private static readonly CAT_KEY: string = 'exp_cat_enabled';
  static readonly CAT_STORAGE: string = 'exp_cat_enabled';

  /** 启动时从持久化配置恢复开关状态 */
  static async init(ctx: common.UIAbilityContext): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, ExperimentFlags.STORE);
      const saved = p.getSync(ExperimentFlags.CAT_KEY, '0') as string;
      AppStorage.setOrCreate(ExperimentFlags.CAT_STORAGE, saved === '1');
    } catch (e) {
      AppStorage.setOrCreate(ExperimentFlags.CAT_STORAGE, false);
    }
  }

  /** 当前是否已开启 CAT 实验功能 */
  static isCatEnabled(): boolean {
    const v = AppStorage.get<boolean>(ExperimentFlags.CAT_STORAGE);
    return v === true;
  }

  /** 设置 CAT 实验功能开关并持久化 */
  static async setCatEnabled(ctx: common.UIAbilityContext, enabled: boolean): Promise<void> {
    AppStorage.setOrCreate(ExperimentFlags.CAT_STORAGE, enabled);
    const p = await preferences.getPreferences(ctx, ExperimentFlags.STORE);
    await p.put(ExperimentFlags.CAT_KEY, enabled ? '1' : '0');
    await p.flush();
  }
}
