import 'package:cielora/sources/source_kind_guess.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('guessSourceType', () {
    test('洛雪脚本：用 globalThis.lx', () {
      const script = '''
      const { EVENT_NAMES, request, on, send } = globalThis.lx
      on(EVENT_NAMES.request, ({ source, action }) => {
        if (action === 'musicUrl') return request('...')
      })
      send(EVENT_NAMES.inited, { status: true })
      ''';
      expect(guessSourceType(script), SourceType.lxScript);
    });

    test('洛雪脚本：只出现 lx.request 也算', () {
      const script = "lx.request('http://x', { method: 'get' })";
      expect(guessSourceType(script), SourceType.lxScript);
    });

    test('MusicFree 插件：CommonJS 模块', () {
      const script = '''
      const axios = require('axios')
      module.exports = {
        platform: '酷我',
        version: '0.0.0',
        search: async (keyword) => ({ isEnd: true, data: [] }),
      }
      ''';
      expect(guessSourceType(script), SourceType.musicFree);
    });

    test('插件清单 JSON 走 MusicFree 分支，再由导入器识别清单', () {
      const json = '[{"name":"酷我","url":"https://example.com/a.js"}]';
      expect(guessSourceType(json), SourceType.musicFree);
    });
  });
}
