import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('带语法行升级后编辑其他行保持绑定，正文改勾选会结转循环事项', () {
    final db = SeqDatabase.inMemory()..migrate();
    addTearDown(db.close);
    final clock = FakeClock(DateTime(2026, 9, 10, 9, 0));
    final notes = NoteRepository(db, clock: clock);
    final items = ItemRepository(db, clock: clock);
    final activities = ActivityRepository(db, clock: clock);
    final service = NoteService(
      db: db,
      notes: notes,
      items: items,
      activities: activities,
      clock: clock,
    );

    final note = service.capture('- [ ] 交周报 #工作 !! @30m\n补充备注');
    final item = items.insert(Item(
      id: newId(),
      noteId: note.id,
      lineIndex: 0,
      title: '交周报',
      status: ItemStatus.todo,
      priority: Priority.p1,
      source: ItemSource.ai,
      dueAt: DateTime(2026, 9, 10, 18, 0),
      recurrence: 'daily',
      createdAt: clock.now(),
      updatedAt: clock.now(),
    ));

    service.editContent(note.id, '- [ ] 交周报 #工作 !! @30m\n补充备注已改');
    final afterEdit = items.byId(item.id)!;
    expect(afterEdit.deletedAt, isNull);
    expect(afterEdit.lineIndex, 0);
    expect(afterEdit.title, '交周报');

    service.editContent(note.id, '- [x] 交周报 #工作 !! @30m\n补充备注已改');
    final completed = items.byId(item.id)!;
    expect(completed.status, ItemStatus.done);
    final nextItems = items
        .byNote(note.id)
        .where((i) => i.id != item.id && i.status == ItemStatus.todo)
        .toList();
    expect(nextItems, hasLength(1));
    expect(nextItems.single.dueAt?.toLocal(), DateTime(2026, 9, 11, 18, 0));
  });

  test('RecurrenceCalculator 跨多年逾期 weekly 与 biweekly 推进且 interval_days:1 描述为每天', () {
    final anchor = DateTime(2020, 1, 6, 9, 30); // 周一
    final after = DateTime(2026, 12, 26, 12, 0);
    final nextWeekly = RecurrenceCalculator.nextOccurrence(
      'weekly:1,3,5',
      anchor,
      afterLocal: after,
    );
    expect(nextWeekly, isNotNull);
    expect(nextWeekly!.isAfter(after), isTrue);
    expect([1, 3, 5], contains(nextWeekly.weekday));
    expect(nextWeekly.hour, 9);
    expect(nextWeekly.minute, 30);

    final nextBiweekly = RecurrenceCalculator.nextOccurrence(
      'biweekly:1',
      anchor,
      afterLocal: after,
    );
    expect(nextBiweekly, isNotNull);
    expect(nextBiweekly!.isAfter(after), isTrue);
    expect(nextBiweekly.weekday, DateTime.monday);

    expect(RecurrenceCalculator.describe('interval_days:1'), '每天');
  });

  test('AnthropicProvider 自动补 /v1/messages 且识别 max_tokens 截断', () async {
    Uri? seenUri;
    final provider = AnthropicProvider(
      clientFactory: () => MockClient((req) async {
        seenUri = req.url;
        return http.Response(
          jsonEncode({
            'stop_reason': 'max_tokens',
            'content': [
              {'type': 'text', 'text': '{"items":['},
            ],
          }),
          200,
        );
      }),
    );

    final res = await provider.complete(
      prompt: '整理',
      schemaHint: '{}',
      apiKey: 'sk-ant-test',
      config: const ProviderConfig(
        id: 'anthropic',
        baseUrl: 'https://api.anthropic.com',
        model: 'claude-sonnet-4-5',
      ),
    );
    expect(seenUri?.toString(), 'https://api.anthropic.com/v1/messages');
    expect(res, isA<Err<Map<String, Object?>>>());
    expect((res as Err).code, 'truncated_response');
  });

  test('OpenAiCompatibleProvider 的 400 兼容降级与 length 扩 token 各自独立重试', () async {
    final calls = <Map<String, Object?>>[];
    final provider = OpenAiCompatibleProvider(
      enableCompatRetry: true,
      clientFactory: () => MockClient((req) async {
        final payload = jsonDecode(req.body) as Map<String, Object?>;
        calls.add(payload);
        if (calls.length == 1) {
          return http.Response('{"error":"unsupported"}', 400);
        }
        if (calls.length == 2) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'finish_reason': 'length',
                  'message': {'content': ''},
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'finish_reason': 'stop',
                'message': {'content': '{"ok":true}'},
              },
            ],
          }),
          200,
        );
      }),
    );

    final res = await provider.complete(
      prompt: 'hello',
      schemaHint: '{"ok":boolean}',
      apiKey: 'sk-test',
      config: const ProviderConfig(
        id: 'openaiCompatible',
        baseUrl: 'https://example.com/v1',
        model: 'gpt-test',
      ),
    );
    expect(calls, hasLength(3));
    expect(calls[0].containsKey('response_format'), isTrue);
    expect(calls[1].containsKey('response_format'), isFalse);
    expect(calls[2]['max_tokens'], 4096);
    expect(res.valueOrNull, {'ok': true});
  });

  test('TimeParser 不误判楼号与页码且平年 2月29日不溢出', () {
    final parser = const TimeParser();
    final now = DateTime(2026, 2, 1, 9, 0);
    expect(parser.parse('去3号楼取快递', now), isNull);
    expect(parser.parse('阅读第3-5页文档', now), isNull);
    final feb29 = parser.parse('2月29日提交材料', now);
    expect(feb29, isNull);
  });

  test('SyntaxParser 排除 !alarms、解析紧贴中文的 @30m 且不误伤明天前进', () {
    final parser = const SyntaxParser();
    final parsed = parser.parse('明天开会 !alarms');
    expect(parsed.alarmOverride, AlarmOverride.inherit);

    final tight = parser.parse('明天开会!alarm紧贴@30m');
    expect(tight.alarmOverride, AlarmOverride.on);
    expect(tight.stageOffsetsMinutes, [-30]);
    expect(tight.cleanTitle, isNot(contains('!alarm')));
    expect(tight.cleanTitle, isNot(contains('@30m')));

    final march = polishTaskTitle('明天前进', matchedTimeText: '明天');
    expect(march, '前进');
  });

  test('SmartQueryParser 多个时间词由后者覆盖而非落入关键词', () {
    final now = DateTime(2026, 12, 26, 10, 0);
    final parsed = SmartQueryParser.parse('本周 明天 评审', now);
    expect(parsed.timeRange?.label, '明天');
    expect(parsed.keywords, ['评审']);
  });
}
