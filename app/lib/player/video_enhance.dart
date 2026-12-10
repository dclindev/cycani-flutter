// 视频渲染与超分相关的枚举/配置，对应 Kazumi 的 player_super_resolution 与 androidVideoRenderer。
//
// 超分不是我们自己的算法，而是把 Anime4K 的 GLSL 着色器交给 mpv 的 `glsl-shaders` 管；
// 前提是渲染器走 `gpu` / `gpu-next`（mediacodec_embed 那种直接贴 Surface 的用不了）。
//
// 链与资产对齐当前 Kazumi（Anime4K v4）：效率档只用 M+S 两个 Restore，质量档只用 VL；
// 不再叠加 Upscale_x2 + AutoDownscalePre（多几趟 pass，更吃 GPU）。
// 另有 compute（计算着色器）变体，Android 用 *_Compute_Mobile。

import 'dart:io';

/// 超分档位，对应 Kazumi 的三档。
enum SuperResolutionMode {
  off(storageValue: 1, label: '关闭'),
  efficiency(storageValue: 2, label: '效率档'),
  quality(storageValue: 3, label: '质量档');

  const SuperResolutionMode({required this.storageValue, required this.label});

  final int storageValue;
  final String label;

  static SuperResolutionMode fromStorageValue(int? value) =>
      SuperResolutionMode.values.firstWhere((e) => e.storageValue == value, orElse: () => SuperResolutionMode.off);

  bool get isOn => this != SuperResolutionMode.off;
}

/// 着色器类型：片段着色器（兼容性最好）或计算着色器（通常更快）。
enum SuperResolutionShader {
  fragment(storageValue: 1, label: '片段着色器', description: 'Anime4K 原版，兼容性最好'),
  compute(storageValue: 2, label: '计算着色器', description: '画面与原版一致，通常更快');

  const SuperResolutionShader({required this.storageValue, required this.label, required this.description});

  final int storageValue;
  final String label;
  final String description;

  static SuperResolutionShader fromStorageValue(int? value) =>
      SuperResolutionShader.values.firstWhere((e) => e.storageValue == value, orElse: () => SuperResolutionShader.fragment);
}

/// 取某一档 + 某种着色器类型要加载的文件列表（Clamp 必须在最前）。
List<String> anime4kShaders(SuperResolutionMode mode, SuperResolutionShader shader) {
  if (mode == SuperResolutionMode.off) {
    return const <String>[];
  }
  final bool efficiency = mode == SuperResolutionMode.efficiency;
  if (shader == SuperResolutionShader.fragment) {
    return efficiency ? _liteFragment : _qualityFragment;
  }
  final bool mobile = Platform.isAndroid;
  if (efficiency) {
    return mobile ? _liteComputeMobile : _liteCompute;
  }
  return mobile ? _qualityComputeMobile : _qualityCompute;
}

/// 效率档（轻量模型，帧率优先）：Clamp + Restore_M + Restore_S。
const List<String> _liteFragment = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_M.glsl',
  'Anime4K_Restore_CNN_S.glsl',
];

/// 质量档（大模型，画质优先）：Clamp + Restore_VL。
const List<String> _qualityFragment = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_VL.glsl',
];

const List<String> _liteCompute = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_M_Compute.glsl',
  'Anime4K_Restore_CNN_S_Compute.glsl',
];

const List<String> _qualityCompute = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_VL_Compute.glsl',
];

const List<String> _liteComputeMobile = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_M_Compute_Mobile.glsl',
  'Anime4K_Restore_CNN_S_Compute_Mobile.glsl',
];

const List<String> _qualityComputeMobile = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_VL_Compute_Mobile.glsl',
];

/// 所有需要复制到应用目录的着色器文件（片段 + compute 变体全集）。
const List<String> kShaderAssets = <String>[
  'Anime4K_Clamp_Highlights.glsl',
  'Anime4K_Restore_CNN_M.glsl',
  'Anime4K_Restore_CNN_S.glsl',
  'Anime4K_Restore_CNN_VL.glsl',
  'Anime4K_Restore_CNN_M_Compute.glsl',
  'Anime4K_Restore_CNN_S_Compute.glsl',
  'Anime4K_Restore_CNN_VL_Compute.glsl',
  'Anime4K_Restore_CNN_M_Compute_Mobile.glsl',
  'Anime4K_Restore_CNN_S_Compute_Mobile.glsl',
  'Anime4K_Restore_CNN_VL_Compute_Mobile.glsl',
];

/// 视频渲染器选项（只列我们 Android 上真支持的）。
const Map<String, String> kVideoRendererLabels = <String, String>{
  'auto': '自动选择（14+ 用 gpu-next）',
  'gpu': '基于 OpenGL，通用稳健',
  'gpu-next': '基于 Vulkan，新设备最佳',
  'mediacodec_embed': '功耗最低，不支持超分辨率',
};

/// 硬件解码器选项（只列 Android 上实测可用的）。
const Map<String, String> kHardwareDecoderLabels = <String, String>{
  'auto-safe': '启用最佳解码器（默认）',
  'auto-copy': '带拷贝的最佳解码器',
  'mediacodec-copy': 'MediaCodec（带拷贝）',
};
