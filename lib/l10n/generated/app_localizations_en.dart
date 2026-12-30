// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Cielora';

  @override
  String get navHome => 'Home';

  @override
  String get navDiscover => 'Discover';

  @override
  String get navRecent => 'Recently played';

  @override
  String get navMine => 'Mine';

  @override
  String get searchHint => 'Search songs, artists, playlists';

  @override
  String get settingsSource => 'Sources';

  @override
  String get settingsPlay => 'Playback';

  @override
  String get settingsLyric => 'Lyrics';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsDownload => 'Downloads';

  @override
  String get settingsStorage => 'Storage';

  @override
  String get settingsDiagnostics => 'Diagnostics';

  @override
  String get settingsAbout => 'About';
}
