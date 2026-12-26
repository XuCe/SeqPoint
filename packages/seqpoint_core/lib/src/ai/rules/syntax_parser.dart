import '../../model/enums.dart';

/// 快速输入语法的解析结果。
class ParsedSyntax {
  const ParsedSyntax({
    required this.cleanTitle,
    this.tagNames = const [],
    this.priorityName,
    this.stageOffsetsMinutes = const [],
    this.alarmOverride = AlarmOverride.inherit,
  });

  /// 剥离语法标记后的干净标题。
  final String cleanTitle;

  /// `#标签` 提取出的名字，按出现顺序、已去重。
  final List<String> tagNames;

  /// 'p0'..'p3'，未指定为 null。
  final String? priorityName;

  /// `@0`/`@10m`/`@15m`/`@30m`/`@1h`/`@2h`/`@1d` 提前提醒阶段（0 或负数分钟偏移），已去重。
  final List<int> stageOffsetsMinutes;

  /// `!alarm`/`!noalarm`/口语「要加闹钟 / 不要闹钟」覆盖模式。
  final AlarmOverride alarmOverride;

  bool get isEmpty =>
      cleanTitle.isEmpty &&
      tagNames.isEmpty &&
      priorityName == null &&
      stageOffsetsMinutes.isEmpty &&
      alarmOverride == AlarmOverride.inherit;
}

/// 快速输入语法解析：`#标签`、`!P0`~`!P3`、`@阶段`、`!alarm`/`!noalarm`。纯本地规则。
class SyntaxParser {
  const SyntaxParser();

  static final _tagPattern = RegExp(r'#([^\s#!]+)');
  static final _priorityPattern = RegExp(r'!\s*[Pp]([0-3])(?![A-Za-z0-9_])');
  static final _priorityUrgentAlias = RegExp(r'!紧急|(?<=^|\s)!!!(?=\s|$)');
  static final _priorityImportantAlias = RegExp(r'!重要|(?<=^|\s)!!(?=\s|$)');
  // 允许 `@30m`/`@1h` 紧跟中文字符书写，仍排除邮箱/英文单词中间误伤。
  static final _stagePattern = RegExp(
    r'(?<![A-Za-z0-9_.])@(0|10m|15m|30m|1h|2h|1d)(?![A-Za-z0-9_])',
    caseSensitive: false,
  );
  static final _alarmOnPattern = RegExp(
    r'(?<![A-Za-z0-9_])!alarm(?![A-Za-z0-9_])|!闹钟|要加闹钟|设个闹钟',
    caseSensitive: false,
  );
  static final _alarmOffPattern = RegExp(
    r'(?<![A-Za-z0-9_])!noalarm(?![A-Za-z0-9_])|!静音|不要闹钟|不用闹钟',
    caseSensitive: false,
  );

  ParsedSyntax parse(String line) {
    final tagNames = <String>[];
    var rest = line;

    for (final m in _tagPattern.allMatches(line)) {
      final name = m.group(1)!;
      if (!tagNames.contains(name)) tagNames.add(name);
    }
    rest = rest.replaceAll(_tagPattern, ' ');

    final stages = <int>[];
    for (final m in _stagePattern.allMatches(rest)) {
      final token = m.group(1)!.toLowerCase();
      final offset = switch (token) {
        '0' => 0,
        '10m' => -10,
        '15m' => -15,
        '30m' => -30,
        '1h' => -60,
        '2h' => -120,
        '1d' => -1440,
        _ => null,
      };
      if (offset != null && !stages.contains(offset)) stages.add(offset);
    }
    rest = rest.replaceAll(_stagePattern, ' ');

    var alarm = AlarmOverride.inherit;
    if (_alarmOffPattern.hasMatch(rest)) {
      alarm = AlarmOverride.off;
      rest = rest.replaceAll(_alarmOffPattern, ' ');
    } else if (_alarmOnPattern.hasMatch(rest)) {
      alarm = AlarmOverride.on;
      rest = rest.replaceAll(_alarmOnPattern, ' ');
    }

    String? priority;
    final pm = _priorityPattern.firstMatch(rest);
    if (pm != null) {
      priority = 'p${pm.group(1)}';
      rest = rest.replaceFirst(_priorityPattern, ' ');
    } else if (_priorityUrgentAlias.hasMatch(rest)) {
      priority = 'p0';
      rest = rest.replaceFirst(_priorityUrgentAlias, ' ');
    } else if (_priorityImportantAlias.hasMatch(rest)) {
      priority = 'p1';
      rest = rest.replaceFirst(_priorityImportantAlias, ' ');
    }

    return ParsedSyntax(
      cleanTitle: _squeeze(rest),
      tagNames: tagNames,
      priorityName: priority,
      stageOffsetsMinutes: stages,
      alarmOverride: alarm,
    );
  }

  static String _squeeze(String s) =>
      s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

final _leadPhrases = RegExp(r'^(?:请提醒我|提醒我|记得|别忘了)\s*');
// 不剥离「前进/前线/前端/前提/前台/前往」等实词开头的「前」，但允许剥离「前提交」等「前+动宾」。
final _residueTokens = RegExp(
  r'^(?:的时候|之前|截止|前(?!进|线|端|台|往|期|景|列|排|置|提[示出问纲])|时(?!间|刻|长|机|段|尚|代))\s*',
);
final _effectiveChar = RegExp(r'[\u4e00-\u9fffA-Za-z0-9]');

/// 移除匹配到的时间文本并清理残留时间介词与口语引导词。
///
/// 若剥离残词后的有效字符少于 2 个，回退至剥离残词前的文本，避免短标题被掏空。
String polishTaskTitle(String cleanTitle, {String? matchedTimeText}) {
  var base = cleanTitle.trim();
  if (matchedTimeText == null || matchedTimeText.isEmpty) {
    return base;
  }
  final idx = base.indexOf(matchedTimeText);
  if (idx < 0) return base;

  final before = base.substring(0, idx);
  final after = base.substring(idx + matchedTimeText.length);
  base = '$before$after'.replaceAll(RegExp(r'\s+'), ' ').trim();

  final polishedBefore = before.replaceFirst(_leadPhrases, '').trim();
  final polishedAfter = after.replaceFirst(_residueTokens, '').trim();
  final candidate =
      '$polishedBefore$polishedAfter'.replaceAll(RegExp(r'\s+'), ' ').trim();

  if (_effectiveChar.allMatches(candidate).length < 2) {
    return base;
  }
  return candidate;
}
