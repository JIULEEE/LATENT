/**
 * 做什么：编辑器「默认状态」的**唯一来源**——新建项目的默认配方与顶栏「重置」的落点都从这里取。
 * 为什么：原先「默认」散在两处：`S1Home.createFrom()` 手写 `无胶片 + 默认相纸 + NEUTRAL_PRINT +
 *         shootDefaultsFor`，而编辑器的「重置」恢复的是「打开项目那一刻的快照」。两者不是一回事，
 *         用户点重置后胶片 / 边框 / 裁切 / 调色都还在（2026-11-11 反馈：重置 = 所有操作回默认值）。
 *         抽成纯函数后：重置与新建同源，Node 单测可以直接钉住「默认态到底是什么」。
 * 约束：纯数据 / 纯函数，不 import @kit，不读全局状态（`engine-ohos/tests/arkts/run.sh` 直接在 Node 上跑）。
 */
import type { FilmStock } from './materials.ts';
import { MVP_FILMS, NONE_FILM_ID, defaultPaperFor, findFilm } from './materials.ts';
import type { PrintParams } from './printParams.ts';
import { NEUTRAL_PRINT } from './printParams.ts';
import type { ShootParams } from './shootParams.ts';
import { shootDefaultsFor } from './shootParams.ts';
import type { FrameParams } from './frameParams.ts';
import { NEUTRAL_FRAME } from './frameParams.ts';
import type { CurvesParams, GradeParams, HslParams, LggParams } from './gradeParams.ts';
import { NEUTRAL_GRADE, neutralCurves, neutralHsl, neutralLgg } from './gradeParams.ts';
import type { GeometryParams } from './geometryParams.ts';
import { NEUTRAL_GEOMETRY } from './geometryParams.ts';
import type { LocalAdjustParams } from './localAdjust.ts';
import { NEUTRAL_LOCAL_ADJUST } from './localAdjust.ts';

/**
 * 引擎默认的宽容度「解算键」（`src/core/params.hpp:298-314`）。
 * 为什么要在 app 里再写一份：撤销测量 / 重置时必须把它们**显式**写回默认值，
 * 只把 room 归 0 的话引擎里还是上次拟合的 knee。
 */
export const LATITUDE_DEFAULT_CURVE_DELTA: string =
  '{"scene_latitude_norm":"power","scene_latitude_highlight_knee":2.0000,' +
    '"scene_latitude_shadow_knee":-2.0000,"scene_latitude_max_lift":4.0000}';

/** 宽容度曲线必须是四键 JSON 片段，否则（老配方 / 老快照 / 手改文件）按没测过处理。 */
export function isLatitudeCurve(raw: string | undefined | null): boolean {
  if (raw === undefined || raw === null || typeof raw !== 'string') return false;
  if (raw.length < 2 || raw[0] !== '{') return false;
  try {
    const o = JSON.parse(raw) as Record<string, Object>;
    return o['scene_latitude_norm'] !== undefined && o['scene_latitude_highlight_knee'] !== undefined;
  } catch (e) {
    return false;
  }
}

/** 读回宽容度曲线：不合法 / 缺省 → 默认曲线（**不抛**）。老 history.json / recipe.json 走这里。 */
export function latitudeCurveOr(raw: string | undefined | null): string {
  return isLatitudeCurve(raw) ? (raw as string) : LATITUDE_DEFAULT_CURVE_DELTA;
}

/** 新建项目 / 重置时的胶片：「无」；材料表里找不到时退第一支（不会返回 null）。 */
export function defaultEditFilm(): FilmStock {
  const none = findFilm(NONE_FILM_ID);
  return none !== null ? none : MVP_FILMS[0];
}

/** 配方里与材料有关的四项默认值（`S1Home.createFrom()` 写进新项目 recipe.json 的那四项）。 */
export interface MaterialDefaults {
  filmId: string;
  paperId: string;
  print: PrintParams;
  shoot: ShootParams;
}

/** 给定胶片的默认材料四项：该胶片的默认相纸 + 印相中性 + 该胶片的前期默认。 */
export function materialDefaultsFor(film: FilmStock): MaterialDefaults {
  return {
    filmId: film.id,
    paperId: defaultPaperFor(film).id,
    print: NEUTRAL_PRINT,
    shoot: shootDefaultsFor(film)
  };
}

/**
 * 编辑器的完整默认状态 = 新建项目刚打开时的状态。
 * 字段与 `EditorVM.Snapshot` 一一对应（多出来的两项也在快照里：宽容度曲线、手调中性滤镜标志）。
 */
export interface EditDefaults {
  filmId: string;
  paperId: string;
  print: PrintParams;
  shoot: ShootParams;
  localAdjust: LocalAdjustParams;
  frame: FrameParams;
  grade: GradeParams;
  lgg: LggParams;
  curves: CurvesParams;
  hsl: HslParams;
  geometry: GeometryParams;
  latitudeCurve: string;
  neutralManual: boolean;
}

/**
 * 默认状态。`print` 里的 C/M/Y 中性滤镜是 `NEUTRAL_PRINT` 的占位值：
 * 真值由引擎按「相纸 × 光源 × 胶片」查表，`neutralManual=false` 表示界面读数跟着引擎走
 * （调用方不得把这三个占位值当作要下发的值，见 `EditorVM.defaultSnapshot()`）。
 */
export function defaultEditState(): EditDefaults {
  const m = materialDefaultsFor(defaultEditFilm());
  return {
    filmId: m.filmId,
    paperId: m.paperId,
    print: m.print,
    shoot: m.shoot,
    localAdjust: NEUTRAL_LOCAL_ADJUST,
    frame: NEUTRAL_FRAME,
    grade: NEUTRAL_GRADE,
    lgg: neutralLgg(),
    curves: neutralCurves(),
    hsl: neutralHsl(),
    geometry: NEUTRAL_GEOMETRY,
    latitudeCurve: LATITUDE_DEFAULT_CURVE_DELTA,
    neutralManual: false
  };
}
