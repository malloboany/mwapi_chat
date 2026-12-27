import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'files.dart';
import 'localization.dart';

class GeneratedFileCard extends StatefulWidget {
  const GeneratedFileCard(this.file, {super.key});
  final Attachment file;

  @override
  State<GeneratedFileCard> createState() => _GeneratedFileCardState();
}

class _GeneratedFileCardState extends State<GeneratedFileCard> {
  bool saving = false;

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final path = await FilePicker.saveFile(
        fileName: widget.file.name ?? 'document',
        bytes: widget.file.bytes,
        mimeType: widget.file.mime,
      );
      if (mounted && path != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.fileSaved)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.couldNotSaveFile)));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(top: 8),
    child: ListTile(
      leading: Icon(
        widget.file.isPdf
            ? Icons.picture_as_pdf_outlined
            : Icons.description_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(
        widget.file.name ?? context.l10n.file,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        sizeLabel(widget.file.bytes.length, strings: context.l10n),
      ),
      trailing: saving
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : IconButton(
              tooltip: context.l10n.downloadFile,
              icon: const Icon(Icons.download_outlined),
              onPressed: save,
            ),
      onTap: saving ? null : save,
    ),
  );
}

class CodeRunView extends StatelessWidget {
  const CodeRunView(this.run, {super.key, this.expanded = false});
  final CodeRun run;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ExpansionTile(
        initiallyExpanded: expanded,
        leading: Icon(
          run.succeeded ? Icons.code_rounded : Icons.error_outline,
          color: run.succeeded ? colors.primary : colors.error,
        ),
        title: Text(
          context.tr(
            run.succeeded
                ? appSource.codeExecuted
                : appSource.codeExecutionFailed,
          ),
        ),
        subtitle: Text(context.l10n.pythonLocalExecution),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                Text(
                  context.l10n.code,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                _value(run.code),
                if (run.stdout.isNotEmpty) ...[
                  Text(context.l10n.executionOutput),
                  _value(run.stdout),
                ],
                if (run.result case final result?) ...[
                  Text(context.l10n.result),
                  _value(result),
                ],
                if (run.error case final error?) ...[
                  Text(
                    context.l10n.executionError,
                    style: TextStyle(color: colors.error),
                  ),
                  _value(error),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _value(String text) => Directionality(
    textDirection: TextDirection.ltr,
    child: SelectableText(
      text,
      style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
    ),
  );
}
