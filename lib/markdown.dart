import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'localization.dart';
import 'drawing.dart';
import 'artifacts.dart';
import 'advanced_models.dart';

/// Renders a model reply written in GitHub-flavoured Markdown: headings,
/// emphasis, lists, quotes, tables, code blocks and tappable links.
///
/// Each top-level block takes the direction of most of its letters, so an
/// Arabic paragraph with English terms stays right-to-left and an English
/// paragraph stays left-to-right. Code is always left-to-right.
class MarkdownView extends StatefulWidget {
  const MarkdownView(
    this.data, {
    super.key,
    this.artifacts = true,
    this.revisionStore,
  });
  final ArtifactRevisionStore? Function(int)? revisionStore;
  final String data;
  final bool artifacts;

  @override
  State<MarkdownView> createState() => _MarkdownViewState();
}

class _MarkdownViewState extends State<MarkdownView> {
  late List<md.Node> nodes = _parse(widget.data);
  final recognizers = <TapGestureRecognizer>[];
  Widget? child;

  static List<md.Node> _parse(String data) => md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parse(data.replaceAll('\r\n', '\n'));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reset();
  }

  @override
  void didUpdateWidget(MarkdownView old) {
    super.didUpdateWidget(old);
    if (old.data != widget.data || old.artifacts != widget.artifacts) {
      nodes = _parse(widget.data);
      _reset();
    }
  }

  // The previous tree still holds these recognizers until the next frame.
  void _reset() {
    child = null;
    if (recognizers.isEmpty) return;
    final old = [...recognizers];
    recognizers.clear();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final r in old) {
        r.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final r in recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _open(String href) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    var uri = Uri.tryParse(href.trim());
    if (uri != null && !uri.hasScheme && href.trim().startsWith('www.')) {
      uri = Uri.tryParse('https://${href.trim()}');
    }
    // Model output decides these targets: open web and mail links only.
    if (uri == null ||
        !const {'http', 'https', 'mailto'}.contains(uri.scheme.toLowerCase())) {
      messenger?.showSnackBar(
        SnackBar(content: Text(context.l10n.thisLinkCannotBeOpened)),
      );
      return;
    }
    var opened = false;
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      opened = false;
    }
    if (!opened && mounted) {
      messenger?.showSnackBar(
        SnackBar(content: Text(context.l10n.couldNotOpenTheLink)),
      );
    }
  }

  @override
  Widget build(BuildContext context) => child ??= SelectionArea(
    child: _Builder(
      context,
      recognizers,
      _open,
      widget.artifacts,
      widget.revisionStore,
    ).document(nodes),
  );
}

const _blockTags = {
  'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', 'pre', //
  'blockquote', 'hr', 'table', 'section', 'div',
};
final _lineBreakTag = RegExp(r'^<br\s*/?>$', caseSensitive: false);
// Left-to-right isolate: keeps code like `a()->b()` in order inside Arabic.
const _lri = '\u2066', _pdi = '\u2069';

bool _isRtl(int c) =>
    (c >= 0x0590 && c <= 0x08ff) ||
    (c >= 0xfb1d && c <= 0xfdff) ||
    (c >= 0xfe70 && c <= 0xfefc);

bool _isLtr(int c) =>
    (c >= 0x41 && c <= 0x5a) ||
    (c >= 0x61 && c <= 0x7a) ||
    (c >= 0xc0 && c <= 0x24f) ||
    (c >= 0x370 && c <= 0x52f);

/// Counts right-to-left and left-to-right letters outside code.
({int rtl, int ltr}) _letters(Iterable<md.Node> nodes) {
  var rtl = 0, ltr = 0;
  void walk(md.Node node) {
    if (node is md.Element) {
      if (node.tag == 'code' || node.tag == 'pre') return;
      node.children?.forEach(walk);
    } else {
      for (final c in node.textContent.runes) {
        if (_isRtl(c)) {
          rtl++;
        } else if (_isLtr(c)) {
          ltr++;
        }
      }
    }
  }

  nodes.forEach(walk);
  return (rtl: rtl, ltr: ltr);
}

/// A block follows the reply's main direction unless it has no letters of
/// that script: an English list in an Arabic reply reads left to right.
TextDirection _directionOf(Iterable<md.Node> nodes, TextDirection main) {
  final n = _letters(nodes);
  return switch (main) {
    TextDirection.rtl when n.rtl == 0 && n.ltr > 0 => TextDirection.ltr,
    TextDirection.ltr when n.ltr == 0 && n.rtl > 0 => TextDirection.rtl,
    _ => main,
  };
}

class _Builder {
  _Builder(
    BuildContext context,
    this.recognizers,
    this.open,
    this.artifacts,
    this.revisionStore,
  ) : context = context,
      colors = Theme.of(context).colorScheme,
      base = DefaultTextStyle.of(context).style,
      ambient = Directionality.of(context);

  final BuildContext context;
  final bool artifacts;
  final ArtifactRevisionStore? Function(int)? revisionStore;
  int artifactIndex = 0;
  final List<TapGestureRecognizer> recognizers;
  final void Function(String href) open;
  final ColorScheme colors;
  final TextStyle base;
  final TextDirection ambient;

  TextStyle get mono => base.copyWith(
    fontFamily: 'monospace',
    fontFamilyFallback: const ['Menlo', 'Courier'],
    fontSize: (base.fontSize ?? 14) * 0.9,
    height: 1.45,
  );

  /// Top level: the reply's main direction is the script with most letters;
  /// each block can still switch, see [_directionOf].
  Widget document(List<md.Node> nodes) {
    final n = _letters(nodes);
    final main = n.rtl == 0 && n.ltr == 0
        ? ambient
        : n.rtl >= n.ltr
        ? TextDirection.rtl
        : TextDirection.ltr;
    return _column([
      for (final group in _groups(nodes))
        Directionality(
          textDirection: _directionOf(group, main),
          child: _group(group, base),
        ),
    ]);
  }

  /// Splits nodes into block elements and runs of loose inline content.
  List<List<md.Node>> _groups(List<md.Node> nodes) {
    final groups = <List<md.Node>>[];
    var run = <md.Node>[];
    for (final node in nodes) {
      if (node is md.Element && _blockTags.contains(node.tag)) {
        if (run.isNotEmpty) groups.add(run);
        run = [];
        groups.add([node]);
      } else if (!(node is md.Text &&
          node.text.trim().isEmpty &&
          run.isEmpty)) {
        run.add(node);
      }
    }
    if (run.isNotEmpty) groups.add(run);
    return groups;
  }

  Widget _group(List<md.Node> group, TextStyle style) {
    final first = group.first;
    if (group.length == 1 &&
        first is md.Element &&
        _blockTags.contains(first.tag)) {
      return _block(first, style);
    }
    return _paragraph(group, style);
  }

  Widget _blocks(List<md.Node> nodes, TextStyle style) =>
      _column([for (final group in _groups(nodes)) _group(group, style)]);

  Widget _column(List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: 10,
    children: children,
  );

  Widget _block(md.Element e, TextStyle style) {
    final children = e.children ?? const <md.Node>[];
    switch (e.tag) {
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final scale = switch (e.tag) {
          'h1' => 1.35,
          'h2' => 1.2,
          'h3' => 1.1,
          _ => 1.0,
        };
        return Padding(
          padding: const EdgeInsets.only(top: 4),
          child: _paragraph(
            children,
            style.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: (style.fontSize ?? 14) * scale,
            ),
          ),
        );
      case 'ul' || 'ol':
        return _list(e, style);
      case 'pre':
        return _code(e);
      case 'blockquote':
        return Container(
          padding: const EdgeInsetsDirectional.only(start: 12),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: colors.outlineVariant, width: 3),
            ),
          ),
          child: _blocks(
            children,
            style.copyWith(color: colors.onSurfaceVariant),
          ),
        );
      case 'hr':
        return Divider(height: 8, color: colors.outlineVariant);
      case 'table':
        return _table(e, style);
      case 'p':
        return _paragraph(children, style);
      default:
        return _blocks(children, style);
    }
  }

  Widget _paragraph(List<md.Node> nodes, TextStyle style) =>
      Text.rich(TextSpan(style: style, children: _inlines(nodes, style)));

  Widget _list(md.Element e, TextStyle style) {
    final ordered = e.tag == 'ol';
    final start = int.tryParse(e.attributes['start'] ?? '') ?? 1;
    final items = (e.children ?? const <md.Node>[])
        .whereType<md.Element>()
        .where((c) => c.tag == 'li')
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        for (final (i, item) in items.indexed)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (item.attributes['class'] != 'task-list-item')
                SizedBox(
                  width: ordered ? 28 : 20,
                  child: Text(ordered ? '${start + i}.' : '•', style: style),
                ),
              Expanded(child: _blocks(item.children ?? const [], style)),
            ],
          ),
      ],
    );
  }

  Widget _code(md.Element pre) {
    final code = pre.children?.firstOrNull;
    final language = code is md.Element
        ? (code.attributes['class'] ?? '').replaceFirst('language-', '')
        : '';
    final text = pre.textContent.replaceFirst(RegExp(r'\n$'), '');
    final artifact = Artifact(text, language);
    final index = artifactIndex++;
    final store = revisionStore?.call(index);
    void openArtifact() => Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ArtifactPage(artifact, revisionStore: store),
      ),
    );
    if (artifacts && (artifact.kind == 'html' || artifact.kind == 'markdown')) {
      return Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          leading: Icon(
            artifact.kind == 'html' ? Icons.web : Icons.description_outlined,
            color: colors.primary,
          ),
          title: Text(
            context.tr(artifact.label),
            style: base.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            context.l10n.previewForFormat(
              (artifact.extension.toUpperCase()).toString(),
            ),
          ),
          trailing: const Icon(Icons.open_in_new_rounded),
          onTap: openArtifact,
        ),
      );
    }

    final box = Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      language.isEmpty ? context.l10n.code : language,
                      style: base.copyWith(
                        fontSize: (base.fontSize ?? 14) * 0.8,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (artifacts && artifact.isPython)
                    IconButton(
                      tooltip: context.l10n.runCode,
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ArtifactPage(
                            artifact,
                            runOnOpen: true,
                            revisionStore: store,
                          ),
                        ),
                      ),
                    ),
                  if (artifacts)
                    IconButton(
                      tooltip: context.l10n.openArtifact,
                      icon: const Icon(Icons.open_in_new_rounded, size: 19),
                      onPressed: openArtifact,
                    ),
                  CopyButton(text, tooltip: context.l10n.copyCode),
                ],
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(text, style: mono, softWrap: false),
            ),
          ],
        ),
      ),
    );
    final drawing = svgOf(text, language);
    return drawing == null ? box : SvgDrawing(drawing, code: box);
  }

  Widget _table(md.Element e, TextStyle style) {
    final rows = [
      for (final section in (e.children ?? const []).whereType<md.Element>())
        for (final row
            in (section.children ?? const []).whereType<md.Element>().where(
              (r) => r.tag == 'tr',
            ))
          (row.children ?? const []).whereType<md.Element>().toList(),
    ];
    final width = rows.fold(0, (a, r) => a > r.length ? a : r.length);
    if (width == 0) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        border: TableBorder.all(
          color: colors.outlineVariant,
          borderRadius: BorderRadius.circular(8),
        ),
        children: [
          for (final row in rows)
            TableRow(
              decoration: row.any((c) => c.tag == 'th')
                  ? BoxDecoration(color: colors.surfaceContainerHighest)
                  : null,
              children: [
                for (var i = 0; i < width; i++)
                  _cell(i < row.length ? row[i] : null, style),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(md.Element? cell, TextStyle style) {
    if (cell == null) return const SizedBox.shrink();
    final cellStyle = cell.tag == 'th'
        ? style.copyWith(fontWeight: FontWeight.w700)
        : style;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 260),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text.rich(
          TextSpan(
            style: cellStyle,
            children: _inlines(cell.children ?? const [], cellStyle),
          ),
          textAlign: switch (cell.attributes['align']) {
            'center' => TextAlign.center,
            'left' => TextAlign.left,
            'right' => TextAlign.right,
            _ => TextAlign.start,
          },
        ),
      ),
    );
  }

  List<InlineSpan> _inlines(
    Iterable<md.Node> nodes,
    TextStyle style, [
    TapGestureRecognizer? link,
  ]) => [for (final node in nodes) ..._inline(node, style, link)];

  Iterable<InlineSpan> _inline(
    md.Node node,
    TextStyle style,
    TapGestureRecognizer? link,
  ) sync* {
    if (node is! md.Element) {
      final text = node.textContent;
      yield TextSpan(
        text: _lineBreakTag.hasMatch(text.trim()) ? '\n' : text,
        style: style,
        recognizer: link,
      );
      return;
    }
    final children = node.children ?? const <md.Node>[];
    switch (node.tag) {
      case 'strong':
        yield* _inlines(
          children,
          style.copyWith(fontWeight: FontWeight.w700),
          link,
        );
      case 'em':
        yield* _inlines(
          children,
          style.copyWith(fontStyle: FontStyle.italic),
          link,
        );
      case 'del':
        yield* _inlines(
          children,
          style.copyWith(decoration: TextDecoration.lineThrough),
          link,
        );
      case 'code':
        yield TextSpan(
          text: '$_lri${node.textContent}$_pdi',
          style: mono.copyWith(
            height: style.height,
            color: link == null ? null : style.color,
            backgroundColor: colors.surfaceContainerHighest,
          ),
          recognizer: link,
        );
      case 'a' || 'img':
        final href = node.attributes[node.tag == 'a' ? 'href' : 'src'] ?? '';
        final recognizer = TapGestureRecognizer()..onTap = () => open(href);
        recognizers.add(recognizer);
        final linkStyle = style.copyWith(
          color: colors.primary,
          decoration: TextDecoration.underline,
          decorationColor: colors.primary,
        );
        if (node.tag == 'img') {
          final alt = node.attributes['alt'] ?? '';
          yield TextSpan(
            text: alt.isEmpty ? context.l10n.image : alt,
            style: linkStyle,
            recognizer: recognizer,
          );
        } else {
          yield* _inlines(children, linkStyle, recognizer);
        }
      case 'br':
        yield const TextSpan(text: '\n');
      case 'input':
        yield TextSpan(
          text: node.attributes.containsKey('checked') ? '☑ ' : '☐ ',
          style: style,
        );
      default:
        yield* _inlines(children, style, link);
    }
  }
}

/// Copies [text] and shows a check mark for two seconds.
class CopyButton extends StatefulWidget {
  const CopyButton(this.text, {super.key, this.tooltip});
  final String text;
  final String? tooltip;

  @override
  State<CopyButton> createState() => _CopyButtonState();
}

class _CopyButtonState extends State<CopyButton> {
  Timer? timer;
  bool copied = false;

  Future<void> copy() async {
    await Clipboard.setData(ClipboardData(text: widget.text));
    if (!mounted) return;
    setState(() => copied = true);
    timer?.cancel();
    timer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => copied = false);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: copied
        ? context.l10n.copied2
        : context.tr(widget.tooltip ?? context.l10n.copy),
    visualDensity: VisualDensity.compact,
    iconSize: 18,
    onPressed: copy,
    icon: Icon(copied ? Icons.check_rounded : Icons.copy_rounded),
  );
}
