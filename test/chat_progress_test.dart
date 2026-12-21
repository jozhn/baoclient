import 'dart:io';

import 'package:bao_link/bao_link.dart';
import 'package:baoclient/client.dart';
import 'package:baoclient/main.dart';
import 'package:baocode/chat/panels/goal_panel.dart';
import 'package:baocode/chat/panels/todo_panel.dart';
import 'package:baocode/kernel/kernel_types.dart' show GoalState;
import 'package:baocode/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Conversation {
  final controller = Controller(
    LinkStore(File('unused'), LinkIdentity.generate()),
  );
  late final feed = RemoteFeed(controller);
  final draft = ChatDraft();

  Future<void> show(
    WidgetTester tester, {
    List<Object?> items = const [],
    Json? goal,
    bool live = true,
    Json? interaction,
  }) async {
    controller.items = items;
    controller.update = LinkSessionUpdate(
      session: 'test',
      start: 0,
      count: items.length,
      items: items,
      live: live,
      interaction: interaction,
      goal: goal,
    );
    feed.sync();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 245,
            child: ChatProgress(
              feed: feed,
              stateKey: draft,
              update: controller.update,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  void dispose() {
    feed.dispose();
    controller.dispose();
  }
}

void main() {
  testWidgets(
    'goal-only updates change activity, metadata and local dismissal',
    (tester) async {
      final chat = _Conversation();
      addTearDown(chat.dispose);
      GoalPanel panel() => tester.widget<GoalPanel>(find.byType(GoalPanel));
      final active = {
        'condition': 'Finish the migration',
        'state': 'active',
        'checks': 2,
        'reason': 'One table left',
        'setAt': DateTime.now().millisecondsSinceEpoch,
      };
      await chat.show(tester, goal: active);
      expect(panel().activity, GoalActivity.working);
      expect(panel().goal.checks, 2);
      expect(panel().goal.lastReason, 'One table left');
      expect(panel().goal.setAt?.millisecondsSinceEpoch, active['setAt']);
      expect(panel().onSet, isNull);
      expect(panel().onClear, isNull);
      await chat.show(tester, goal: active, interaction: {'title': 'Proceed?'});
      expect(panel().activity, GoalActivity.needsYou);
      await chat.show(tester, goal: active, live: false);
      expect(panel().activity, GoalActivity.waiting);
      final failed = {...active, 'state': 'failed'};
      await chat.show(tester, goal: failed, live: false);
      expect(panel().goal.state, GoalState.failed);
      panel().onDismiss();
      await chat.show(tester, goal: {...failed}, live: false);
      expect(find.byType(GoalPanel), findsNothing);
      expect(chat.controller.update!.goal, failed);
      await chat.show(
        tester,
        goal: {...active, 'state': 'met', 'duration': 2567, 'tokens': 91},
        live: false,
      );
      expect(panel().goal.duration, const Duration(milliseconds: 2567));
      expect(panel().goal.tokens, 91);
      await chat.show(tester);
      expect(find.byType(GoalPanel), findsNothing);
      await chat.show(
        tester,
        goal: {'condition': 'Unknown', 'state': 'future'},
      );
      expect(find.byType(GoalPanel), findsNothing);
    },
  );

  testWidgets(
    'remote task updates revive a stale plan, empty and idle turns clear it',
    (tester) async {
      final chat = _Conversation();
      addTearDown(chat.dispose);
      TodoDock dock() => tester.widget<TodoDock>(find.byType(TodoDock));
      const create = {
        't': 'tool',
        'kind': 'todo',
        'tool': 'TaskCreate',
        'task': {'subject': 'Review'},
        'output': 'Task #7 created',
      };
      const prompt = {'t': 'user', 'text': 'Continue'};
      const update = {
        't': 'tool',
        'kind': 'todo',
        'tool': 'TaskUpdate',
        'task': {
          'taskId': '7',
          'status': 'in_progress',
          'subject': 'Review changes',
        },
      };
      const clear = {
        't': 'tool',
        'kind': 'todo',
        'tool': 'TodoWrite',
        'todos': [],
      };
      await chat.show(tester, items: [create]);
      expect(dock().board?.headline?.content, 'Review');
      await chat.show(tester, items: [create, prompt]);
      expect(dock().board, isNull);
      await chat.show(
        tester,
        items: [create, prompt, update],
        goal: {'condition': 'Ship', 'state': 'active'},
      );
      expect(dock().board?.total, 1);
      expect(dock().board?.current?.content, 'Review changes');
      expect(find.byType(GoalPanel), findsOneWidget);
      await chat.show(tester, items: [create, prompt, update, clear]);
      expect(dock().board, isNull);
      await chat.show(tester, items: [create, update], live: false);
      expect(dock().board, isNull);
    },
  );
}
