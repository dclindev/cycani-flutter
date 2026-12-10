// 排行榜的数据解析：站点 /ranks 的周期字段有 daily/weekly/... 和 day/week/... 两种写法，
// 页面前要先归一，不然选「周榜」时会找不到榜单。

import 'package:cycani/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('RankInfo：解析榜单并把周期别名归一', () {
    final weekly = RankInfo.fromJson(<String, dynamic>{
      'id': 1,
      'name': 'TV番组',
      'type': 'weekly',
      'video_count': 20,
    });
    expect(weekly.id, 1);
    expect(weekly.name, 'TV番组');
    expect(weekly.period, 'weekly');
    expect(weekly.videoCount, 20);

    expect(RankInfo.fromJson(<String, dynamic>{'id': 2, 'type': 'week'}).period, 'weekly');
    expect(RankInfo.fromJson(<String, dynamic>{'id': 3, 'type': 'day'}).period, 'daily');
    expect(RankInfo.fromJson(<String, dynamic>{'id': 4, 'type': 'month'}).period, 'monthly');
    expect(RankInfo.fromJson(<String, dynamic>{'id': 5, 'type': 'all'}).period, 'all_time');
    expect(RankInfo.fromJson(<String, dynamic>{'id': 6, 'type': 'total'}).period, 'all_time');
  });

  test('RankInfo：没有名字时给默认名，周期保留原值', () {
    final rank = RankInfo.fromJson(<String, dynamic>{'id': 9, 'type': 'seasonal'});
    expect(rank.name, '默认榜单');
    expect(rank.period, 'seasonal');
  });
}
