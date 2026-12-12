/**
 * 通联日志（v0.4.2 全面优化版）
 * 使用 DbService 统一数据库服务
 * 新增：搜索筛选、编辑已有 QSO、录入后自动刷新统计
 */
import { common } from '@kit.AbilityKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { picker } from '@kit.CoreFileKit';
import { lookupDxcc, countryColorFor } from '../common/DxccDatabase';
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
  // 手动日期 / 时间
  @State entryDate: string = '';
  @State entryTime: string = '';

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

  // 编辑模式 / 快速记录浮窗
  @State editingId: number = 0;
  @State isEditing: boolean = false;
  @State sheetOn: boolean = false;
  @State qsoSaving: boolean = false;
  // 各日志平台同步状态
  @State syncLotw: boolean = false;
  @State syncQrz: boolean = false;
  @State syncClubLog: boolean = false;
  @State syncWavelog: boolean = false;
  @State syncEqsl: boolean = false;

  // 多选
  @State selecting: boolean = false;
  @State selectedIds: number[] = [];

  /** 呼号 → DXCC 国旗 emoji */
  private flagOf(call: string): string {
    const e = lookupDxcc(call);
    return e !== null ? e.flag : '🏳️';
  }

  /** 显示用国家名（记录缺失时按呼号反查） */
  private displayCountry(q: QsoFull): string {
    // 优先用 DXCC 库标准名（统一大小写），库未命中再用记录值
    const e = lookupDxcc(q.callsign);
    if (e !== null) {
      return e.name;
    }
    return q.country;
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private nowHm(): string {
    const d = new Date();
    return `${this.pad2(d.getHours())}:${this.pad2(d.getMinutes())}`;
  }

  private todayStr(): string {
    const d = new Date();
    return `${d.getFullYear()}${this.pad2(d.getMonth() + 1)}${this.pad2(d.getDate())}`;
  }

  private nowTimeStr(): string {
    const d = new Date();
    return `${this.pad2(d.getHours())}${this.pad2(d.getMinutes())}${this.pad2(d.getSeconds())}`;
  }

  private fillNow(): void {
    this.entryDate = this.todayStr();
    this.entryTime = this.nowTimeStr();
  }

  /**
   * 校验并规范化手动输入的日期/时间。
   * 日期支持 20261212 / 2026-12-12；时间支持 1430 / 143000 / 14:30:00。
   * 返回空串表示校验失败。
   */
  private normalizeDateInput(): string {
    const digits = this.entryDate.replace(/[^0-9]/g, '');
    if (digits === '') {
      return this.todayStr();
    }
    return digits.length === 8 ? digits : '';
  }

  private normalizeTimeInput(): string {
    const digits = this.entryTime.replace(/[^0-9]/g, '');
    if (digits === '') {
      return this.nowTimeStr();
    }
    if (digits.length === 4) {
      return digits + '00';
    }
    return digits.length === 6 ? digits : '';
  }

  private timeDisplay(): string {
    const t = this.normalizeTimeInput();
    return t.length === 6 ? `${t.substring(0, 2)}:${t.substring(2, 4)}:${t.substring(4, 6)}` : '';
  }

  private dateDisplay(): string {
    const d = this.normalizeDateInput();
    return d.length === 8 ? `${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)}` : '';
  }

  /** 表格列：日期 */
  private dateCell(d: string): string {
    return d.length === 8 ? `${d.substring(0, 4)}-${d.substring(4, 6)}-${d.substring(6, 8)}` : d;
  }

  /** 表格列：时间 */
  private timeCell(t: string): string {
    return t.length >= 4 ? `${t.substring(0, 2)}:${t.substring(2, 4)}` : t;
  }

  /** 表格列：信号报告 */
  private rstCell(rec: QsoFull): string {
    if (rec.rstSent === '' && rec.rstRecv === '') {
      return '—';
    }
    return `${rec.rstSent}/${rec.rstRecv}`;
  }

  /** 打开快速记录（新建）浮窗 */
  private openNewQso(): void {
    this.isEditing = false;
    this.editingId = 0;
    this.call = '';
    this.freq = '14.074';
    this.modeIndex = 3;
    this.rstSent = '59';
    this.rstRecv = '59';
    this.grid = '';
    this.name = '';
    this.qth = '';
    this.comment = '';
    this.dxccPreview = '';
    this.distPreview = '';
    this.syncLotw = false;
    this.syncQrz = false;
    this.syncClubLog = false;
    this.syncWavelog = false;
    this.syncEqsl = false;
    this.fillNow();
    this.sheetOn = true;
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
    if (this.selecting) {
      this.exitSelect();
    }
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
    const qsoDate = this.normalizeDateInput();
    if (qsoDate === '') {
      this.getUIContext().getPromptAction().showToast({ message: '日期格式应为 YYYYMMDD' });
      return;
    }
    const timeOn = this.normalizeTimeInput();
    if (timeOn === '') {
      this.getUIContext().getPromptAction().showToast({ message: '时间格式应为 HHMM 或 HHMMSS' });
      return;
    }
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
      lon: lon,
      syncLotw: this.syncLotw,
      syncQrz: this.syncQrz,
      syncClubLog: this.syncClubLog,
      syncWavelog: this.syncWavelog,
      syncEqsl: this.syncEqsl
    };

    if (this.isEditing && this.editingId > 0) {
      this.getUIContext().showAlertDialog({
        title: '确认更新',
        message: `确定更新呼号 ${cs} 的 QSO 记录吗？`,
        primaryButton: {
          value: '取消',
          action: () => {
          }
        },
        secondaryButton: {
          value: '更新',
          fontColor: $r('app.color.accent'),
          action: (): void => {
            this.persistQso(cs, input);
          }
        }
      });
      return;
    }
    await this.persistQso(cs, input);
  }

  /** 写入数据库（新增 / 更新） */
  private async persistQso(cs: string, input: QsoInput): Promise<void> {
    try {
      this.qsoSaving = true;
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
    } finally {
      this.qsoSaving = false;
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
    this.entryDate = rec.qsoDate !== '' ? rec.qsoDate : this.todayStr();
    this.entryTime = rec.timeOn !== '' ? rec.timeOn : this.nowTimeStr();
    this.syncLotw = rec.syncLotw;
    this.syncQrz = rec.syncQrz;
    this.syncClubLog = rec.syncClubLog;
    this.syncWavelog = rec.syncWavelog;
    this.syncEqsl = rec.syncEqsl;
    this.onCallInput(this.call);
    this.sheetOn = true;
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
    this.sheetOn = false;
  }

  private async deleteQso(id: number): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    await DbService.deleteQso(ctx, id);
    await this.reload();
    this.getUIContext().getPromptAction().showToast({ message: '已删除' });
  }

  /** 删除单条（带确认弹窗） */
  private confirmDeleteQso(rec: QsoFull): void {
    this.getUIContext().showAlertDialog({
      title: '删除确认',
      message: `删除仅移除本地记录，已上传云端的日志不受影响。确定删除呼号 ${rec.callsign} 的这条日志吗？`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteQso(rec.id);
        }
      }
    });
  }

  private isSelected(id: number): boolean {
    return this.selectedIds.indexOf(id) >= 0;
  }

  /** 长按进入多选模式 */
  private enterSelect(id: number): void {
    this.selecting = true;
    if (this.selectedIds.indexOf(id) < 0) {
      this.selectedIds = this.selectedIds.concat([id]);
    }
  }

  /** 复选框状态同步 */
  private syncSelect(id: number, on: boolean): void {
    const has = this.selectedIds.indexOf(id) >= 0;
    if (on && !has) {
      this.selectedIds = this.selectedIds.concat([id]);
    } else if (!on && has) {
      this.selectedIds = this.selectedIds.filter((x: number) => x !== id);
    }
  }

  private toggleSelect(id: number): void {
    this.syncSelect(id, !this.isSelected(id));
  }

  private toggleSelectAll(): void {
    if (this.selectedIds.length === this.list.length) {
      this.selectedIds = [];
    } else {
      this.selectedIds = this.list.map((r: QsoFull) => r.id);
    }
  }

  private exitSelect(): void {
    this.selecting = false;
    this.selectedIds = [];
  }

  /** 删除选中条目（带确认弹窗） */
  private confirmDeleteSelected(): void {
    const n = this.selectedIds.length;
    if (n === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '请先选择要删除的记录' });
      return;
    }
    this.getUIContext().showAlertDialog({
      title: '删除确认',
      message: `删除仅移除本地记录，已上传云端的日志不受影响。确定删除选中的 ${n} 条日志吗？`,
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.deleteSelected();
        }
      }
    });
  }

  private async deleteSelected(): Promise<void> {
    const ids = this.selectedIds.slice();
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    try {
      for (const id of ids) {
        await DbService.deleteQso(ctx, id);
      }
      this.exitSelect();
      await this.reload();
      this.getUIContext().getPromptAction().showToast({ message: `已删除 ${ids.length} 条` });
    } catch (e) {
      this.getUIContext().getPromptAction().showToast({ message: '删除失败: ' + (e as Error).message });
    }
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

  @Builder
  syncDot(on: boolean) {
    Text('●')
      .fontSize(8)
      .fontColor(on ? $r('app.color.success') : $r('app.color.danger'))
  }

  @Builder
  logForm() {
    Scroll() {
      Column({ space: 12 }) {
        Row() {
          Text(this.isEditing ? '✏ 编辑 QSO' : '快速记录 QSO')
            .fontSize(18).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
          Blank()
          if (!this.isEditing) {
            Text(`${this.nowHm()} · 自动时间`)
              .fontSize(11).fontColor($r('app.color.text_secondary'))
          }
        }
        .width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.call, placeholder: '对方呼号（必填）' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.onCallInput(v); })
          Select(MODES.map((m: string): SelectOption => { return { value: m }; }))
            .selected(this.modeIndex)
            .value(MODES[this.modeIndex])
            .height(42).width(104)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .onSelect((idx: number) => { this.modeIndex = idx; })
        }
        .width('100%')

        if (this.dxccPreview !== '') {
          Text(this.dxccPreview).fontSize(11).fontColor($r('app.color.success')).width('100%')
        }

        Row({ space: 8 }) {
          TextInput({ text: this.freq, placeholder: '频率 MHz' })
            .layoutWeight(1).height(42)
            .type(InputType.NUMBER_DECIMAL)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.freq = v; })
          TextInput({ text: this.grid, placeholder: '网格（如 PM01）' })
            .width(150).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.onGridInput(v); })
        }
        .width('100%')

        if (this.distPreview !== '') {
          Text(this.distPreview).fontSize(11).fontColor($r('app.color.warning')).width('100%')
        }

        Row({ space: 8 }) {
          TextInput({ text: this.entryDate, placeholder: '日期 YYYYMMDD' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.entryDate = v; })
          TextInput({ text: this.entryTime, placeholder: '时间 HHMMSS' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.entryTime = v; })
          Button('现在')
            .width(60).height(42).fontSize(13)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.accent'))
            .onClick(() => { this.fillNow(); })
        }
        .width('100%')

        if (this.dateDisplay() !== '' && this.timeDisplay() !== '') {
          Text(`记录时间 ${this.dateDisplay()} ${this.timeDisplay()}`)
            .fontSize(11).fontColor($r('app.color.text_tertiary')).width('100%')
        }

        Row({ space: 8 }) {
          TextInput({ text: this.rstSent, placeholder: 'RST 发' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.rstSent = v; })
          TextInput({ text: this.rstRecv, placeholder: 'RST 收' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .fontFamily('monospace')
            .onChange((v: string) => { this.rstRecv = v; })
        }
        .width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.name, placeholder: '姓名（可选）' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((v: string) => { this.name = v; })
          TextInput({ text: this.qth, placeholder: 'QTH 地名（可选）' })
            .layoutWeight(1).height(42)
            .backgroundColor($r('app.color.fill_bg'))
            .fontColor($r('app.color.text_primary'))
            .placeholderColor($r('app.color.text_tertiary'))
            .onChange((v: string) => { this.qth = v; })
        }
        .width('100%')

        TextInput({ text: this.comment, placeholder: '备注（可选）' })
          .width('100%').height(42)
          .backgroundColor($r('app.color.fill_bg'))
          .fontColor($r('app.color.text_primary'))
          .placeholderColor($r('app.color.text_tertiary'))
          .onChange((v: string) => { this.comment = v; })

        if (this.isEditing) {
          Row() {
            Text('日志平台同步状态')
              .fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            Text('绿=已同步 · 红=未同步')
              .fontSize(9).fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')

          Row({ space: 6 }) {
            Column({ space: 4 }) {
              Text('LoTW')
                .fontSize(10)
                .fontColor(this.syncLotw ? $r('app.color.success') : $r('app.color.text_tertiary'))
              Toggle({ type: ToggleType.Switch, isOn: this.syncLotw })
                .selectedColor($r('app.color.success'))
                .width(38).height(22)
                .onChange((v: boolean) => { this.syncLotw = v; })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 4 }) {
              Text('QRZ')
                .fontSize(10)
                .fontColor(this.syncQrz ? $r('app.color.success') : $r('app.color.text_tertiary'))
              Toggle({ type: ToggleType.Switch, isOn: this.syncQrz })
                .selectedColor($r('app.color.success'))
                .width(38).height(22)
                .onChange((v: boolean) => { this.syncQrz = v; })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 4 }) {
              Text('ClubLog')
                .fontSize(10)
                .fontColor(this.syncClubLog ? $r('app.color.success') : $r('app.color.text_tertiary'))
              Toggle({ type: ToggleType.Switch, isOn: this.syncClubLog })
                .selectedColor($r('app.color.success'))
                .width(38).height(22)
                .onChange((v: boolean) => { this.syncClubLog = v; })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 4 }) {
              Text('Wavelog')
                .fontSize(10)
                .fontColor(this.syncWavelog ? $r('app.color.success') : $r('app.color.text_tertiary'))
              Toggle({ type: ToggleType.Switch, isOn: this.syncWavelog })
                .selectedColor($r('app.color.success'))
                .width(38).height(22)
                .onChange((v: boolean) => { this.syncWavelog = v; })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)

            Column({ space: 4 }) {
              Text('eQSL')
                .fontSize(10)
                .fontColor(this.syncEqsl ? $r('app.color.success') : $r('app.color.text_tertiary'))
              Toggle({ type: ToggleType.Switch, isOn: this.syncEqsl })
                .selectedColor($r('app.color.success'))
                .width(38).height(22)
                .onChange((v: boolean) => { this.syncEqsl = v; })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Center)
          }
          .width('100%')
        }

        Button(this.qsoSaving ? '保存中…' : (this.isEditing ? '更新 QSO' : '保存 QSO'))
          .width('100%').height(46).fontSize(16)
          .backgroundColor(this.isEditing ? $r('app.color.warning') : $r('app.color.accent'))
          .enabled(!this.qsoSaving)
          .onClick(() => { this.save(); })

        if (!this.isEditing) {
          Row({ space: 10 }) {
            Button('导入 ADIF')
              .layoutWeight(1).height(38).fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_secondary'))
              .onClick(() => { this.importAdif(); })
            Button('导出 ADIF')
              .layoutWeight(1).height(38).fontSize(13)
              .backgroundColor($r('app.color.fill_bg'))
              .fontColor($r('app.color.text_secondary'))
              .onClick(() => { this.exportAdif(); })
          }
          .width('100%')
        }
      }
      .padding({ left: 18, right: 18, top: 12, bottom: 28 })
    }
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Scroll() {
        Column({ space: 12 }) {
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

          Row({ space: 8 }) {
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
          }
          .width('100%')

          Select(['__all__'].concat(this.contestTypes).map((t: string): SelectOption => {
            return { value: t === '__all__' ? '全部（含竞赛）' : ContestService.contestDisplayName(t) };
          }))
            .selected(this.filterContest === '' ? 0 : this.contestTypes.indexOf(this.filterContest) + 1)
            .value(this.filterContest === '' ? '竞赛筛选' : ContestService.contestDisplayName(this.filterContest))
            .onSelect((idx: number) => {
              const type = idx === 0 ? '' : (this.contestTypes[idx - 1] || '');
              this.applyContestFilter(type);
            })
            .width('100%')

          if (this.filterContest === '') {
            if (this.selecting) {
              Row({ space: 8 }) {
                Text(`已选 ${this.selectedIds.length.toString()} 项`)
                  .fontSize(12).fontColor($r('app.color.accent')).layoutWeight(1)
                Button(this.selectedIds.length === this.list.length ? '取消全选' : '全选')
                  .height(30).fontSize(11)
                  .backgroundColor($r('app.color.fill_bg'))
                  .fontColor($r('app.color.text_secondary'))
                  .onClick(() => { this.toggleSelectAll(); })
                Button('删除')
                  .height(30).fontSize(11)
                  .backgroundColor($r('app.color.danger'))
                  .onClick(() => { this.confirmDeleteSelected(); })
                Button('取消')
                  .height(30).fontSize(11)
                  .backgroundColor($r('app.color.fill_bg'))
                  .fontColor($r('app.color.text_secondary'))
                  .onClick(() => { this.exitSelect(); })
              }
              .width('100%')
            } else {
              Text(`显示 ${this.list.length.toString()} 条（共 ${this.totalQso.toString()} 条）`)
                .fontSize(12).fontColor($r('app.color.text_secondary'))
            }

            // ===== QSO 表格 =====
            Row() {
              if (this.selecting) {
                Text('').width(22)
              }
              Text('呼号').layoutWeight(3).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('日期').layoutWeight(3).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('网格').layoutWeight(2).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('信号').layoutWeight(2).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('频段/模式').layoutWeight(2).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('同步').layoutWeight(4).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('').width(56)
            }
            .width('100%')
            .padding({ left: 14, right: 10 })

            List({ space: 6 }) {
              ForEach(this.list, (rec: QsoFull) => {
                ListItem() {
                  Row({ space: 6 }) {
                    if (this.selecting) {
                      Checkbox({ name: rec.id.toString(), group: 'qso' })
                        .select(this.isSelected(rec.id))
                        .width(22).height(22)
                        .selectedColor($r('app.color.accent'))
                        .hitTestBehavior(HitTestMode.None)
                    }
                Column({ space: 2 }) {
                  Row({ space: 4 }) {
                    Text(this.flagOf(rec.callsign))
                      .fontSize(15)
                    Text(rec.callsign)
                      .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  if (this.displayCountry(rec) !== '') {
                    Text(this.displayCountry(rec))
                      .fontSize(9).fontColor(countryColorFor(this.displayCountry(rec)))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                }
                    .layoutWeight(3)
                    .alignItems(HorizontalAlign.Start)

                    Column({ space: 1 }) {
                      Text(this.dateCell(rec.qsoDate))
                        .fontSize(9).fontColor($r('app.color.text_tertiary'))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.timeCell(rec.timeOn))
                        .fontSize(11).fontColor($r('app.color.text_secondary'))
                        .fontFamily('monospace')
                    }
                    .layoutWeight(3)
                    .alignItems(HorizontalAlign.Start)

                    Text(rec.grid !== '' ? rec.grid : '—')
                      .layoutWeight(2)
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                      .fontFamily('monospace')
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })

                    Text(this.rstCell(rec))
                      .layoutWeight(2)
                      .fontSize(11).fontColor($r('app.color.text_primary'))
                      .fontFamily('monospace')
                      .maxLines(1)

                    Column({ space: 2 }) {
                      Text(rec.band)
                        .fontSize(10).fontColor($r('app.color.accent'))
                        .padding({ left: 6, right: 6, top: 1, bottom: 1 })
                        .backgroundColor($r('app.color.accent_soft'))
                        .borderRadius(4)
                        .maxLines(1)
                      Text(rec.mode)
                        .fontSize(9).fontColor($r('app.color.text_tertiary'))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(2)
                    .alignItems(HorizontalAlign.Start)

                    Column({ space: 3 }) {
                      Row({ space: 3 }) {
                        this.syncDot(rec.syncLotw)
                        Text('LoTW')
                          .fontSize(8)
                          .fontColor(rec.syncLotw ? $r('app.color.success') : $r('app.color.danger'))
                        this.syncDot(rec.syncQrz)
                        Text('QRZ')
                          .fontSize(8)
                          .fontColor(rec.syncQrz ? $r('app.color.success') : $r('app.color.danger'))
                        this.syncDot(rec.syncEqsl)
                        Text('eQSL')
                          .fontSize(8)
                          .fontColor(rec.syncEqsl ? $r('app.color.success') : $r('app.color.danger'))
                      }
                      Row({ space: 3 }) {
                        this.syncDot(rec.syncClubLog)
                        Text('Club')
                          .fontSize(8)
                          .fontColor(rec.syncClubLog ? $r('app.color.success') : $r('app.color.danger'))
                        this.syncDot(rec.syncWavelog)
                        Text('Wave')
                          .fontSize(8)
                          .fontColor(rec.syncWavelog ? $r('app.color.success') : $r('app.color.danger'))
                      }
                    }
                    .layoutWeight(4)
                    .alignItems(HorizontalAlign.Start)

                    if (this.selecting) {
                      Text('').width(56)
                    } else {
                      Row({ space: 4 }) {
                        Button('✎')
                          .fontSize(12)
                          .width(26).height(26)
                          .padding(0)
                          .backgroundColor($r('app.color.accent_soft'))
                          .fontColor($r('app.color.accent'))
                          .onClick(() => { this.editQso(rec); })
                        Button('×')
                          .fontSize(13)
                          .width(26).height(26)
                          .padding(0)
                          .backgroundColor($r('app.color.danger_soft'))
                          .fontColor($r('app.color.danger'))
                          .onClick(() => { this.confirmDeleteQso(rec); })
                      }
                      .width(56)
                    }
                  }
                  .width('100%')
                  .padding({ left: 14, right: 10, top: 10, bottom: 10 })
                  .backgroundColor(this.isSelected(rec.id) ? $r('app.color.accent_soft') : $r('app.color.card_bg'))
                  .borderRadius(10)
                  .border({ width: 1, color: this.isSelected(rec.id) ? $r('app.color.accent') : $r('app.color.border') })
                  .onClick(() => {
                    if (this.selecting) {
                      this.toggleSelect(rec.id);
                    }
                  })
                  .gesture(LongPressGesture({ repeat: false })
                    .onAction(() => {
                      this.enterSelect(rec.id);
                    }))
                }
              }, (rec: QsoFull) => rec.id.toString())
            }
            .width('100%')
          } else {
            Text(`显示 ${this.contestQsos.length.toString()} 条 · ${ContestService.contestDisplayName(this.filterContest)}`)
              .fontSize(12).fontColor($r('app.color.text_secondary'))

            Row() {
              Text('呼号').layoutWeight(3).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('日期').layoutWeight(3).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('交换').layoutWeight(4).fontSize(10).fontColor($r('app.color.text_tertiary'))
              Text('分数').layoutWeight(2).fontSize(10).fontColor($r('app.color.text_tertiary'))
            }
            .width('100%')
            .padding({ left: 14, right: 14 })

            List({ space: 6 }) {
              ForEach(this.contestQsos, (cq: ContestQso) => {
                ListItem() {
                  Row({ space: 6 }) {
                    Column({ space: 2 }) {
                      Text(cq.callsign)
                        .fontSize(15).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_primary'))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Row({ space: 4 }) {
                        if (cq.multiplier) {
                          Text('M').fontSize(9).fontColor($r('app.color.success'))
                        }
                        if (cq.duplicate) {
                          Text('DUP').fontSize(9).fontColor($r('app.color.danger'))
                        }
                        Text(`${cq.band} ${cq.mode}`)
                          .fontSize(9).fontColor($r('app.color.text_tertiary'))
                          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      }
                    }
                    .layoutWeight(3)
                    .alignItems(HorizontalAlign.Start)

                    Column({ space: 1 }) {
                      Text(this.dateCell(cq.qsoDate))
                        .fontSize(9).fontColor($r('app.color.text_tertiary'))
                        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.timeCell(cq.timeOn))
                        .fontSize(11).fontColor($r('app.color.text_secondary'))
                        .fontFamily('monospace')
                    }
                    .layoutWeight(3)
                    .alignItems(HorizontalAlign.Start)

                    Text(`发:${cq.exchangeSent}  收:${cq.exchangeRecv}`)
                      .layoutWeight(4)
                      .fontSize(11).fontColor($r('app.color.text_secondary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })

                    Text(`${cq.points}`)
                      .layoutWeight(2)
                      .fontSize(12).fontColor($r('app.color.warning'))
                      .maxLines(1)
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 9, bottom: 9 })
                  .backgroundColor($r('app.color.card_bg'))
                  .borderRadius(8)
                }
              }, (cq: ContestQso) => cq.id.toString())
            }
            .width('100%')
          }
        }
        .padding({ left: 16, right: 16, top: 16, bottom: 100 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)

      // ===== 右下角快速记录浮窗按钮 =====
      Button('📝')
        .fontSize(22)
        .width(56)
        .height(56)
        .borderRadius(28)
        .backgroundColor($r('app.color.accent'))
        .fontColor('#ffffff')
        .shadow({ radius: 16, color: '#40000000', offsetY: 6 })
        .margin({ right: 20, bottom: 28 })
        .onClick(() => { this.openNewQso(); })
        .bindSheet($$this.sheetOn, this.logForm(), {
          height: SheetSize.LARGE,
          dragBar: true,
          backgroundColor: $r('app.color.page_bg'),
          onDisappear: () => {
            this.sheetOn = false;
          }
        })
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.page_bg'))
  }
}


@Builder
export function LogBuilder() {
  NavDestination() {
    LogPage()
  }
  .title(I18n.t('title.log'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
