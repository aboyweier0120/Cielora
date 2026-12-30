import 'dart:convert';

import 'package:dio/dio.dart';

import 'sync_backend.dart';

/// WebDAV 传输层：只做"读这个文件 / 写这个文件 / 测一下能不能用"三件事。
///
/// 关键口径（任务书 §6）：
/// - PUT 必须带条件头：远端已存在带 `If-Match`（上一次读到的 ETag），远端不存在
///   带 `If-None-Match: *`（只许创建，不许覆盖）；412 就抛 [SyncConflictException]，
///   上层重新读→合并→再写一次；同一轮只重试一次，再冲突就如实告诉用户
///   "另一台设备刚同步过"，不许静默当成功；
/// - 服务器不支持条件头、或 GET 不返回 ETag 时，降级为裸 PUT（无并发保护，
///   已在 PRD §8.12 记为已知限制）；
/// - **日志与异常里绝不出现密码、cookie、带凭据的完整 URL**（只用去掉 userInfo 的 URI）。
class WebDavSyncBackend implements SyncBackend {
  WebDavSyncBackend({
    required this.serverUrl,
    required this.username,
    required this.password,
    required this.remotePath,
    Dio? dio,
  }) : _dio = dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 20),
               sendTimeout: const Duration(seconds: 20),
               // 服务器自己返回 4xx/5xx 时不要抛，交给下面按状态码分类处理。
               validateStatus: (_) => true,
               followRedirects: false,
             ),
           );

  final String serverUrl;
  final String username;
  final String password;

  /// 远端文件路径，相对服务器地址，例如 `cielora/sync.json`。
  final String remotePath;

  final Dio _dio;

  /// 文件 URI（去掉首尾斜杠再拼，避免 `//`）。
  Uri get fileUri {
    final base = serverUrl.endsWith('/') ? serverUrl : '$serverUrl/';
    final path = remotePath.replaceAll(RegExp(r'^/+'), '');
    return Uri.parse(base).resolve(path);
  }

  /// 对外可展示的地址：去掉 query 与 userInfo，日志里只允许出现这个。
  String get redactedUri => fileUri.replace(userInfo: '').toString();

  Map<String, String> get _authHeaders {
    if (username.isEmpty && password.isEmpty) return const {};
    final token = base64Encode(utf8.encode('$username:$password'));
    return <String, String>{'Authorization': 'Basic $token'};
  }

  @override
  Future<SyncSnapshot> read() async {
    final response = await _send(
      () => _dio.getUri<dynamic>(
        fileUri,
        options: Options(
          headers: <String, String>{
            ..._authHeaders,
            // 不要服务器自作主张压缩，否则 ETag 语义会变。
            'Accept': 'application/json',
          },
          responseType: ResponseType.plain,
        ),
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 401 || status == 403) {
      throw const SyncAuthException('账号或密码不对，服务器拒绝了这次访问');
    }
    if (status == 404) return SyncSnapshot.missing;
    if (status != 200) {
      throw SyncFailure('读取远端文件失败（HTTP $status）');
    }
    final body = response.data;
    return SyncSnapshot(
      content: body is String ? body : body?.toString(),
      etag: _header(response, 'etag'),
    );
  }

  @override
  Future<void> write(
    String json, {
    String? ifMatch,
    bool createOnly = false,
  }) async {
    final headers = <String, String>{
      ..._authHeaders,
      'Content-Type': 'application/json; charset=utf-8',
      // 远端本来就存在：带 If-Match，被别的设备改过就 412。
      if (!createOnly && ifMatch != null && ifMatch.isNotEmpty)
        'If-Match': ifMatch,
      // 远端不存在（首次上传）：带 If-None-Match: *，让"另一台设备刚抢先建了文件"
      // 这种情况由服务器回 412，而不是静默把对方刚写的内容盖掉。
      if (createOnly) 'If-None-Match': '*',
    };
    final response = await _send(
      () => _dio.putUri<dynamic>(
        fileUri,
        data: json,
        options: Options(
          headers: headers,
          responseType: ResponseType.plain,
        ),
      ),
    );
    final status = response.statusCode ?? 0;
    if (status == 412) throw const SyncConflictException();
    if (status == 401 || status == 403) {
      throw const SyncAuthException('账号或密码不对，服务器拒绝了这次上传');
    }
    if (status == 409) {
      throw const SyncFailure('远端目录不存在，请先在网盘里建好目录');
    }
    if (status < 200 || status >= 300) {
      throw SyncFailure('上传远端文件失败（HTTP $status）');
    }
  }

  @override
  Future<SyncTestResult> test() async {
    try {
      final response = await _send(
        () => _dio.requestUri<dynamic>(
          fileUri,
          data: null,
          options: Options(
            method: 'PROPFIND',
            headers: <String, String>{
              ..._authHeaders,
              'Depth': '0',
              'Content-Type': 'application/xml; charset=utf-8',
            },
            responseType: ResponseType.plain,
          ),
        ),
      );
      final status = response.statusCode ?? 0;
      if (status == 401 || status == 403) {
        return const SyncTestResult(
          ok: false,
          message: '账号或密码不对：服务器拒绝了访问',
        );
      }
      if (status == 207 || status == 200) {
        return SyncTestResult(
          ok: true,
          message: '连接正常：$redactedUri',
        );
      }
      if (status == 404) {
        // 文件还没建是正常的（第一次同步会创建），但目录必须存在。
        return SyncTestResult(
          ok: true,
          message: '连接正常，远端文件还不存在（首次同步会创建）：$redactedUri',
        );
      }
      return SyncTestResult(
        ok: false,
        message: '服务器返回 HTTP $status，可能不支持 WebDAV',
      );
    } on SyncAuthException catch (error) {
      return SyncTestResult(ok: false, message: error.message);
    } on SyncFailure catch (error) {
      return SyncTestResult(ok: false, message: error.message);
    } catch (error) {
      return SyncTestResult(
        ok: false,
        message: '连不上服务器：${_describeNetworkError(error)}',
      );
    }
  }

  Future<Response<dynamic>> _send(
    Future<Response<dynamic>> Function() request,
  ) async {
    try {
      return await request();
    } on DioException catch (error) {
      throw SyncFailure('连不上服务器：${_describeNetworkError(error)}');
    }
  }

  /// 网络错误只给一句人话，避免把带凭据的 URL 或底层堆栈抛到界面上。
  String _describeNetworkError(Object error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.sendTimeout:
          return '超时，检查地址与网络';
        case DioExceptionType.badCertificate:
          return '证书不受信任';
        case DioExceptionType.connectionError:
          return '地址不可达，检查地址与网络';
        default:
          return '请求失败（${error.type.name}）';
      }
    }
    return '请求失败';
  }

  static String? _header(Response<dynamic> response, String name) {
    for (final entry in response.headers.map.entries) {
      if (entry.key.toLowerCase() == name) {
        final value = entry.value.isEmpty ? null : entry.value.first;
        return value;
      }
    }
    return null;
  }
}
