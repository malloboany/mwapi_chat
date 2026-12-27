import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gal/gal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'localization.dart';
import 'chat.dart';

// Optional XML declaration, doctype and comments, then the <svg> element.
final _svgStart = RegExp(
  r'^\s*(<\?xml[^>]*>\s*)?(<!DOCTYPE[^>]*>\s*)?(<!--.*?-->\s*)*<svg[\s>]',
  caseSensitive: false,
  dotAll: true,
);

/// The SVG document in a code block, or null if the block holds other code.
String? svgOf(String code, String language) {
  if (!const {'', 'svg', 'xml', 'html'}.contains(language.toLowerCase())) {
    return null;
  }
  if (!_svgStart.hasMatch(code)) return null;
  final end = code.toLowerCase().lastIndexOf('</svg>');
  if (end < 0) return null;
  return code.substring(0, end + '</svg>'.length).trim();
}

/// Draws [svg] on white, scaled so its longer side is [side] pixels.
Future<Uint8List> svgToPng(String svg, {int side = 1536}) async {
  final info = await vg.loadPicture(SvgStringLoader(svg), null);
  try {
    var size = info.size;
    if (size.isEmpty || !size.isFinite) size = const Size(512, 512);
    final scale = side / math.max(size.width, size.height);
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawColor(const Color(0xffffffff), BlendMode.src)
      ..scale(scale)
      ..drawPicture(info.picture);
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      math.max(1, (size.width * scale).round()),
      math.max(1, (size.height * scale).round()),
    );
    picture.dispose();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw ChatError(appSource.couldNotConvertTheDrawingToAn);
      }
      return data.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  } finally {
    info.picture.dispose();
  }
}

/// Buttons that save a picture to the photo gallery or share it.
class ImageActions extends StatefulWidget {
  const ImageActions(this.load, {super.key, this.extra = const []});

  /// Produces the picture as PNG, JPEG, GIF or WebP bytes.
  final Future<Uint8List> Function() load;

  /// More buttons to show after save and share.
  final List<Widget> extra;

  @override
  State<ImageActions> createState() => _ImageActionsState();
}

class _ImageActionsState extends State<ImageActions> {
  bool busy = false;
  Uint8List? bytes;

  void _say(ScaffoldMessengerState? messenger, String text) {
    if (mounted) {
      messenger?.showSnackBar(SnackBar(content: Text(context.tr(text))));
    }
  }

  /// Runs [action] with the picture, reporting failures in a snack bar.
  Future<void> _withBytes(
    Future<void> Function(Uint8List bytes, ScaffoldMessengerState? messenger)
    action,
  ) async {
    if (busy) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => busy = true);
    try {
      await action(bytes ??= await widget.load(), messenger);
    } on GalException catch (e) {
      _say(
        messenger,
        e.type == GalExceptionType.permissionDenied
            ? appSource.allowTheAppToAddPhotosIn
            : appSource.couldNotSaveTheImageToThe,
      );
    } on ChatError catch (e) {
      _say(messenger, e.message);
    } catch (_) {
      _say(messenger, appSource.couldNotPrepareTheImage);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() => _withBytes((bytes, messenger) async {
    if (!await Gal.hasPermission() && !await Gal.requestPermission()) {
      _say(messenger, appSource.allowTheAppToAddPhotosIn);
      return;
    }
    await Gal.putImageBytes(
      bytes,
      name: 'mwapi-${DateTime.now().millisecondsSinceEpoch}',
    );
    _say(messenger, appSource.imageSavedToGallery);
  });

  Future<void> share(BuildContext button) {
    // iPad and macOS anchor the share sheet to the button.
    final box = button.findRenderObject() as RenderBox?;
    final origin = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    return _withBytes((bytes, _) async {
      final mime = Attachment.fromBytes(bytes).mime;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: mime)],
          fileNameOverrides: ['mwapi-image.${mime.split('/').last}'],
          sharePositionOrigin: origin,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    children: [
      TextButton.icon(
        onPressed: busy ? null : save,
        icon: const Icon(Icons.save_alt_rounded, size: 20),
        label: Text(context.l10n.saveToGallery),
      ),
      Builder(
        builder: (button) => TextButton.icon(
          onPressed: busy ? null : () => share(button),
          icon: const Icon(Icons.share_rounded, size: 20),
          label: Text(context.l10n.share),
        ),
      ),
      ...widget.extra,
    ],
  );
}

/// Shows an SVG drawing from a reply, with buttons to save it to the
/// gallery as PNG, share it, or show its code.
class SvgDrawing extends StatefulWidget {
  const SvgDrawing(this.svg, {super.key, required this.code});
  final String svg;

  /// The code block, shown when the user asks for it.
  final Widget code;

  @override
  State<SvgDrawing> createState() => _SvgDrawingState();
}

class _SvgDrawingState extends State<SvgDrawing> {
  bool showCode = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        Container(
          height: 260,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: SvgPicture.string(
            widget.svg,
            fit: BoxFit.contain,
            semanticsLabel: context.l10n.drawingFromReply,
            placeholderBuilder: (_) =>
                const Center(child: CircularProgressIndicator()),
            errorBuilder: (_, _, _) => Center(
              child: Text(
                context.l10n.couldNotDisplayTheDrawingOpenIts,
                style: TextStyle(color: colors.error),
              ),
            ),
          ),
        ),
        ImageActions(
          key: ValueKey(widget.svg),
          () => svgToPng(widget.svg),
          extra: [
            TextButton.icon(
              onPressed: () => setState(() => showCode = !showCode),
              icon: const Icon(Icons.code_rounded, size: 20),
              label: Text(
                context.tr(showCode ? appSource.hideCode : appSource.showCode),
              ),
            ),
          ],
        ),
        if (showCode) widget.code,
      ],
    );
  }
}
