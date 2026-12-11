/**
 * 功能目录：底部标签分组的唯一定义源
 * 首页仪表盘与各分类标签页共用，避免重复维护
 */
import { I18n } from './I18n';

export interface FeatureItem {
  name: string;
  route: string;
  icon: string;
  desc: string;
}

export interface FeatureGroup {
  title: string;
  icon: string;
  items: FeatureItem[];
}

function item(nameKey: string, route: string, icon: string, descKey: string): FeatureItem {
  const it: FeatureItem = {
    name: I18n.t(nameKey),
    route: route,
    icon: icon,
    desc: I18n.t(descKey)
  };
  return it;
}

/** 首页快捷入口（仪表盘下方 2×2） */
export function buildQuickItems(): FeatureItem[] {
  return [
    item('feat.ft8trcv', 'ft8trcv', '📡', 'feat.ft8trcv.desc'),
    item('feat.cwdecoder', 'cwdecoder', '🎧', 'feat.cwdecoder.desc'),
    item('feat.log', 'log', '📖', 'feat.log.desc'),
    item('feat.map', 'map', '🗺️', 'feat.map.desc')
  ];
}

/** 分类标签页的功能分组 */
export function buildCategoryGroups(category: string): FeatureGroup[] {
  if (category === 'comm') {
    return [
      {
        title: I18n.t('home.group.tools'),
        icon: '📡',
        items: [
          item('feat.morse', 'morse', '📢', 'feat.morse.desc'),
          item('feat.cwdecoder', 'cwdecoder', '🎧', 'feat.cwdecoder.desc'),
          item('feat.ft8trcv', 'ft8trcv', '📡', 'feat.ft8trcv.desc'),
          item('feat.radio', 'radio', '📻', 'feat.radio.desc'),
          item('feat.aprs', 'aprs', '🧭', 'feat.aprs.desc'),
          item('feat.sotapota', 'sotapota', '⛰️', 'feat.sotapota.desc')
        ]
      },
      {
        title: I18n.t('home.group.sstv'),
        icon: '📺',
        items: [
          item('feat.sstvencode', 'sstvencode', '🖼️', 'feat.sstvencode.desc'),
          item('feat.sstvdecode', 'sstvdecode', '📷', 'feat.sstvdecode.desc'),
          item('feat.sstvspectrum', 'sstvspectrum', '📊', 'feat.sstvspectrum.desc')
        ]
      }
    ];
  }
  if (category === 'obs') {
    return [
      {
        title: I18n.t('home.group.obs'),
        icon: '🌍',
        items: [
          item('feat.dxcluster', 'dxcluster', '🌐', 'feat.dxcluster.desc'),
          item('feat.rbn', 'rbn', '🛰️', 'feat.rbn.desc'),
          item('feat.propagation', 'propagation', '☀️', 'feat.propagation.desc'),
          item('feat.satellite', 'satellite', '🛰️', 'feat.satellite.desc'),
          item('feat.contestcal', 'contestcal', '📅', 'feat.contestcal.desc'),
          item('feat.clock', 'clock', '🕐', 'feat.clock.desc')
        ]
      }
    ];
  }
  if (category === 'record') {
    return [
      {
        title: I18n.t('home.group.records'),
        icon: '📒',
        items: [
          item('feat.log', 'log', '📖', 'feat.log.desc'),
          item('feat.contest', 'contest', '🏆', 'feat.contest.desc'),
          item('feat.qsl', 'qsl', '🖼️', 'feat.qsl.desc'),
          item('feat.stats', 'stats', '📊', 'feat.stats.desc'),
          item('feat.sync', 'sync', '☁️', 'feat.sync.desc')
        ]
      }
    ];
  }
  // more
  return [
    {
      title: I18n.t('home.group.aux'),
      icon: '🧰',
      items: [
        item('feat.callsign', 'callsign', '🪪', 'feat.callsign.desc'),
        item('feat.exam', 'exam', '🎓', 'feat.exam.desc'),
        item('feat.antenna', 'antenna', '📐', 'feat.antenna.desc'),
        item('feat.map', 'map', '🗺️', 'feat.map.desc'),
        item('feat.location', 'location', '📍', 'feat.location.desc'),
        item('feat.bandplan', 'bandplan', '🎚️', 'feat.bandplan.desc')
      ]
    },
    {
      title: I18n.t('home.group.settings'),
      icon: '⚙️',
      items: [
        item('feat.settings', 'settings', '⚙️', 'feat.settings.desc')
      ]
    }
  ];
}
