import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'data_tables.dart' show workbookMime;
import 'localization.dart';
import 'pdf_generation.dart';

typedef ExportSection = ({String label, Turn turn});

Future<void> showConversationExport(
  BuildContext context,
  String title,
  List<ExportSection> sections,
) => showDialog<void>(
  context: context,
  builder: (_) => _ExportDialog(title, sections),
);

class _ExportDialog extends StatefulWidget {
  const _ExportDialog(this.title, this.sections);
  final String title;
  final List<ExportSection> sections;

  @override
  State<_ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<_ExportDialog> {
  bool pdf = false, sources = true, attachments = false, busy = false;
  String? error;

  Future<void> export() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final file = await buildConversationExport(
        widget.title,
        widget.sections,
        pdf: pdf,
        sources: sources,
        attachments: attachments,
      );
      final saved = await FilePicker.saveFile(
        fileName: file.name!,
        bytes: file.bytes,
        mimeType: file.mime,
      );
      if (saved != null && mounted) Navigator.pop(context);
    } catch (issue) {
      if (mounted) {
        setState(
          () => error = issue is ChatError
              ? issue.message
              : appSource.couldNotExportTheConversation,
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: AlertDialog(
      title: Text(context.l10n.exportConversation),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButton<bool>(
            value: pdf,
            items: const [
              DropdownMenuItem(value: false, child: Text('Markdown')),
              DropdownMenuItem(value: true, child: Text('PDF')),
            ],
            onChanged: busy ? null : (value) => setState(() => pdf = value!),
          ),
          CheckboxListTile(
            value: sources,
            title: Text(context.l10n.includeSourceLinks),
            onChanged: busy
                ? null
                : (value) => setState(() => sources = value!),
          ),
          CheckboxListTile(
            value: attachments,
            title: Text(context.l10n.packageAttachmentsInAZip),
            onChanged:
                !busy &&
                    widget.sections.any(
                      (entry) =>
                          entry.turn.attachment != null ||
                          entry.turn.generatedFiles.isNotEmpty,
                    )
                ? (value) => setState(() => attachments = value!)
                : null,
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null) Text(context.tr(error!)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: busy ? null : export,
          child: Text(context.l10n.exportLabel),
        ),
      ],
    ),
  );
}

Future<Attachment> buildConversationExport(
  String title,
  List<ExportSection> sections, {
  required bool pdf,
  required bool sources,
  required bool attachments,
}) async {
  const maxBytes = 25 * 1024 * 1024;
  final documentName = pdf ? 'conversation.pdf' : 'conversation.md';
  final archive = Archive();
  var total = 0;
  void add(String name, Uint8List bytes) {
    total += bytes.length;
    if (total > maxBytes) throw ChatError(appSource.theExportExceeds25Mb);
    archive.addFile(ArchiveFile.bytes(name, bytes));
  }

  final blocks = <({String text, bool heading})>[(text: title, heading: true)];
  for (var index = 0; index < sections.length; index++) {
    final section = sections[index];
    final reply = section.turn;
    final lines = <String>[reply.text];
    if (sources) {
      for (final source in reply.sources) {
        final uri = Uri.tryParse(source.url);
        if (uri != null &&
            const {'https', 'http'}.contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty) {
          lines.add(
            '${source.title.replaceAll(RegExp(r'[\r\n]'), ' ')} · $uri',
          );
        }
      }
    }
    if (attachments) {
      final files = [?reply.attachment, ...reply.generatedFiles];
      for (var item = 0; item < files.length; item++) {
        final file = files[item];
        var fileName = file.name ?? 'attachment.${file.mime.split('/').last}';
        if (file.mime == workbookMime) fileName += '.json';
        if (file.mime == 'text/plain' &&
            fileName.toLowerCase().endsWith('.docx')) {
          fileName += '.txt';
        }
        final raw = fileName.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
        final name =
            'attachments/${index + 1}-${item + 1}-${raw.substring(0, raw.length.clamp(0, 120))}';
        add(name, file.bytes);
        lines.add(pdf ? name : '[$name]($name)');
      }
    }
    blocks.add((text: section.label, heading: true));
    blocks.add((text: lines.join('\n\n'), heading: false));
  }
  final size = blocks.fold<int>(0, (value, block) => value + block.text.length);
  if (size > (pdf ? 160000 : maxBytes)) {
    throw ChatError(appSource.theTextExceedsTheExportLimit);
  }
  final Uint8List bytes = pdf
      ? await generatePlatformPdf(blocks)
      : utf8.encode(
          [
            for (var i = 0; i < blocks.length; i++)
              '${blocks[i].heading ? (i == 0 ? '# ' : '## ') : ''}${blocks[i].text}',
          ].join('\n\n'),
        );
  if (!attachments) {
    return Attachment(
      bytes,
      pdf ? 'application/pdf' : 'text/markdown',
      name: documentName,
    );
  }
  add(documentName, bytes);
  return Attachment(
    ZipEncoder().encodeBytes(archive),
    'application/zip',
    name: 'conversation.zip',
  );
}
