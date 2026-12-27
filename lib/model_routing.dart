import 'chat.dart';
import 'mwapi.dart' show isImageModel;
import 'localization.dart';

/// Select from the current key's catalog only. Names are advisory because
/// gateway catalogs do not provide uniform capability metadata.
List<String> routeModels(
  String selected,
  List<String> catalog,
  List<Turn> turns, {
  required bool smart,
  bool research = false,
  bool fixed = false,
}) {
  if (!smart || fixed || isImageModel(selected)) return [selected];
  final candidates = <String>{
    selected,
    ...catalog.where((model) => !isImageModel(model)),
  }.toList();
  final file = turns
      .where((turn) => turn.role == 'user')
      .lastOrNull
      ?.attachment;
  final text = turns.lastOrNull?.text ?? '';
  final vision = file?.isImage == true || file?.isPdf == true;
  final reasoning =
      research ||
      RegExp(
        r'code|debug|reason|research|analy[sz]e|برمج|حلل|تحليل|بحث|كود',
        caseSensitive: false,
      ).hasMatch(text);
  int score(String model) {
    final name = model.toLowerCase();
    if (vision) {
      if (RegExp(r'vision|vl[-_]|gemini|claude|gpt-4o|gpt-5').hasMatch(name)) {
        return 3;
      }
      if (RegExp(r'embed|whisper|tts|audio|rerank').hasMatch(name)) return -10;
      return 0;
    }
    if (reasoning &&
        RegExp(r'reason|thinking|opus|pro|gpt-5|deepseek-r|o[134](-|$)')
            .hasMatch(name)) {
      return 2;
    }
    return model == selected ? 1 : 0;
  }

  final order = {for (var i = 0; i < candidates.length; i++) candidates[i]: i};
  candidates.removeWhere(
    (model) =>
        model != selected &&
        RegExp(
          r'embed|whisper|tts|audio|rerank|moderation',
          caseSensitive: false,
        ).hasMatch(model),
  );
  candidates.sort((a, b) {
    final rank = score(b).compareTo(score(a));
    return rank != 0 ? rank : order[a]!.compareTo(order[b]!);
  });
  return candidates.take(3).toList();
}

bool retryableModelFailure(Object error) =>
    error is ChatError &&
    const {429, 500, 502, 503, 504, 529}.contains(error.status);

/// Retry only before a reply or tool call has been observed.
Future<Turn> tryModelRoutes(
  List<String> candidates,
  Future<Turn> Function(String) attempt, {
  required bool Function() canRetry,
  void Function()? onFallback,
}) async {
  for (var index = 0; index < candidates.length; index++) {
    try {
      return await attempt(candidates[index]);
    } catch (error) {
      if (index == candidates.length - 1 ||
          !canRetry() ||
          !retryableModelFailure(error)) {
        rethrow;
      }
      onFallback?.call();
    }
  }
  throw ChatError(appSource.couldNotSelectASuitableModel);
}
