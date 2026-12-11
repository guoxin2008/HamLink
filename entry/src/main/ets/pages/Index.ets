/**
 * HamLink 主入口（v0.8 底部标签导航）
 * Navigation 承载路由栈；首页内容改为 5 个底部 Tab：
 * 首页（仪表盘）/ 通联 / 观测 / 记录 / 更多
 * 功能页仍按名称推入各页 NavDestination（router_map.json）
 */
import { HomePage } from './HomePage';
import { CategoryPage } from './CategoryPage';
import { PrivacyGate } from './PrivacyGate';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';

@Entry
@Component
struct Index {
  /** 路由栈：同时以 'index' 提供，供各子页面 @Consume 使用 */
  @Provide('index') index: NavPathStack = new NavPathStack();
  @State ready: boolean = false;
  @State privacyAgreed: boolean = false;
  @State currentTab: number = 0;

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

  /** 底部标签项（图标 + 文字，选中态高亮） */
  @Builder
  tabBarItem(idx: number, icon: string, label: string) {
    Column({ space: 2 }) {
      Text(icon)
        .fontSize(20)
        .opacity(this.currentTab === idx ? 1 : 0.5)
      Text(label)
        .fontSize(10)
        .fontWeight(this.currentTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentTab === idx ? $r('app.color.accent') : $r('app.color.text_secondary'))
    }
    .width('100%')
    .height(56)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Stack() {
      Navigation(this.index) {
        Tabs({ barPosition: BarPosition.End }) {
          TabContent() {
            HomePage()
          }
          .tabBar(this.tabBarItem(0, '🏠', '首页'))

          TabContent() {
            CategoryPage({ category: 'comm' })
          }
          .tabBar(this.tabBarItem(1, '📡', '通联'))

          TabContent() {
            CategoryPage({ category: 'obs' })
          }
          .tabBar(this.tabBarItem(2, '🌍', '观测'))

          TabContent() {
            CategoryPage({ category: 'record' })
          }
          .tabBar(this.tabBarItem(3, '📒', '记录'))

          TabContent() {
            CategoryPage({ category: 'more' })
          }
          .tabBar(this.tabBarItem(4, '🧰', '更多'))
        }
        .width('100%')
        .height('100%')
        .barHeight(60)
        .barMode(BarMode.Fixed)
        .scrollable(false)
        .backgroundColor($r('app.color.page_bg'))
        .barBackgroundColor($r('app.color.page_bg'))
        .onChange((idx: number) => {
          this.currentTab = idx;
        })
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
