import '../util/clock.dart';
import '../ai/rules/syntax_parser.dart';
import '../ai/rules/time_parser.dart';
import 'enums.dart';
import 'item.dart';

/// 桌面便签窗的位置与大小，仅桌面端使用。
class NoteWindow {
  const NoteWindow({required this.x, required this.y, required this.w, required this.h});
  final double x, y, w, h;

  Map<String, Object?> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  static NoteWindow? fromJson(Map<String, Object?>? j) => j == null
      ? null
      : NoteWindow(
          x: (j['x'] as num).toDouble(),
          y: (j['y'] as num).toDouble(),
          w: (j['w'] as num).toDouble(),
          h: (j['h'] as num).toDouble(),
        );
}

/// 便签：一次"随手记"的容器，可含 0..N 个事项。
///
/// 生命周期：打开 → 记录 → 整理 → 全部事项完成 → 关闭归档。
/// [rawContent] 永不因 AI 整理而改变，整理只是把行"升级"为事项。
class Note {
  const Note({
    required this.id,
    required this.kind,
    required this.status,
    required this.rawContent,
    required this.createdAt,
    required this.updatedAt,
    this.title,
    this.color,
    this.pinned = false,
    this.window,
    this.closedAt,
    this.deletedAt,
    this.hlc,
  });

  final String id;
  final NoteKind kind;
  final NoteStatus status;

  /// 原始文字，多行。整理不改写它。
  final String rawContent;

  /// AI 生成的短标题，可改可空。
  final String? title;
  final String? color;
  final bool pinned;
  final NoteWindow? window;

  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? closedAt;
  final DateTime? deletedAt;

  /// 同步用混合逻辑时钟，M4 起写入。
  final String? hlc;

  bool get isDeleted => deletedAt != null;
  bool get isClosed => status == NoteStatus.closed;

  /// 按行拆分原始内容，供"行转事项"与 AI 整理使用。
  List<String> get lines => rawContent.split('\n');

  static final _prefix = RegExp(r'^(?:#{1,6}\s+|>\s+|(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?)');
  static final _emphasis = RegExp(r'(\*{1,3}|__|~~|\x60)(?=\S)(.+?)\1');
  static final _link = RegExp(r'\[([^\]\n]+)\]\(https?://[^\s()]+\)');

  static String lineBody(String line) => line.trim().replaceFirst(_prefix, '').trim();

  static String lineTitle(String line) =>
      lineBody(line).replaceAllMapped(_link, (match) => match[1]!)
          .replaceAllMapped(_emphasis, (match) => match[2]!);

  /// 将便签行还原为剥离列表/Markdown/快捷语法/时间短语后的归一化标题，用于匹配整理产出的事项。
  static String normalizedLineTitle(String line, {DateTime? now}) {
    final base = lineTitle(line);
    if (base.isEmpty) return '';
    final syntax = const SyntaxParser().parse(base);
    final ref = now ?? DateTime.now();
    final time = const TimeParser().parse(syntax.cleanTitle, ref);
    return polishTaskTitle(syntax.cleanTitle, matchedTimeText: time?.matchedText);
  }

  static bool matchesLine(String line, String itemTitle) {
    final trimmed = line.trim();
    if (trimmed == itemTitle || lineTitle(trimmed) == itemTitle) return true;
    final strippedSyntax = const SyntaxParser().parse(lineTitle(trimmed)).cleanTitle;
    if (strippedSyntax.isNotEmpty && strippedSyntax == itemTitle) return true;
    // 含时间短语的整理行：仅当剥离时间词后的净标题非空且精确相等时视为绑定。
    final normalized = normalizedLineTitle(trimmed);
    return normalized.isNotEmpty && normalized == itemTitle;
  }

  static Map<int, Item> itemsByLine(List<String> lines, Iterable<Item> items) {
    final result = <int, Item>{};
    for (final item in items) {
      final index = item.lineIndex;
      if (index == null || index < 0 || index >= lines.length) continue;
      if (matchesLine(lines[index], item.title)) result[index] = item;
    }
    return result;
  }

  Note copyWith({
    NoteKind? kind,
    NoteStatus? status,
    String? rawContent,
    String? title,
    String? color,
    bool? pinned,
    NoteWindow? window,
    DateTime? updatedAt,
    DateTime? closedAt,
    DateTime? deletedAt,
    String? hlc,
    bool clearClosedAt = false,
    bool clearTitle = false,
    bool clearDeletedAt = false,
  }) =>
      Note(
        id: id,
        kind: kind ?? this.kind,
        status: status ?? this.status,
        rawContent: rawContent ?? this.rawContent,
        title: clearTitle ? null : title ?? this.title,
        color: color ?? this.color,
        pinned: pinned ?? this.pinned,
        window: window ?? this.window,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        closedAt: clearClosedAt ? null : (closedAt ?? this.closedAt),
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        hlc: hlc ?? this.hlc,
      );

  factory Note.create({
    required String rawContent,
    NoteKind kind = NoteKind.text,
    String? title,
    String? color,
    required Clock clock,
    String? id,
  }) {
    final now = clock.now();
    return Note(
      id: id ?? '',
      kind: kind,
      status: NoteStatus.active,
      rawContent: rawContent,
      title: title,
      color: color,
      createdAt: now,
      updatedAt: now,
    );
  }
}
