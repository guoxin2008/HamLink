/**
 * 设置页（v0.4.2 新增）
 * 统一管理本台信息、数据备份/恢复、语言切换、关于
 * v1.0.2：文本接入 I18n，语言切换即时生效（@StorageProp('app_lang') 驱动刷新）
 */
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { fileIo as fs } from '@kit.CoreFileKit';
import { LocationService } from '../common/LocationService';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng } from '../common/GridLocator';
import { DbService } from '../common/DbService';
import { QsoAnalyzer } from '../common/QsoAnalyzer';
import { I18n, Lang } from '../common/I18n';
import { ExperimentFlags } from '../common/ExperimentFlags';

@Component
export struct SettingsPage {
  @State homeCallsign: string = '';
  @State homeGrid: string = '';
  @State dxccInfo: string = '';
  @State qsoCount: number = 0;
  @State showAbout: boolean = false;
  /** 跟随 AppStorage('app_lang')，语言切换时触发本页重新渲染 */
  @StorageProp('app_lang') appLang: string = 'zh';
  /** 实验功能开关：CAT 控制 */
  @StorageLink('exp_cat_enabled') expCat: boolean = false;

  aboutToAppear(): void {
    this.loadSettings();
  }

  private async loadSettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.homeCallsign = await LocationService.getHomeCallsign(ctx);
    this.homeGrid = await LocationService.getHomeGrid(ctx);
    this.updateDxccPreview();
  }

  private updateDxccPreview(): void {
    const cs = this.homeCallsign.trim().toUpperCase();
    if (cs.length >= 2) {
      const ent = lookupDxcc(cs);
      if (ent !== null) {
        this.dxccInfo = `${ent.flag} ${ent.name} · CQ${ent.cqZone} · ITU${ent.ituZone} · ${ent.continent}`;
        return;
      }
    }
    this.dxccInfo = '';
  }

  private async saveSettings(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const grid = this.homeGrid.trim().toUpperCase();
    const cs = this.homeCallsign.trim().toUpperCase();

    await LocationService.saveHomeCallsign(ctx, cs);
    await LocationService.saveHomeGrid(ctx, grid);

    if (grid.length >= 4) {
      const ll = gridToLatLng(grid);
      await LocationService.saveHomeLatLng(ctx, ll.lat, ll.lon);
    }

    this.updateDxccPreview();
    this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.saved') });
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // ===== 本台信息 =====
        Column({ space: 10 }) {
          Text(I18n.t('set.station'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          TextInput({ text: this.homeCallsign, placeholder: I18n.t('set.callsign_ph') })
            .onChange((v: string) => {
              this.homeCallsign = v;
              this.updateDxccPreview();
            })
            .width('100%')

          if (this.dxccInfo !== '') {
            Text(this.dxccInfo).fontSize(12).fontColor($r('app.color.success')).width('100%')
          }

          TextInput({ text: this.homeGrid, placeholder: I18n.t('set.grid_ph') })
            .onChange((v: string) => { this.homeGrid = v; })
            .width('100%')

          Row({ space: 8 }) {
            Text(I18n.t('set.locate_hint'))
              .fontSize(11).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Button(I18n.t('common.save'))
              .height(32)
              .backgroundColor($r('app.color.accent'))
              .onClick(() => { this.saveSettings(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 数据管理 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.data'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 8 }) {
            Text(I18n.t('set.backup_row'))
              .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Button(I18n.t('set.export_adif'))
              .height(32).fontSize(11)
              .onClick(() => { this.exportBackup(); })
          }
          .width('100%')

          Text(I18n.t('set.backup_hint'))
            .fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 语言设置 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.lang_title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 12 }) {
            Button('中文')
              .height(32).fontSize(12)
              .backgroundColor(I18n.isZh() ? $r('app.color.accent') : $r('app.color.fill_bg'))
              .onClick(() => { this.switchLang(true); })
            Button('English')
              .height(32).fontSize(12)
              .backgroundColor(!I18n.isZh() ? $r('app.color.accent') : $r('app.color.fill_bg'))
              .onClick(() => { this.switchLang(false); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 实验功能 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.exp_title'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 10 }) {
            Column({ space: 2 }) {
              Text(I18n.t('set.exp_cat'))
                .fontSize(13).fontColor($r('app.color.text_primary'))
              Text(I18n.t('set.exp_cat_hint'))
                .fontSize(11).fontColor($r('app.color.text_secondary'))
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            Toggle({ type: ToggleType.Switch, isOn: this.expCat })
              .onChange((on: boolean) => { this.toggleExpCat(on); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 同步状态 =====
        Column({ space: 8 }) {
          Text(I18n.t('set.sync_status'))
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text(I18n.t('set.sync_hint1'))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Text(I18n.t('set.sync_hint2'))
            .fontSize(12).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 关于 =====
        Column({ space: 8 }) {
          Row() {
            Text(I18n.t('settings.about'))
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
            Button(this.showAbout ? I18n.t('set.collapse') : I18n.t('set.expand'))
              .height(28).fontSize(11)
              .onClick(() => { this.showAbout = !this.showAbout; })
          }
          .width('100%')

          if (this.showAbout) {
            Column({ space: 4 }) {
              Text(I18n.t('home.app_name') + ' v1.0.0')
                .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              Text(I18n.t('set.tagline')).fontSize(12).fontColor($r('app.color.text_secondary'))
              Text('').fontSize(10)
              Text(I18n.t('set.features'))
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text('').fontSize(10)
              Text(I18n.t('set.about_engine'))
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text(I18n.t('set.about_lotw'))
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text(I18n.t('set.about_sources'))
                .fontSize(11).fontColor($r('app.color.text_secondary'))
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }

  private async toggleExpCat(on: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await ExperimentFlags.setCatEnabled(ctx, on);
    this.getUIContext().getPromptAction().showToast({
      message: I18n.t(on ? 'set.exp_cat_on' : 'set.exp_cat_off')
    });
  }

  private async switchLang(toZh: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const lang: Lang = toZh ? 'zh' : 'en';
    await I18n.setLang(ctx, lang);
    this.getUIContext().getPromptAction().showToast({
      message: toZh ? I18n.t('set.switched_zh') : I18n.t('set.switched_en')
    });
  }

  private async exportBackup(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const all = await DbService.loadAllQsos(ctx);
      const text = QsoAnalyzer.buildAdifEnhanced(all);
      const path = ctx.filesDir + '/hamlink_backup.adi';
      const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
      fs.closeSync(file);
      this.getUIContext().getPromptAction().showToast({
        message: I18n.t('set.backup_done_prefix') + all.length.toString()
          + I18n.t('set.backup_done_suffix') + path
      });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: I18n.t('set.backup_fail') + (e as Error).message });
    }
  }
}


@Builder
export function SettingsBuilder() {
  NavDestination() {
    SettingsPage()
  }
  .title(I18n.t('title.settings'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
