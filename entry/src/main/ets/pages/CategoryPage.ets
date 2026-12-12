/**
 * 分类标签页：按底部 Tab 展示对应功能分组磁贴
 * 首页/通联/观测/记录/更多 共用，分组数据来自 common/FeatureCatalog
 */
import { FeatureGroup, FeatureItem, buildCategoryGroups } from '../common/FeatureCatalog';
import { I18n } from '../common/I18n';

@Component
export struct CategoryPage {
  @Consume('index') stack: NavPathStack;
  /** 分类键：comm / obs / record / more */
  @Prop category: string = 'comm';
  @State groups: FeatureGroup[] = [];
  @StorageProp('app_lang') @Watch('onLangChanged') appLang: string = 'zh';

  aboutToAppear(): void {
    this.groups = buildCategoryGroups(this.category);
  }

  private onLangChanged(): void {
    this.groups = buildCategoryGroups(this.category);
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        ForEach(this.groups, (g: FeatureGroup) => {
          Column({ space: 10 }) {
            Row({ space: 6 }) {
              Text(g.icon)
                .fontSize(16)
              Text(g.title)
                .fontSize(17)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.text_primary'))
            }
            .width('100%')

            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween }) {
              ForEach(g.items, (it: FeatureItem) => {
                Column({ space: 6 }) {
                  Text(it.icon)
                    .fontSize(30)
                  Text(it.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.text_primary'))
                  Text(it.desc)
                    .fontSize(10)
                    .fontColor($r('app.color.text_tertiary'))
                }
                .width('48.5%')
                .padding({ top: 16, bottom: 14, left: 8, right: 8 })
                .borderRadius(14)
                .backgroundColor($r('app.color.card_bg'))
                .border({ width: 1, color: $r('app.color.border') })
                .alignItems(HorizontalAlign.Center)
                .margin({ bottom: 10 })
                .onClick(() => {
                  this.stack.pushPathByName(it.route, null);
                })
              }, (it: FeatureItem) => it.route + '_' + it.name)
            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ maxWidth: 860 })
          .alignSelf(ItemAlign.Center)
        }, (g: FeatureGroup) => g.title + this.appLang)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 12, bottom: 32 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.TopStart)
  }
}
