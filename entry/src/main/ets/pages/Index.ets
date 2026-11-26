/**
 * HamLink 主入口（v0.6）
 * Navigation + 系统路由表（router_map.json）驱动：
 * 首页为分组式仪表盘（HomePage），21 个功能页按名称推入，各自带系统标题栏与返回键
 */
import { HomePage } from './HomePage';

@Entry
@Component
struct Index {
  pathStack: NavPathStack = new NavPathStack();

  build() {
    Navigation(this.pathStack) {
      HomePage({ stack: this.pathStack })
    }
    .mode(NavigationMode.Stack)
    .hideTitleBar(true)
    .backgroundColor($r('app.color.page_bg'))
  }
}
