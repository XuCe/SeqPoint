import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_markdown_editor/live_markdown_editor.dart';
import 'package:seqpoint_app/shared/note_markdown_field.dart';

/// Windows 引擎收到 setEditingState 会结束正在进行的输入法组字，之后每次拼音
/// 更新都被当成已上屏的文字插入，出现"wwuwu'z乌镇"。所以平台刚发来的值不能
/// 原样回送；只有应用自己改了内容才同步给平台。
void main() {
  Iterable<MethodCall> sentStates(WidgetTester tester) => tester.testTextInput.log
      .where((call) => call.method == 'TextInput.setEditingState');
  Iterable<MethodCall> reconnects(WidgetTester tester) => tester.testTextInput.log
      .where((call) => call.method == 'TextInput.setClient' ||
          call.method == 'TextInput.clearClient');

  Future<MarkdownEditorController> pumpEditor(WidgetTester tester) async {
    final controller = MarkdownEditorController(text: '经营平台 app端 打包\n');
    controller.selection = TextSelection.collapsed(offset: controller.text.length);
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: NoteMarkdownField(controller: controller)),
    ));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isRegistered, isTrue);
    tester.testTextInput.log.clear();
    return controller;
  }

  testWidgets('拼音组字过程中不把平台发来的值回送给平台', (tester) async {
    final controller = await pumpEditor(tester);
    final base = controller.text;
    for (final pinyin in ['w', 'wu', "wu'z"]) {
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: '$base$pinyin',
        selection: TextSelection.collapsed(offset: base.length + pinyin.length),
        composing: TextRange(start: base.length, end: base.length + pinyin.length),
      ));
      await tester.pump();
      await tester.pump();
    }
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: '$base乌镇',
      selection: TextSelection.collapsed(offset: base.length + 2),
    ));
    await tester.pumpAndSettle();
    expect(reconnects(tester), isEmpty);
    expect(sentStates(tester), isEmpty);
    expect(controller.text, '$base乌镇');
  });

  testWidgets('应用自己改了正文仍会同步给平台', (tester) async {
    final controller = await pumpEditor(tester);
    tester.testTextInput.updateEditingValue(TextEditingValue(
      text: '${controller.text}视频',
      selection: TextSelection.collapsed(offset: controller.text.length + 2),
    ));
    await tester.pumpAndSettle();
    expect(sentStates(tester), isEmpty);
    controller.value = const TextEditingValue(
      text: '- [ ] 接入',
      selection: TextSelection.collapsed(offset: 8),
    );
    await tester.pumpAndSettle();
    expect(sentStates(tester).single.arguments, containsPair('text', '- [ ] 接入'));
  });

  testWidgets('组字期间不拦截退格、回车、方向键、Esc 与 process 按键', (tester) async {
    final controller = await pumpEditor(tester);
    final base = controller.text;
    const pinyin = 'zhong';
    final composingValue = TextEditingValue(
      text: '$base$pinyin',
      selection: TextSelection.collapsed(offset: base.length + pinyin.length),
      composing: TextRange(start: base.length, end: base.length + pinyin.length),
    );
    tester.testTextInput.updateEditingValue(composingValue);
    await tester.pump();
    tester.testTextInput.log.clear();

    for (final key in [
      LogicalKeyboardKey.backspace,
      LogicalKeyboardKey.delete,
      LogicalKeyboardKey.enter,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.escape,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }
    // LogicalKeyboardKey.process 没有对应物理键，直接派发按键事件验证不拦截组字。
    FocusManager.instance.primaryFocus?.onKeyEvent?.call(
      FocusManager.instance.primaryFocus!,
      const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey(0),
        logicalKey: LogicalKeyboardKey.process,
        timeStamp: Duration.zero,
      ),
    );
    await tester.pump();

    expect(controller.value, composingValue);
    expect(sentStates(tester), isEmpty);
    expect(reconnects(tester), isEmpty);
  });

  testWidgets('中文语言环境下原生右键菜单标签为中文', (tester) async {
    final controller = MarkdownEditorController(text: '测试右键菜单');
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 2);
    addTearDown(controller.dispose);
    const channel = MethodChannel('native_adaptive_toolbox/menu');
    final messenger = tester.binding.defaultBinaryMessenger;
    List<String>? labels;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'showMenu') {
        final args = call.arguments as Map;
        final items = args['items'] as List;
        labels = [for (final item in items) (item as Map)['label'] as String];
        return true;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: NoteMarkdownField(controller: controller)),
    ));
    await tester.pumpAndSettle();

    final target = tester.getTopLeft(find.byType(LiveMarkdownEditor)) + const Offset(10, 10);
    await tester.tapAt(target, buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();

    expect(labels, containsAll(['粘贴', '全选']));
    expect(labels, isNot(contains('Paste')));
    expect(labels, isNot(contains('Select all')));
  });
}
