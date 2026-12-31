import 'package:flutter_test/flutter_test.dart';

import 'package:cielora/sources/source_display_name.dart';

void main() {
  group('源显示名精简', () {
    test('去掉【推荐】前缀，括号备注只留两字', () {
      expect(shortSourceName('【推荐】酷我(念心音源)'), '酷我(念心)');
      expect(shortSourceName('【备用】酷我(念心音源)'), '酷我(念心)');
    });

    test('英文平台名换成中文', () {
      expect(shortSourceName('migu(Domdkw)'), '咪咕(Domdkw)');
      expect(shortSourceName('163'), '网易');
    });

    test('去掉 one- 前缀', () {
      expect(shortSourceName('one-酷我'), '酷我');
      expect(shortSourceName('one-网易'), '网易');
      expect(shortSourceName('One_汽水'), '汽水');
    });

    test('去掉「音乐」这类通用后缀', () {
      expect(shortSourceName('华为音乐'), '华为');
    });

    test('没有可精简的内容时原样返回', () {
      expect(shortSourceName('酷狗'), '酷狗');
      expect(shortSourceName(''), '');
    });

    test('批量：同名不同备注时保留备注区分', () {
      final names = shortSourceNames(<String>[
        '【推荐】酷我(念心音源)',
        'one-酷我',
        'migu(Domdkw)',
        'one-咪咕',
        '华为音乐',
      ]);
      expect(names, <String>['酷我(念心)', '酷我', '咪咕(Domdkw)', '咪咕', '华为']);
    });

    test('批量：主名和备注都撞了才加序号', () {
      final names = shortSourceNames(<String>['one-酷我', '酷我', 'one-酷我']);
      expect(names, <String>['酷我', '酷我·2', '酷我·3']);
    });

    test('批量：顺序与输入一一对应', () {
      final raw = <String>['one-酷狗', '【推荐】酷我(念心音源)', 'one-汽水'];
      expect(shortSourceNames(raw).length, raw.length);
      expect(shortSourceNames(raw).first, '酷狗');
    });
  });
}
