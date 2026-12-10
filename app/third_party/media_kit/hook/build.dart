import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:path/path.dart' as p;

import 'src/apple.dart';
import 'src/bundles.dart';
import 'src/ohos.dart';

void main(List<String> arguments) async {
  await build(arguments, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final os = input.config.code.targetOS;
    // [诊断] Windows 目标上留下痕迹，用来确认 hook 是否被调用、env 是否传进来。
    if (os == OS.windows) {
      stderr.writeln(
        '[media_kit hook] targetOS=${os.name} '
        'buildCodeAssets=${input.config.buildCodeAssets} '
        'CYC_DESKTOP_NATIVE=${Platform.environment['CYC_DESKTOP_NATIVE']}',
      );
    }
    // [CYC 本地改动] 默认只构建 Android。其它目标（尤其是 Windows 宿主机跑 flutter test 时
    // targetOS 也是 Windows）直接跳过 native assets，避免本机安装 C 编译器，也避免构建期
    // 联网下载 libmpv（本机证书链访问 GitHub release 会失败）。
    // 需要真正构建桌面版时（CI 的 windows job）设置环境变量 CYC_DESKTOP_NATIVE=1 放行 Windows。
    final bool desktopNative = Platform.environment['CYC_DESKTOP_NATIVE'] == '1';
    if (os != OS.android && !(desktopNative && os == OS.windows)) {
      return;
    }
    final architecture = input.config.code.targetArchitecture;
    final ohos = OhosBuildConfig.detect(
      targetOS: os,
      architecture: architecture,
      compiler: input.config.code.cCompiler?.compiler,
      sdkPath: input.userDefines.path('ohos-sdk')?.toFilePath(),
      explicitlyOhos: input.userDefines['target'] == 'ohos',
    );
    final catalogFile = File.fromUri(
      input.packageRoot.resolve('hook/native_bundles.json'),
    );
    final catalog = await Bundle.read(catalogFile);
    output.dependencies.add(catalogFile.uri);
    final target = '${ohos == null ? os.name : 'ohos'}_${architecture.name}';
    final bundle = catalog[target];
    if (bundle == null) {
      throw UnsupportedError('No media-kit native bundle for $target');
    }

    final source = input.userDefines['source'] ?? 'bundled';
    if (source == 'system') {
      if (ohos != null || (os != OS.linux && os != OS.windows)) {
        throw UnsupportedError(
          'System libmpv is supported on Linux and Windows only',
        );
      }
      output.assets.code.add(
        CodeAsset(
          package: input.packageName,
          name: 'libmpv',
          linkMode: DynamicLoadingSystem(Uri(path: bundle.library)),
        ),
      );
    } else {
      final Directory directory;
      if (source == 'local') {
        final path = input.userDefines.path('library-directory');
        if (path == null) {
          throw ArgumentError('source: local requires library-directory');
        }
        directory = Directory.fromUri(path);
        await for (final entity in directory.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) output.dependencies.add(entity.uri);
        }
      } else if (source == 'bundled') {
        // [CYC 本地改动] 构建期不走网络下载 libmpv（本机证书链访问 GitHub release 会失败）。
        // Android 直接用随包预置的 Predidit v1.3.1 jar，解出 libmpv.so + libmediakitandroidhelper.so。
        final File localJar = File.fromUri(
          input.packageRoot.resolve('prebuilt/default-arm64-v8a.jar'),
        );
        if (os == OS.android && await localJar.exists()) {
          final Directory localBundle = Directory.fromUri(
            input.outputDirectoryShared.resolve('local-bundle/'),
          );
          if (await localBundle.exists()) {
            await localBundle.delete(recursive: true);
          }
          await localBundle.create(recursive: true);
          await extractBundle(localJar, 'zip', localBundle);
          directory = bundle.root == null
              ? localBundle
              : Directory(p.join(localBundle.path, bundle.root));
        } else {
          final cache = BundleCache(
            Directory.fromUri(
              input.userDefines.path('cache-directory') ??
                  input.outputDirectoryShared.resolve('prebuilt/'),
            ),
          );
          final extracted = await cache.prepare(bundle);
          directory = bundle.root == null
              ? extracted
              : Directory(p.join(extracted.path, bundle.root));
        }
      } else {
        throw ArgumentError('Unknown media-kit source: $source');
      }
      final libraries = bundle.xcframework
          ? await prepareAppleLibraries(
              directory,
              Directory.fromUri(input.outputDirectory.resolve('frameworks/')),
              os.name,
              architecture == Architecture.x64 ? 'x86_64' : 'arm64',
              simulator:
                  os == OS.iOS &&
                  input.config.code.iOS.targetSdk == IOSSdk.iPhoneSimulator,
            )
          : await selectLibraries(directory, bundle.library);
      if (ohos != null &&
          !libraries.any(
            (file) => p.basename(file.path) == 'libc++_shared.so',
          )) {
        libraries.add(ohos.sharedCxxRuntime);
      }
      if (os == OS.android &&
          !libraries.any(
            (file) => p.basename(file.path) == 'libmediakitandroidhelper.so',
          )) {
        throw StateError(
          'Android requires libmediakitandroidhelper.so alongside libmpv.so',
        );
      }
      for (final library in libraries) {
        final basename = p.basename(library.path);
        output.assets.code.add(
          CodeAsset(
            package: input.packageName,
            name: basename == bundle.library ? 'libmpv' : 'native/$basename',
            linkMode: DynamicLoadingBundled(),
            file: library.uri,
          ),
        );
        output.dependencies.add(library.uri);
      }
    }
    if (ohos != null) {
      await ohos.buildBridge(input, output);
      return;
    }
    await CBuilder.library(
      name: 'media_kit_event_loop',
      assetName: 'src/player/native/core/native_event_loop_bindings.dart',
      sources: ['src/native_event_loop.c', 'src/native_library.c'],
      includes: [
        File(
          Platform.resolvedExecutable,
        ).parent.parent.uri.resolve('include/').toFilePath(),
      ],
      libraries: [
        if (os == OS.linux) ...['pthread', 'dl'],
        if (os == OS.android) 'dl',
      ],
    ).run(input: input, output: output);
  });
}
