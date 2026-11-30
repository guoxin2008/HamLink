/**
 * 设置页（v0.4.2 新增）
 * 统一管理本台信息、数据备份/恢复、关于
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

@Component
export struct SettingsPage {
  @State homeCallsign: string = '';
  @State homeGrid: string = '';
  @State dxccInfo: string = '';
  @State qsoCount: number = 0;
  @State showAbout: boolean = false;
  @State langZh: boolean = true;

  aboutToAppear(): void {
    this.loadSettings();
    this.langZh = I18n.isZh();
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
    this.getUIContext().getPromptAction().showToast({ message: '设置已保存' });
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        // ===== 本台信息 =====
        Column({ space: 10 }) {
          Text('本台信息')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          TextInput({ text: this.homeCallsign, placeholder: '本台呼号（如 BG1ABC）' })
            .onChange((v: string) => {
              this.homeCallsign = v;
              this.updateDxccPreview();
            })
            .width('100%')

          if (this.dxccInfo !== '') {
            Text(this.dxccInfo).fontSize(12).fontColor($r('app.color.success')).width('100%')
          }

          TextInput({ text: this.homeGrid, placeholder: '本台网格（如 OM89wx）' })
            .onChange((v: string) => { this.homeGrid = v; })
            .width('100%')

          Row({ space: 8 }) {
            Text('可在「定位」页用北斗自动获取网格')
              .fontSize(11).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Button('保存')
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
          Text('数据管理')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 8 }) {
            Text('通联记录备份')
              .fontSize(13).fontColor($r('app.color.text_primary')).layoutWeight(1)
            Button('导出 ADIF')
              .height(32).fontSize(11)
              .onClick(() => { this.exportBackup(); })
          }
          .width('100%')

          Text('导出的 ADIF 文件可用于在其他日志软件中导入恢复，或上传到云端同步平台')
            .fontSize(11).fontColor($r('app.color.text_secondary'))
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor($r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        // ===== 语言设置 =====
        Column({ space: 8 }) {
          Text('语言 / Language')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))

          Row({ space: 12 }) {
            Button('中文')
              .height(32).fontSize(12)
              .backgroundColor(this.langZh ? $r('app.color.accent') : $r('app.color.fill_bg'))
              .onClick(() => { this.switchLang(true); })
            Button('English')
              .height(32).fontSize(12)
              .backgroundColor(!this.langZh ? $r('app.color.accent') : $r('app.color.fill_bg'))
              .onClick(() => { this.switchLang(false); })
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
          Text('同步状态')
            .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Text('在「同步」页配置 LoTW / QRZ / ClubLog / Wavelog 凭据')
            .fontSize(12).fontColor($r('app.color.text_secondary'))
          Text('配置后可一键同步全部 QSO 到四个平台')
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
            Text('关于')
              .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              .layoutWeight(1)
            Button(this.showAbout ? '收起' : '展开')
              .height(28).fontSize(11)
              .onClick(() => { this.showAbout = !this.showAbout; })
          }
          .width('100%')

          if (this.showAbout) {
            Column({ space: 4 }) {
              Text('业余无线电工具箱 v1.0.0').fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
              Text('鸿蒙原生业余无线电通联管理平台').fontSize(12).fontColor($r('app.color.text_secondary'))
              Text('').fontSize(10)
              Text('功能：电码训练 | FT8 编解码 | 呼号查询 | 传播预测 | 通联日志 | 统计分析 | 地图通联 | 北斗定位 | 四路云同步 | CAT 控制 | DX Cluster | 卫星预报 | ADIF 导入导出 | 多语言')
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text('').fontSize(10)
              Text('FT8 编解码引擎：ft8_lib (MIT)')
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text('LoTW 签名：OpenSSL RSA SHA-1')
                .fontSize(11).fontColor($r('app.color.text_secondary'))
              Text('数据源：HamQTH / hamqsl / QRZ / ClubLog / Wavelog / ARRL LoTW')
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
  }

  private async switchLang(toZh: boolean): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const lang: Lang = toZh ? 'zh' : 'en';
    await I18n.setLang(ctx, lang);
    this.langZh = toZh;
    this.getUIContext().getPromptAction().showToast({ message: toZh ? '已切换为中文' : 'Switched to English' });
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
      this.getUIContext().getPromptAction().showToast({ message: `已备份 ${all.length} 条到 ${path}` });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '备份失败: ' + (e as Error).message });
    }
  }
}


@Builder
export function SettingsBuilder() {
  NavDestination() {
    SettingsPage()
  }
  .title('设置')
}
