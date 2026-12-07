/**
 * 做什么：仅调试开关（模拟渲染 `mockRender`）的持久化，及既有生产配置的薄兼容转发层。
 * 依赖谁：@kit.ArkData(preferences)、@kit.AbilityKit(common)、services/settingsService。
 * 被谁用：EditorVM、EntryAbility、S0Splash、OnboardingPage、S6Settings、batchExport、exportService。
 *
 * 模拟器上 `spk_engine_create` 必然失败，成功路径（重印、撤销、进度条）在
 * 真机外无法验证。开关打开后 EditorVM 完全绕开 NAPI，用本地生成的渐变帧
 * 走同一条状态机。默认关，随卸载一起消失。
 *
 * 生产配置已统一收口到 `services/settingsService.ets`；本文件保留同名 re-export，
 * 避免破坏既有调用点、源码扫描单测与 FR 对照表。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

const STORE = 'latent_debug';
const KEY_MOCK = 'mock_render';

function store(context: common.UIAbilityContext): preferences.Preferences {
  return preferences.getPreferencesSync(context, { name: STORE });
}

export function loadMockRender(context: common.UIAbilityContext): boolean {
  try {
    const prefs = store(context);
    return prefs.getSync(KEY_MOCK, false) as boolean;
  } catch (error) {
    return false;
  }
}

export function saveMockRender(context: common.UIAbilityContext, enabled: boolean): void {
  try {
    const prefs = store(context);
    prefs.putSync(KEY_MOCK, enabled);
    prefs.flush();
  } catch (error) {
    // 存不下也不影响本次会话
  }
}

export {
  KEY_ONBOARDING,
  loadAllow24mp,
  saveAllow24mp,
  loadShowStrip,
  saveShowStrip,
  loadKeepExportCopy,
  saveKeepExportCopy,
  loadImportOriginal,
  loadOnboardingSeen,
  saveOnboardingSeen,
  loadExperimentalUi,
  saveExperimentalUi,
  loadImmersiveFullscreen,
  saveImmersiveFullscreen,
  loadInputSpace,
  saveInputSpace,
  loadPendingAssets,
  savePendingAssets
} from './settingsService';
