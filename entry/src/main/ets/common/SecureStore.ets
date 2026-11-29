/**
 * 敏感凭据安全存储（v0.9.1 新增，AssetStore Kit 关键资产存储服务）
 * 密码 / API Key / 证书口令等敏感数据写入系统关键资产（安全环境加密存储），不再明文放 Preferences：
 * - 读取：Asset 优先；若 Asset 无记录而旧明文存在，自动迁移并删除明文
 * - 写入：Asset 优先，成功后清除旧明文；Asset 服务不可用或数据超限时回退 Preferences（保证功能可用）
 * - 空值写入即删除（Asset 与明文同步清理）
 */
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG = 'SecureStore';
/** 关键资产错误码：未找到 */
const ERR_NOT_FOUND = 24000002;
/** 关键资产错误码：已存在 */
const ERR_ALREADY_EXISTS = 24000003;

export class SecureStore {
  private static encoder: util.TextEncoder = new util.TextEncoder();
  private static decoder: util.TextDecoder = util.TextDecoder.create('utf-8');

  /**
   * 读取敏感凭据
   * Asset 优先；无记录时自动迁移旧 Preferences 明文；服务异常时回退读明文
   */
  static async get(ctx: common.Context, key: string): Promise<string> {
    const query: asset.AssetMap = new Map();
    query.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    try {
      const res = await asset.query(query);
      if (res.length > 0) {
        const secret = res[0].get(asset.Tag.SECRET);
        if (secret instanceof Uint8Array) {
          return SecureStore.decoder.decodeToString(secret);
        }
      }
      return '';
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === ERR_NOT_FOUND) {
        // Asset 无记录：尝试从旧明文迁移
        const legacy = await SecureStore.readPref(ctx, key);
        if (legacy !== '') {
          try {
            await SecureStore.addToAsset(key, legacy);
            await SecureStore.deletePref(ctx, key);
          } catch (e2) {
            hilog.warn(0x0000, TAG, 'migrate %{public}s failed', key);
          }
        }
        return legacy;
      }
      // 服务异常：回退读明文
      hilog.warn(0x0000, TAG, 'query failed %{public}d, fallback', err.code);
      return await SecureStore.readPref(ctx, key);
    }
  }

  /**
   * 写入敏感凭据
   * Asset 优先，成功后清除旧明文；失败回退 Preferences
   */
  static async put(ctx: common.Context, key: string, value: string): Promise<void> {
    if (value === '') {
      await SecureStore.removeFromAsset(key);
      await SecureStore.deletePref(ctx, key);
      return;
    }
    try {
      await SecureStore.addToAsset(key, value);
      await SecureStore.deletePref(ctx, key);
    } catch (e) {
      const err = e as BusinessError;
      hilog.warn(0x0000, TAG, 'put %{public}s failed %{public}d, fallback', key, err.code);
      await SecureStore.writePref(ctx, key, value);
    }
  }

  /** 新增（已存在则更新） */
  private static async addToAsset(key: string, value: string): Promise<void> {
    const attr: asset.AssetMap = new Map();
    attr.set(asset.Tag.SECRET, SecureStore.encoder.encodeInto(value));
    attr.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
    attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
    try {
      await asset.add(attr);
    } catch (e) {
      const err = e as BusinessError;
      if (err.code === ERR_ALREADY_EXISTS) {
        const q: asset.AssetMap = new Map();
        q.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
        const upd: asset.AssetMap = new Map();
        upd.set(asset.Tag.SECRET, SecureStore.encoder.encodeInto(value));
        await asset.update(q, upd);
      } else {
        throw new Error('asset add failed: ' + err.code.toString());
      }
    }
  }

  /** 删除关键资产（不存在或服务异常时忽略） */
  private static async removeFromAsset(key: string): Promise<void> {
    try {
      const q: asset.AssetMap = new Map();
      q.set(asset.Tag.ALIAS, SecureStore.encoder.encodeInto(key));
      await asset.remove(q);
    } catch (e) {
      // 忽略
    }
  }

  private static async readPref(ctx: common.Context, key: string): Promise<string> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      return p.getSync(key, '') as string;
    } catch (e) {
      return '';
    }
  }

  private static async writePref(ctx: common.Context, key: string, value: string): Promise<void> {
    const p = await preferences.getPreferences(ctx, 'hamlink_settings');
    await p.put(key, value);
    await p.flush();
  }

  private static async deletePref(ctx: common.Context, key: string): Promise<void> {
    try {
      const p = await preferences.getPreferences(ctx, 'hamlink_settings');
      await p.delete(key);
      await p.flush();
    } catch (e) {
      // 忽略
    }
  }
}
