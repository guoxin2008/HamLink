/**
 * 桌面服务卡片 FormExtensionAbility（v0.8.0 新增）
 * HamLinkCard（2x2 太阳活动仪表盘）的生命周期管理：
 * - onAddForm：登记 formId，先返回占位数据，再异步读缓存/拉新刷新卡片
 * - onUpdateForm：读缓存刷新 + 后台拉新
 * - onRemoveForm：从 formId 列表移除
 * 注意 FormExtensionAbility 创建后 10 秒无操作会被清理，回调内避免耗时同步操作
 */
import { FormExtensionAbility, formBindingData, formProvider } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { SpaceWeatherService } from '../common/SpaceWeatherService';
import { preferences } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';

const TAG = 'HamLinkWidget';

export default class HamLinkWidgetAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    // 立即返回空占位（同步要求），随后异步刷新
    const params = want.parameters;
    let formId = '';
    if (params !== undefined) {
      const v = params['ohos.extra.param.key.form_identity'];
      if (typeof v === 'string') {
        formId = v;
      }
    }
    hilog.info(0x0000, TAG, 'onAddForm formId=%{public}s', formId);
    this.trackFormId(formId, true);
    this.refresh(formId, true);
    return formBindingData.createFormBindingData({});
  }

  onUpdateForm(formId: string): void {
    hilog.info(0x0000, TAG, 'onUpdateForm formId=%{public}s', formId);
    this.refresh(formId, false);
  }

  onRemoveForm(formId: string): void {
    hilog.info(0x0000, TAG, 'onRemoveForm formId=%{public}s', formId);
    this.trackFormId(formId, false);
  }

  /** 维护已添加卡片的 formId 持久化列表（widget_form_ids，逗号分隔） */
  private trackFormId(formId: string, add: boolean): void {
    if (formId === '') {
      return;
    }
    preferences.getPreferences(this.context, 'hamlink_settings').then((p) => {
      const raw = p.getSync('widget_form_ids', '') as string;
      let ids: string[] = [];
      if (raw !== '') {
        const parts = raw.split(',');
        for (const s of parts) {
          if (s !== '') {
            ids.push(s);
          }
        }
      }
      if (add) {
        if (!ids.includes(formId)) {
          ids.push(formId);
        }
      } else {
        ids = ids.filter((s: string): boolean => s !== formId);
      }
      return p.put('widget_form_ids', ids.join(',')).then(() => p.flush());
    }).catch((e: BusinessError) => {
      hilog.warn(0x0000, TAG, 'trackFormId failed: %{public}s', e.message);
    });
  }

  /**
   * 刷新指定卡片：先推缓存，再按需后台拉取最新数据推送全部卡片
   * @param fetchRemote 是否在推完缓存后再拉取网络数据（新增卡片时拉一次）
   */
  private refresh(formId: string, fetchRemote: boolean): void {
    if (formId === '') {
      return;
    }
    SpaceWeatherService.getCache(this.context).then((data) => {
      const formObj = formBindingData.createFormBindingData(SpaceWeatherService.toRecord(data));
      return formProvider.updateForm(formId, formObj);
    }).then(() => {
      if (fetchRemote) {
        return SpaceWeatherService.fetchAndCache(this.context).then((data) => {
          if (data !== null) {
            return SpaceWeatherService.pushToWidgets(this.context, data);
          }
          return Promise.resolve<void>(undefined);
        });
      }
      return Promise.resolve<void>(undefined);
    }).catch((e: BusinessError) => {
      hilog.warn(0x0000, TAG, 'refresh failed: %{public}s', e.message);
    });
  }
}
