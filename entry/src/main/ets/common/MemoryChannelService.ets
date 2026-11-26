/**
 * MemoryChannelService — 电台记忆频道管理
 * 保存常用频率/模式/名称/备注，快速切换
 * 数据持久化到 preferences
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 记忆频道 */
export interface MemoryChannel {
  id: number;
  name: string;      // 频道名称 如 '20m FT8'
  freqMHz: number;   // 频率 MHz
  mode: string;      // 模式 USB/LSB/CW/FM/...
  band: string;      // 频段标识 如 '20m'
  note: string;      // 备注
  group: string;     // 分组 如 'FT8' 'SSB' 'CW' 'FM'
}

const PREF_NAME: string = 'hamlink_channels';
const KEY_CHANNELS: string = 'channels';
const KEY_NEXT_ID: string = 'next_id';

/** 内置默认频道 */
const DEFAULT_CHANNELS: MemoryChannel[] = [
  { id: 1, name: '160m FT8', freqMHz: 1.840, mode: 'USB', band: '160m', note: 'FT8 160m', group: 'FT8' },
  { id: 2, name: '80m FT8', freqMHz: 3.573, mode: 'USB', band: '80m', note: 'FT8 80m', group: 'FT8' },
  { id: 3, name: '40m FT8', freqMHz: 7.074, mode: 'USB', band: '40m', note: 'FT8 40m', group: 'FT8' },
  { id: 4, name: '30m FT8', freqMHz: 10.136, mode: 'USB', band: '30m', note: 'FT8 30m', group: 'FT8' },
  { id: 5, name: '20m FT8', freqMHz: 14.074, mode: 'USB', band: '20m', note: 'FT8 20m — 最活跃', group: 'FT8' },
  { id: 6, name: '17m FT8', freqMHz: 18.100, mode: 'USB', band: '17m', note: 'FT8 17m', group: 'FT8' },
  { id: 7, name: '15m FT8', freqMHz: 21.074, mode: 'USB', band: '15m', note: 'FT8 15m', group: 'FT8' },
  { id: 8, name: '12m FT8', freqMHz: 24.915, mode: 'USB', band: '12m', note: 'FT8 12m', group: 'FT8' },
  { id: 9, name: '10m FT8', freqMHz: 28.074, mode: 'USB', band: '10m', note: 'FT8 10m', group: 'FT8' },
  { id: 10, name: '6m FT8', freqMHz: 50.313, mode: 'USB', band: '6m', note: 'FT8 6m — VHF DX', group: 'FT8' },
  { id: 11, name: '2m FT8', freqMHz: 144.174, mode: 'USB', band: '2m', note: 'FT8 2m', group: 'FT8' },
  { id: 12, name: '20m SSB', freqMHz: 14.200, mode: 'USB', band: '20m', note: 'SSB 通话', group: 'SSB' },
  { id: 13, name: '40m SSB', freqMHz: 7.200, mode: 'LSB', band: '40m', note: 'SSB 通话', group: 'SSB' },
  { id: 14, name: '80m SSB', freqMHz: 3.800, mode: 'LSB', band: '80m', note: 'SSB 通话', group: 'SSB' },
  { id: 15, name: '15m SSB', freqMHz: 21.300, mode: 'USB', band: '15m', note: 'SSB 通话', group: 'SSB' },
  { id: 16, name: '10m SSB', freqMHz: 28.400, mode: 'USB', band: '10m', note: 'SSB 通话', group: 'SSB' },
  { id: 17, name: '20m CW', freqMHz: 14.025, mode: 'CW', band: '20m', note: 'CW', group: 'CW' },
  { id: 18, name: '40m CW', freqMHz: 7.025, mode: 'CW', band: '40m', note: 'CW', group: 'CW' },
  { id: 19, name: '80m CW', freqMHz: 3.525, mode: 'CW', band: '80m', note: 'CW', group: 'CW' },
  { id: 20, name: '2m FM', freqMHz: 145.500, mode: 'FM', band: '2m', note: 'FM Simplex', group: 'FM' },
  { id: 21, name: '70cm FM', freqMHz: 433.500, mode: 'FM', band: '70cm', note: 'FM Simplex', group: 'FM' },
  { id: 22, name: '20m WSPR', freqMHz: 14.0956, mode: 'USB', band: '20m', note: 'WSPR 信标', group: 'DATA' },
  { id: 23, name: '20m PSK', freqMHz: 14.070, mode: 'USB', band: '20m', note: 'PSK31', group: 'DATA' },
  { id: 24, name: '20m RTTY', freqMHz: 14.080, mode: 'USB', band: '20m', note: 'RTTY', group: 'DATA' },
];

export class MemoryChannelService {

  /** 加载所有频道（首次使用时初始化默认频道） */
  static async loadAll(ctx: common.UIAbilityContext): Promise<MemoryChannel[]> {
    const pref = await preferences.getPreferences(ctx, PREF_NAME);
    const json = await pref.get(KEY_CHANNELS, '');
    if (typeof json === 'string' && json !== '') {
      try {
        const arr: MemoryChannel[] = JSON.parse(json);
        if (arr.length > 0) {
          return arr;
        }
      } catch (e) {
        // 解析失败，使用默认
      }
    }
    // 首次初始化默认频道
    await pref.put(KEY_CHANNELS, JSON.stringify(DEFAULT_CHANNELS));
    await pref.put(KEY_NEXT_ID, 100);
    await pref.flush();
    return DEFAULT_CHANNELS;
  }

  /** 保存全部频道 */
  static async saveAll(ctx: common.UIAbilityContext, channels: MemoryChannel[]): Promise<void> {
    const pref = await preferences.getPreferences(ctx, PREF_NAME);
    await pref.put(KEY_CHANNELS, JSON.stringify(channels));
    await pref.flush();
  }

  /** 添加频道 */
  static async add(ctx: common.UIAbilityContext, ch: MemoryChannel): Promise<MemoryChannel[]> {
    const channels = await MemoryChannelService.loadAll(ctx);
    const pref = await preferences.getPreferences(ctx, PREF_NAME);
    const nextIdVal = await pref.get(KEY_NEXT_ID, 100);
    const nextId = typeof nextIdVal === 'number' ? nextIdVal : 100;
    ch.id = nextId;
    channels.push(ch);
    await pref.put(KEY_NEXT_ID, nextId + 1);
    await MemoryChannelService.saveAll(ctx, channels);
    return channels;
  }

  /** 更新频道 */
  static async update(ctx: common.UIAbilityContext, ch: MemoryChannel): Promise<MemoryChannel[]> {
    const channels = await MemoryChannelService.loadAll(ctx);
    for (let i = 0; i < channels.length; i++) {
      if (channels[i].id === ch.id) {
        channels[i] = ch;
        break;
      }
    }
    await MemoryChannelService.saveAll(ctx, channels);
    return channels;
  }

  /** 删除频道 */
  static async remove(ctx: common.UIAbilityContext, id: number): Promise<MemoryChannel[]> {
    let channels = await MemoryChannelService.loadAll(ctx);
    const newCh: MemoryChannel[] = [];
    for (let i = 0; i < channels.length; i++) {
      if (channels[i].id !== id) {
        newCh.push(channels[i]);
      }
    }
    channels = newCh;
    await MemoryChannelService.saveAll(ctx, channels);
    return channels;
  }

  /** 按分组获取 */
  static getByGroup(channels: MemoryChannel[], group: string): MemoryChannel[] {
    if (group === '全部' || group === '') {
      return channels;
    }
    const result: MemoryChannel[] = [];
    for (const ch of channels) {
      if (ch.group === group) {
        result.push(ch);
      }
    }
    return result;
  }

  /** 获取所有分组名称 */
  static getGroups(channels: MemoryChannel[]): string[] {
    const groups: string[] = ['全部'];
    for (const ch of channels) {
      let found = false;
      for (const g of groups) {
        if (g === ch.group) {
          found = true;
          break;
        }
      }
      if (!found) {
        groups.push(ch.group);
      }
    }
    return groups;
  }

  /** 从当前频率和模式快速创建频道 */
  static makeChannel(name: string, freqMHz: number, mode: string): MemoryChannel {
    const band = MemoryChannelService.guessBand(freqMHz);
    return {
      id: 0,
      name: name,
      freqMHz: freqMHz,
      mode: mode,
      band: band,
      note: '',
      group: MemoryChannelService.guessGroup(mode)
    };
  }

  /** 根据频率推算频段 */
  static guessBand(freqMHz: number): string {
    if (freqMHz >= 1.8 && freqMHz <= 2.0) return '160m';
    if (freqMHz >= 3.5 && freqMHz <= 4.0) return '80m';
    if (freqMHz >= 5.06 && freqMHz <= 5.45) return '60m';
    if (freqMHz >= 7.0 && freqMHz <= 7.3) return '40m';
    if (freqMHz >= 10.1 && freqMHz <= 10.15) return '30m';
    if (freqMHz >= 14.0 && freqMHz <= 14.35) return '20m';
    if (freqMHz >= 18.068 && freqMHz <= 18.168) return '17m';
    if (freqMHz >= 21.0 && freqMHz <= 21.45) return '15m';
    if (freqMHz >= 24.89 && freqMHz <= 24.99) return '12m';
    if (freqMHz >= 28.0 && freqMHz <= 29.7) return '10m';
    if (freqMHz >= 50.0 && freqMHz <= 54.0) return '6m';
    if (freqMHz >= 144.0 && freqMHz <= 146.0) return '2m';
    if (freqMHz >= 430.0 && freqMHz <= 440.0) return '70cm';
    if (freqMHz >= 1240.0 && freqMHz <= 1300.0) return '23cm';
    return '---';
  }

  /** 根据模式推算分组 */
  static guessGroup(mode: string): string {
    if (mode === 'CW') return 'CW';
    if (mode === 'FM') return 'FM';
    if (mode === 'LSB' || mode === 'USB' || mode === 'AM') return 'SSB';
    return 'DATA';
  }

  /** 格式化频率显示 */
  static formatFreq(freqMHz: number): string {
    if (freqMHz >= 100) {
      return freqMHz.toFixed(3) + ' MHz';
    } else if (freqMHz >= 10) {
      return freqMHz.toFixed(3) + ' MHz';
    } else {
      return freqMHz.toFixed(4) + ' MHz';
    }
  }
}
