/**
 * 通联日志（v0.4.2 全面优化版）
 * 使用 DbService 统一数据库服务
 * 新增：搜索筛选、编辑已有 QSO、录入后自动刷新统计
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { picker } from '@kit.CoreFileKit';
import { lookupDxcc } from '../common/DxccDatabase';
import { freqToBand, gridToLatLng, distanceKm, bearingDeg, bearingText } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';
import { QsoAnalyzer, QsoFull } from '../common/QsoAnalyzer';
import { DbService, QsoInput } from '../common/DbService';
import { AdifImporter } from '../common/AdifImporter';
import { ContestService, ContestQso } from '../common/ContestService';
import { I18n } from '../common/I18n';

const MODES: string[] = ['SSB', 'CW', 'FM', 'FT8', 'AM', 'DIGI', 'PSK', 'RTTY'];

@Component
export struct LogPage {
  // 录入区
  @State call: string = '';
  @State freq: string = '14.074';
  @State modeIndex: number = 3;
  @State rstSent: string = '59';
  @State rstRecv: string = '59';
  @State grid: string = '';
  @State name: string = '';
  @State qth: string = '';
  @State comment: string = '';
  @State dxccPreview: string = '';
  @State distPreview: string = '';

  // 数据
  @State allQsos: QsoFull[] = [];
  @State list: QsoFull[] = [];
  @State totalQso: number = 0;
  @State dbMsg: string = '';
  @State homeGrid: string = '';

  // 搜索筛选
  @State searchText: string = '';
  @State filterBand: string = '';
  @State filterMode: string = '';
  /** 竞赛筛选：''=全部；否则为 contest_type */
  @State filterContest: string = '';
  @State contestTypes: string[] = [];
  @State contestQsos: ContestQso[] = [];

  // 编辑模式
  @State editingId: number = 0;
  @State isEditing: boolean = false;
  @State editPanelOpen: boolean = false;

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  aboutToAppear(): void {
    this.init();
  }

  private async init(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.homeGrid = await LocationService.getHomeGrid(ctx);
      this.contestTypes = await ContestService.listContestTypes(ctx);
      await this.reload();
    } catch (e) {
      this.dbMsg = '初始化失败: ' + (e as Error).message;
    }
  }

  /** 应用竞赛筛选（读取竞赛 QSO 表） */
  private async applyContestFilter(type: string): Promise<void> {
    this.filterContest = type;
    if (type === '') {
      this.contestQsos = [];
      return;
    }
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.contestQsos = await ContestService.loadQsos(ctx, type);
    } catch (_e) {
      this.contestQsos = [];
    }
  }

  private async reload(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      this.allQsos = await DbService.loadAllQsos(ctx);
      this.totalQso = this.allQsos.length;
      this.applyFilter();
    } catch (e) {
      this.dbMsg = '数据加载失败: ' + (e as Error).message;
    }
  }

  /** 应用搜索和筛选 */
  private applyFilter(): void {
    let filtered = this.allQsos;
    const q = this.searchText.trim().toUpperCase();
    if (q !== '') {
      filtered = filtered.filter((r: QsoFull) =>
        r.callsign.includes(q) || r.grid.includes(q) || r.country.includes(q)
      );
    }
    if (this.filterBand !== '') {
      filtered = filtered.filter((r: QsoFull) => r.band === this.filterBand);
    }
    if (this.filterMode !== '') {
      filtered = filtered.filter((r: QsoFull) => r.mode === this.filterMode);
    }
    this.list = filtered.slice(0, 50);
  }

  private onSearchInput(v: string): void {
    this.searchText = v;
    this.applyFilter();
  }

  private onCallInput(v: string): void {
    this.call = v;
    const cs = v.trim().toUpperCase();
    if (cs.length < 2) {
      this.dxccPreview = '';
      this.distPreview = '';
      return;
    }
    const ent = lookupDxcc(cs);
    if (ent !== null) {
      this.dxccPreview = `${ent.flag} ${ent.name} · CQ${ent.cqZone} · ITU${ent.ituZone} · ${ent.continent}`;
      if (this.grid !== '' && this.grid.length >= 4 && this.homeGrid !== '') {
        const home = gridToLatLng(this.homeGrid);
        const target = gridToLatLng(this.grid);
        const dist = distanceKm(home, target);
        const brng = bearingDeg(home, target);
        this.distPreview = `距离 ${dist} km · 方位 ${brng}° ${bearingText(brng)}`;
      }
    } else {
      this.dxccPreview = '';
    }
  }

  private onGridInput(v: string): void {
    this.grid = v.trim().toUpperCase();
    this.onCallInput(this.call);
  }

  private async save(): Promise<void> {
    const cs = this.call.trim().toUpperCase();
    if (cs === '') {
      this.getUIContext().getPromptAction().showToast({ message: '请输入呼号' });
      return;
    }
    const f = parseFloat(this.freq);
    const d = new Date();
    const qsoDate = `${d.getFullYear()}${this.pad2(d.getMonth() + 1)}${this.pad2(d.getDate())}`;
    const timeOn = `${this.pad2(d.getHours())}${this.pad2(d.getMinutes())}${this.pad2(d.getSeconds())}`;
    const ent = lookupDxcc(cs);

    let lat = 0;
    let lon = 0;
    if (this.grid !== '' && this.grid.length >= 4) {
      const ll = gridToLatLng(this.grid);
      lat = ll.lat;
      lon = ll.lon;
    }

    const input: QsoInput = {
      callsign: cs,
      freq: isNaN(f) ? 0 : f,
      mode: MODES[this.modeIndex],
      qsoDate: qsoDate,
      timeOn: timeOn,
      rstSent: this.rstSent,
      rstRecv: this.rstRecv,
      grid: this.grid,
      country: ent !== null ? ent.name : '',
      dxcc: ent !== null ? ent.name : '',
      cqZone: ent !== null ? ent.cqZone : 0,
      ituZone: ent !== null ? ent.ituZone : 0,
      name: this.name,
      qth: this.qth,
      comment: this.comment,
      lat: lat,
      lon: lon
    };

    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (this.isEditing && this.editingId > 0) {
        await DbService.updateQso(ctx, this.editingId, input);
        this.getUIContext().getPromptAction().showToast({ message: `已更新: ${cs}` });
      } else {
        await DbService.insertQso(ctx, input);
        this.getUIContext().getPromptAction().showToast({ message: `已保存 QSO: ${cs}` });
      }
      this.cancelEdit();
      await this.reload();
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '保存失败: ' + (e as Error).message });
    }
  }

  /** 进入编辑模式 */
  private editQso(rec: QsoFull): void {
    this.isEditing = true;
    this.editingId = rec.id;
    this.call = rec.callsign;
    this.freq = rec.freq > 0 ? rec.freq.toString() : '14.074';
    this.modeIndex = Math.max(0, MODES.indexOf(rec.mode));
    this.rstSent = rec.rstSent || '59';
    this.rstRecv = rec.rstRecv || '59';
    this.grid = rec.grid;
    this.name = rec.name;
    this.qth = rec.qth;
    this.comment = rec.comment;
    this.onCallInput(this.call);
    this.editPanelOpen = true;
  }

  private cancelEdit(): void {
    this.isEditing = false;
    this.editingId = 0;
    this.call = '';
    this.grid = '';
    this.name = '';
    this.qth = '';
    this.comment = '';
    this.dxccPreview = '';
    this.distPreview = '';
    this.editPanelOpen = false;
  }

  private async deleteQso(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DbService.deleteQso(ctx, id);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: '已删除' });
  }

  private async exportAdif(): Promise<void> {
    await this.reload();
    const text = QsoAnalyzer.buildAdifEnhanced(this.allQsos);
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const path = ctx.filesDir + '/hamlink_log.adi';
    const file = fs.openSync(path, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
    fs.writeSync(file.fd, text);
    fs.closeSync(file);
    this.getUIContext().getPromptAction().showToast({ message: '已导出 ' + this.allQsos.length + ' 条: ' + path });
  }

  /** 导入 ADIF 文件 */
  private async importAdif(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      const docOpt: picker.DocumentSelectOptions = new picker.DocumentSelectOptions();
      docOpt.maxSelectNumber = 1;
      docOpt.fileSuffixFilters = ['.adi', '.adif'];
      const docPicker: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const uris: Array<string> = await docPicker.select(docOpt);
      if (uris.length === 0) return;
      const uri: string = uris[0];
      // 复制到临时目录
      const tmpPath = ctx.cacheDir + '/import_temp.adi';
      const src = fs.openSync(uri, fs.OpenMode.READ_ONLY);
      const dst = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      let buf = new ArrayBuffer(4096);
      let len = 0;
      while ((len = fs.readSync(src.fd, buf)) > 0) {
        fs.writeSync(dst.fd, buf, { length: len });
      }
      fs.closeSync(src);
      fs.closeSync(dst);
      // 导入
      this.getUIContext().getPromptAction().showToast({ message: '正在导入...' });
      const result = await AdifImporter.importFromFile(ctx, tmpPath);
      await this.reload();
      let msg = '共 ' + result.total + ' 条，导入 ' + result.imported + ' 条';
      if (result.skipped > 0) {
        msg += '，跳过重复 ' + result.skipped + ' 条';
      }
      this.getUIContext().getPromptAction().showToast({ message: msg });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '导入失败: ' + (e as Error).message });
    }
  }

  /** 清除筛选 */
  private clearFilter(): void {
    this.searchText = '';
    this.filterBand = '';
    this.filterMode = '';
    this.filterContest = '';
    this.contestQsos = [];
    this.applyFilter();
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        // ===== 录入/编辑区域 =====
        Column({ space: 8 }) {
          if (this.isEditing) {
            Row() {
              Text('✏ 编辑 QSO')
                .fontSize(13).fontColor($r('app.color.warning')).layoutWeight(1)
              Button('取消编辑')
                .height(24).fontSize(11)
                .onClick(() => { this.cancelEdit(); })
            }
            .width('100%')
          }

          Row({ space: 10 }) {
            TextInput({ text: this.call, placeholder: '呼号' })
              .onChange((v: string) => { this.onCallInput(v); })
              .layoutWeight(1)
            TextInput({ text: this.freq, placeholder: '频率 MHz' })
              .type(InputType.NUMBER_DECIMAL)
              .onChange((v: string) => { this.freq = v; })
              .width('30%')
          }
          .width('100%')

          if (this.dxccPreview !== '') {
            Text(this.dxccPreview).fontSize(12).fontColor($r('app.color.success')).width('100%')
          }

          Row({ space: 10 }) {
            TextInput({ text: this.grid, placeholder: '网格 (如 OM89wx)' })
              .onChange((v: string) => { this.onGridInput(v); })
              .layoutWeight(1)
            Select(MODES.map((m: string): SelectOption => { return { value: m }; }))
              .selected(this.modeIndex)
              .value(MODES[this.modeIndex])
              .onSelect((idx: number) => { this.modeIndex = idx; })
              .width('30%')
          }
          .width('100%')

          if (this.distPreview !== '') {
            Text(this.distPreview).fontSize(12).fontColor($r('app.color.warning')).width('100%')
          }

          Row({ space: 10 }) {
            TextInput({ text: this.rstSent, placeholder: 'RST发' })
              .onChange((v: string) => { this.rstSent = v; })
              .layoutWeight(1)
            TextInput({ text: this.rstRecv, placeholder: 'RST收' })
              .onChange((v: string) => { this.rstRecv = v; })
              .layoutWeight(1)
          }
          .width('100%')

          TextInput({ text: this.name, placeholder: '姓名（可选）' })
            .onChange((v: string) => { this.name = v; })
            .width('100%')
          TextInput({ text: this.qth, placeholder: 'QTH 地名（可选）' })
            .onChange((v: string) => { this.qth = v; })
            .width('100%')
          TextInput({ text: this.comment, placeholder: '备注（可选）' })
            .onChange((v: string) => { this.comment = v; })
            .width('100%')

          Row({ space: 10 }) {
            Button(this.isEditing ? '更新' : '保存 QSO')
              .layoutWeight(1)
              .backgroundColor(this.isEditing ? $r('app.color.warning') : $r('app.color.accent'))
              .onClick(() => { this.save(); })
            Button('导入')
              .layoutWeight(1)
              .backgroundColor($r('app.color.success_strong'))
              .onClick(() => { this.importAdif(); })
            Button('导出')
              .layoutWeight(1)
              .onClick(() => { this.exportAdif(); })
          }
          .width('100%')
        }
        .width('100%')
        .padding(14)
        .borderRadius(12)
        .backgroundColor(this.isEditing ? $r('app.color.warning_soft') : $r('app.color.card_bg'))
        .alignItems(HorizontalAlign.Start)

        if (this.dbMsg !== '') {
          Text(this.dbMsg).fontColor($r('app.color.danger')).fontSize(12)
        }

        // ===== 统计概览 =====
        Row({ space: 16 }) {
          Column() {
            Text(this.totalQso.toString()).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
            Text('总通联').fontSize(11).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Center)

          Column() {
            Text(this.allQsos.length > 0 ? QsoAnalyzer.analyze(this.allQsos, this.homeGrid).uniqueDxccCount.toString() : '0')
              .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.purple'))
            Text('DXCC').fontSize(11).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Center)

          Column() {
            Text(this.allQsos.length > 0 ? QsoAnalyzer.analyze(this.allQsos, this.homeGrid).uniqueGrids4.toString() : '0')
              .fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
            Text('网格数').fontSize(11).fontColor($r('app.color.text_secondary'))
          }.layoutWeight(1).alignItems(HorizontalAlign.Center)
        }
        .width('100%')
        .padding(12)
        .backgroundColor($r('app.color.card_bg'))
        .borderRadius(10)

        // ===== 搜索筛选区 =====
        Row({ space: 8 }) {
          TextInput({ text: this.searchText, placeholder: '搜索呼号/网格/国家' })
            .onChange((v: string) => { this.onSearchInput(v); })
            .layoutWeight(1)
            .height(32)
          if (this.searchText !== '' || this.filterBand !== '' || this.filterMode !== '') {
            Button('清除')
              .height(32).fontSize(11)
              .onClick(() => { this.clearFilter(); })
          }
        }
        .width('100%')

        Row({ space: 6 }) {
          Select(['', '160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'].map((b: string): SelectOption => {
            return { value: b === '' ? '全部频段' : b };
          }))
            .selected(0)
            .value(this.filterBand === '' ? '全部频段' : this.filterBand)
            .onSelect((idx: number) => {
              const bands = ['', '160m', '80m', '40m', '20m', '15m', '10m', '6m', '2m'];
              this.filterBand = bands[idx] || '';
              this.applyFilter();
            })
            .layoutWeight(1)

          Select(['', 'SSB', 'CW', 'FT8', 'FM', 'DIGI'].map((m: string): SelectOption => {
            return { value: m === '' ? '全部模式' : m };
          }))
            .selected(0)
            .value(this.filterMode === '' ? '全部模式' : this.filterMode)
            .onSelect((idx: number) => {
              const modes = ['', 'SSB', 'CW', 'FT8', 'FM', 'DIGI'];
              this.filterMode = modes[idx] || '';
              this.applyFilter();
            })
            .layoutWeight(1)

          Select(['__all__'].concat(this.contestTypes).map((t: string): SelectOption => {
            return { value: t === '__all__' ? '全部（含竞赛）' : ContestService.contestDisplayName(t) };
          }))
            .selected(this.filterContest === '' ? 0 : this.contestTypes.indexOf(this.filterContest) + 1)
            .value(this.filterContest === '' ? '竞赛筛选' : ContestService.contestDisplayName(this.filterContest))
            .onSelect((idx: number) => {
              const type = idx === 0 ? '' : (this.contestTypes[idx - 1] || '');
              this.applyContestFilter(type);
            })
            .layoutWeight(1)
        }
        .width('100%')

        if (this.filterContest === '') {
          Text(`显示 ${this.list.length.toString()} 条（共 ${this.totalQso.toString()} 条）`)
            .fontSize(12).fontColor($r('app.color.text_secondary'))

          // ===== QSO 列表 =====
          List({ space: 8 }) {
          ForEach(this.list, (rec: QsoFull) => {
            ListItem() {
              Column({ space: 4 }) {
                Row() {
                  Text(rec.callsign)
                    .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
                    .layoutWeight(1)
                  Text(`${rec.band} · ${rec.mode}`)
                    .fontSize(12).fontColor($r('app.color.warning'))
                }
                .width('100%')

                Row() {
                  Column() {
                    if (rec.grid !== '') {
                      Text(`📍 ${rec.grid}`).fontSize(11).fontColor($r('app.color.text_secondary'))
                    }
                    if (rec.country !== '') {
                      Text(rec.country).fontSize(11).fontColor($r('app.color.text_secondary'))
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Column() {
                    Text(`${rec.qsoDate} ${rec.timeOn}`).fontSize(11).fontColor($r('app.color.text_secondary'))
                    if (rec.rstSent !== '' || rec.rstRecv !== '') {
                      Text(`RST ${rec.rstSent}/${rec.rstRecv}`).fontSize(11).fontColor($r('app.color.text_secondary'))
                    }
                    if (rec.syncStatus !== '' && rec.syncStatus !== 'none') {
                      Text(`☁ ${rec.syncStatus}`).fontSize(10).fontColor($r('app.color.success'))
                    }
                  }
                  .alignItems(HorizontalAlign.End)

                  // 操作按钮
                  Row({ space: 4 }) {
                    Button('✎')
                      .fontSize(12)
                      .width(28).height(28)
                      .padding(0)
                      .backgroundColor($r('app.color.accent'))
                      .onClick(() => { this.editQso(rec); })
                    Button('×')
                      .fontSize(14)
                      .width(28).height(28)
                      .padding(0)
                      .backgroundColor($r('app.color.danger'))
                      .onClick(() => { this.deleteQso(rec.id); })
                  }
                }
                .width('100%')
              }
              .width('100%')
              .padding(12)
              .backgroundColor($r('app.color.card_bg'))
              .borderRadius(10)
            }
          }, (rec: QsoFull) => rec.id.toString())
          }
          .layoutWeight(1)
          .width('100%')
        } else {
          Text(`显示 ${this.contestQsos.length.toString()} 条 · ${ContestService.contestDisplayName(this.filterContest)}`)
            .fontSize(12).fontColor($r('app.color.text_secondary'))

          List({ space: 8 }) {
            ForEach(this.contestQsos, (cq: ContestQso) => {
              ListItem() {
                Column({ space: 4 }) {
                  Row() {
                    Text(cq.callsign)
                      .fontSize(16).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
                      .layoutWeight(1)
                    Text(`${cq.band} · ${cq.mode} · ${cq.points} 分`)
                      .fontSize(12).fontColor($r('app.color.warning'))
                    if (cq.multiplier) {
                      Text('M')
                        .fontSize(10).fontColor($r('app.color.success')).margin({ left: 4 })
                    }
                    if (cq.duplicate) {
                      Text('DUP')
                        .fontSize(10).fontColor($r('app.color.danger')).margin({ left: 4 })
                    }
                  }
                  .width('100%')

                  Row() {
                    Text(`交换 发:${cq.exchangeSent} 收:${cq.exchangeRecv}`)
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                      .layoutWeight(1)
                    Text(`${cq.qsoDate} ${cq.timeOn}`)
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                  }
                  .width('100%')
                }
                .width('100%')
                .padding(12)
                .backgroundColor($r('app.color.card_bg'))
                .borderRadius(10)
              }
            }, (cq: ContestQso) => cq.id.toString())
          }
          .layoutWeight(1)
          .width('100%')
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }
}


@Builder
export function LogBuilder() {
  NavDestination() {
    LogPage()
  }
  .title(I18n.t('title.log'))
}
