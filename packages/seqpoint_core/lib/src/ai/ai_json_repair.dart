import 'dart:convert';

final _thinkBlock = RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false);
final _jsonFence = RegExp(r'```json\s*([\s\S]*?)\s*```', caseSensitive: false);
final _anyFence = RegExp(r'```\s*([\s\S]*?)\s*```');
final _trailingComma = RegExp(r',\s*([}\]])');

/// 从模型文本回复中提取 JSON 对象。
///
/// 优先匹配 ```` ```json ```` 代码块；先仅修复尾逗号再尝试解析，
/// 避免直接替换字符串值内合法的中文全角引号 `“”`。
Map<String, Object?> extractModelJsonMap(String raw) {
  final stripped = raw.replaceAll(_thinkBlock, '').trim();
  final fence = _jsonFence.firstMatch(stripped) ?? _anyFence.firstMatch(stripped);
  final candidate = (fence?.group(1) ?? stripped).trim();

  Map<String, Object?>? tryDecode(String input) {
    final decoded = jsonDecode(input);
    if (decoded is Map) return Map<String, Object?>.from(decoded);
    return null;
  }

  try {
    final direct = tryDecode(candidate);
    if (direct != null) return direct;
  } catch (_) {}

  final start = candidate.indexOf('{');
  final end = candidate.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw const FormatException('模型回复中未找到 JSON 对象');
  }
  final slice = candidate.substring(start, end + 1);
  try {
    final sliced = tryDecode(slice);
    if (sliced != null) return sliced;
  } catch (_) {}

  final commaFixed = slice.replaceAllMapped(_trailingComma, (m) => m.group(1)!);
  try {
    final decoded = tryDecode(commaFixed);
    if (decoded != null) return decoded;
  } catch (_) {}

  final repaired = commaFixed.replaceAll('“', '"').replaceAll('”', '"');
  final result = tryDecode(repaired);
  if (result == null) throw const FormatException('模型回复不是 JSON 对象');
  return result;
}
