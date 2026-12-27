import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'localization.dart';
import 'markdown.dart';
import 'workspace_library.dart';

Future<void> saveFavorite(
  BuildContext context,
  WorkspaceLibrary library, {
  required String title,
  required String body,
  int? threadId,
  int? turnId,
  LibraryItem? existing,
}) async {
  LibraryItem? original = existing;
  if (original == null && threadId != null) {
    try {
      original = await library.linkedFavorite(threadId, turnId);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.couldNotOpenFavorites)),
        );
      }
      return;
    }
  }
  if (!context.mounted) return;
  final tags = await showDialog<List<String>>(
    context: context,
    builder: (_) => _TagEditor(original?.tags ?? const []),
  );
  if (tags == null || !context.mounted) return;
  String message;
  try {
    await library.save(
      id: original?.id,
      kind: 'favorite',
      title: title,
      body: body,
      tags: tags,
      threadId: threadId,
      turnId: turnId,
    );
    message = appSource.savedToFavorites;
  } catch (error) {
    message = error is ChatError
        ? error.message
        : appSource.couldNotSaveTheItem;
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.tr(message))));
  }
}

class _TagEditor extends StatefulWidget {
  const _TagEditor(this.tags);
  final List<String> tags;

  @override
  State<_TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<_TagEditor> {
  late final input = TextEditingController(text: widget.tags.join(', '));
  String? error;

  void submit() {
    final tags = input.text
        .split(RegExp('[,،]'))
        .map((text) => text.trim())
        .where((text) => text.isNotEmpty)
        .toSet()
        .toList();
    if (tags.length > 12 || tags.any((tag) => tag.length > 40)) {
      setState(() => error = appSource.useUpTo12TagsWith40);
      return;
    }
    Navigator.pop(context, tags);
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.favoriteTags),
    content: TextField(
      controller: input,
      maxLength: 500,
      decoration: InputDecoration(
        labelText: context.l10n.tags,
        helperText: context.l10n.separateTagsWithCommas,
        errorText: error == null ? null : context.tr(error!),
      ),
      onSubmitted: (_) => submit(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.cancel),
      ),
      FilledButton(onPressed: submit, child: Text(context.l10n.save)),
    ],
  );
}

class FavoritesPage extends StatefulWidget {
  const FavoritesPage(this.store, {super.key});
  final WorkspaceLibrary store;

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  late Future<List<LibraryItem>> items = widget.store.list('favorite');
  String? tag;

  Future<void> edit(LibraryItem item) async {
    await saveFavorite(
      context,
      widget.store,
      title: item.title,
      body: item.body,
      threadId: item.threadId,
      turnId: item.turnId,
      existing: item,
    );
    if (mounted) setState(() => items = widget.store.list('favorite'));
  }

  Future<void> remove(LibraryItem item) async {
    try {
      await widget.store.remove(item.id);
      if (mounted) setState(() => items = widget.store.list('favorite'));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.couldNotDeleteTheItem)),
        );
      }
    }
  }

  void open(LibraryItem item) {
    if (item.threadId != null) {
      Navigator.pop(context, item);
    } else {
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(item.title),
          scrollable: true,
          content: SizedBox(
            width: 640,
            child: MarkdownView(item.body, artifacts: false),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.close),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.favorites)),
    body: SafeArea(
      child: FutureBuilder(
        future: items,
        builder: (context, snapshot) {
          final all = snapshot.data;
          if (snapshot.hasError) {
            return Center(child: Text(context.l10n.couldNotOpenFavorites));
          }
          if (all == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (all.isEmpty) {
            return Center(child: Text(context.l10n.noFavoritesYet));
          }
          final tags = all.expand((item) => item.tags).toSet().toList()..sort();
          final selected = tags.contains(tag) ? tag : null;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (tags.isNotEmpty)
                Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: Text(context.l10n.all),
                      selected: selected == null,
                      onSelected: (_) => setState(() => tag = null),
                    ),
                    for (final value in tags)
                      ChoiceChip(
                        label: Text(value),
                        selected: value == selected,
                        onSelected: (_) => setState(() => tag = value),
                      ),
                  ],
                ),
              for (final item in all.where(
                (item) => selected == null || item.tags.contains(selected),
              ))
                ListTile(
                  leading: const Icon(Icons.bookmark_outline),
                  title: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      item.body,
                      if (item.tags.isNotEmpty) item.tags.join(' · '),
                    ].join('\n'),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => open(item),
                  trailing: PopupMenuButton<String>(
                    onSelected: (action) =>
                        action == 'edit' ? edit(item) : remove(item),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(context.l10n.editTags),
                      ),
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(context.l10n.removeFromFavorites),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
