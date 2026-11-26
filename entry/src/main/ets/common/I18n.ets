/**
 * I18n — 多语言国际化管理器
 * 支持中英文切换，语言偏好持久化存储
 * 所有页面通过 I18n.t('key') 获取当前语言的文本
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export type Lang = 'zh' | 'en';

interface I18nEntry {
  zh: string;
  en: string;
}

/** 字符串资源表 */
const STRINGS: Record<string, I18nEntry> = {
  // Tab 标签
  'tab.morse': { zh: '电码', en: 'Morse' },
  'tab.ft8': { zh: 'FT8', en: 'FT8' },
  'tab.ft8rx': { zh: '接收', en: 'RX' },
  'tab.radio': { zh: '电台', en: 'Radio' },
  'tab.callsign': { zh: '呼号', en: 'Call' },
  'tab.propagation': { zh: '传播', en: 'Prop' },
  'tab.dxcluster': { zh: 'DX', en: 'DX' },
  'tab.satellite': { zh: '卫星', en: 'Sat' },
  'tab.log': { zh: '日志', en: 'Log' },
  'tab.stats': { zh: '统计', en: 'Stats' },
  'tab.map': { zh: '地图', en: 'Map' },
  'tab.location': { zh: '定位', en: 'Loc' },
  'tab.sync': { zh: '同步', en: 'Sync' },
  'tab.settings': { zh: '设置', en: 'Set' },

  // 通用
  'common.save': { zh: '保存', en: 'Save' },
  'common.cancel': { zh: '取消', en: 'Cancel' },
  'common.delete': { zh: '删除', en: 'Delete' },
  'common.edit': { zh: '编辑', en: 'Edit' },
  'common.refresh': { zh: '刷新', en: 'Refresh' },
  'common.search': { zh: '搜索', en: 'Search' },
  'common.import': { zh: '导入', en: 'Import' },
  'common.export': { zh: '导出', en: 'Export' },
  'common.connect': { zh: '连接', en: 'Connect' },
  'common.disconnect': { zh: '断开', en: 'Disconnect' },
  'common.loading': { zh: '加载中…', en: 'Loading...' },
  'common.empty': { zh: '暂无数据', en: 'No data' },
  'common.confirm': { zh: '确认', en: 'OK' },

  // 日志
  'log.title': { zh: '通联日志', en: 'QSO Log' },
  'log.callsign': { zh: '呼号', en: 'Callsign' },
  'log.frequency': { zh: '频率 MHz', en: 'Freq MHz' },
  'log.mode': { zh: '模式', en: 'Mode' },
  'log.date': { zh: '日期', en: 'Date' },
  'log.time': { zh: '时间', en: 'Time' },
  'log.rst_sent': { zh: '发 RST', en: 'RST Sent' },
  'log.rst_recv': { zh: '收 RST', en: 'RST Recv' },
  'log.grid': { zh: '网格', en: 'Grid' },
  'log.name': { zh: '姓名', en: 'Name' },
  'log.comment': { zh: '备注', en: 'Comment' },
  'log.save_qso': { zh: '保存 QSO', en: 'Save QSO' },
  'log.total': { zh: '共', en: 'Total' },
  'log.records': { zh: '条记录', en: 'records' },
  'log.search_placeholder': { zh: '搜索呼号/网格/国家…', en: 'Search call/grid/country...' },
  'log.filter_band': { zh: '全部频段', en: 'All bands' },
  'log.filter_mode': { zh: '全部模式', en: 'All modes' },

  // 传播
  'prop.title': { zh: '传播预测', en: 'Propagation' },
  'prop.sfi': { zh: '太阳通量指数', en: 'Solar Flux Index' },
  'prop.k_index': { zh: 'K 指数', en: 'K Index' },
  'prop.a_index': { zh: 'A 指数', en: 'A Index' },
  'prop.sunspots': { zh: '黑子数', en: 'Sunspots' },
  'prop.band_forecast': { zh: '频段传播预测', en: 'Band Forecast' },
  'prop.day': { zh: '白天', en: 'Day' },
  'prop.night': { zh: '夜间', en: 'Night' },

  // FT8
  'ft8.message': { zh: '报文', en: 'Message' },
  'ft8.encode': { zh: '编码', en: 'Encode' },
  'ft8.play': { zh: '播放', en: 'Play' },
  'ft8.cat_tx': { zh: 'CAT 自动发射', en: 'CAT Auto TX' },
  'ft8.waterfall': { zh: '瀑布图', en: 'Waterfall' },
  'ft8.level': { zh: '电平', en: 'Level' },

  // 电台
  'radio.title': { zh: '电台控制', en: 'Radio Control' },
  'radio.brand': { zh: '品牌', en: 'Brand' },
  'radio.model': { zh: '型号', en: 'Model' },
  'radio.frequency': { zh: '频率', en: 'Frequency' },
  'radio.mode': { zh: '模式', en: 'Mode' },
  'radio.ptt': { zh: 'PTT 发射', en: 'PTT' },
  'radio.connection': { zh: '连接方式', en: 'Connection' },
  'radio.bluetooth': { zh: '蓝牙', en: 'Bluetooth' },
  'radio.usb': { zh: 'USB 串口', en: 'USB Serial' },
  'radio.wifi': { zh: 'WiFi TCP', en: 'WiFi TCP' },

  // 呼号
  'call.title': { zh: '呼号查询', en: 'Callsign Lookup' },
  'call.search': { zh: '查询', en: 'Lookup' },
  'call.country': { zh: '国家', en: 'Country' },
  'call.grid': { zh: '网格', en: 'Grid' },
  'call.distance': { zh: '距离', en: 'Distance' },
  'call.bearing': { zh: '方位', en: 'Bearing' },
  'call.history': { zh: '查询历史', en: 'History' },

  // 统计
  'stats.title': { zh: '通联统计', en: 'Statistics' },
  'stats.total_qso': { zh: '总通联', en: 'Total QSO' },
  'stats.dxcc_count': { zh: 'DXCC 实体', en: 'DXCC Entities' },
  'stats.vucc_count': { zh: 'VUCC 网格', en: 'VUCC Grids' },
  'stats.max_distance': { zh: '最远通联', en: 'Max Distance' },
  'stats.continents': { zh: '大洲分布', en: 'Continents' },
  'stats.band_mode': { zh: '频段×模式', en: 'Band×Mode' },
  'stats.top_dxcc': { zh: 'Top DXCC', en: 'Top DXCC' },
  'stats.top_grids': { zh: 'Top 网格', en: 'Top Grids' },

  // 地图
  'map.title': { zh: '地图通联', en: 'QSO Map' },
  'map.layer_qso': { zh: '通联', en: 'QSO' },
  'map.layer_dx': { zh: 'DX', en: 'DX' },
  'map.layer_sat': { zh: '卫星', en: 'Satellite' },
  'map.no_data': { zh: '暂无通联数据，录入带网格的 QSO 后即可在地图上显示', en: 'No QSO data. Add QSOs with grid to display on map' },

  // 定位
  'loc.title': { zh: '北斗定位', en: 'GPS Location' },
  'loc.locate': { zh: '获取定位', en: 'Locate' },
  'loc.latitude': { zh: '纬度', en: 'Latitude' },
  'loc.longitude': { zh: '经度', en: 'Longitude' },
  'loc.grid4': { zh: '四位网格', en: 'Grid (4-char)' },
  'loc.grid6': { zh: '六位网格', en: 'Grid (6-char)' },
  'loc.accuracy': { zh: '精度', en: 'Accuracy' },
  'loc.save_qth': { zh: '保存为本台 QTH', en: 'Save as Home QTH' },

  // 同步
  'sync.title': { zh: '云同步', en: 'Cloud Sync' },
  'sync.sync_all': { zh: '一键全部同步', en: 'Sync All' },
  'sync.lotw': { zh: 'LoTW (ARRL)', en: 'LoTW (ARRL)' },
  'sync.qrz': { zh: 'QRZ Logbook', en: 'QRZ Logbook' },
  'sync.clublog': { zh: 'ClubLog', en: 'ClubLog' },
  'sync.wavelog': { zh: 'Wavelog', en: 'Wavelog' },
  'sync.import_p12': { zh: '导入 .p12 证书', en: 'Import .p12' },
  'sync.verify_cert': { zh: '验证证书', en: 'Verify Cert' },
  'sync.sign_upload': { zh: '签名上传到 LoTW', en: 'Sign & Upload to LoTW' },

  // 设置
  'settings.title': { zh: '设置', en: 'Settings' },
  'settings.my_call': { zh: '本台呼号', en: 'My Callsign' },
  'settings.my_grid': { zh: '本台网格', en: 'My Grid' },
  'settings.language': { zh: '语言', en: 'Language' },
  'settings.backup': { zh: '数据备份', en: 'Backup' },
  'settings.about': { zh: '关于', en: 'About' },
  'settings.version': { zh: '版本', en: 'Version' },

  // DX Cluster
  'dx.title': { zh: 'DX Cluster', en: 'DX Cluster' },
  'dx.server': { zh: '服务器', en: 'Server' },
  'dx.login': { zh: '登录呼号', en: 'Login Call' },
  'dx.connect': { zh: '连接', en: 'Connect' },
  'dx.disconnect': { zh: '断开', en: 'Disconnect' },
  'dx.filter_band': { zh: '频段筛选', en: 'Band Filter' },
  'dx.search': { zh: '搜索呼号…', en: 'Search callsign...' },
  'dx.spots': { zh: '条 spot', en: 'spots' },

  // 卫星
  'sat.title': { zh: '卫星过境', en: 'Satellite Pass' },
  'sat.next_pass': { zh: '下次过境', en: 'Next Pass' },
  'sat.aos': { zh: 'AOS', en: 'AOS' },
  'sat.los': { zh: 'LOS', en: 'LOS' },
  'sat.max_el': { zh: '最大仰角', en: 'Max Elev' },
  'sat.uplink': { zh: '上行', en: 'Uplink' },
  'sat.downlink': { zh: '下行', en: 'Downlink' },
};

export class I18n {
  private static lang: Lang = 'zh';
  private static initialized: boolean = false;

  /** 初始化语言（从 preferences 读取） */
  static async init(ctx: common.UIAbilityContext): Promise<void> {
    if (I18n.initialized) return;
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const saved = p.getSync('app_lang', 'zh') as string;
    I18n.lang = saved === 'en' ? 'en' : 'zh';
    I18n.initialized = true;
  }

  /** 获取当前语言 */
  static getLang(): Lang {
    return I18n.lang;
  }

  /** 设置语言并持久化 */
  static async setLang(ctx: common.UIAbilityContext, lang: Lang): Promise<void> {
    I18n.lang = lang;
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('app_lang', lang);
    await p.flush();
  }

  /** 翻译 key 到当前语言 */
  static t(key: string): string {
    const entry: I18nEntry | undefined = STRINGS[key];
    if (entry === undefined) {
      return key;
    }
    return I18n.lang === 'zh' ? entry.zh : entry.en;
  }

  /** 是否中文 */
  static isZh(): boolean {
    return I18n.lang === 'zh';
  }

  /** 是否英文 */
  static isEn(): boolean {
    return I18n.lang === 'en';
  }
}
