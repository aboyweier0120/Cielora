/// 以「同步函数」形式注入 JS 的密码学与编码工具。
///
/// 插件普遍 `require('crypto-js')` 做签名（MD5 / HmacSHA1 / SHA256 …），而
/// crypto-js 是同步 API（`.toString()` 立刻拿值）。用 Promise 桥接会改变插件
/// 语义，所以在 JS 里放一份薄壳，真正的计算落到 Dart 的 `crypto` 包上：
/// JS 侧 `__cieloraDigest('md5', 'abc')` 直接拿十六进制字符串。
///
/// 字节统一用十六进制串在两侧传递，避免 Uint8Array/ArrayBuffer 的跨边界问题。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/block/modes/ecb.dart';

class JsCrypto {
  JsCrypto._();

  static Hash? _hasher(String algo) {
    switch (algo.toLowerCase().replaceAll('-', '')) {
      case 'md5':
        return md5;
      case 'sha1':
        return sha1;
      case 'sha224':
        return sha224;
      case 'sha256':
        return sha256;
      case 'sha384':
        return sha384;
      case 'sha512':
        return sha512;
      default:
        return null;
    }
  }

  /// 摘要 → 十六进制。[isHex] 为真时把 [text] 当成十六进制字节串。
  static String digest(String algo, Object? text, {bool isHex = false}) {
    final hasher = _hasher(algo);
    if (hasher == null) return '';
    try {
      final bytes = isHex ? _hexToBytes('$text') : utf8.encode('$text');
      return hasher.convert(bytes).toString();
    } catch (_) {
      return '';
    }
  }

  /// HMAC → 十六进制。[keySpec] 形如 `hex:00ff` 表示二进制 key，否则按 UTF-8 文本。
  static String hmac(
    String algo,
    Object? keySpec,
    Object? text, {
    bool isHex = false,
  }) {
    final hasher = _hasher(algo);
    if (hasher == null) return '';
    try {
      final keyText = '${keySpec ?? ''}';
      final keyBytes = keyText.startsWith('hex:')
          ? _hexToBytes(keyText.substring(4))
          : utf8.encode(keyText);
      final message = isHex ? _hexToBytes('$text') : utf8.encode('$text');
      return Hmac(hasher, keyBytes).convert(message).toString();
    } catch (_) {
      return '';
    }
  }

  static String utf8ToHex(Object? text) {
    try {
      return _bytesToHex(utf8.encode('${text ?? ''}'));
    } catch (_) {
      return '';
    }
  }

  static String hexToUtf8(Object? hex) {
    try {
      return utf8.decode(_hexToBytes('${hex ?? ''}'), allowMalformed: true);
    } catch (_) {
      return '';
    }
  }

  static String hexToBase64(Object? hex) {
    try {
      return base64.encode(_hexToBytes('${hex ?? ''}'));
    } catch (_) {
      return '';
    }
  }

  static String base64ToHex(Object? text) {
    try {
      final raw = '${text ?? ''}'.replaceAll(RegExp(r'\s'), '');
      final normalized = base64.normalize(raw);
      return _bytesToHex(base64.decode(normalized));
    } catch (_) {
      return '';
    }
  }

  /// AES 加解密（ECB / CBC + PKCS7），输入输出都是十六进制字节串。
  ///
  /// [decrypt] 为真时把 [dataHex] 当密文解开；否则当明文加密。
  /// 返回空串表示参数不对（密钥长度非 16/24/32、密文长度非整块等）。
  static String aes({
    required String mode,
    required String keyHex,
    required String ivHex,
    required String dataHex,
    required bool decrypt,
  }) {
    try {
      final keyBytes = Uint8List.fromList(_hexToBytes(keyHex));
      if (keyBytes.length != 16 &&
          keyBytes.length != 24 &&
          keyBytes.length != 32) {
        return '';
      }
      final data = Uint8List.fromList(_hexToBytes(dataHex));
      final isCbc = mode.toUpperCase() == 'CBC';
      Uint8List ivBytes = Uint8List(16);
      if (isCbc) {
        ivBytes = Uint8List.fromList(_hexToBytes(ivHex));
        if (ivBytes.length != 16) return '';
      }
      final BlockCipher cipher = isCbc
          ? CBCBlockCipher(AESEngine())
          : ECBBlockCipher(AESEngine());
      final CipherParameters params = isCbc
          ? ParametersWithIV<KeyParameter>(KeyParameter(keyBytes), ivBytes)
          : KeyParameter(keyBytes);

      if (decrypt) {
        if (data.isEmpty || data.length % 16 != 0) return '';
        cipher.init(false, params);
        final out = Uint8List(data.length);
        for (var offset = 0; offset < data.length; offset += 16) {
          cipher.processBlock(data, offset, out, offset);
        }
        final pad = out.isEmpty ? 0 : out.last;
        if (pad < 1 || pad > 16 || pad > out.length) return '';
        return _bytesToHex(out.sublist(0, out.length - pad));
      }

      final pad = 16 - (data.length % 16);
      final buffer = Uint8List(data.length + pad)
        ..setAll(0, data)
        ..fillRange(data.length, data.length + pad, pad);
      cipher.init(true, params);
      final out = Uint8List(buffer.length);
      for (var offset = 0; offset < buffer.length; offset += 16) {
        cipher.processBlock(buffer, offset, out, offset);
      }
      return _bytesToHex(out);
    } catch (_) {
      return '';
    }
  }

  static String _bytesToHex(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static List<int> _hexToBytes(String hex) {
    final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    final result = <int>[];
    for (var i = 0; i + 1 < clean.length; i += 2) {
      result.add(int.parse(clean.substring(i, i + 2), radix: 16));
    }
    return result;
  }
}
