import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import 'chat.dart';
import 'web_tools.dart';
import 'localization.dart';

class ResearchEvidence {
  const ResearchEvidence(
    this.queries,
    this.searches,
    this.pages,
    this.sources,
    this.failures,
  );
  final List<String> queries;
  final List<Json> searches;
  final List<Json> pages;
  final List<WebSource> sources;
  final int failures;

  Json toJson() => {
    'queries': queries,
    'search_results': searches,
    'pages_read': pages,
    'failed_operations': failures,
  };
}

/// Plan with the selected model, then perform bounded public searches and
/// independent page reads on-device before asking the model for synthesis.
class DeepResearch {
  DeepResearch(this.webTools, {required this.isPrivate});
  final WebTools webTools;
  final bool Function(String) isPrivate;

  static String planningPrompt(String question) =>
      '''Create a public-web research plan for the user's question below.
Return ONLY a JSON array of three or four distinct concise web search queries. Each should cover a different aspect or source type. Use the question's language or the language most likely to retrieve reliable sources. Do not include private names, identifiers, credentials, conversation history, attachment text, or other personal information in the search queries. Do not answer the question yet.
Question: ${jsonEncode(question)}''';

  List<String> parsePlan(String response) {
    final start = response.indexOf('[');
    final end = response.lastIndexOf(']');
    if (start < 0 || end <= start) {
      throw ChatError(appSource.couldNotPlanTheResearchTryA);
    }
    try {
      final list = jsonDecode(response.substring(start, end + 1));
      if (list is! List) throw const FormatException();
      final queries = <String>{};
      for (final value in list.whereType<String>()) {
        final query = value.trim();
        if (query.isNotEmpty && query.length <= 500 && !isPrivate(query)) {
          queries.add(query);
        }
        if (queries.length == 4) break;
      }
      if (queries.length < 2) throw const FormatException();
      return queries.toList();
    } catch (_) {
      throw ChatError(appSource.theServiceDidNotReturnAValid);
    }
  }

  Future<ResearchEvidence> collect(
    List<String> queries, {
    List<String> suppliedUrls = const [],
    Future<void>? abort,
    void Function(String)? onStatus,
  }) async {
    var cancelled = false;
    abort?.then((_) => cancelled = true);
    void checkCancelled() {
      if (cancelled) throw http.RequestAbortedException();
    }

    if (abort != null) await Future<void>.value();
    checkCancelled();
    onStatus?.call(appSource.researchingTopics((queries.length).toString()));
    final results = await Future.wait([
      for (final query in queries)
        webTools.run('web_search', {'query': query}, abort: abort),
    ]);
    checkCancelled();
    final sources = <String, WebSource>{};
    var failures = 0;
    for (final result in results) {
      if (result.failed) failures++;
      for (final source in result.sources) {
        sources[source.url] = source;
      }
    }
    final urls = <String>{};
    for (final url in suppliedUrls) {
      final uri = Uri.tryParse(url);
      if (uri != null && WebTools.isPublicUrl(uri) && !isPrivate(url)) {
        urls.add(uri.toString());
      }
      if (urls.length >= 2) break;
    }
    // Round-robin selection covers each query and avoids repeatedly reading
    // the same domain when independent sources are available.
    final hosts = <String>{};
    for (final distinctHosts in [true, false]) {
      for (var rank = 0; rank < 5 && urls.length < 6; rank++) {
        for (final result in results) {
          if (rank >= result.sources.length || urls.length >= 6) continue;
          final url = result.sources[rank].url;
          final host = Uri.tryParse(url)?.host;
          if (host == null ||
              isPrivate(url) ||
              urls.contains(url) ||
              (distinctHosts && hosts.contains(host))) {
            continue;
          }
          urls.add(url);
          hosts.add(host);
        }
      }
    }
    final queue = urls.toList();
    final pages = <Json>[];
    for (var offset = 0; offset < queue.length; offset += 3) {
      onStatus?.call(
        appSource.readingSourcesOf(
          (offset + 1).toString(),
          (math.min(offset + 3, queue.length)).toString(),
          (queue.length).toString(),
        ),
      );
      final batch = await Future.wait([
        for (final url in queue.skip(offset).take(3))
          webTools.run('web_fetch', {'url': url}, abort: abort),
      ]);
      checkCancelled();
      for (final page in batch) {
        if (page.failed) {
          failures++;
          continue;
        }
        pages.add(page.data);
        for (final source in page.sources) {
          sources[source.url] = source;
        }
      }
    }
    return ResearchEvidence(
      queries,
      results.map((result) => result.data).toList(),
      pages,
      sources.values.toList(),
      failures,
    );
  }
}
