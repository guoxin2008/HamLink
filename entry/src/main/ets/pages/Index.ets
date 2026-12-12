/**
 * HamLink 主入口（v0.8 底部标签导航 · 自适应版）
 * Navigation 承载路由栈；首页内容为 5 个底部 Tab：
 * 首页（仪表盘）/ 通联 / 观测 / 记录 / 更多
 * 标签栏自定义绘制：手机全宽均分，平板/折叠屏/2in1 限宽 720vp 居中，避免超宽屏上标签过度分散
 */
import { HomePage } from './HomePage';
import { CategoryPage } from './CategoryPage';
import { PrivacyGate } from './PrivacyGate';
import { SidePanel } from '../components/SidePanel';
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
  /** 窗口尺寸（用于横屏双栏判定） */
  @State winW: number = 0;
  @State winH: number = 0;
  private tabsCtl: TabsController = new TabsController();

  /** 宽屏横向：左功能 + 右地图/QSO 双栏 */
  private dualPane(): boolean {
    return this.winW >= 840 && this.winW > this.winH;
  }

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

  private switchTab(idx: number): void {
    if (idx === this.currentTab) {
      return;
    }
    this.currentTab = idx;
    this.tabsCtl.changeIndex(idx);
  }

  /** 底部标签项（等宽均分，选中态高亮） */
  @Builder
  tabBarItem(idx: number, icon: string, label: string) {
    Column({ space: 2 }) {
      Text(icon)
        .fontSize(20)
        .opacity(this.currentTab === idx ? 1 : 0.5)
      Text(label)
        .fontSize(10)
        .maxLines(1)
        .fontWeight(this.currentTab === idx ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentTab === idx ? $r('app.color.accent') : $r('app.color.text_secondary'))
    }
    .layoutWeight(1)
    .height(56)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      this.switchTab(idx);
    })
  }

  build() {
    Stack() {
      Row() {
        Navigation(this.index) {
        Column() {
          Tabs({ barPosition: BarPosition.End, controller: this.tabsCtl }) {
            TabContent() {
              HomePage()
            }

            TabContent() {
              CategoryPage({ category: 'comm' })
            }

            TabContent() {
              CategoryPage({ category: 'obs' })
            }

            TabContent() {
              CategoryPage({ category: 'record' })
            }

            TabContent() {
              CategoryPage({ category: 'more' })
            }
          }
          .width('100%')
          .layoutWeight(1)
          .barHeight(0)
          .scrollable(false)
          .onChange((idx: number) => {
            this.currentTab = idx;
          })

          // ===== 自适应底部标签栏（手机全宽均分，宽屏限宽居中） =====
          Column() {
            Row() {
              this.tabBarItem(0, '🏠', '首页')
              this.tabBarItem(1, '📡', '通联')
              this.tabBarItem(2, '🌍', '观测')
              this.tabBarItem(3, '📒', '记录')
              this.tabBarItem(4, '🧰', '更多')
            }
            .width('100%')
            .constraintSize({ maxWidth: 720 })
            .height(56)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .backgroundColor($r('app.color.page_bg'))
          .border({ width: { top: 1 }, color: $r('app.color.border') })
        }
        .width('100%')
        .height('100%')
      }
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .backgroundColor($r('app.color.page_bg'))
        .layoutWeight(1)
        .height('100%')

        // ===== 横屏/宽屏右侧固定栏：地图 + QSO 记录 =====
        if (this.dualPane()) {
          SidePanel()
            .width(this.winW >= 1400 ? 400 : 340)
            .height('100%')
        }
      }
      .width('100%')
      .height('100%')

      if (this.ready && !this.privacyAgreed) {
        PrivacyGate({
          onAgree: (): void => { this.agree(); },
          onDecline: (): void => { this.decline(); }
        })
      }
    }
    .onAreaChange((_oldArea: Area, newArea: Area) => {
      const w = newArea.width;
      const h = newArea.height;
      if (typeof w === 'number' && typeof h === 'number' && w > 0 && h > 0) {
        this.winW = w;
        this.winH = h;
      }
    })
  }
}
