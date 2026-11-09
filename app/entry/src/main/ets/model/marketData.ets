/**
 * 做什么：材料市场的全部文案（28 支胶片 / 7 种相纸 / 10 个边框）。
 *
 * ★ 本文件由 `engine-ohos/scripts/gen-market-data.py` 从
 *   `设计文档` 生成，**不要手改**：改文案去改 JSON 再重新生成。
 *   真源之所以是 JSON：设计稿 `<设计文档>` 读的是同一份数据，
 *   设计稿和 App 里看到的是同一句话。
 *
 * 依赖谁：无（纯数据）。
 * 被谁用：pages/S7Market.ets、services/marketConfig.ets。
 */

export interface MarketFilm {
  id: string;
  brand: string;
  name: string;
  group: string;
  meta: string;
  desc: string;
  available: boolean;
}

export interface MarketPaper {
  id: string;
  brand: string;
  name: string;
  group: string;
  /** 稳定类别键：`color` / `bw`。页面不要用中文 group 判黑白。 */
  groupKey: string;
  meta: string;
  desc: string;
  available: boolean;
}

export interface MarketFrame {
  id: string;
  name: string;
  group: string;
  meta: string;
  desc: string;
  ratio: number;
}

export const MARKET_FILMS: MarketFilm[] = [
  {
    id: "none", brand: "LATENT", name: "无",
    group: "不使用胶片", meta: "旁路负片成像 · 保留印相/相纸/边框/调色",
    desc: "不冲洗任何负片：跳过胶片的感光曲线、颗粒、光晕与染料耦合，线性曝光直接进入印相。相纸、印相参数、边框、日期背印、几何与调色全部照常可用。适合想保留暗房流程、但不要某一支胶片味道的画面。", available: true
  },
  {
    id: "kodak_portra_400", brand: "Kodak", name: "Portra 400",
    group: "彩色负片", meta: "ISO 400 · 日光 5500K · 1998 年推出",
    desc: "柯达专业彩色负片，乳剂宽容度大，肤色柔和，颗粒在同感光度里偏细。人像与婚礼的通用底片，欠两档仍能印出可用画面。2010 年重制后颗粒进一步收细。", available: true
  },
  {
    id: "kodak_portra_160", brand: "Kodak", name: "Portra 160",
    group: "彩色负片", meta: "ISO 160 · 日光 5500K · 2011 年推出",
    desc: "Portra 家族里颗粒最细的一支，反差低，暗部层次留得多。适合棚拍人像、静物与需要放大的场合。感光度低，日光下要收一档光圈。", available: true
  },
  {
    id: "kodak_gold_200", brand: "Kodak", name: "Gold 200",
    group: "彩色负片", meta: "ISO 200 · 日光 5500K · 1980 年代推出",
    desc: "柯达消费级彩色负片，色调偏暖，黄色与肤色厚实。2000 年代家庭快照与旅行照的主力卷。颗粒中等，反差比专业片略高。", available: true
  },
  {
    id: "kodak_ektar_100", brand: "Kodak", name: "Ektar 100",
    group: "彩色负片", meta: "ISO 100 · 日光 5500K · 2008 年推出",
    desc: "柯达把彩色负片做到接近反转片的饱和与细颗粒，红色与蓝色尤其扎实。适合风光、建筑与产品。宽容度比 Portra 窄，按测光值拍更稳。", available: true
  },
  {
    id: "kodak_portra_800", brand: "Kodak", name: "Portra 800",
    group: "彩色负片", meta: "ISO 800 · 日光 5500K · 1990 年代末推出",
    desc: "高感 Portra，弱光下仍保肤色，颗粒比 400 粗一档。室内婚礼与夜间街景常用。", available: true
  },
  {
    id: "kodak_ultramax_400", brand: "Kodak", name: "UltraMax 400",
    group: "彩色负片", meta: "ISO 400 · 日光 5500K · 2000 年代推出",
    desc: "柯达消费级 400 度负片，色彩比 Gold 更浓，颗粒更粗。适合一次性相机与随手记录。", available: true
  },
  {
    id: "kodak_verita_200d", brand: "Kodak", name: "Verita 200D",
    group: "彩色负片", meta: "ISO 200 · 日光 5500K · 近年发布",
    desc: "柯达面向亚洲市场补充的日光型彩色负片，色调比 Gold 中性，颗粒中等。适合日常记录与冲扫。", available: true
  },
  {
    id: "fujifilm_c200", brand: "Fujifilm", name: "C200",
    group: "彩色负片", meta: "ISO 200 · 日光 5500K · 2000 年代推出",
    desc: "富士消费级彩色负片，青绿倾向明显，颗粒中等。价格低，适合练手与旅行。", available: true
  },
  {
    id: "fujifilm_xtra_400", brand: "Fujifilm", name: "X-TRA 400",
    group: "彩色负片", meta: "ISO 400 · 日光 5500K · 1990 年代末推出",
    desc: "富士高感消费片，绿色与青色突出，弱光下仍可用。颗粒比 C200 粗，反差略高。", available: true
  },
  {
    id: "fujifilm_pro_400h", brand: "Fujifilm", name: "Pro 400H",
    group: "彩色负片", meta: "ISO 400 · 日光 5500K · 2004 年推出",
    desc: "富士专业负片，四层乳剂结构，青色与薄荷绿是它的签名。宽容度大，适合婚礼与外景。2021 年停产，市面只剩库存。", available: true
  },
  {
    id: "kodak_portra_800_push1", brand: "Kodak", name: "Portra 800 Push +1",
    group: "曝光档别名", meta: "ISO 800 推 +1 · 日光 5500K · 曝光档别名",
    desc: "同一支 Portra 800 按 1600 冲洗的推片档，反差与颗粒各上一级。引擎里与基片共用 profile，只改显影增益。不可单独选中。", available: true
  },
  {
    id: "kodak_portra_800_push2", brand: "Kodak", name: "Portra 800 Push +2",
    group: "曝光档别名", meta: "ISO 800 推 +2 · 日光 5500K · 曝光档别名",
    desc: "Portra 800 按 3200 冲洗的推片档，颗粒明显变粗，反差进一步拉高。引擎里与基片共用 profile。不可单独选中。", available: true
  },
  {
    id: "kodak_tri_x_400", brand: "Kodak", name: "Tri-X 400",
    group: "黑白负片", meta: "ISO 400 · 黑白 · 1954 年推出",
    desc: "新闻摄影的经典黑白负片，颗粒明显、反差中等，推到 ISO 1600 仍可用。乳剂对显影时间敏感，同一支卷可以冲出不同反差。扫街与纪实的第一选择。", available: true
  },
  {
    id: "ilford_hp5_plus_400", brand: "Ilford", name: "HP5 Plus 400",
    group: "黑白负片", meta: "ISO 400 · 黑白 · 1989 年推出",
    desc: "英国 Ilford 的传统乳剂黑白负片，宽容度极大，推片到 1600 或 3200 都有成熟配方。颗粒随推片明显变粗，暗部仍留层次。", available: true
  },
  {
    id: "kodak_tmax_100", brand: "Kodak", name: "T-Max 100",
    group: "黑白负片", meta: "ISO 100 · 黑白 · 1986 年推出",
    desc: "柯达 T 颗粒黑白负片，颗粒极细，解像力高。适合风光、建筑与复制。对曝光与显影的偏差比传统乳剂更敏感。", available: true
  },
  {
    id: "fujifilm_neopan_acros_100_ii", brand: "Fujifilm", name: "Neopan Acros II",
    group: "黑白负片", meta: "ISO 100 · 黑白 · 2019 年推出",
    desc: "富士正交乳剂黑白负片，颗粒细、层次长，长曝时倒易律失效小。2019 年以 Acros II 名义复产。适合夜景与静物。", available: true
  },
  {
    id: "kodak_ektachrome_100", brand: "Kodak", name: "Ektachrome 100",
    group: "彩色反转", meta: "ISO 100 · 日光 5500K · 2018 年复产",
    desc: "彩色反转片，冲洗后直接得到正像。色彩中性，蓝色干净，颗粒细。宽容度窄，按测光值拍，差半档就能看出来。", available: true
  },
  {
    id: "kodak_kodachrome_64", brand: "Kodak", name: "Kodachrome 64",
    group: "彩色反转", meta: "ISO 64 · 日光 5500K · 1974 年推出",
    desc: "K-14 工艺的反转片，染料在显影过程中才生成，红色与肤色厚重。2009 年停产，冲洗已无官方渠道。引擎按数据表推导，不覆盖真实乳剂曲线。", available: true
  },
  {
    id: "fujifilm_velvia_100", brand: "Fujifilm", name: "Velvia 100",
    group: "彩色反转", meta: "ISO 100 · 日光 5500K · 2005 年推出",
    desc: "高饱和反转片，绿色与品红浓，风光摄影的经典选择。宽容度窄，反差高，适合清晨与阴天的柔光。", available: true
  },
  {
    id: "fujifilm_provia_100f", brand: "Fujifilm", name: "Provia 100F",
    group: "彩色反转", meta: "ISO 100 · 日光 5500K · 1990 年代推出",
    desc: "中性反转片，色彩准确、颗粒细，适合建筑、复制与需要还原的场合。比 Velvia 克制，扫描后好调。", available: true
  },
  {
    id: "cinestill_800t", brand: "CineStill", name: "800T",
    group: "电影负片", meta: "ISO 800 · 灯光 3200K · 500T 派生",
    desc: "把 Vision3 500T 的 rem-jet 防光晕层洗掉后的电影负片，灯下可直接拍，日光下会整体偏蓝。强光边缘泛出红色光晕，是它最容易被认出的特征。引擎按 500T 片基继承数组，只关掉防光晕层。", available: true
  },
  {
    id: "kodak_vision3_50d", brand: "Kodak", name: "Vision3 50D",
    group: "电影负片", meta: "ISO 50 · 日光 5500K · 2011 年推出",
    desc: "电影负片，日光平衡，颗粒极细，宽容度大。外景与高反差场景的主力，需 ECN-2 冲洗。", available: true
  },
  {
    id: "kodak_vision3_250d", brand: "Kodak", name: "Vision3 250D",
    group: "电影负片", meta: "ISO 250 · 日光 5500K · 2000 年代末推出",
    desc: "电影负片的中速日光卷，颗粒细，适合日外与混合光。宽容度比静态片大，适合运动与纪录片。", available: true
  },
  {
    id: "kodak_vision3_200t", brand: "Kodak", name: "Vision3 200T",
    group: "电影负片", meta: "ISO 200 · 灯光 3200K · 2010 年前后推出",
    desc: "灯光平衡的电影负片，钨丝灯下直接拍，省掉雷登 85 滤色片。颗粒细，适合室内与夜景布光。", available: true
  },
  {
    id: "kodak_vision3_500t", brand: "Kodak", name: "Vision3 500T",
    group: "电影负片", meta: "ISO 500 · 灯光 3200K · 2007 年推出",
    desc: "最常用的电影灯卷，宽容度大，夜景与室内布光的默认底片。保留 rem-jet 防光晕层，强光边缘不会泛红。CineStill 800T 由它派生。", available: true
  },
  {
    id: "kodak_2383", brand: "Kodak", name: "2383 印片正片",
    group: "印片正片", meta: "印片正片 · 3200K · 影院拷贝用",
    desc: "把负片印成放映拷贝的彩色正片，反差高、黑位深，颗粒细。属于印片环节的材料，不单独进相机。", available: true
  },
  {
    id: "kodak_2393", brand: "Kodak", name: "2393 印片正片",
    group: "印片正片", meta: "印片正片 · 3200K · 高感印片用",
    desc: "感光度更高的印片正片，适合大银幕与长拷贝，黑位比 2383 稍浅。同样只在印片环节使用。", available: true
  },
];

export const MARKET_PAPERS: MarketPaper[] = [
  {
    id: "kodak_portra_endura", brand: "Kodak", name: "Portra Endura",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 实测 LUT",
    desc: "柯达专业人像彩纸，中性偏暖，肤色过渡柔。RA-4 工艺，引擎里有实测 LUT，重印约 0.2 s。", available: true
  },
  {
    id: "fujifilm_crystal_archive_typeii", brand: "Fujifilm", name: "Crystal Archive II",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 近似 LUT",
    desc: "富士彩纸，青色与绿色更明显，保存性好。引擎目前用近似 LUT，约 964 ms 后替换为真实重印。", available: true
  },
  {
    id: "kodak_endura_premier", brand: "Kodak", name: "Endura Premier",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 实测 LUT",
    desc: "Endura 的改进版，饱和与反差各高一点，肤色仍然稳。商业人像与婚纱的常用纸。v0.44.8 起开放。", available: true
  },
  {
    id: "kodak_supra_endura", brand: "Kodak", name: "Supra Endura",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 实测 LUT",
    desc: "面向商业与婚礼的高饱和彩纸，红与蓝更厚。适合需要冲击力的成片。v0.44.8 起开放。", available: true
  },
  {
    id: "kodak_ultra_endura", brand: "Kodak", name: "Ultra Endura",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 实测 LUT",
    desc: "Endura 家族里饱和最高的一支，反差也最硬。产品与广告用得多。v0.44.8 起开放。", available: true
  },
  {
    id: "kodak_ektacolor_edge", brand: "Kodak", name: "Ektacolor Edge",
    group: "彩色相纸", groupKey: "color",
    meta: "RA-4 · 彩色相纸 · 实测 LUT",
    desc: "冲印店量产用的彩纸，反差略高、成本低。适合大批量输出。v0.44.8 起开放。", available: true
  },
  {
    id: "ilford_multigrade_iv_rc", brand: "Ilford", name: "Multigrade IV RC",
    group: "黑白相纸", groupKey: "bw",
    meta: "B&W · 可变反差 RC · 直接重印",
    desc: "涂塑（RC）黑白相纸，可变反差，配滤片可在 0–5 号之间调。干得快、水洗短，暗房入门最常用。引擎里没有 LUT，直接重印 0.4–1.2 s。", available: true
  },
];

export const MARKET_FRAMES: MarketFrame[] = [
  {
    id: "135", name: "135 全画幅", group: "135 画幅",
    meta: "24.3 × 36.25 mm · 3:2", desc: "135 胶卷的满画幅，一卷 36 张。最常见的小画幅，颗粒与景深的关系是它的辨识度。默认片门。", ratio: 1.492
  },
  {
    id: "135_half", name: "135 半格", group: "135 画幅",
    meta: "24 × 18 mm · 3:4 竖", desc: "半格机把 135 画面竖着一分为二，一卷拍 72 张。画幅接近 3:4 竖构图，颗粒相对更明显。", ratio: 0.75
  },
  {
    id: "135_xpan", name: "XPAN", group: "135 画幅",
    meta: "24 × 65 mm · 2.7:1", desc: "哈苏 XPAN 的宽幅，接近电影宽银幕。适合风光与横向街拍，一卷约 20 张。", ratio: 2.708
  },
  {
    id: "120_645", name: "645", group: "120 画幅",
    meta: "56 × 41.5 mm · 4:3", desc: "120 里最经济的一格，一卷 15–16 张。比例接近 4:3，机身小、镜头轻。", ratio: 1.349
  },
  {
    id: "120_6x6", name: "6×6", group: "120 画幅",
    meta: "56 × 56 mm · 1:1", desc: "双反与哈苏的方形画幅，一卷 12 张。拍摄时不看横竖，靠后期裁切决定方向。", ratio: 1
  },
  {
    id: "120_6x7", name: "6×7", group: "120 画幅",
    meta: "56 × 69.5 mm · 5:4", desc: "比例接近放大纸，几乎不用裁。一卷 10 张，是 120 里放大的常用规格。", ratio: 1.241
  },
  {
    id: "120_6x8", name: "6×8", group: "120 画幅",
    meta: "56 × 76 mm · 3:4", desc: "比 6×7 更宽，富士 GW680 一类的机身在用，一卷 9 张。横幅风光很合适。", ratio: 1.357
  },
  {
    id: "120_6x9", name: "6×9", group: "120 画幅",
    meta: "56 × 84 mm · 3:2", desc: "120 里的「大 135」，与 135 同为 3:2。一卷 8 张，底片面积约为 135 的 5 倍。", ratio: 1.5
  },
  {
    id: "120_6x12", name: "6×12", group: "120 画幅",
    meta: "56 × 112 mm · 2:1", desc: "宽幅后背的画幅，比例 2:1，一卷 6 张。适合横向接片式的风光与建筑。", ratio: 2
  },
  {
    id: "120_6x17", name: "6×17", group: "120 画幅",
    meta: "56 × 168 mm · 3:1", desc: "量产画幅里最宽的一档，一卷 4 张。需要专用机身与三脚架，拍山脊线与海岸线。", ratio: 3
  },
];

/** 按 id 找一条市场文案；找不到返回 null（调用方自己降级，不抛异常）。 */
export function findMarketFilm(id: string): MarketFilm | null {
  for (let i = 0; i < MARKET_FILMS.length; i++) {
    if (MARKET_FILMS[i].id === id) return MARKET_FILMS[i];
  }
  return null;
}

export function findMarketPaper(id: string): MarketPaper | null {
  for (let i = 0; i < MARKET_PAPERS.length; i++) {
    if (MARKET_PAPERS[i].id === id) return MARKET_PAPERS[i];
  }
  return null;
}

export function findMarketFrame(id: string): MarketFrame | null {
  for (let i = 0; i < MARKET_FRAMES.length; i++) {
    if (MARKET_FRAMES[i].id === id) return MARKET_FRAMES[i];
  }
  return null;
}
