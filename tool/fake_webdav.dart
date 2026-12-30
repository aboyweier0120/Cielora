// 极简假 WebDAV 服务：只服务一个文件（默认 /cielora/sync.json），用于"同步端到端"实测。
// 支持 GET（带 ETag）、PUT（校验 If-Match / If-None-Match，不匹配回 412）、
// PROPFIND（存在回 207、不存在回 404）。
//
// 用法：dart run tool/fake_webdav.dart [端口] [种子文件路径] [flags]
//   种子文件内容会作为远端已存在的 sync.json；不传则远端一开始为空（首次同步会创建）。
//   flags 支持：
//     hide-first-get  远端有文件，但第一次 GET 故意回 404（模拟"另一台设备刚建好文件、
//                     这台设备读的时候还没有"的竞争窗口），用来验证 If-None-Match: * 的 412 路径。
//     fail-put        PUT 一律回 500（读得到、写不进去），用来验证"远端写失败时本地不被改动"。
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.parse(args[0]) : 18081;
  final seedPath = args.length > 1 ? args[1] : null;
  final flags = args.length > 2 ? args.sublist(2) : const <String>[];
  final hideFirstGet = flags.contains('hide-first-get');
  final failPut = flags.contains('fail-put');
  String? body = seedPath == null ? null : File(seedPath).readAsStringSync();
  var version = 1;
  var etag = body == null ? null : '"v$version"';
  var hidden = false;
  const target = '/cielora/sync.json';

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('[fake-webdav] listening on http://127.0.0.1:$port');
  stdout.writeln('[fake-webdav] remote file has data: ${body != null}');
  if (hideFirstGet) {
    stdout.writeln('[fake-webdav] mode: hide-first-get (第一次 GET 回 404)');
  }

  await for (final req in server) {
    final path = req.uri.path;
    final method = req.method;
    final ifMatch = req.headers.value('if-match');
    final ifNoneMatch = req.headers.value('if-none-match');
    stdout.writeln(
      '[fake-webdav] $method $path if-match=$ifMatch if-none-match=$ifNoneMatch',
    );
    if (path != target) {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
      continue;
    }
    switch (method) {
      case 'PROPFIND':
        if (body == null) {
          req.response.statusCode = HttpStatus.notFound;
        } else {
          req.response.statusCode = 207;
          req.response.headers.contentType = ContentType(
            'application',
            'xml',
            charset: 'utf-8',
          );
          req.response.write(
            '<?xml version="1.0" encoding="utf-8"?>'
            '<D:multistatus xmlns:D="DAV:"><D:response><D:href>$target</D:href>'
            '<D:propstat><D:prop><D:getcontentlength>${body!.length}'
            '</D:getcontentlength><D:getetag>$etag</D:getetag></D:prop>'
            '<D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>'
            '</D:multistatus>',
          );
        }
        await req.response.close();
      case 'GET':
        if (body == null) {
          req.response.statusCode = HttpStatus.notFound;
        } else if (hideFirstGet && !hidden) {
          // 竞争窗口：远端其实有文件，但本次读故意说"没有"。
          hidden = true;
          stdout.writeln('[fake-webdav] GET hidden → 404（模拟首次读到不存在的窗口）');
          req.response.statusCode = HttpStatus.notFound;
        } else {
          if (ifMatch != null && ifMatch != etag) {
            req.response.statusCode = HttpStatus.preconditionFailed;
            await req.response.close();
            continue;
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType(
            'application',
            'json',
            charset: 'utf-8',
          );
          req.response.headers.set('etag', etag!);
          req.response.write(body);
        }
        await req.response.close();
      case 'PUT':
        if (failPut) {
          // 读得到、写不进去：模拟 5xx，用来验证"远端写失败时本地一个字节都不动"。
          stdout.writeln('[fake-webdav] PUT refused → 500（fail-put 模式）');
          req.response.statusCode = HttpStatus.internalServerError;
          await req.response.close();
          continue;
        }
        final incoming = await utf8.decoder.bind(req).join();
        // 只许创建：远端已经有文件就必须拒绝，否则就是静默覆盖别的设备刚写的内容。
        if (ifNoneMatch != null &&
            ifNoneMatch.trim() == '*' &&
            body != null) {
          stdout.writeln(
            '[fake-webdav] precondition failed (if-none-match *): 远端已存在 $etag',
          );
          req.response.statusCode = HttpStatus.preconditionFailed;
          await req.response.close();
          continue;
        }
        if (ifMatch != null && ifMatch != etag) {
          stdout.writeln(
            '[fake-webdav] precondition failed (if-match): remote=$etag client=$ifMatch',
          );
          req.response.statusCode = HttpStatus.preconditionFailed;
          await req.response.close();
          continue;
        }
        body = incoming;
        version += 1;
        etag = '"v$version"';
        req.response.statusCode = HttpStatus.noContent;
        req.response.headers.set('etag', etag!);
        stdout.writeln(
          '[fake-webdav] stored ${incoming.length} bytes, new etag=$etag',
        );
        await req.response.close();
      default:
        req.response.statusCode = HttpStatus.methodNotAllowed;
        await req.response.close();
    }
  }
}
