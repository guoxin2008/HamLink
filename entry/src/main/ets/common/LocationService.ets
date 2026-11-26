/**
 * LocationService — 北斗/GPS 定位与网格定位服务
 * 调用鸿蒙 ohos.geoLocationManager 获取经纬度，
 * 转换为 Maidenhead 四位/六位网格定位
 */
import { geoLocationManager } from '@kit.LocationKit';
import { latLngToGrid, LatLng } from './GridLocator';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

export interface LocationResult {
  lat: number;
  lon: number;
  grid4: string;
  grid6: string;
  accuracy: number;
}

export class LocationService {

  /** 请求当前位置（北斗+GPS+Wi-Fi 融合定位） */
  static async getCurrentLocation(): Promise<LocationResult> {
    const location = await geoLocationManager.getCurrentLocation({
      priority: geoLocationManager.LocationRequestPriority.ACCURACY,
      scenario: geoLocationManager.LocationRequestScenario.NAVIGATION
    });
    const lat = location.latitude;
    const lon = location.longitude;
    return {
      lat: lat,
      lon: lon,
      grid4: latLngToGrid(lat, lon, 4),
      grid6: latLngToGrid(lat, lon, 6),
      accuracy: location.accuracy
    };
  }

  /** 保存本台网格定位到 preferences */
  static async saveHomeGrid(ctx: common.UIAbilityContext, grid: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('home_grid', grid);
    await p.flush();
  }

  /** 读取已保存的本台网格 */
  static async getHomeGrid(ctx: common.UIAbilityContext): Promise<string> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return p.getSync('home_grid', '') as string;
  }

  /** 保存本台经纬度 */
  static async saveHomeLatLng(ctx: common.UIAbilityContext, lat: number, lon: number): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('home_lat', lat.toString());
    await p.put('home_lon', lon.toString());
    await p.flush();
  }

  /** 保存本台呼号 */
  static async saveHomeCallsign(ctx: common.UIAbilityContext, callsign: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put('home_callsign', callsign.toUpperCase());
    await p.flush();
  }

  /** 读取已保存的本台呼号 */
  static async getHomeCallsign(ctx: common.UIAbilityContext): Promise<string> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    return p.getSync('home_callsign', '') as string;
  }

  /** 读取已保存的本台经纬度 */
  static async getHomeLatLng(ctx: common.UIAbilityContext): Promise<LatLng> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    const latStr = p.getSync('home_lat', '') as string;
    const lonStr = p.getSync('home_lon', '') as string;
    const lat = parseFloat(latStr);
    const lon = parseFloat(lonStr);
    if (isNaN(lat) || isNaN(lon)) {
      return { lat: 39.9042, lon: 116.4074 }; // 默认北京
    }
    return { lat: lat, lon: lon };
  }
}
