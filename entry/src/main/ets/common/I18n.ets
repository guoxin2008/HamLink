/**
 * I18n — 多语言国际化管理器
 * 支持中英文切换，语言偏好持久化存储
 * 所有页面通过 I18n.t('key') 获取当前语言的文本
 * v1.0.2：
 *   - init() 时恢复保存的语言并同步到系统级应用语言（i18n.System.setAppPreferredLanguage）
 *   - 切换时写入 AppStorage('app_lang')，页面用 @StorageProp + @Watch 即时刷新
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';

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

  // 页面标题（NavDestination）
  'title.morse': { zh: '电码练习', en: 'Morse Practice' },
  'title.cwdecoder': { zh: 'CW 解码器', en: 'CW Decoder' },
  'title.ft8trcv': { zh: '数字通联', en: 'Digital Modes' },
  'title.radio': { zh: '电台控制', en: 'Radio Control' },
  'title.exam': { zh: '考试练习', en: 'Exam Practice' },
  'title.dxcluster': { zh: 'DX Cluster', en: 'DX Cluster' },
  'title.callsign': { zh: '呼号查询', en: 'Callsign Lookup' },
  'title.rbn': { zh: 'RBN 监测', en: 'RBN Monitor' },
  'title.propagation': { zh: '传播预测', en: 'Propagation' },
  'title.satellite': { zh: '卫星过境', en: 'Satellite Passes' },
  'title.log': { zh: '通联日志', en: 'QSO Log' },
  'title.contest': { zh: '竞赛模式', en: 'Contest Mode' },
  'title.contestcal': { zh: '竞赛日历', en: 'Contest Calendar' },
  'title.qsl': { zh: 'QSL 卡片', en: 'QSL Cards' },
  'title.stats': { zh: '统计分析', en: 'Statistics' },
  'title.map': { zh: '通联地图', en: 'QSO Map' },
  'map.attribution': {
    zh: '底图依据：自然资源部标准地图服务绘制',
    en: 'Basemap drawn per the Standard Map Service, Ministry of Natural Resources of PRC'
  },
  'title.location': { zh: '定位工具', en: 'Location' },
  'title.sync': { zh: '云同步', en: 'Cloud Sync' },
  'title.antenna': { zh: '天线计算器', en: 'Antenna Calculator' },
  'title.bandplan': { zh: '频段计划', en: 'Band Plan' },
  'title.clock': { zh: '世界时钟', en: 'World Clock' },
  'title.aprs': { zh: 'APRS', en: 'APRS' },
  'title.sotapota': { zh: 'SOTA / POTA / IOTA', en: 'SOTA / POTA / IOTA' },
  'title.settings': { zh: '设置', en: 'Settings' },

  // 首页
  'home.app_name': { zh: '业余无线电工具箱', en: 'Amateur Radio Toolbox' },
  'home.map_card': { zh: '通联地图', en: 'QSO Map' },
  'home.qso_unit': { zh: ' 条通联 · ', en: ' QSOs · ' },
  'home.grid_unit': { zh: ' 个网格', en: ' grids' },
  'home.expand_map': { zh: '展开大图 ›', en: 'Open full map ›' },
  'home.group.tools': { zh: '通联工具', en: 'Operating' },
  'home.group.obs': { zh: '观测数据', en: 'Spotting' },
  'home.group.records': { zh: '记录管理', en: 'Logging' },
  'home.group.aux': { zh: '辅助工具', en: 'Utilities' },
  'home.group.settings': { zh: '设置', en: 'Settings' },
  'feat.morse': { zh: '电码练习', en: 'Morse Practice' },
  'feat.morse.desc': { zh: '摩尔斯收发训练', en: 'CW send & receive drills' },
  'feat.cwdecoder': { zh: 'CW 解码', en: 'CW Decoder' },
  'feat.cwdecoder.desc': { zh: '音频实时抄收', en: 'Live audio decode' },
  'feat.ft8trcv': { zh: '数字通联', en: 'Digital Modes' },
  'feat.ft8trcv.desc': { zh: 'FT8 · FT4 · FT2 数字模式', en: 'FT8 / FT4 / FT2' },
  'feat.radio': { zh: '电台控制', en: 'Radio Control' },
  'feat.radio.desc': { zh: 'ICOM WLAN 控制', en: 'ICOM WLAN control' },
  'feat.aprs': { zh: 'APRS', en: 'APRS' },
  'feat.aprs.desc': { zh: '位置信标与消息', en: 'Beacon & messages' },
  'feat.sotapota': { zh: 'SOTA/POTA', en: 'SOTA/POTA' },
  'feat.sotapota.desc': { zh: '户外激活管理', en: 'Outdoor activations' },
  'home.group.sstv': { zh: 'SSTV 慢扫描电视', en: 'SSTV' },
  'feat.sstvencode': { zh: 'SSTV 编码', en: 'SSTV Encoder' },
  'feat.sstvencode.desc': { zh: '图片转 SSTV 音频', en: 'Image to SSTV audio' },
  'feat.sstvdecode': { zh: 'SSTV 解码', en: 'SSTV Decoder' },
  'feat.sstvdecode.desc': { zh: '音频实时解出图像', en: 'Decode audio to image' },
  'feat.sstvspectrum': { zh: '频谱分析', en: 'Spectrum' },
  'feat.sstvspectrum.desc': { zh: 'FFT 实时频谱', en: 'Live FFT spectrum' },
  'feat.dxcluster': { zh: 'DX 集群', en: 'DX Cluster' },
  'feat.dxcluster.desc': { zh: '实时 Spot 信息', en: 'Live spots' },
  'feat.rbn': { zh: 'RBN 监测', en: 'RBN' },
  'feat.rbn.desc': { zh: '信号被抄收反馈', en: 'Who heard you' },
  'feat.propagation': { zh: '传播预测', en: 'Propagation' },
  'feat.propagation.desc': { zh: 'SFI / K 指数', en: 'SFI / K index' },
  'feat.satellite': { zh: '卫星过境', en: 'Satellites' },
  'feat.satellite.desc': { zh: '过境时间预报', en: 'Pass predictions' },
  'feat.contestcal': { zh: '竞赛日历', en: 'Contest Calendar' },
  'feat.contestcal.desc': { zh: '全年赛事安排', en: 'Year-round events' },
  'feat.clock': { zh: '世界时钟', en: 'World Clock' },
  'feat.clock.desc': { zh: 'UTC / 日出日落', en: 'UTC & sunrise' },
  'feat.log': { zh: '通联日志', en: 'QSO Log' },
  'feat.log.desc': { zh: 'QSO 录入管理', en: 'Log entry & manage' },
  'feat.contest': { zh: '竞赛模式', en: 'Contest' },
  'feat.contest.desc': { zh: '快速录入计分', en: 'Fast entry & score' },
  'feat.qsl': { zh: 'QSL 卡片', en: 'QSL Cards' },
  'feat.qsl.desc': { zh: '卡片生成导出', en: 'Design & export' },
  'feat.stats': { zh: '统计分析', en: 'Statistics' },
  'feat.stats.desc': { zh: '通联数据统计', en: 'QSO analytics' },
  'feat.callsign': { zh: '呼号查询', en: 'Callsign' },
  'feat.callsign.desc': { zh: '呼号数据库检索', en: 'Callsign database' },
  'feat.exam': { zh: '考试练习', en: 'Exam Prep' },
  'feat.exam.desc': { zh: 'HamCQ 验证题库', en: 'HamCQ question bank' },
  'feat.antenna': { zh: '天线计算', en: 'Antenna Calc' },
  'feat.antenna.desc': { zh: '振子尺寸计算', en: 'Element dimensions' },
  'feat.map': { zh: '通联地图', en: 'QSO Map' },
  'feat.map.desc': { zh: 'QSO 分布地图', en: 'QSO distribution' },
  'feat.location': { zh: '定位工具', en: 'Location' },
  'feat.location.desc': { zh: '网格坐标定位', en: 'Grid locator' },
  'feat.sync': { zh: '云同步', en: 'Cloud Sync' },
  'feat.sync.desc': { zh: 'eQSL / LOTW', en: 'eQSL / LoTW' },
  'feat.bandplan': { zh: '频段计划', en: 'Band Plan' },
  'feat.bandplan.desc': { zh: 'IARU 频段查询', en: 'IARU bands' },
  'feat.settings': { zh: '设置', en: 'Settings' },
  'feat.settings.desc': { zh: '本台信息 / 偏好', en: 'Station & prefs' },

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

  // 设置页
  'settings.title': { zh: '设置', en: 'Settings' },
  'settings.my_call': { zh: '本台呼号', en: 'My Callsign' },
  'settings.my_grid': { zh: '本台网格', en: 'My Grid' },
  'settings.language': { zh: '语言', en: 'Language' },
  'settings.backup': { zh: '数据备份', en: 'Backup' },
  'settings.about': { zh: '关于', en: 'About' },
  'settings.version': { zh: '版本', en: 'Version' },
  'set.station': { zh: '本台信息', en: 'Station Info' },
  'set.callsign_ph': { zh: '本台呼号（如 BG1ABC）', en: 'Callsign (e.g. BG1ABC)' },
  'set.grid_ph': { zh: '本台网格（如 OM89wx）', en: 'Grid (e.g. OM89wx)' },
  'set.locate_hint': { zh: '可在「定位」页用北斗自动获取网格', en: 'Auto-locate via BeiDou on the Location page' },
  'set.saved': { zh: '设置已保存', en: 'Settings saved' },
  'set.data': { zh: '数据管理', en: 'Data' },
  'set.backup_row': { zh: '通联记录备份', en: 'QSO Backup' },
  'set.export_adif': { zh: '导出 ADIF', en: 'Export ADIF' },
  'set.backup_hint': { zh: '导出的 ADIF 文件可用于在其他日志软件中导入恢复，或上传到云端同步平台', en: 'Exported ADIF can be imported into other loggers or uploaded to cloud sync services' },
  'set.lang_title': { zh: '语言 / Language', en: 'Language / 语言' },
  'set.sync_status': { zh: '同步状态', en: 'Sync Status' },
  'set.sync_hint1': { zh: '在「同步」页配置 LoTW / QRZ / ClubLog / Wavelog 凭据', en: 'Set up LoTW / QRZ / ClubLog / Wavelog credentials on the Sync page' },
  'set.sync_hint2': { zh: '配置后可一键同步全部 QSO 到四个平台', en: 'Then sync all QSOs to the four platforms in one tap' },
  'set.collapse': { zh: '收起', en: 'Collapse' },
  'set.expand': { zh: '展开', en: 'Expand' },
  'set.tagline': { zh: '鸿蒙原生业余无线电通联管理平台', en: 'HarmonyOS-native ham radio logbook platform' },
  'set.features': { zh: '功能：电码训练 | FT8 编解码 | 呼号查询 | 传播预测 | 通联日志 | 统计分析 | 地图通联 | 北斗定位 | 四路云同步 | CAT 控制 | DX Cluster | 卫星预报 | ADIF 导入导出 | 多语言', en: 'Features: Morse | FT8 codec | Lookup | Propagation | Logbook | Stats | Map | BeiDou | 4-way sync | CAT | DX Cluster | Satellites | ADIF | Multi-language' },
  'set.about_engine': { zh: 'FT8 编解码引擎：ft8_lib (MIT)', en: 'FT8 codec: ft8_lib (MIT)' },
  'set.about_lotw': { zh: 'LoTW 签名：OpenSSL RSA SHA-1', en: 'LoTW signing: OpenSSL RSA SHA-1' },
  'set.about_sources': { zh: '数据源：HamQTH / hamqsl / QRZ / ClubLog / Wavelog / ARRL LoTW', en: 'Data: HamQTH / hamqsl / QRZ / ClubLog / Wavelog / ARRL LoTW' },
  'set.switched_zh': { zh: '已切换为中文', en: 'Switched to Chinese' },
  'set.switched_en': { zh: '已切换为英文', en: 'Switched to English' },
  'set.exp_title': { zh: '实验功能', en: 'Experimental Features' },
  'set.exp_cat': { zh: 'CAT 电台控制', en: 'CAT Radio Control' },
  'set.exp_cat_hint': { zh: '开启后可在「电台」页及 DX Cluster、卫星跟踪、FT8 中使用 CAT 控制', en: 'Enable CAT control on Radio, DX Cluster, Satellite tracking and FT8 pages' },
  'set.exp_cat_on': { zh: '已开启 CAT 实验功能', en: 'CAT experimental feature enabled' },
  'set.exp_cat_off': { zh: '已关闭 CAT 实验功能', en: 'CAT experimental feature disabled' },
  'cat.exp_disabled_title': { zh: 'CAT 实验功能未开启', en: 'CAT Experimental Feature Disabled' },
  'cat.exp_disabled_hint': { zh: 'CAT 电台控制为实验功能。请前往「设置 → 实验功能」开启后使用。', en: 'CAT radio control is an experimental feature. Enable it in Settings → Experimental Features first.' },
  'set.backup_done_prefix': { zh: '已备份 ', en: 'Backed up ' },
  'set.backup_done_suffix': { zh: ' 条到 ', en: ' QSOs to ' },
  'set.backup_fail': { zh: '备份失败: ', en: 'Backup failed: ' },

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

  /** 系统级应用语言标签 */
  private static sysTag(lang: Lang): string {
    return lang === 'zh' ? 'zh-Hans' : 'en-US';
  }

  /** 初始化语言（从 preferences 读取并应用） */
  static async init(ctx: common.UIAbilityContext): Promise<void> {
    if (I18n.initialized) {
      return;
    }
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const saved = p.getSync('app_lang', 'zh') as string;
    I18n.lang = saved === 'en' ? 'en' : 'zh';
    I18n.initialized = true;
    I18n.apply();
  }

  /** 应用语言：同步系统级应用语言 + 写 AppStorage 供页面 @StorageProp 响应 */
  private static apply(): void {
    try {
      i18n.System.setAppPreferredLanguage(I18n.sysTag(I18n.lang));
    } catch (_e) {
      // 部分环境不支持时忽略，仅影响系统级语言
    }
    AppStorage.setOrCreate('app_lang', I18n.lang);
  }

  /** 获取当前语言 */
  static getLang(): Lang {
    return I18n.lang;
  }

  /** 设置语言并持久化 */
  static async setLang(ctx: common.UIAbilityContext, lang: Lang): Promise<void> {
    I18n.lang = lang;
    I18n.initialized = true;
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('app_lang', lang);
    await p.flush();
    I18n.apply();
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
