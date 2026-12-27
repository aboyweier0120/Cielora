import 'dart:convert';

import 'music_source.dart';
import 'platform_keys.dart';

/// 插件元信息格式错误。
class PluginFormatException implements Exception {
  const PluginFormatException(this.message);

  final String message;

  @override
  String toString() => 'PluginFormatException: $message';
}

/// 音源插件的清单（manifest）。
///
/// 一个插件就是一个 JSON 清单，声明它叫什么、支持哪些平台与音质、
/// 以及允许访问哪些域名。[config] 存放插件自定义的配置内容
/// （声明式插件放接口描述，洛雪脚本插件放脚本源码或脚本路径）。
class PluginManifest {
  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.type,
    required this.platforms,
    required this.qualities,
    this.author = '',
    this.description = '',
    this.allowHosts = const <String>[],
    this.config = const <String, dynamic>{},
  });

  final String id;
  final String name;
  final String version;
  final String author;
  final String description;
  final SourceType type;
  final Set<PlatformKey> platforms;
  final Set<Quality> qualities;

  /// 允许访问的域名白名单。为空表示不限制（仅对可信插件使用）。
  final List<String> allowHosts;

  final Map<String, dynamic> config;

  static final RegExp _idPattern = RegExp(r'^[a-z0-9][a-z0-9_\-]{1,31}$');

  bool get isLxScript => type == SourceType.lxScript;

  bool get isMusicFree => type == SourceType.musicFree;

  /// 从一份裸 MusicFree 插件脚本构造清单。
  ///
  /// 用户拿到的通常就是一个 `.js` 文件（或一个 URL 指向它），里面没有
  /// Cielora 的清单字段；平台、版本、作者都要等脚本跑起来才知道，
  /// 所以这里只放基本信息，真实元信息由 [MusicFreeSource.init] 回填。
  factory PluginManifest.forMusicFreeScript({
    required String id,
    required String name,
    required String script,
    String description = '',
    String? sourceUrl,
    String version = '0.0.0',
  }) {
    return PluginManifest(
      id: id,
      name: name,
      version: version,
      type: SourceType.musicFree,
      platforms: const <PlatformKey>{},
      qualities: const <Quality>{
        Quality.q128,
        Quality.q320,
        Quality.flac,
        Quality.flac24bit,
      },
      description: description,
      config: <String, dynamic>{
        'script': script,
        'scriptUrl': ?sourceUrl,
      },
    );
  }

  factory PluginManifest.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    if (!_idPattern.hasMatch(id)) {
      throw const PluginFormatException(
        'id 必须是 2-32 位小写字母、数字、下划线或短横线，且不能以符号开头',
      );
    }

    final name = (json['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      throw const PluginFormatException('缺少 name');
    }

    final type = SourceType.tryParse(json['type']);
    if (type == null) {
      throw const PluginFormatException('type 必须是 musicfree 或 lx_script');
    }

    // MusicFree 插件的平台与音质由脚本自述，清单里允许留空。
    final platforms = PlatformKey.parseAll(json['platforms']);
    if (platforms.isEmpty && type != SourceType.musicFree) {
      throw const PluginFormatException('platforms 至少声明一个平台（kw/kg/tx/wy/mg）');
    }

    final qualities = Quality.parseAll(json['qualities']);
    if (qualities.isEmpty && type != SourceType.musicFree) {
      throw const PluginFormatException('qualities 至少声明一个音质');
    }

    final hosts = <String>[];
    final rawHosts = json['allowHosts'];
    if (rawHosts is Iterable) {
      for (final host in rawHosts) {
        final text = host.toString().trim();
        if (text.isNotEmpty) hosts.add(text);
      }
    }

    final rawConfig = json['config'];
    final config = rawConfig is Map
        ? Map<String, dynamic>.from(rawConfig)
        : <String, dynamic>{};

    if (type == SourceType.lxScript) {
      final script = config['script'];
      final scriptUrl = config['scriptUrl'];
      if (script is! String && scriptUrl is! String) {
        throw const PluginFormatException(
          '洛雪脚本插件需要 config.script（源码）或 config.scriptUrl（地址）',
        );
      }
    }

    if (type == SourceType.musicFree) {
      final script = config['script'];
      final scriptUrl = config['scriptUrl'];
      if (script is! String && scriptUrl is! String) {
        throw const PluginFormatException(
          'MusicFree 插件需要 config.script（源码）或 config.scriptUrl（地址）',
        );
      }
    }

    return PluginManifest(
      id: id,
      name: name,
      version: (json['version'] ?? '0.0.0').toString(),
      author: (json['author'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      type: type,
      platforms: platforms,
      qualities: qualities,
      allowHosts: List<String>.unmodifiable(hosts),
      config: Map<String, dynamic>.unmodifiable(config),
    );
  }

  /// 从 JSON 文本解析。
  factory PluginManifest.parse(String text) {
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      throw PluginFormatException('JSON 解析失败：${e.message}');
    }
    if (decoded is! Map) {
      throw const PluginFormatException('插件清单必须是一个 JSON 对象');
    }
    return PluginManifest.fromJson(Map<String, dynamic>.from(decoded));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'version': version,
    if (author.isNotEmpty) 'author': author,
    if (description.isNotEmpty) 'description': description,
    'type': type.key,
    'platforms': platforms.map((p) => p.key).toList(growable: false),
    'qualities': qualities.map((q) => q.key).toList(growable: false),
    if (allowHosts.isNotEmpty) 'allowHosts': allowHosts,
    'config': config,
  };

  PluginManifest copyWith({
    String? name,
    String? version,
    String? author,
    String? description,
    Map<String, dynamic>? config,
  }) {
    return PluginManifest(
      id: id,
      name: name ?? this.name,
      version: version ?? this.version,
      author: author ?? this.author,
      description: description ?? this.description,
      type: type,
      platforms: platforms,
      qualities: qualities,
      allowHosts: allowHosts,
      config: config ?? this.config,
    );
  }
}

/// 已安装插件：清单 + 启用状态 + 优先级。
class InstalledPlugin {
  const InstalledPlugin({
    required this.manifest,
    this.enabled = true,
    this.importedAt,
  });

  final PluginManifest manifest;
  final bool enabled;
  final DateTime? importedAt;

  String get id => manifest.id;

  InstalledPlugin copyWith({bool? enabled, PluginManifest? manifest}) {
    return InstalledPlugin(
      manifest: manifest ?? this.manifest,
      enabled: enabled ?? this.enabled,
      importedAt: importedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'manifest': manifest.toJson(),
    'enabled': enabled,
    if (importedAt != null) 'importedAt': importedAt!.toIso8601String(),
  };

  factory InstalledPlugin.fromJson(Map<String, dynamic> json) {
    final raw = json['manifest'];
    if (raw is! Map) {
      throw const PluginFormatException('插件记录缺少 manifest');
    }
    final importedAtRaw = json['importedAt']?.toString();
    return InstalledPlugin(
      manifest: PluginManifest.fromJson(Map<String, dynamic>.from(raw)),
      enabled: json['enabled'] != false,
      importedAt: importedAtRaw == null ? null : DateTime.tryParse(importedAtRaw),
    );
  }
}
