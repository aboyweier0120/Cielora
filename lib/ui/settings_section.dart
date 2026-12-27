/// 设置页的一级分类。
///
/// 单独放在这里是因为外壳（品牌标、音源徽标）要指定"进设置后落在哪一栏"，
/// 事件总线和设置页都得引用同一个枚举，不能各写一份。
enum SettingsSection { source, play, lyric, appearance, local, storage, about }
