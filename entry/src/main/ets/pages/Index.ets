/**
 * HamLink 主入口（底部标签导航 · 自适应版）
 * Navigation 承载路由栈；首页内容为 5 个底部 Tab：
 * 首页（仪表盘）/ 通联 / 观测 / 记录 / 更多
 * 标签栏自定义绘制：手机全宽均分，平板/折叠屏/2in1 限宽 720vp 居中
 */
import { HomePage } from './HomePage';
import { CategoryPage } from './CategoryPage';
import { PrivacyGate } from './PrivacyGate';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { DbService } from '../common/DbService';
import { SyncService } from '../common/SyncService';
import { QsoAnalyzer } from '../common/QsoAnalyzer';

@Entry
@Component
struct Index {
  /** 路由栈：同时以 'index' 提供，供各子页面 @Consume 使用 */
  @Provide('index') index: NavPathStack = new NavPathStack();
  @State ready: boolean = false;
  @State privacyAgreed: boolean = false;
  @State currentTab: number = 0;
  private tabsCtl: TabsController = new TabsController();

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((store: preferences.Preferences) => {
      this.privacyAgreed = store.getSync('privacy_agreed', '0') === '1';
      AppStorage.setOrCreate('qso_dirty', store.getSync('qso_dirty', '0') === '1');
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

  /** 返回键：本地日志有变更时询问是否上传云端 */
  onBackPress(): boolean {
    if (!this.ready || !this.privacyAgreed) {
      return false;
    }
    // 子页面路由优先由 Navigation 处理
    if (this.index.size() > 0) {
      return false;
    }
    const dirty = AppStorage.get<boolean>('qso_dirty') === true;
    if (!dirty) {
      return false;
    }
    this.promptUploadOnExit();
    return true;
  }

  private promptUploadOnExit(): void {
    this.getUIContext().showAlertDialog({
      title: '同步到云端？',
      message: '本地通联记录有变化，退出前是否上传到云端？',
      primaryButton: {
        value: '暂不上传',
        action: (): void => {
          this.exitApp();
        }
      },
      secondaryButton: {
        value: '上传并退出',
        fontColor: $r('app.color.accent'),
        action: (): void => {
          this.uploadAndExit();
        }
      }
    });
  }

  private exitApp(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    ctx.terminateSelf();
  }

  private async uploadAndExit(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.getUIContext().getPromptAction().showToast({ message: '正在上传云端…' });
      const all = await DbService.loadAllQsos(ctx);
      if (all.length > 0) {
        const adif = QsoAnalyzer.buildAdifEnhanced(all);
        const cfg = await SyncService.loadConfig(ctx);
        const results = await SyncService.syncAll(cfg, adif);
        let ok = false;
        for (const r of results) {
          if (r.success) {
            ok = true;
            break;
          }
        }
        if (ok) {
          await DbService.clearPendingSync(ctx);
        }
      }
    } catch (_e) {
      // 上传失败仍允许退出
    }
    ctx.terminateSelf();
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
          .animationDuration(250)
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

      if (this.ready && !this.privacyAgreed) {
        PrivacyGate({
          onAgree: (): void => { this.agree(); },
          onDecline: (): void => { this.decline(); }
        })
      }
    }
  }
}
