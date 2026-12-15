import 'package:baocode/chat/chat_models.dart';
import 'package:baocode/chat/step_folds.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  StepFolds fold(List<ChatItem> rows, {bool live = false}) => StepFolds.of(
    rows.length,
    (i) => rows[i],
    live: live,
    collapseSummaries: true,
  );
  const read = ToolCallItem(kind: ToolKind.read, target: 'a.dart');
  const report = AssistantTextItem('Progress');
  const finalText = AssistantTextItem('Summary', finalReply: true);
  const prompt = UserMessageItem(text: 'Check it');
  const timed = UserMessageItem(text: 'Check', worked: Duration(seconds: 20));

  test('live work stays visible until the summary arrives', () {
    expect(fold([prompt, report, read], live: true).workAt(1), isNull);
    final done = fold([prompt, report, read, finalText]);
    expect(done.workAt(1)?.end, 3);
    expect(done.workAt(3), isNull);
  });

  test('paged tail folds before and after loading its prompt', () {
    final tail = fold([read, report, read, finalText]);
    expect(tail.workAt(0)?.end, 3);
    expect(tail.workAt(0)?.worked, isNull);
    final complete = fold([timed, read, report, read, finalText]);
    expect(complete.workAt(1)?.end, 4);
    expect(complete.workAt(1)?.worked, timed.worked);
    expect(complete.workAt(4), isNull);
  });

  test('separate turns keep their answers and reveal steps in one click', () {
    final rows = [timed, read, finalText, prompt, read, read, finalText];
    final done = fold(rows);
    expect(done.workAt(1)?.end, 2);
    expect(done.workAt(2), isNull);
    expect(done.workAt(4)?.end, 6);
    expect(done.rowAt(5, read, (_) => false).item, isFalse);
    expect(
      done.rowAt(5, read, (f) => f.kind == StepFoldKind.work).item,
      isTrue,
    );
    expect(done.workAt(6), isNull);
  });
}
