import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  const syntax = SyntaxParser();

  test('解析多阶段提醒 @偏移', () {
    final parsed = syntax.parse('交周报 @0 @30m @1h @2h @1d @30m');
    expect(parsed.stageOffsetsMinutes, [0, -30, -60, -120, -1440]);
    expect(parsed.cleanTitle, '交周报');
  });

  test('解析强闹钟与静音覆盖', () {
    expect(syntax.parse('吃药 !alarm').alarmOverride, AlarmOverride.on);
    expect(syntax.parse('吃药 !闹钟').alarmOverride, AlarmOverride.on);
    expect(syntax.parse('早上7点叫醒我 要加闹钟').alarmOverride, AlarmOverride.on);
    expect(syntax.parse('整理桌面 !noalarm').alarmOverride, AlarmOverride.off);
    expect(syntax.parse('整理桌面 !静音').alarmOverride, AlarmOverride.off);
    expect(syntax.parse('提醒我交报告 不要闹钟').alarmOverride, AlarmOverride.off);
    expect(syntax.parse('普通待办').alarmOverride, AlarmOverride.inherit);
  });

  test('优先级别名且不误伤句尾感叹号', () {
    expect(syntax.parse('线上故障 !!!').priorityName, 'p0');
    expect(syntax.parse('!紧急 线上故障').priorityName, 'p0');
    expect(syntax.parse('回复报价 !!').priorityName, 'p1');
    expect(syntax.parse('!重要 回复报价').priorityName, 'p1');
    expect(syntax.parse('快点!!').priorityName, isNull);
    expect(syntax.parse('快点!!').cleanTitle, '快点!!');
  });

  test('polishTaskTitle 剥离引导词与时间残词并保留短标题保护', () {
    expect(polishTaskTitle('提醒我明天交报表', matchedTimeText: '明天'), '交报表');
    expect(polishTaskTitle('周五前提交方案', matchedTimeText: '周五'), '提交方案');
    expect(polishTaskTitle('别忘了周五之前发邮件', matchedTimeText: '周五'), '发邮件');
    expect(polishTaskTitle('明天交前', matchedTimeText: '明天'), '交前');
    expect(polishTaskTitle('请提醒我明早的时候带电脑', matchedTimeText: '明早'), '带电脑');
  });
}
