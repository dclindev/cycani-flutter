// 设置项的持久化：外观相关的默认值、改了能存下来。

import 'package:cycani/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('外观设置默认值', () async {
    final settings = AppSettings();
    await settings.load();
    expect(settings.mode, ThemeMode.system);
    expect(settings.seedId, 'brand');
    expect(settings.dynamicColor, isFalse);
    expect(settings.oledDark, isFalse);
  });

  test('改过的外观设置能存下来，重新加载还在', () async {
    final settings = AppSettings();
    await settings.load();
    await settings.setMode(ThemeMode.dark);
    await settings.setSeed('mint');
    await settings.setDynamicColor(true);
    await settings.setOledDark(true);

    final reloaded = AppSettings();
    await reloaded.load();
    expect(reloaded.mode, ThemeMode.dark);
    expect(reloaded.seedId, 'mint');
    expect(reloaded.dynamicColor, isTrue);
    expect(reloaded.oledDark, isTrue);
  });

  test('动态配色开启且有系统强调色时，生效种子色是系统色', () async {
    addTearDown(() => dynamicAccentColor.value = null);
    final settings = AppSettings();
    await settings.load();

    dynamicAccentColor.value = const Color(0xFF123456);
    // 动态配色没开：系统色不生效，仍然用配色方案。
    expect(effectiveSeedColor(settings), settings.seed.color);

    await settings.setDynamicColor(true);
    expect(effectiveSeedColor(settings), const Color(0xFF123456));

    // 系统没给强调色：回落到配色方案。
    dynamicAccentColor.value = null;
    expect(effectiveSeedColor(settings), settings.seed.color);
  });
}
