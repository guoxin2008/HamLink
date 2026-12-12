/**
 * 北斗定位与网格定位页（v0.4 新增）
 * 调用鸿蒙 geoLocationManager 融合定位（北斗+GPS+Wi-Fi）
 * 显示经纬度、四位/六位网格、精度，可保存为本台 QTH
 * 支持手动输入网格校准
 */
import { LocationService, LocationResult } from '../common/LocationService';
import { gridToLatLng } from '../common/GridLocator';
import { common, abilityAccessCtrl } from '@kit.AbilityKit';
import { I18n } from '../common/I18n';

@Component
export struct LocationPage {
  @State locating: boolean = false;
  @State result: LocationResult | null = null;
  @State error: string = '';
  @State homeGrid: string = '';
  @State homeLat: number = 0;
  @State homeLon: number = 0;
  @State manualGrid: string = '';
  @State permDenied: boolean = false;

  aboutToAppear(): void {
    this.loadHome();
  }

  private async loadHome(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    const ll = await LocationService.getHomeLatLng(ctx);
    this.homeLat = ll.lat;
    this.homeLon = ll.lon;
    this.manualGrid = this.homeGrid;
  }

  private async locate(): Promise<void> {
    this.locating = true;
    this.error = '';
    try {
      // 请求定位权限（鸿蒙运行时动态申请）
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      await new Promise<void>((resolve) => {
        abilityAccessCtrl.createAtManager().requestPermissionsFromUser(
          ctx,
          ['ohos.permission.LOCATION', 'ohos.permission.APPROXIMATELY_LOCATION']
        ).then(() => { resolve(); }).catch(() => { resolve(); });
      });
      this.result = await LocationService.getCurrentLocation();
    } catch (e) {
      const msg = (e as Error).message;
      if (msg.includes('permission') || msg.includes('Permission') || msg.includes('授权')) {
        this.permDenied = true;
        this.error = '需要位置权限：设置 → 应用 → 业余无线电工具箱 → 位置信息 → 允许';
      } else {
        this.error = '定位失败: ' + msg;
      }
    }
    this.locating = false;
  }

  /** 保存当前定位结果为本台 QTH */
  private async saveAsHome(): Promise<void> {
    if (this.result === null) return;
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await LocationService.saveHomeGrid(ctx, this.result.grid6);
    await LocationService.saveHomeLatLng(ctx, this.result.lat, this.result.lon);
    this.homeGrid = this.result.grid6;
    this.homeLat = this.result.lat;
    this.homeLon = this.result.lon;
    this.manualGrid = this.result.grid6;
    this.getUIContext().getPromptAction().showToast({ message: `已保存本台网格: ${this.result.grid6}` });
  }

  /** 手动输入网格 → 保存 */
  private async saveManualGrid(): Promise<void> {
    const g = this.manualGrid.trim().toUpperCase();
    if (g.length < 4) {
      this.getUIContext().getPromptAction().showToast({ message: '网格至少 4 位（如 OM89）' });
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const ll = gridToLatLng(g);
    await LocationService.saveHomeGrid(ctx, g);
    await LocationService.saveHomeLatLng(ctx, ll.lat, ll.lon);
    this.homeGrid = g;
    this.homeLat = ll.lat;
    this.homeLon = ll.lon;
    this.getUIContext().getPromptAction().showToast({ message: `已保存本台网格: ${g}` });
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // ===== 定位按钮 =====
        Button(this.locating ? '定位中…' : '📍 开始定位')
          .width('100%')
          .height(48)
          .backgroundColor($r('app.color.accent'))
          .enabled(!this.locating)
          .onClick(() => { this.locate(); })

        if (this.error !== '') {
          Text(this.error).fontSize(13).fontColor($r('app.color.danger'))
        }

        // ===== 定位结果 =====
        if (this.result !== null) {
          Column({ space: 8 }) {
            Text('当前位置').fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
            Row({ space: 16 }) {
              Column() {
                Text(this.result.grid4).fontSize(28).fontWeight(FontWeight.Bold).fontColor($r('app.color.warning'))
                Text('四位网格').fontSize(11).fontColor($r('app.color.text_secondary'))
              }
              Column() {
                Text(this.result.grid6).fontSize(20).fontWeight(FontWeight.Bold).fontColor($r('app.color.purple'))
                Text('六位网格').fontSize(11).fontColor($r('app.color.text_secondary'))
              }
            }
            .width('100%')
            .justifyContent(FlexAlign.Center)

            Row({ space: 16 }) {
              Text(`经度: ${this.result.lon.toFixed(4)}°`).fontSize(12).fontColor($r('app.color.text_secondary'))
              Text(`纬度: ${this.result.lat.toFixed(4)}°`).fontSize(12).fontColor($r('app.color.text_secondary'))
            }
            Text(`定位精度: ±${this.result.accuracy.toFixed(0)} m`).fontSize(12).fontColor($r('app.color.text_secondary'))

            Button('保存为本台 QTH')
              .width('100%')
              .backgroundColor($r('app.color.success'))
              .onClick(() => { this.saveAsHome(); })
          }
          .width('100%')
          .padding(16)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(12)
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 本台 QTH =====
        Column({ space: 8 }) {
          Text('🏠 本台 QTH').fontSize(15).fontWeight(FontWeight.Bold)
          if (this.homeGrid !== '') {
            Text(`网格: ${this.homeGrid}`).fontSize(16).fontColor($r('app.color.success'))
            Text(`经纬度: ${this.homeLat.toFixed(4)}°, ${this.homeLon.toFixed(4)}°`)
              .fontSize(12).fontColor($r('app.color.text_secondary'))
          } else {
            Text('未设置。定位后保存，或手动输入网格。').fontSize(12).fontColor($r('app.color.text_secondary'))
          }

          Divider().color($r('app.color.border')).margin({ top: 4, bottom: 4 })

          Text('手动输入网格').fontSize(13).fontColor($r('app.color.text_primary'))
          Row({ space: 8 }) {
            TextInput({ text: this.manualGrid, placeholder: '如 OM89wx' })
              .onChange((v: string) => { this.manualGrid = v.toUpperCase(); })
              .layoutWeight(1)
            Button('保存')
              .onClick(() => { this.saveManualGrid(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(16)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)

        // ===== 说明 =====
        Column({ space: 4 }) {
          Text('💡 说明').fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_secondary'))
          Text('• 四位网格（如 OM89）用于 VUCC 奖状，精度约 100km')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• 六位网格（如 OM89wx）用于精确定位，精度约 5km')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• 本台网格用于计算通联距离和方位角')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
          Text('• 定位使用北斗+GPS+Wi-Fi 融合定位，室内精度较低')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(14)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(12)
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function LocationBuilder() {
  NavDestination() {
    LocationPage()
  }
  .title(I18n.t('title.location'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
