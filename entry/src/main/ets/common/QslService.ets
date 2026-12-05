/**
 * QslService — QSL 电子卡片管理
 * 卡片设计模板、发送/接收/确认状态、本地数据库存储
 * 支持 eQSL 和传统 QSL 卡片追踪
 */
import { relationalStore } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { DbService } from './DbService';

/** QSL 卡片状态 */
export type QslStatus = 'pending' | 'sent' | 'received' | 'confirmed';

/** QSL 卡片类型 */
export type QslType = 'eqsl' | 'paper' | 'lotw' | 'clublog';

/** QSL 卡片记录 */
export interface QslCard {
  id: number;
  qsoId: number;
  callsign: string;
  date: string;
  band: string;
  mode: string;
  status: QslStatus;
  type: QslType;
  sentDate: string;
  receivedDate: string;
  // 卡片设计信息
  templateId: number;
  bgColor: string;
  message: string;
  rigInfo: string;
  qthInfo: string;
  createdAt: number;
}

/** 卡片模板 */
export interface QslTemplate {
  id: number;
  name: string;
  bgColor: string;
  textColor: string;
  borderColor: string;
  style: string;  // 'classic' | 'modern' | 'retro' | 'minimal'
}

/** 新建卡片数据包 */
export interface QslCardDraft {
  qsoId: number;
  callsign: string;
  date: string;
  band: string;
  mode: string;
  status: QslStatus;
  type: QslType;
  sentDate: string;
  receivedDate: string;
  templateId: number;
  bgColor: string;
  message: string;
  rigInfo: string;
  qthInfo: string;
}

/** 卡片统计 */
export interface QslStats {
  total: number;
  sent: number;
  received: number;
  confirmed: number;
}

/** 卡片模板预设 */
const TEMPLATES: QslTemplate[] = [
  { id: 0, name: '经典蓝', bgColor: '#1a3a5c', textColor: '#e6edf3', borderColor: '#3fb950', style: 'classic' },
  { id: 1, name: '火腿红', bgColor: '#8b0000', textColor: '#ffd700', borderColor: '#ffd700', style: 'retro' },
  { id: 2, name: '极简白', bgColor: '#f5f5f5', textColor: '#333333', borderColor: '#2f81f7', style: 'minimal' },
  { id: 3, name: '现代黑', bgColor: '#0d1117', textColor: '#3fb950', borderColor: '#a371f7', style: 'modern' },
  { id: 4, name: '日落橙', bgColor: '#ff6b35', textColor: '#ffffff', borderColor: '#ffd700', style: 'modern' },
  { id: 5, name: '森林绿', bgColor: '#1a4d2e', textColor: '#e6edf3', borderColor: '#3fb950', style: 'classic' },
];

export class QslService {

  /** 获取模板列表 */
  static getTemplates(): QslTemplate[] {
    return TEMPLATES;
  }

  /** 获取模板 */
  static getTemplate(id: number): QslTemplate {
    if (id >= 0 && id < TEMPLATES.length) {
      return TEMPLATES[id];
    }
    return TEMPLATES[0];
  }

  /** 初始化 QSL 表 */
  static async initQslTable(ctx: common.UIAbilityContext): Promise<void> {
    const store = await DbService.getStore(ctx);
    try {
      await store.executeSql(
        `CREATE TABLE IF NOT EXISTS qsl_card (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          qso_id INTEGER DEFAULT 0,
          callsign TEXT DEFAULT '',
          date TEXT DEFAULT '',
          band TEXT DEFAULT '',
          mode TEXT DEFAULT '',
          status TEXT DEFAULT 'pending',
          type TEXT DEFAULT 'eqsl',
          sent_date TEXT DEFAULT '',
          received_date TEXT DEFAULT '',
          template_id INTEGER DEFAULT 0,
          bg_color TEXT DEFAULT '#1a3a5c',
          message TEXT DEFAULT '',
          rig_info TEXT DEFAULT '',
          qth_info TEXT DEFAULT '',
          created_at INTEGER DEFAULT 0
        )`
      );
    } catch (_e) { /* 表已存在 */ }
  }

  /** 创建 QSL 卡片 */
  static async createCard(ctx: common.UIAbilityContext, card: QslCardDraft): Promise<number> {
    await QslService.initQslTable(ctx);
    const store = await DbService.getStore(ctx);
    const bucket: relationalStore.ValuesBucket = {
      'qso_id': card.qsoId,
      'callsign': card.callsign,
      'date': card.date,
      'band': card.band,
      'mode': card.mode,
      'status': card.status,
      'type': card.type,
      'sent_date': card.sentDate,
      'received_date': card.receivedDate,
      'template_id': card.templateId,
      'bg_color': card.bgColor,
      'message': card.message,
      'rig_info': card.rigInfo,
      'qth_info': card.qthInfo,
      'created_at': Date.now()
    };
    return await store.insert('qsl_card', bucket);
  }

  /** 加载全部卡片 */
  static async loadAllCards(ctx: common.UIAbilityContext): Promise<QslCard[]> {
    await QslService.initQslTable(ctx);
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qsl_card');
    pred.orderByDesc('id');
    const rs = await store.query(pred, [
      'id', 'qso_id', 'callsign', 'date', 'band', 'mode', 'status', 'type',
      'sent_date', 'received_date', 'template_id', 'bg_color', 'message',
      'rig_info', 'qth_info', 'created_at'
    ]);
    const cards: QslCard[] = [];
    while (rs.goToNextRow()) {
      const card: QslCard = {
        id: rs.getLong(rs.getColumnIndex('id')),
        qsoId: rs.getLong(rs.getColumnIndex('qso_id')),
        callsign: rs.getString(rs.getColumnIndex('callsign')),
        date: rs.getString(rs.getColumnIndex('date')),
        band: rs.getString(rs.getColumnIndex('band')),
        mode: rs.getString(rs.getColumnIndex('mode')),
        status: rs.getString(rs.getColumnIndex('status')) as QslStatus,
        type: rs.getString(rs.getColumnIndex('type')) as QslType,
        sentDate: rs.getString(rs.getColumnIndex('sent_date')),
        receivedDate: rs.getString(rs.getColumnIndex('received_date')),
        templateId: rs.getLong(rs.getColumnIndex('template_id')),
        bgColor: rs.getString(rs.getColumnIndex('bg_color')),
        message: rs.getString(rs.getColumnIndex('message')),
        rigInfo: rs.getString(rs.getColumnIndex('rig_info')),
        qthInfo: rs.getString(rs.getColumnIndex('qth_info')),
        createdAt: rs.getLong(rs.getColumnIndex('created_at'))
      };
      cards.push(card);
    }
    rs.close();
    return cards;
  }

  /** 更新卡片状态（保留已记录的发送/接收日期，仅在新阶段补齐） */
  static async updateStatus(ctx: common.UIAbilityContext, id: number, status: QslStatus): Promise<void> {
    const store = await DbService.getStore(ctx);
    // 读取现有日期，避免状态流转时把已记录的日期抹掉
    const predQuery = new relationalStore.RdbPredicates('qsl_card');
    predQuery.equalTo('id', id);
    let sentDate = '';
    let receivedDate = '';
    const rs = await store.query(predQuery, ['sent_date', 'received_date']);
    if (rs.goToNextRow()) {
      sentDate = rs.getString(rs.getColumnIndex('sent_date'));
      receivedDate = rs.getString(rs.getColumnIndex('received_date'));
    }
    rs.close();
    const today = QslService.todayStr();
    if ((status === 'sent' || status === 'confirmed') && sentDate === '') {
      sentDate = today;
    }
    if ((status === 'received' || status === 'confirmed') && receivedDate === '') {
      receivedDate = today;
    }
    const pred = new relationalStore.RdbPredicates('qsl_card');
    pred.equalTo('id', id);
    const bucket: relationalStore.ValuesBucket = {
      'status': status,
      'sent_date': sentDate,
      'received_date': receivedDate
    };
    await store.update(bucket, pred);
  }

  /** 删除卡片 */
  static async deleteCard(ctx: common.UIAbilityContext, id: number): Promise<void> {
    const store = await DbService.getStore(ctx);
    const pred = new relationalStore.RdbPredicates('qsl_card');
    pred.equalTo('id', id);
    await store.delete(pred);
  }

  /** 统计 */
  static async getStats(ctx: common.UIAbilityContext): Promise<QslStats> {
    await QslService.initQslTable(ctx);
    const store = await DbService.getStore(ctx);
    let total = 0;
    let sent = 0;
    let received = 0;
    let confirmed = 0;
    const rsTotal = await store.querySql('SELECT COUNT(*) as c FROM qsl_card');
    if (rsTotal.goToNextRow()) total = rsTotal.getLong(rsTotal.getColumnIndex('c'));
    rsTotal.close();
    const rsSent = await store.querySql("SELECT COUNT(*) as c FROM qsl_card WHERE status IN ('sent','confirmed')");
    if (rsSent.goToNextRow()) sent = rsSent.getLong(rsSent.getColumnIndex('c'));
    rsSent.close();
    const rsRecv = await store.querySql("SELECT COUNT(*) as c FROM qsl_card WHERE status IN ('received','confirmed')");
    if (rsRecv.goToNextRow()) received = rsRecv.getLong(rsRecv.getColumnIndex('c'));
    rsRecv.close();
    const rsConf = await store.querySql("SELECT COUNT(*) as c FROM qsl_card WHERE status='confirmed'");
    if (rsConf.goToNextRow()) confirmed = rsConf.getLong(rsConf.getColumnIndex('c'));
    rsConf.close();
    const stats: QslStats = {
      total: total,
      sent: sent,
      received: received,
      confirmed: confirmed
    };
    return stats;
  }

  /** 今日日期字符串 */
  static todayStr(): string {
    const d = new Date();
    const pad = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return d.getFullYear().toString() + pad(d.getMonth() + 1) + pad(d.getDate());
  }

  /** 状态文字 */
  static statusText(status: QslStatus): string {
    switch (status) {
      case 'pending': return '待发';
      case 'sent': return '已发';
      case 'received': return '已收';
      case 'confirmed': return '已确认';
      default: return status;
    }
  }

  /** 状态颜色 */
  static statusColor(status: QslStatus): ResourceColor {
    switch (status) {
      case 'pending': return $r('app.color.text_secondary');
      case 'sent': return $r('app.color.accent');
      case 'received': return $r('app.color.warning');
      case 'confirmed': return $r('app.color.success');
      default: return $r('app.color.text_secondary');
    }
  }

  /** 类型文字 */
  static typeText(type: QslType): string {
    switch (type) {
      case 'eqsl': return 'eQSL';
      case 'paper': return '纸质';
      case 'lotw': return 'LoTW';
      case 'clublog': return 'ClubLog';
      default: return type;
    }
  }
}
