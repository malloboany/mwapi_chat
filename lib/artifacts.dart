import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'localization.dart';
import 'drawing.dart';
import 'markdown.dart';
import 'chat.dart';
import 'advanced_models.dart';
import 'code_interpreter.dart';
import 'productivity_ui.dart';

class Artifact {
  const Artifact(this.code, this.language);
  final String code;
  final String language;

  String get kind => switch (language.toLowerCase()) {
    _ when svgOf(code, language) != null => 'svg',
    'html' || 'htm' => 'html',
    'markdown' || 'md' => 'markdown',
    _ => 'code',
  };
  bool get hasPreview => kind != 'code';
  bool get isPython => const {'python', 'py'}.contains(language.toLowerCase());
  String get label => switch (kind) {
    'html' => appSource.interactivePage,
    'svg' => appSource.svgDrawing,
    'markdown' => appSource.markdownDocument,
    _ =>
      language.isEmpty
          ? appSource.codeFile
          : appSource.codeWithLanguage((language).toString()),
  };
  String get extension => switch (kind) {
    'html' => 'html',
    'svg' => 'svg',
    'markdown' => 'md',
    _ => switch (language.toLowerCase()) {
      'javascript' || 'js' => 'js',
      'typescript' || 'ts' => 'ts',
      'python' || 'py' => 'py',
      'dart' => 'dart',
      'json' => 'json',
      'css' => 'css',
      'xml' => 'xml',
      'sql' => 'sql',
      'php' => 'php',
      'csv' => 'csv',
      'java' => 'java',
      'kotlin' || 'kt' => 'kt',
      'swift' => 'swift',
      'bash' || 'sh' => 'sh',
      _ => 'txt',
    },
  };
  String get mime => switch (extension) {
    'html' => 'text/html',
    'svg' => 'image/svg+xml',
    'json' => 'application/json',
    'csv' => 'text/csv',
    'md' => 'text/markdown',
    _ => 'text/plain',
  };
}

/// Generated HTML runs inside a sandboxed iframe without access to app storage.
String isolatedArtifactHtml(String source) {
  final document = html.parse(source);
  for (final element in document.querySelectorAll('base, meta[http-equiv]')) {
    element.remove();
  }
  final policy = dom.Element.tag('meta')
    ..attributes['http-equiv'] = 'Content-Security-Policy'
    ..attributes['content'] =
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; font-src data:; media-src data: blob:; connect-src 'none'; form-action 'none'; frame-src 'none'; object-src 'none'; base-uri 'none';";
  final head = document.head!;
  head.insertBefore(policy, head.firstChild);
  final escaped = const HtmlEscape(HtmlEscapeMode.attribute)
      .convert(document.outerHtml);
  return '''<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>html,body{margin:0;width:100%;height:100%;background:#fff}iframe{height:100%;width:100%;border:none;display:block}</style></head><body><iframe sandbox="allow-scripts" srcdoc="$escaped"></iframe></body></html>''';
}

class ArtifactPage extends StatefulWidget {
  const ArtifactPage(
    this.artifact, {
    super.key,
    this.runOnOpen = false,
    this.revisionStore,
  });
  final ArtifactRevisionStore? revisionStore;
  final Artifact artifact;
  final bool runOnOpen;
  @override
  State<ArtifactPage> createState() => _ArtifactPageState();
}

class _ArtifactPageState extends State<ArtifactPage> {
  late Artifact artifact = widget.artifact;
  late final revisions = <ArtifactRevision>[
    ArtifactRevision(1, widget.artifact.code, 0),
  ];
  late final editor = TextEditingController(text: artifact.code);
  int selected = 1, previewGeneration = 0;
  bool editing = false, loadingVersions = true, savingVersion = false;
  late bool preview = artifact.hasPreview;
  WebViewController? web;
  String? previewError;
  bool saving = false;
  bool executing = false;
  CodeRun? run;

  @override
  void initState() {
    super.initState();
    loadVersions();
  }

  Future<void> loadVersions() async {
    try {
      final saved = await widget.revisionStore?.load() ?? [];
      if (!mounted) return;
      revisions.addAll(saved);
      selectVersion(revisions.last);
    } catch (_) {
      if (mounted) showVersionError();
    } finally {
      if (mounted) {
        setState(() => loadingVersions = false);
        if (widget.runOnOpen && artifact.isPython) execute();
      }
    }
  }

  void showVersionError() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(context.l10n.couldNotSaveOrLoadArtifactVersions)),
  );

  void selectVersion(ArtifactRevision revision) {
    setState(() {
      previewGeneration++;
      selected = revision.number;
      artifact = Artifact(revision.code, widget.artifact.language);
      editor.text = revision.code;
      editing = false;
      web = null;
      previewError = null;
      run = null;
    });
    if (artifact.kind == 'html') initializeHtml();
  }

  Future<void> saveVersion(String code) async {
    if (savingVersion || code.length > 500000) {
      if (!savingVersion) showVersionError();
      return;
    }
    setState(() => savingVersion = true);
    try {
      final revision =
          await widget.revisionStore?.save(code) ??
          ArtifactRevision(
            revisions.last.number + 1,
            code,
            DateTime.now().microsecondsSinceEpoch,
          );
      if (!mounted) return;
      revisions.add(revision);
      selectVersion(revision);
    } catch (_) {
      if (mounted) showVersionError();
    } finally {
      if (mounted) setState(() => savingVersion = false);
    }
  }

  @override
  void dispose() {
    editor.dispose();
    super.dispose();
  }

  Future<void> execute() async {
    if (executing || !artifact.isPython) return;
    setState(() {
      executing = true;
      run = null;
    });
    try {
      final result = await compute(executePython, (
        code: artifact.code,
        headers: const <String>[],
        rows: const <List<String>>[],
      ));
      if (mounted) setState(() => run = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => run = CodeRun(artifact.code, '', error: 'Execution failed.'),
        );
      }
    } finally {
      if (mounted) setState(() => executing = false);
    }
  }

  Future<void> initializeHtml() async {
    final generation = previewGeneration;
    final source = artifact.code;
    try {
      final controller = WebViewController(
        onPermissionRequest: (request) => request.deny(),
      );
      if (controller.platform case final AndroidWebViewController android) {
        await android.setAllowContentAccess(false);
        await android.setAllowFileAccess(false);
        await android.setGeolocationEnabled(false);
      }
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      var loadingDocument = true;
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (!request.isMainFrame &&
                const {'about:srcdoc', 'about:blank'}.contains(request.url)) {
              return NavigationDecision.navigate;
            }
            if (request.isMainFrame &&
                loadingDocument &&
                (request.url == 'about:blank' ||
                    request.url.startsWith('data:text/html'))) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
          onPageFinished: (_) => loadingDocument = false,
          onWebResourceError: (error) {
            if (error.isForMainFrame == true &&
                mounted &&
                generation == previewGeneration) {
              setState(
                () => previewError = appSource.couldNotOpenThePreviewViewThe,
              );
            }
          },
        ),
      );
      await controller.loadHtmlString(isolatedArtifactHtml(source));
      if (mounted && generation == previewGeneration) {
        setState(() => web = controller);
      }
    } catch (_) {
      if (mounted && generation == previewGeneration) {
        setState(
          () => previewError = appSource.previewIsUnavailableOnThisDevice,
        );
      }
    }
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final file = await FilePicker.saveFile(
        fileName: 'mwapi-artifact.${artifact.extension}',
        bytes: Uint8List.fromList(utf8.encode(artifact.code)),
        mimeType: artifact.mime,
      );
      if (mounted && file != null) {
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

  Widget _preview() => switch (artifact.kind) {
    'html' =>
      previewError != null
          ? Center(child: Text(context.tr(previewError!)))
          : web == null
          ? const Center(child: CircularProgressIndicator())
          : WebViewWidget(controller: web!),
    'svg' => Container(
      color: Colors.white,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: SvgPicture.string(artifact.code, fit: BoxFit.contain),
    ),
    'markdown' => SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: MarkdownView(artifact.code),
    ),
    _ => _code(),
  };
  Widget _code() => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: [
        Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            artifact.code,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ),
        if (artifact.isPython) ...[
          Text(
            context.l10n.localPythonExecutionSupportsBoundedCalculationsLists,
          ),
          FilledButton.icon(
            onPressed: executing ? null : execute,
            icon: executing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.play_arrow_rounded),
            label: Text(
              context.tr(
                executing ? appSource.runningCodeLocally : appSource.runCode,
              ),
            ),
          ),
          if (run case final result?) CodeRunView(result, expanded: true),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.tr(artifact.label)),
      actions: [
        IconButton(
          tooltip: context.l10n.editArtifact,
          onPressed: loadingVersions || savingVersion || executing || editing
              ? null
              : () => setState(() => editing = true),
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: context.l10n.copyArtifact,
          icon: const Icon(Icons.copy_outlined),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: artifact.code));
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(context.l10n.copied)));
            }
          },
        ),
        IconButton(
          tooltip: context.l10n.downloadFile,
          icon: const Icon(Icons.download_outlined),
          onPressed: saving ? null : save,
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (loadingVersions) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: DropdownButton<int>(
                    isExpanded: true,
                    value: selected,
                    items: [
                      for (final revision in revisions.reversed)
                        DropdownMenuItem(
                          value: revision.number,
                          child: Text(
                            '${context.l10n.version} ${revision.number}',
                          ),
                        ),
                    ],
                    onChanged:
                        editing || savingVersion || executing || loadingVersions
                        ? null
                        : (number) {
                            if (number != null) {
                              selectVersion(
                                revisions.firstWhere(
                                  (item) => item.number == number,
                                ),
                              );
                            }
                          },
                  ),
                ),
                if (editing) ...[
                  TextButton(
                    onPressed: savingVersion
                        ? null
                        : () => selectVersion(
                            revisions.firstWhere(
                              (item) => item.number == selected,
                            ),
                          ),
                    child: Text(context.l10n.cancel),
                  ),
                  FilledButton(
                    onPressed: savingVersion
                        ? null
                        : () => saveVersion(editor.text),
                    child: Text(context.l10n.saveVersion),
                  ),
                ] else if (selected != revisions.last.number)
                  TextButton(
                    onPressed: savingVersion || executing
                        ? null
                        : () => saveVersion(artifact.code),
                    child: Text(context.l10n.restoreVersion),
                  ),
              ],
            ),
          ),
          if (artifact.hasPreview && !editing)
            Padding(
              padding: const EdgeInsets.all(8),
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(context.l10n.preview),
                    icon: Icon(Icons.visibility_outlined),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(context.l10n.code),
                    icon: Icon(Icons.code),
                  ),
                ],
                selected: {preview},
                onSelectionChanged: (options) =>
                    setState(() => preview = options.single),
              ),
            ),
          Expanded(
            child: editing
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: editor,
                      enabled: !savingVersion,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                      ),
                    ),
                  )
                : artifact.hasPreview
                ? IndexedStack(
                    index: preview ? 0 : 1,
                    children: [_preview(), _code()],
                  )
                : _code(),
          ),
        ],
      ),
    ),
  );
}
