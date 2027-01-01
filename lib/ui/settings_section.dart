import 'package:flutter/material.dart';

/// 设置页的一级分类。
///
/// 单独放在这里是因为外壳（品牌标、音源徽标）要指定"进设置后落在哪一栏"，
/// 事件总线和设置页都得引用同一个枚举，不能各写一份。
///
/// 顺序即左栏顺序；[diagnostics] 与 [storage] 原本是同一页（"存储与诊断"），
/// 拆开后「存储」只管占空间的东西，「诊断」只管出问题时怎么定位。
enum SettingsSection {
  source,
  play,
  lyric,
  appearance,
  local,
  storage,
  sync,
  diagnostics,
  about,
}

/// 章节的显示名与图标。
///
/// 放在枚举旁边而不是页面里，是因为三处都要用同一份：
/// 外壳左栏（章）、设置页顶部（章标题）、小节列表头。各写一份迟早会不一致。
///
/// 名字用线稿口径（2027-01-01 用户手写）：比以前多带一个"范围词"——
/// 「音源与插件」「外观与主题」比光秃秃的「音源」「外观」更能说明这一章管什么。
/// 图标一律**实心**：左栏是玻璃上的指示物，线性图标在浅底上细得发飘。
extension SettingsSectionMeta on SettingsSection {
  String get label => switch (this) {
    SettingsSection.source => '音源与插件',
    SettingsSection.play => '播放',
    SettingsSection.lyric => '歌词',
    SettingsSection.appearance => '外观与主题',
    SettingsSection.local => '下载',
    SettingsSection.storage => '存储',
    SettingsSection.sync => '同步',
    SettingsSection.diagnostics => '诊断',
    SettingsSection.about => '关于',
  };

  IconData get icon => switch (this) {
    SettingsSection.source => Icons.hub_rounded,
    SettingsSection.play => Icons.play_circle_fill_rounded,
    SettingsSection.lyric => Icons.lyrics_rounded,
    SettingsSection.appearance => Icons.palette_rounded,
    SettingsSection.local => Icons.download_rounded,
    SettingsSection.storage => Icons.storage_rounded,
    SettingsSection.sync => Icons.sync_rounded,
    SettingsSection.diagnostics => Icons.troubleshoot_rounded,
    SettingsSection.about => Icons.info_rounded,
  };
}
