import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'localization.dart';
import 'drawing.dart';
import 'markdown.dart';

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
  String get label => switch (kind) {
    'html' => 'صفحة تفاعلية',
    'svg' => 'رسم SVG',
    'markdown' => 'مستند Markdown',
    _ => language.isEmpty ? 'ملف كود' : 'كود $language',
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
  const ArtifactPage(this.artifact, {super.key});
  final Artifact artifact;
  @override
  State<ArtifactPage> createState() => _ArtifactPageState();
}

class _ArtifactPageState extends State<ArtifactPage> {
  late bool preview = widget.artifact.hasPreview;
  WebViewController? web;
  String? previewError;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.artifact.kind == 'html') initializeHtml();
  }

  Future<void> initializeHtml() async {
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
            if (error.isForMainFrame == true && mounted) {
              setState(
                () => previewError =
                    'تعذّر فتح المعاينة. يمكنك عرض الكود أو تنزيل الملف.',
              );
            }
          },
        ),
      );
      await controller.loadHtmlString(
        isolatedArtifactHtml(widget.artifact.code),
      );
      if (mounted) setState(() => web = controller);
    } catch (_) {
      if (mounted) {
        setState(() => previewError = 'المعاينة غير متاحة على هذا الجهاز.');
      }
    }
  }

  Future<void> save() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final file = await FilePicker.saveFile(
        fileName: 'mwapi-artifact.${widget.artifact.extension}',
        bytes: Uint8List.fromList(utf8.encode(widget.artifact.code)),
        mimeType: widget.artifact.mime,
      );
      if (mounted && file != null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.tr('تم حفظ الملف.'))));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.tr('تعذّر حفظ الملف.'))));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget _preview() => switch (widget.artifact.kind) {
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
      child: SvgPicture.string(widget.artifact.code, fit: BoxFit.contain),
    ),
    'markdown' => SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: MarkdownView(widget.artifact.code),
    ),
    _ => _code(),
  };
  Widget _code() => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: SelectableText(
        widget.artifact.code,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.tr(widget.artifact.label)),
      actions: [
        IconButton(
          tooltip: context.tr('نسخ Artifact'),
          icon: const Icon(Icons.copy_outlined),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: widget.artifact.code));
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(context.tr('تم النسخ.'))));
            }
          },
        ),
        IconButton(
          tooltip: context.tr('تنزيل الملف'),
          icon: const Icon(Icons.download_outlined),
          onPressed: saving ? null : save,
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (widget.artifact.hasPreview)
            Padding(
              padding: const EdgeInsets.all(8),
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(context.tr('معاينة')),
                    icon: Icon(Icons.visibility_outlined),
                  ),
                  ButtonSegment(
                    value: false,
                    label: Text(context.tr('الكود')),
                    icon: Icon(Icons.code),
                  ),
                ],
                selected: {preview},
                onSelectionChanged: (options) =>
                    setState(() => preview = options.single),
              ),
            ),
          Expanded(
            child: widget.artifact.hasPreview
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
