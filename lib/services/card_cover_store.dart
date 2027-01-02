import 'package:shared_preferences/shared_preferences.dart';

/// 首页卡面封面的落盘口径。
///
/// 首页按「日期 + 选中的 url」把五张卡的封面写进 prefs（键 `home-card-cover.<slot>`，
/// 值为 `YYYY-MM-DD|url`），当天复用、跨天重算——见 `home_page_v2._stickyCover`。
///
/// 其它页面（每日推荐详情的左栏大封面）要跟首页**同一张图**，只能按同一口径读，
/// 不能自己再算一遍：首页的牌堆来自每次启动现拉的推荐歌单池，池子顺序每次都可能
/// 不同，重算必然对不上。所以这里只提供「读」，写仍由首页负责。
class CardCoverStore {
  const CardCoverStore._();

  /// 每日推荐（首页第一张播放卡 / 日推页左栏）。
  static const String slotDaily = 'daily';

  /// 私人漫游。
  static const String slotRoam = 'roam';

  /// 熟歌模式（从收藏池取，不与上面几个槽位共享牌堆）。
  static const String slotFamiliar = 'familiar';

  /// 热歌榜大卡。
  static const String slotHot = 'hot';

  /// 新歌榜大卡。
  static const String slotNew = 'new';

  static String keyOf(String slot) => 'home-card-cover.$slot';

  /// 从 `YYYY-MM-DD|url` 里取 url。
  ///
  /// [day] 给定时校验日期：跨天后首页还没重算，就把它当没有，避免用户看到
  /// 「昨天那张图挂在今天这页上」。
  static String? urlOf(String? raw, {String? day}) {
    if (raw == null) return null;
    final sep = raw.indexOf('|');
    if (sep <= 0) return null;
    if (day != null && raw.substring(0, sep) != day) return null;
    final url = raw.substring(sep + 1).trim();
    return url.isEmpty ? null : url;
  }

  /// 读某个槽位当前锁定的封面；没写过或写坏了都返回 null（调用方自己退化）。
  static Future<String?> read(String slot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return urlOf(prefs.getString(keyOf(slot)));
    } catch (_) {
      return null;
    }
  }
}
