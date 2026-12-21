import 'dart:async';
import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart' show Chat, RemoteInteractionPanel;
import 'package:baocode/chat/chat_models.dart' show DiffLine, DiffLineType;
import 'package:baocode/chat/panels/interaction_panel.dart';
import 'package:baocode/kernel/kernel_types.dart';
import 'package:baocode/l10n/app_localizations.dart';
import 'package:baocode/link/interaction_codec.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Client extends Controller {
  _Client() : super(LinkStore(File('unused'), LinkIdentity.generate())) {
    device = 'desktop';
    online = true;
    session = 's';
  }

  final calls = <Json>[];
  final errors = <Object>[];
  Completer<Json>? pending;

  @override
  Future<Json> call(String method, [Json params = const {}]) async {
    expect(method, LinkMethods.answer);
    calls.add(params);
    return pending?.future ?? Future.value({});
  }

  void show(Json request) {
    update = LinkSessionUpdate.fromJson({
      'session': session,
      'interaction': request,
    });
  }

  InteractionAnswer get answer =>
      InteractionCodec.decodeAnswer(calls.single['answer'])!;
}

Future<void> _render(WidgetTester tester, _Client client, Json request) async {
  client.show(request);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 480,
            child: RemoteInteractionPanel(
              controller: client,
              request: request,
              onError: client.errors.add,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

const _approval = ApprovalRequest(
  id: 'a',
  title: 'Allow tool?',
  toolName: 'Bash',
  reason: 'Check changes',
  alwaysAllowLabel: 'Always allow status',
  preview: CommandPreview('git status', description: 'Read the worktree'),
);

const _questions = QuestionRequest(
  id: 'q',
  title: 'Preferences',
  questions: [
    Question(
      prompt: 'Pick one',
      header: 'Runtime',
      options: [QuestionOption('Dart', description: 'Stable')],
      allowOther: false,
    ),
    Question(
      prompt: 'Pick several',
      header: 'Targets',
      options: [QuestionOption('Web'), QuestionOption('Desktop')],
      allowMultiple: true,
      otherLabel: 'Custom target',
    ),
  ],
);

void main() {
  late _Client client;
  setUp(() => client = _Client());
  tearDown(() => client.dispose());

  testWidgets(
    'a narrow conversation keeps the decision and composer accessible alongside progress',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(410, 360);
      addTearDown(tester.view.reset);
      client.online = true;
      client.project = 'p';
      client.state = LinkState.fromJson({
        'projects': [
          {'id': 'p', 'name': 'Project', 'path': '/work'},
        ],
      });
      client.items = [
        {'t': 'user', 'text': 'Check status'},
        {
          't': 'tool',
          'kind': 'todo',
          'tool': 'TodoWrite',
          'todos': [
            {'content': 'Test', 'status': 'in_progress'},
          ],
        },
      ];
      client.update = LinkSessionUpdate.fromJson({
        'session': 's',
        'live': true,
        'goal': {'condition': 'Finish all tasks', 'state': 'active'},
        'interaction': InteractionCodec.encode(_approval),
        'changes': [
          {'path': 'a.dart', 'added': 2, 'removed': 1},
        ],
        'queued': [
          {
            'id': 'queued',
            'item': {'t': 'user', 'text': 'Then run tests'},
          },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Chat(
              client,
              usage: null,
              onCloseContext: () {},
              onProject: (_) {},
              onFiles: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(InteractionPanel), findsOneWidget);
      await tester.enterText(
        find.byType(TextField).last,
        List.filled(10, 'keep this draft').join('\n'),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(TextField).last.hitTestable(), findsOneWidget);
      expect(client.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'command details and explicit always decision use the Link codec',
    (tester) async {
      await _render(tester, client, InteractionCodec.encode(_approval));
      expect(find.text('Read the worktree'), findsOneWidget);
      expect(find.text(r'$ git status', findRichText: true), findsOneWidget);
      expect(find.text('Always allow status'), findsOneWidget);
      expect(client.calls, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2, character: '2');
      expect(client.calls.single, {
        'session': 's',
        'request': 'a',
        'answer': {'t': 'approval', 'decision': 'allowAlways'},
      });
      expect(
        (client.answer as ApprovalAnswer).decision,
        ApprovalDecision.allowAlways,
      );
    },
  );

  testWidgets('diff rows retain signs and denial feedback is trimmed', (
    tester,
  ) async {
    await _render(
      tester,
      client,
      InteractionCodec.encode(
        const ApprovalRequest(
          id: 'd',
          title: 'Change file?',
          toolName: 'Edit',
          preview: DiffPreview('lib/main.dart', [
            DiffLine(DiffLineType.removed, 8, 'old'),
            DiffLine(DiffLineType.added, 8, 'new'),
          ]),
        ),
      ),
    );
    expect(find.text('lib/main.dart'), findsOneWidget);
    expect(find.text('- old'), findsOneWidget);
    expect(find.text('+ new'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(client.calls, isEmpty);
    await tester.enterText(find.byType(TextField), '  Keep the old value  ');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    final answer = client.answer as ApprovalAnswer;
    expect(answer.decision, ApprovalDecision.deny);
    expect(answer.message, 'Keep the old value');
  });

  testWidgets(
    'step navigation, custom text and multi-select survive a fresh update',
    (tester) async {
      await _render(tester, client, InteractionCodec.encode(_questions));
      expect(find.text('Runtime'), findsOneWidget);
      expect(find.text('Stable'), findsOneWidget);
      expect(find.text('Other'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Targets'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2, character: '2');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      await _render(tester, client, InteractionCodec.encode(_questions));
      await tester.tap(find.text('Custom target'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  Tablet  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      expect((client.answer as QuestionAnswer).picks, [
        ['Dart'],
        ['Web', 'Desktop', 'Tablet'],
      ]);
    },
  );

  testWidgets('Escape skips unanswered questions and denies approvals', (
    tester,
  ) async {
    await _render(tester, client, InteractionCodec.encode(_questions));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect((client.answer as QuestionAnswer).skipped, isTrue);
    client.calls.clear();
    await _render(tester, client, InteractionCodec.encode(_approval));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect((client.answer as ApprovalAnswer).decision, ApprovalDecision.deny);
  });

  testWidgets('a held Enter cannot approve the next tool', (tester) async {
    await _render(tester, client, InteractionCodec.encode(_approval));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    expect(
      (client.answer as ApprovalAnswer).decision,
      ApprovalDecision.allowOnce,
    );
    await _render(tester, client, {
      ...InteractionCodec.encode(_approval),
      'id': 'next',
    });
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(client.calls, hasLength(1));
  });

  testWidgets(
    'stale callbacks, duplicate submissions and late failures are ignored',
    (tester) async {
      final request = InteractionCodec.encode(_approval);
      await _render(tester, client, request);
      final respond = tester
          .widget<InteractionPanel>(find.byType(InteractionPanel))
          .onAnswer;
      const once = ApprovalAnswer(ApprovalDecision.allowOnce);
      client.online = false;
      respond(once);
      client.online = true;
      client.device = 'other';
      respond(once);
      client.device = 'desktop';
      client.show({...request, 'reason': 'Changed'});
      respond(once);
      expect(client.calls, isEmpty);
      client.show(request);
      client.pending = Completer<Json>();
      respond(once);
      respond(once);
      expect(client.calls, hasLength(1));
      await _render(tester, client, InteractionCodec.encode(_questions));
      client.pending!.completeError(StateError('late'));
      await tester.pump();
      respond(once);
      expect(client.calls, hasLength(1));
      expect(client.errors, isEmpty);
      expect(find.text('Runtime'), findsOneWidget);
    },
  );

  testWidgets(
    'malformed previews fail closed and absent always is never granted',
    (tester) async {
      final request = InteractionCodec.encode(_approval)..remove('always');
      await _render(tester, client, {
        ...request,
        'preview': {
          't': 'diff',
          'path': 'a',
          'lines': [
            [99, 1, 'x'],
          ],
        },
      });
      expect(find.byType(InteractionPanel), findsNothing);
      await _render(tester, client, {
        ...request,
        'preview': {'t': 'text', 'text': 'Review this plan'},
      });
      expect(find.text('Review this plan'), findsOneWidget);
      tester
          .widget<InteractionPanel>(find.byType(InteractionPanel))
          .onAnswer(const ApprovalAnswer(ApprovalDecision.allowAlways));
      expect(client.calls, isEmpty);
    },
  );
}
