import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'keys.dart';
import 'localization.dart';
import 'markdown.dart';
import 'model_target.dart';
import 'mwapi.dart';
import 'workspace_library.dart';
import 'conversation_export.dart';

class ModelComparisonPage extends StatefulWidget {
  const ModelComparisonPage({
    super.key,
    required this.keys,
    required this.client,
    this.library,
    this.onContinue,
    this.onUsage,
    this.saved,
  });

  final Keyring keys;
  final http.Client client;
  final WorkspaceLibrary? library;
  final Future<Thread> Function(
    String question,
    Turn reply,
    ModelTarget target,
  )?
  onContinue;
  final void Function(ModelTarget target, Turn reply)? onUsage;
  final LibraryItem? saved;

  @override
  State<ModelComparisonPage> createState() => _ModelComparisonPageState();
}

class _ModelComparisonPageState extends State<ModelComparisonPage> {
  final question = TextEditingController();
  final targets = <ModelTarget>[];
  final answers = <ModelTarget, ({Turn? reply, String? error})>{};
  Completer<void>? abort;
  String? answeredQuestion;
  bool saved = false;
  bool saving = false;
  final savedLabels = <ModelTarget, String>{};
  bool get readOnly => widget.saved != null;

  @override
  void initState() {
    super.initState();
    if (widget.saved case final item?) {
      question.text = answeredQuestion = item.title;
      for (final row in (jsonDecode(item.body) as List).cast<Json>()) {
        final target = (
          keyId: row['keyId'] as String,
          model: row['model'] as String,
        );
        targets.add(target);
        savedLabels[target] = row['label'] as String;
        answers[target] = (
          reply: row['reply'] == null
              ? null
              : Turn.fromRow(row['reply'] as Json),
          error: row['error'] as String?,
        );
      }
      return;
    }
    final key = widget.keys.active!;
    if (key.model.isNotEmpty && !isImageModel(key.model)) {
      targets.add((keyId: key.id, model: key.model));
    }
  }

  @override
  void dispose() {
    stop();
    question.dispose();
    super.dispose();
  }

  void stop() {
    final request = abort;
    if (request != null && !request.isCompleted) request.complete();
  }

  Future<void> addModel() async {
    final target = await chooseTextModel(context, widget.keys, widget.client);
    if (!mounted || target == null || abort != null) return;
    if (targets.contains(target)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.thisModelHasAlreadyBeenAddedFor)),
      );
      return;
    }
    setState(() => targets.add(target));
  }

  Future<void> compare() async {
    final prompt = question.text.trim();
    if (prompt.isEmpty || targets.length < 2 || abort != null) return;
    final request = Completer<void>();
    setState(() {
      answers.clear();
      answeredQuestion = prompt;
      saved = false;
      abort = request;
    });
    await Future.wait(
      targets.map((target) async {
        final key = widget.keys.byId(target.keyId)!;
        Turn? reply;
        String? error;
        try {
          reply = await Mwapi(widget.client, key.secret, gateway: key.gateway)
              .reply(
                target.model,
                [Turn('user', prompt)],
                streaming: false,
                abort: request.future,
              );
          widget.onUsage?.call(target, reply);
        } on http.RequestAbortedException {
          error = appSource.responseStopped;
        } catch (_) {
          error = appSource.couldNotGetAResponseFromThis;
        }
        if (mounted) {
          setState(() => answers[target] = (reply: reply, error: error));
        }
      }),
    );
    if (mounted) setState(() => abort = null);
  }

  String label(ModelTarget target) {
    final key = widget.keys.byId(target.keyId);
    return savedLabels[target] ??
        (key == null ? target.model : '${key.name} · ${key.gateway.name}');
  }

  Future<void> save() async {
    final library = widget.library;
    final prompt = answeredQuestion;
    if (library == null || prompt == null || saving) return;
    setState(() => saving = true);
    try {
      await library.save(
        kind: 'comparison',
        title: prompt,
        body: jsonEncode([
          for (final entry in answers.entries)
            {
              'keyId': entry.key.keyId,
              'model': entry.key.model,
              'label': label(entry.key),
              'reply': entry.value.reply?.toRow(0),
              'error': entry.value.error,
            },
        ]),
      );
      if (mounted) setState(() => saved = true);
    } catch (_) {
      message(appSource.couldNotSaveTheComparison);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.tr(text))));
    }
  }

  Future<void> openSaved() async {
    final library = widget.library;
    if (library == null) return;
    final thread = await Navigator.push<Thread>(
      context,
      MaterialPageRoute(
        builder: (_) => _ComparisonHistory(
          widget.keys,
          widget.client,
          library,
          widget.onContinue,
        ),
      ),
    );
    if (mounted && thread != null) Navigator.pop(context, thread);
  }

  Future<void> continueFrom(ModelTarget target, Turn reply) async {
    if (saving || widget.onContinue == null || answeredQuestion == null) return;
    setState(() => saving = true);
    try {
      final thread = await widget.onContinue!(answeredQuestion!, reply, target);
      if (mounted) Navigator.pop(context, thread);
    } catch (_) {
      message(appSource.couldNotStartAChatFromThe);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void export() {
    if (answeredQuestion case final prompt?) {
      showConversationExport(context, context.l10n.compareModels, [
        (label: context.l10n.questionForAllModels, turn: Turn('user', prompt)),
        for (final entry in answers.entries)
          (
            label: entry.key.model,
            turn:
                entry.value.reply ??
                Turn('assistant', context.tr(entry.value.error ?? '')),
          ),
      ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = abort != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.compareModels),
        actions: [
          if (!readOnly && widget.library != null)
            IconButton(
              tooltip: context.l10n.savedComparisons,
              icon: const Icon(Icons.history),
              onPressed: running || saving ? null : openSaved,
            ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (readOnly) SelectableText(question.text),
                if (!readOnly)
                  TextField(
                    controller: question,
                    enabled: !running && !saving,
                    minLines: 2,
                    maxLines: 6,
                    maxLength: 20000,
                    decoration: InputDecoration(
                      labelText: context.l10n.questionForAllModels,
                    ),
                  ),
                if (!readOnly)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final target in targets)
                        InputChip(
                          label: Text('${target.model} · ${label(target)}'),
                          onDeleted: running
                              ? null
                              : () => setState(() {
                                  targets.remove(target);
                                  answers.remove(target);
                                }),
                        ),
                      if (targets.length < 4)
                        ActionChip(
                          avatar: const Icon(Icons.add),
                          label: Text(context.l10n.addModel),
                          onPressed: running ? null : addModel,
                        ),
                    ],
                  ),
                const SizedBox(height: 12),
                if (!readOnly)
                  Text(context.l10n.eachSelectedGatewayReceivesTheQuestionAnd),
                const SizedBox(height: 12),
                if (!readOnly)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: running
                        ? OutlinedButton.icon(
                            onPressed: stop,
                            icon: const Icon(Icons.stop),
                            label: Text(context.l10n.stop),
                          )
                        : ValueListenableBuilder(
                            valueListenable: question,
                            builder: (context, value, _) => FilledButton.icon(
                              onPressed:
                                  targets.length >= 2 &&
                                      value.text.trim().isNotEmpty
                                  ? compare
                                  : null,
                              icon: const Icon(Icons.compare_arrows),
                              label: Text(context.l10n.compareAnswers),
                            ),
                          ),
                  ),
                if (!running && answers.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: [
                      if (!readOnly && widget.library != null)
                        OutlinedButton.icon(
                          onPressed: saved || saving ? null : save,
                          icon: Icon(
                            saved ? Icons.check : Icons.bookmark_add_outlined,
                          ),
                          label: Text(
                            context.tr(
                              saved
                                  ? appSource.comparisonSaved
                                  : appSource.saveComparison,
                            ),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: saving ? null : export,
                        icon: const Icon(Icons.download_outlined),
                        label: Text(context.l10n.exportLabel),
                      ),
                    ],
                  ),
                if (running || answers.isNotEmpty)
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const gap = 12.0;
                      final width = constraints.maxWidth;
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: [
                          for (final target in targets.where(
                            (target) => running || answers.containsKey(target),
                          ))
                            SizedBox(
                              width: width >= 720 ? (width - gap) / 2 : width,
                              child: answerCard(target),
                            ),
                        ],
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget answerCard(ModelTarget target) {
    final result = answers[target];
    final key = widget.keys.byId(target.keyId);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(target.model, style: Theme.of(context).textTheme.titleMedium),
            Text(label(target)),
            if (result == null)
              const LinearProgressIndicator()
            else if (result.reply case final reply?) ...[
              MarkdownView(reply.text, artifacts: false),
              if (widget.onContinue != null && key != null && abort == null)
                TextButton.icon(
                  onPressed: saving ? null : () => continueFrom(target, reply),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text(context.l10n.continueWithThisAnswer),
                ),
            ] else
              Text(context.tr(result.error!)),
          ],
        ),
      ),
    );
  }
}

class _ComparisonHistory extends StatefulWidget {
  const _ComparisonHistory(this.keys, this.client, this.store, this.onContinue);
  final Keyring keys;
  final http.Client client;
  final WorkspaceLibrary store;
  final Future<Thread> Function(
    String question,
    Turn reply,
    ModelTarget target,
  )?
  onContinue;
  @override
  State<_ComparisonHistory> createState() => _ComparisonHistoryState();
}

class _ComparisonHistoryState extends State<_ComparisonHistory> {
  late Future<List<LibraryItem>> items = widget.store.list('comparison');

  Future<void> open(LibraryItem item) async {
    final thread = await Navigator.push<Thread>(
      context,
      MaterialPageRoute(
        builder: (_) => ModelComparisonPage(
          keys: widget.keys,
          client: widget.client,
          saved: item,
          onContinue: widget.onContinue,
        ),
      ),
    );
    if (mounted && thread != null) Navigator.pop(context, thread);
  }

  Future<void> remove(LibraryItem item) async {
    await widget.store.remove(item.id);
    if (mounted) setState(() => items = widget.store.list('comparison'));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.savedComparisons)),
    body: SafeArea(
      child: FutureBuilder(
        future: items,
        builder: (context, snapshot) {
          final list = snapshot.data;
          if (snapshot.hasError) {
            return Center(
              child: Text(context.l10n.couldNotOpenSavedComparisons),
            );
          }
          if (list == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (list.isEmpty) {
            return Center(child: Text(context.l10n.noSavedComparisons));
          }
          return ListView(
            children: [
              for (final item in list)
                ListTile(
                  leading: const Icon(Icons.compare_arrows),
                  title: Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => open(item),
                  trailing: IconButton(
                    tooltip: context.l10n.delete,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => remove(item),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
