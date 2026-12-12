/**
 * 呼号数据库（v0.4 增强版）
 * 数据源：HamQTH API（在线查询）+ 本地 SQLite 缓存（离线可用）
 * 增强：查询历史缓存、DXCC 自动匹配、网格距离计算
 */
import { httpGet, extractTag } from '../common/HttpUtil';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { relationalStore } from '@kit.ArkData';
import { lookupDxcc } from '../common/DxccDatabase';
import { gridToLatLng, distanceKm, bearingDeg, bearingText } from '../common/GridLocator';
import { LocationService } from '../common/LocationService';
import { SecureStore } from '../common/SecureStore';
import { I18n } from '../common/I18n';

interface CachedCall {
  callsign: string;
  name: string;
  country: string;
  grid: string;
  addr: string;
  dxccName: string;
  cqZone: number;
  ituZone: number;
  continent: string;
  updated: string;
}

@Component
export struct CallsignPage {
  @State callsign: string = '';
  @State user: string = '';
  @State pass: string = '';
  @State loading: boolean = false;
  @State error: string = '';
  @State result: CachedCall | null = null;
  @State history: CachedCall[] = [];
  @State homeGrid: string = '';
  @State distInfo: string = '';
  private sessionId: string = '';
  private store: relationalStore.RdbStore | null = null;

  aboutToAppear(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((p: preferences.Preferences) => {
      this.user = p.getSync('hamqth_user', '') as string;
    });
    // 密码走关键资产安全存储（自动迁移旧明文）
    SecureStore.get(ctx, 'hamqth_pass').then((v: string) => {
      this.pass = v;
    });
    LocationService.getHomeGrid(ctx).then((g: string) => { this.homeGrid = g; });
    this.initDb();
  }

  private async initDb(): Promise<void> {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    const config: relationalStore.StoreConfig = {
      name: 'hamlink.db',
      securityLevel: relationalStore.SecurityLevel.S1
    };
    try {
      const s = await relationalStore.getRdbStore(ctx, config);
      await s.executeSql('CREATE TABLE IF NOT EXISTS callsign_cache (' +
        'callsign TEXT PRIMARY KEY, name TEXT, country TEXT, grid TEXT, addr TEXT, ' +
        'dxcc_name TEXT, cq_zone INTEGER, itu_zone INTEGER, continent TEXT, updated TEXT)');
      this.store = s;
      await this.loadHistory();
    } catch (_e) {
      // 数据库可能还没初始化（日志页会创建 hamlink.db），忽略
    }
  }

  private async loadHistory(): Promise<void> {
    if (this.store === null) return;
    const pred = new relationalStore.RdbPredicates('callsign_cache');
    pred.orderByDesc('updated').limitAs(20);
    const rs = await this.store.query(pred,
      ['callsign', 'name', 'country', 'grid', 'addr', 'dxcc_name', 'cq_zone', 'itu_zone', 'continent', 'updated']);
    const arr: CachedCall[] = [];
    while (rs.goToNextRow()) {
      arr.push({
        callsign: rs.getString(rs.getColumnIndex('callsign')),
        name: rs.getString(rs.getColumnIndex('name')),
        country: rs.getString(rs.getColumnIndex('country')),
        grid: rs.getString(rs.getColumnIndex('grid')),
        addr: rs.getString(rs.getColumnIndex('addr')),
        dxccName: rs.getString(rs.getColumnIndex('dxcc_name')),
        cqZone: rs.getLong(rs.getColumnIndex('cq_zone')),
        ituZone: rs.getLong(rs.getColumnIndex('itu_zone')),
        continent: rs.getString(rs.getColumnIndex('continent')),
        updated: rs.getString(rs.getColumnIndex('updated'))
      });
    }
    rs.close();
    this.history = arr;
  }

  private async cacheResult(call: string, name: string, country: string, grid: string, addr: string): Promise<void> {
    if (this.store === null) return;
    const ent = lookupDxcc(call);
    const now = new Date();
    const updated = `${now.getFullYear()}-${this.pad2(now.getMonth() + 1)}-${this.pad2(now.getDate())}`;
    const bucket: relationalStore.ValuesBucket = {
      'callsign': call,
      'name': name,
      'country': country,
      'grid': grid,
      'addr': addr,
      'dxcc_name': ent !== null ? ent.name : '',
      'cq_zone': ent !== null ? ent.cqZone : 0,
      'itu_zone': ent !== null ? ent.ituZone : 0,
      'continent': ent !== null ? ent.continent : '',
      'updated': updated
    };
    try {
      await this.store.insert('callsign_cache', bucket,
        relationalStore.ConflictResolution.ON_CONFLICT_REPLACE);
    } catch (_e) {
      // 忽略缓存写入错误
    }
    await this.loadHistory();
  }

  private saveCreds(): void {
    const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
    preferences.getPreferences(ctx, 'hamlink_settings').then((p: preferences.Preferences) => {
      p.putSync('hamqth_user', this.user);
      p.flush();
    });
    SecureStore.put(ctx, 'hamqth_pass', this.pass);
  }

  private async getSession(): Promise<string> {
    if (this.sessionId !== '') return this.sessionId;
    if (this.user === '' || this.pass === '') {
      throw new Error('请先填写 HamQTH 用户名和密码（hamqth.com 免费注册）');
    }
    const xml = await httpGet(`https://www.hamqth.com/xml.php?u=${encodeURIComponent(this.user)}&p=${encodeURIComponent(this.pass)}`);
    const sid = extractTag(xml, 'session_id');
    if (sid === '') throw new Error('登录失败：请检查 HamQTH 账号密码');
    this.sessionId = sid;
    return sid;
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  /** 计算距离信息 */
  private calcDistance(grid: string): void {
    if (grid === '' || grid.length < 4 || this.homeGrid === '') {
      this.distInfo = '';
      return;
    }
    const home = gridToLatLng(this.homeGrid);
    const target = gridToLatLng(grid);
    const dist = distanceKm(home, target);
    const brng = bearingDeg(home, target);
    this.distInfo = `距离 ${dist} km · 方位 ${brng}° ${bearingText(brng)}`;
  }

  private async doLookup(): Promise<void> {
    this.error = '';
    this.result = null;
    this.distInfo = '';
    this.saveCreds();
    const cs = this.callsign.trim().toUpperCase();
    if (cs === '') {
      this.error = '请输入呼号';
      return;
    }

    // 先查本地缓存
    if (this.store !== null) {
      const pred = new relationalStore.RdbPredicates('callsign_cache');
      pred.equalTo('callsign', cs);
      const rs = await this.store.query(pred,
        ['callsign', 'name', 'country', 'grid', 'addr', 'dxcc_name', 'cq_zone', 'itu_zone', 'continent', 'updated']);
      if (rs.goToNextRow()) {
        this.result = {
          callsign: rs.getString(rs.getColumnIndex('callsign')),
          name: rs.getString(rs.getColumnIndex('name')),
          country: rs.getString(rs.getColumnIndex('country')),
          grid: rs.getString(rs.getColumnIndex('grid')),
          addr: rs.getString(rs.getColumnIndex('addr')),
          dxccName: rs.getString(rs.getColumnIndex('dxcc_name')),
          cqZone: rs.getLong(rs.getColumnIndex('cq_zone')),
          ituZone: rs.getLong(rs.getColumnIndex('itu_zone')),
          continent: rs.getString(rs.getColumnIndex('continent')),
          updated: rs.getString(rs.getColumnIndex('updated'))
        };
        rs.close();
        this.calcDistance(this.result.grid);
        // 仍可在后台刷新在线数据
        this.loading = true;
        this.onlineLookup(cs).finally(() => { this.loading = false; });
        return;
      }
      rs.close();
    }

    this.loading = true;
    try {
      await this.onlineLookup(cs);
    } catch (e) {
      this.error = (e as Error).message;
    }
    this.loading = false;
  }

  /** 在线查询 HamQTH */
  private async onlineLookup(cs: string): Promise<void> {
    let sid = await this.getSession();
    let xml = await httpGet(`https://www.hamqth.com/xml.php?id=${sid}&callsign=${encodeURIComponent(cs)}&prg=HamLink`);
    if (xml.includes('<error>')) {
      this.sessionId = '';
      sid = await this.getSession();
      xml = await httpGet(`https://www.hamqth.com/xml.php?id=${sid}&callsign=${encodeURIComponent(cs)}&prg=HamLink`);
    }
    const call = extractTag(xml, 'search_callsign');
    if (call === '') {
      // 在线没找到，尝试本地 DXCC 匹配
      const ent = lookupDxcc(cs);
      if (ent !== null) {
        this.result = {
          callsign: cs, name: '', country: ent.name, grid: '', addr: '',
          dxccName: ent.name, cqZone: ent.cqZone, ituZone: ent.ituZone,
          continent: ent.continent, updated: 'DXCC 匹配'
        };
      } else {
        this.error = '未找到该呼号，请检查拼写';
      }
      return;
    }
    const name = extractTag(xml, 'fname');
    const country = extractTag(xml, 'country');
    const grid = extractTag(xml, 'grid');
    const addr = extractTag(xml, 'addr1');

    this.result = {
      callsign: call,
      name: name,
      country: country,
      grid: grid,
      addr: addr,
      dxccName: '',
      cqZone: 0,
      ituZone: 0,
      continent: '',
      updated: '在线查询'
    };
    const ent = lookupDxcc(cs);
    if (ent !== null && this.result !== null) {
      this.result.dxccName = ent.name;
      this.result.cqZone = ent.cqZone;
      this.result.ituZone = ent.ituZone;
      this.result.continent = ent.continent;
    }
    this.calcDistance(grid);
    await this.cacheResult(call, name, country, grid, addr);
  }

  build() {
    Scroll() {
      Column({ space: 12 }) {
        TextInput({ text: this.callsign, placeholder: '呼号，如 JA1ABC / BG1XYZ' })
          .onChange((v: string) => { this.callsign = v; })
          .width('100%')

        Row({ space: 8 }) {
          TextInput({ text: this.user, placeholder: 'HamQTH 用户名' })
            .onChange((v: string) => { this.user = v; })
            .layoutWeight(1)
          TextInput({ text: this.pass, placeholder: '密码' })
            .type(InputType.Password)
            .onChange((v: string) => { this.pass = v; })
            .layoutWeight(1)
        }
        .width('100%')

        Button(this.loading ? '查询中…' : '查询')
          .width('100%')
          .backgroundColor($r('app.color.accent'))
          .onClick(() => { this.doLookup(); })

        if (this.error !== '') {
          Text(this.error).fontColor($r('app.color.danger')).fontSize(14)
        }

        // ===== 查询结果 =====
        if (this.result !== null) {
          Column({ space: 6 }) {
            Text(this.result.callsign)
              .fontSize(24).fontWeight(FontWeight.Bold).fontColor($r('app.color.success'))
            if (this.result.name !== '') {
              Text('姓名: ' + this.result.name).fontSize(13).fontColor($r('app.color.text_primary'))
            }
            if (this.result.addr !== '') {
              Text('地址: ' + this.result.addr).fontSize(13).fontColor($r('app.color.text_secondary'))
            }
            if (this.result.country !== '') {
              Text('国家: ' + this.result.country).fontSize(13).fontColor($r('app.color.text_primary'))
            }
            if (this.result.grid !== '') {
              Text('网格: ' + this.result.grid).fontSize(13).fontColor($r('app.color.warning'))
            }
            if (this.distInfo !== '') {
              Text(this.distInfo).fontSize(13).fontColor($r('app.color.purple'))
            }
            if (this.result.dxccName !== '') {
              Divider().color($r('app.color.border')).margin({ top: 4, bottom: 4 })
              Text(`DXCC: ${this.result.dxccName}`).fontSize(12).fontColor($r('app.color.text_secondary'))
              Text(`CQ: ${this.result.cqZone.toString()} · ITU: ${this.result.ituZone.toString()} · ${this.result.continent}`)
                .fontSize(12).fontColor($r('app.color.text_secondary'))
            }
            Text('来源: ' + this.result.updated).fontSize(10).fontColor($r('app.color.text_tertiary'))
          }
          .width('100%')
          .padding(16)
          .borderRadius(12)
          .backgroundColor($r('app.color.card_bg'))
          .alignItems(HorizontalAlign.Start)
        }

        // ===== 查询历史 =====
        if (this.history.length > 0) {
          Column({ space: 6 }) {
            Text('📋 查询历史（点击可快速查看）').fontSize(13).fontWeight(FontWeight.Bold).fontColor($r('app.color.text_secondary'))
            ForEach(this.history, (item: CachedCall) => {
              Row({ space: 8 }) {
                Text(item.callsign)
                  .fontSize(14).fontWeight(FontWeight.Bold).fontColor($r('app.color.accent'))
                Text(item.dxccName !== '' ? item.dxccName : item.country)
                  .fontSize(12).fontColor($r('app.color.text_secondary'))
                  .layoutWeight(1)
                Text(item.grid !== '' ? item.grid : '')
                  .fontSize(11).fontColor($r('app.color.warning'))
              }
              .width('100%')
              .padding(8)
              .borderRadius(8)
              .backgroundColor($r('app.color.page_bg'))
              .onClick(() => {
                this.callsign = item.callsign;
                this.result = item;
                this.calcDistance(item.grid);
              })
            }, (item: CachedCall) => item.callsign)
          }
          .width('100%')
          .padding(12)
          .backgroundColor($r('app.color.card_bg'))
          .borderRadius(10)
          .alignItems(HorizontalAlign.Start)
        }
      }
      .padding(16)
    }
    .width('100%')
    .height('100%')
    .edgeEffect(EdgeEffect.Spring)
  }
}


@Builder
export function CallsignBuilder() {
  NavDestination() {
    CallsignPage()
  }
  .title(I18n.t('title.callsign'))
  .systemTransition(NavigationSystemTransitionType.FADE)
}
