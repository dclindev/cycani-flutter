// 预览图输出目录。这些 `*_preview_test.dart` 只用于无真机时目测版式，
// 产物不入库：默认写到仓库根的 `_recon/shots`，可用环境变量 `CYC_PREVIEW_DIR` 覆盖。
//
// `flutter test` 的工作目录是 `app/`，仓库根在它的上一级；目录不存在时由调用方创建。

import 'dart:io';

String previewOutputDir() {
  final String? override = Platform.environment['CYC_PREVIEW_DIR'];
  if (override != null && override.trim().isNotEmpty) return override.trim();
  return Directory.current.parent.uri.resolve('_recon/shots').toFilePath();
}