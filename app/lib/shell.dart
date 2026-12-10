import 'package:flutter/material.dart';

import 'pages/category_page.dart';
import 'pages/home_page.dart';
import 'pages/mine_page.dart';
import 'pages/search_page.dart';
import 'pages/timetable_page.dart';
import 'widgets/common.dart';

/// 主框架：底部 NavigationBar（竖屏）/ NavigationRail（横屏），与 Kazumi 的
/// 推荐 / 时间表 / 追番 / 我的 四段式一致，只是把「追番」换成站点的番剧目录。
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  int _index = 0;

  /// 懒加载：只有被访问过的 tab 才会真正构建并请求数据，避免冷启动四个 tab 同时打接口。
  final Set<int> _visited = <int>{0};

  static const List<Widget> _pages = <Widget>[
    HomePage(),
    TimetablePage(),
    CategoryPage(),
    MinePage(),
  ];

  void _select(int i) {
    if (i == _index) return;
    setState(() {
      _index = i;
      _visited.add(i);
    });
  }

  @override
  Widget build(BuildContext context) {
    return OrientationBuilder(
      builder: (context, orientation) {
        // 切换 tab 时只做淡入；IndexedStack 保住各页状态，懒加载逻辑不变。
        // 隐藏页的 Ticker 一并停掉：否则首页轮播、骨架脉冲会在后台一直跑动画。
        final body = FadeOnChange(
          trigger: _index,
          child: IndexedStack(
            index: _index,
            children: <Widget>[
              for (var i = 0; i < _pages.length; i++)
                TickerMode(
                  enabled: i == _index,
                  child: _visited.contains(i) ? _pages[i] : const SizedBox.shrink(),
                ),
            ],
          ),
        );
        if (orientation == Orientation.portrait) {
          return Scaffold(
            body: body,
            bottomNavigationBar: NavigationBar(
              selectedIndex: _index,
              onDestinationSelected: _select,
              destinations: const <NavigationDestination>[
                NavigationDestination(
                  selectedIcon: Icon(Icons.home_rounded),
                  icon: Icon(Icons.home_outlined),
                  label: '推荐',
                ),
                NavigationDestination(
                  selectedIcon: Icon(Icons.calendar_month_rounded),
                  icon: Icon(Icons.calendar_month_outlined),
                  label: '时间表',
                ),
                NavigationDestination(
                  selectedIcon: Icon(Icons.video_library_rounded),
                  icon: Icon(Icons.video_library_outlined),
                  label: '番剧',
                ),
                NavigationDestination(
                  selectedIcon: Icon(Icons.person_rounded),
                  icon: Icon(Icons.person_outline_rounded),
                  label: '我的',
                ),
              ],
            ),
          );
        }
        return Scaffold(
          body: Row(
            children: <Widget>[
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: _select,
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: FloatingActionButton.small(
                    elevation: 0,
                    heroTag: null,
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const SearchPage()),
                    ),
                    child: const Icon(Icons.search),
                  ),
                ),
                destinations: const <NavigationRailDestination>[
                  NavigationRailDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: Text('推荐')),
                  NavigationRailDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month_rounded), label: Text('时间表')),
                  NavigationRailDestination(icon: Icon(Icons.video_library_outlined), selectedIcon: Icon(Icons.video_library_rounded), label: Text('番剧')),
                  NavigationRailDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: Text('我的')),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }
}
