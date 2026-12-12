import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { I18n } from '../common/I18n';
import { ExperimentFlags } from '../common/ExperimentFlags';
import { AutoSyncService } from '../common/AutoSyncService';

export default class EntryAbility extends UIAbility {
  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    // 恢复用户语言偏好（异步），页面通过 AppStorage('app_lang') 响应刷新
    I18n.init(this.context);
    // 恢复实验功能开关（CAT 控制默认关闭）
    ExperimentFlags.init(this.context);
    // 启动定时云同步调度（应用运行期间生效）
    AutoSyncService.start(this.context);
  }

  onDestroy(): void {
    AutoSyncService.stop();
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err: BusinessError<void>) => {
      if (err.code) {
        console.error(`[HamLink] 加载页面失败: ${err.message}`);
        return;
      }
      console.info('[HamLink] 页面加载成功');
    });
  }

  onWindowStageDestroy(): void {
  }

  onForeground(): void {
  }

  onBackground(): void {
  }
}
