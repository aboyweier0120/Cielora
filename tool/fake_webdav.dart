// 极简假 WebDAV 服务：只服务一个文件（默认 /cielora/sync.json），用于"同步端到端"实测。
// 支持 GET（带 ETag）、PUT（校验 If-Match，不匹配回 412）、PROPFIND（存在回 207、不存在回 404）。
// 用法：dart run tool/fake_webdav.dart [端口] [种子文件路径]
//   种子文件内容会作为远端已存在的 sync.json；不传则远端一开始为空（首次同步会创建）。
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final port = args.isNotEmpty ? int.parse(args[0]) : 18081;
  final seedPath = args.length > 1 ? args[1] : null;
  String? body = seedPath == null ? null : File(seedPath).readAsStringSync();
  var version = 1;
  var etag = body == null ? null : '"v$version"';
  const target = '/cielora/sync.json';

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  stdout.writeln('[fake-webdav] listening on http://127.0.0.1:$port');
  stdout.writeln('[fake-webdav] remote file has data: ${body != null}');

  await for (final req in server) {
    final path = req.uri.path;
    final method = req.method;
    final ifMatch = req.headers.value('if-match');
    stdout.writeln('[fake-webdav] $method $path if-match=$ifMatch');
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
        final incoming = await utf8.decoder.bind(req).join();
        if (ifMatch != null && ifMatch != etag) {
          stdout.writeln('[fake-webdav] precondition failed: remote=$etag client=$ifMatch');
          req.response.statusCode = HttpStatus.preconditionFailed;
          await req.response.close();
          continue;
        }
        body = incoming;
        version += 1;
        etag = '"v$version"';
        req.response.statusCode = body == null
            ? HttpStatus.created
            : HttpStatus.noContent;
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
