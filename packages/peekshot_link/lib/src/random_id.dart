import 'dart:convert';
import 'dart:math';

/// 128 random bits as text.
String randomId(Random random) => base64Url
    .encode([for (var i = 0; i < 16; i++) random.nextInt(256)])
    .replaceAll('=', '');
