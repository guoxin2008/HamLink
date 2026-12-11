/**
 * HamLink 主入口（v0.6）
 * Navigation + 系统路由表（router_map.json）驱动：
 * 首页为分组式仪表盘（HomePage），21 个功能页按名称推入，各自带系统标题栏与返回键
 * v1.0.0 上架版：新包名 com.bh3hmp.hamlink + 首启动隐私政策弹窗（应用市场上架合规）
 */
import { HomePage } from './HomePage';
import { PrivacyGate } from './PrivacyGate';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

@Entry
@Component
struct Index {
  /** 路由栈：同时以 'index' 提供，供 SSTV 等既有子页面 @Consume 使用 */
  @Provide('index') index: NavPathStack = new NavPathStack();
  @State ready: boolean = false;
  @State privacyAgreed: boolean = false;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((store: preferences.Preferences) => {
      this.privacyAgreed = store.getSync('privacy_agreed', '0') === '1';
      this.ready = true;
    }).catch(() => {
      this.privacyAgreed = false;
      this.ready = true;
    });
  }

  private agree(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((store: preferences.Preferences) => {
      store.putSync('privacy_agreed', '1');
      store.flush();
      this.privacyAgreed = true;
    });
  }

  private decline(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    ctx.terminateSelf();
  }

  build() {
    Stack() {
      Navigation(this.index) {
        HomePage()
      }
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .backgroundColor($r('app.color.page_bg'))

      if (this.ready && !this.privacyAgreed) {
        PrivacyGate({
          onAgree: (): void => { this.agree(); },
          onDecline: (): void => { this.decline(); }
        })
      }
    }
  }
}
