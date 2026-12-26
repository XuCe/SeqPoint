import 'package:seqpoint_core/seqpoint_core.dart';
import 'package:test/test.dart';

void main() {
  test('内置 11 个常用 AI 服务商预设与关键默认值', () {
    expect(aiProviderPresets, hasLength(11));
    final zhipu = findAiPreset('zhipu')!;
    expect(zhipu.models, contains('glm-4-flash'));
    expect(zhipu.defaultVisionModel, 'glm-4v-flash');
    expect(zhipu.freeTierNote, isNotNull);

    final claude = findAiPreset('claude')!;
    expect(claude.protocol, AiProtocol.anthropic);

    final hunyuan = findAiPreset('hunyuan')!;
    expect(hunyuan.models, contains('hunyuan-lite'));

    expect(findAiPreset('unknown'), isNull);
  });

  test('normalizeAiBaseUrl 剥离末尾接口路径与多余斜杠', () {
    expect(
      normalizeAiBaseUrl('https://open.bigmodel.cn/api/paas/v4/chat/completions'),
      'https://open.bigmodel.cn/api/paas/v4',
    );
    expect(
      normalizeAiBaseUrl('https://api.anthropic.com/v1/messages/'),
      'https://api.anthropic.com/v1',
    );
    expect(
      normalizeAiBaseUrl('https://api.deepseek.com///'),
      'https://api.deepseek.com',
    );
  });

  test('extractModelJsonMap 处理思维链、围栏代码块、尾逗号与中文引号', () {
    expect(extractModelJsonMap('{"items":[]}'), {'items': []});
    expect(
      extractModelJsonMap(
        '<think>先想一下</think>\n```json\n{"items":[{"title":"买菜",},],}\n```',
      ),
      {
        'items': [
          {'title': '买菜'},
        ],
      },
    );
    expect(
      extractModelJsonMap('好的，结果如下：{“items”: []} 供参考'),
      {'items': []},
    );
    expect(
      extractModelJsonMap('{"items": [{"title": "完成“Q4”复盘",}]}'),
      {
        'items': [
          {'title': '完成“Q4”复盘'},
        ],
      },
    );
    expect(() => extractModelJsonMap('完全不是JSON'), throwsFormatException);
  });
}
