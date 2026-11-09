/**
 * 做什么：镜头彩色滤镜（camera filter）的目录与中文名。
 * 依赖谁：无（纯数据）。
 * 被谁用：样张矩阵页 / services/sampleMatrixService。
 *
 * 为什么单开一个文件而不是塞进 materials.ets：materials.ets 是「片基 + 相纸」的
 * 唯一数据源，滤镜是 SHOOT 层的另一类东西（`params.cpp` 的 `camera_filter`），
 * 混进去会让那个文件的两个不变量（id = profile 文件名 / available = 能否开会话）变模糊。
 *
 * id 必须与引擎 `engine-ohos/upstream/engine/src/core/camera_filters.hpp` 的
 * `kCameraFilters[].name` 完全一致——`validate_delta` 用 `is_known_camera_filter()`
 * 校验，名字不认识会被整包拒绝（`'camera_filter' = 'x' is not a camera filter`）。
 * `''` 是引擎认可的「无滤镜」。
 */
export interface CameraFilterOption {
  id: string;
  name: string;
  note: string;
}

export const CAMERA_FILTERS: CameraFilterOption[] = [
  { id: '', name: '无滤镜', note: '基准' },
  { id: 'w8', name: 'No.8 黄', note: 'Wratten 8' },
  { id: 'w11', name: 'No.11 黄绿', note: 'Wratten 11' },
  { id: 'w12', name: 'No.12 深黄', note: 'Wratten 12' },
  { id: 'w15', name: 'No.15 深黄', note: 'Wratten 15' },
  { id: 'w21', name: 'No.21 橙', note: 'Wratten 21' },
  { id: 'w25', name: 'No.25 红', note: 'Wratten 25' },
  { id: 'w47', name: 'No.47 蓝', note: 'Wratten 47' },
  { id: 'w58', name: 'No.58 绿', note: 'Wratten 58' }
];

/** `''`（无滤镜）也要能查回来，所以不能用 `find` 的 truthy 判断。 */
export function findCameraFilter(id: string): CameraFilterOption | null {
  for (const filter of CAMERA_FILTERS) {
    if (filter.id === id) return filter;
  }
  return null;
}
