part of 'main.dart';

Future<void> people(
  BuildContext ctx,
  Controller c,
  String action, {
  LinkBot? b,
  LinkGroup? g,
}) async {
  final peer = c.peer;
  final args = <String, dynamic>{'bot': ?b?.id, 'group': ?g?.id};
  if (action == 'delete' || action == 'clear') {
    if (await confirm(
      ctx,
      action == 'clear' ? ui('清空对话') : ui('永久删除'),
      b?.name ?? g!.name,
      ui('确定'),
    )) {
      await peer.call(
        action == 'clear'
            ? LinkMethods.clearBotChat
            : g == null
            ? LinkMethods.deleteBot
            : LinkMethods.deleteGroup,
        args,
      );
      if (b != null && b.id == c.bot || g != null && g.id == c.group) c.leave();
    }
    return;
  }
  final memory = action == 'memory'
      ? map(await peer.call(LinkMethods.botMemory, args))
      : null;
  if (!ctx.mounted) return;
  final values = <String, dynamic>{
    ...args,
    ...?memory,
    if (memory == null) 'name': b?.name ?? g?.name ?? '',
    if (b != null) ...b.toJson(),
    if (g != null) ...{'rules': g.rules, 'passes': g.passes, 'gap': g.gap},
  };
  final members = {...?g?.members};
  final abilities = {...?b?.abilities};
  final title = {
    'bot': ui('助手设置'),
    'group': ui('群聊设置'),
    'me': ui('个人资料'),
    'memory': ui('助手记忆'),
  }[action]!;
  Widget field(String key, String name, [int lines = 1]) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Field(
      maxLines: lines,
      initialValue: '${values[key] ?? ''}',
      placeholder: name,
      onChanged: (v) => values[key] = v,
    ),
  );
  final ok = await showIdeModal<bool>(
    ctx,
    builder: (x) => StatefulBuilder(
      builder: (_, set) => IdeModal(
        maxWidth: 610,
        title: title,
        actions: [
          IdeButton(
            secondary: true,
            onPressed: () => Navigator.pop(x),
            label: ui('取消'),
          ),
          IdeButton(
            secondary: false,
            onPressed: () => Navigator.pop(x, true),
            label: ui('保存'),
          ),
        ],
        child: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              children: [
                if (memory != null) ...[
                  field('text', ui('关于我'), 6),
                  field('self', ui('关于助手'), 6),
                ] else
                  field('name', ui('名称')),
                if (action == 'bot' || action == 'me') ...[
                  field('gender', ui('性别')),
                  field('signature', ui('签名')),
                ],
                if (action == 'bot') ...[
                  field('avatar', ui('头像表情')),
                  field('identity', ui('角色设定'), 4),
                  field('style', ui('说话风格'), 2),
                  for (final e in {
                    BotAbility.agents: ui('管理编程会话'),
                    BotAbility.browser: ui('使用浏览器'),
                    BotAbility.proactive: ui('主动提醒'),
                  }.entries)
                    checkRow(
                      value: abilities.contains(e.key),
                      title: Text(e.value),
                      onChanged: (v) => set(() {
                        v == true
                            ? abilities.add(e.key)
                            : abilities.remove(e.key);
                      }),
                    ),
                  for (final e in {
                    'chatOnly': ui('仅聊天'),
                    'writesFirst': ui('可主动发言'),
                  }.entries)
                    toggleRow(
                      title: Text(e.value),
                      value: values[e.key] ?? (e.key == 'writesFirst'),
                      onChanged: (v) => set(() => values[e.key] = v),
                    ),
                ],
                if (action == 'group') ...[
                  field('rules', ui('群聊规则'), 3),
                  field('passes', ui('最大传话次数')),
                  field('gap', ui('发言间隔（秒）')),
                  for (final bot in c.state?.bots ?? <LinkBot>[])
                    checkRow(
                      title: Text(bot.name),
                      value: members.contains(bot.id),
                      onChanged: (v) => set(() {
                        v == true
                            ? members.add(bot.id)
                            : members.remove(bot.id);
                      }),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (ok != true) return;
  if (memory != null) {
    if (values['text'] != memory['text']) {
      await peer.call(LinkMethods.setBotMemory, {
        ...args,
        'text': values['text'],
      });
    }
    if (values['self'] != memory['self']) {
      await peer.call(LinkMethods.setBotSelf, {
        ...args,
        'text': values['self'],
      });
    }
    return;
  }
  if (values['name'].trim().isEmpty) throw ui('请输入名称');
  if (action == 'group') {
    values['members'] = members.toList();
    values['passes'] = int.tryParse('${values['passes']}') ?? linkGroupPasses;
    values['gap'] = int.tryParse('${values['gap']}') ?? 0;
  } else if (action == 'bot') {
    values['abilities'] = [for (final a in abilities) a.name];
  }
  await peer.call(
    action == 'group'
        ? LinkMethods.saveGroup
        : action == 'bot'
        ? LinkMethods.saveBot
        : LinkMethods.setMe,
    values,
  );
}
