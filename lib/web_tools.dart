import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:xml/xml.dart' as xml;

import 'chat.dart';

enum WebMode { auto, always, research, off }

class ToolResult {
  const ToolResult(
    this.data, {
    this.sources = const [],
    this.failed = false,
    this.searchUnavailable = false,
  });

  final Json data;
  final List<WebSource> sources;
  final bool failed;
  final bool searchUnavailable;

  factory ToolResult.error(String message, {bool searchUnavailable = false}) =>
      ToolResult(
        {'error': message},
        failed: true,
        searchUnavailable: searchUnavailable,
      );
}

class WebTools {
  WebTools({this.braveKey, http.Client Function()? clientFactory})
    : _clientFactory = clientFactory ?? _publicClient;

  final String? braveKey;
  final http.Client Function() _clientFactory;

  static const definitions = <Json>[
    {
      'name': 'web_search',
      'description':
          'Search the public web for current information and sources. '
          'Use a concise query only, without secrets or private user data.',
      'input_schema': {
        'type': 'object',
        'properties': {
          'query': {'type': 'string', 'description': 'Public search keywords'},
        },
        'required': ['query'],
        'additionalProperties': false,
      },
    },
    {
      'name': 'web_fetch',
      'description':
          'Read text from a public HTTPS page. Use relevant URLs '
          'provided by the user or returned by web search. JavaScript is not executed.',
      'input_schema': {
        'type': 'object',
        'properties': {
          'url': {'type': 'string', 'description': 'Public HTTPS page URL'},
        },
        'required': ['url'],
        'additionalProperties': false,
      },
    },
  ];

  static const _maxBytes = 2 * 1024 * 1024;
  static const _maxText = 12000;
  static const _timeout = Duration(seconds: 20);

  static bool isPublicUrl(Uri uri) =>
      uri.scheme == 'https' &&
      uri.hasAuthority &&
      uri.host.contains('.') &&
      uri.userInfo.isEmpty &&
      uri.port == 443 &&
      !uri.host.toLowerCase().endsWith('.local') &&
      !uri.host.toLowerCase().endsWith('.localhost') &&
      !uri.host.toLowerCase().endsWith('.internal') &&
      (InternetAddress.tryParse(uri.host) == null ||
          _publicAddress(InternetAddress.tryParse(uri.host)!));

  // Connect to the validated address, so DNS rebinding cannot redirect the
  // model's read requests to the device or its local network.
  static http.Client _publicClient() {
    final io = HttpClient()
      ..connectionTimeout = _timeout
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, _, _) async {
        final addresses = await InternetAddress.lookup(uri.host)
            .timeout(_timeout);
        final public = addresses.where(_publicAddress).toList();
        if (public.isEmpty || public.length != addresses.length) {
          throw const SocketException('Non-public address');
        }
        final tcp = await Socket.startConnect(
          public
                  .where((address) => address.type == InternetAddressType.IPv4)
                  .firstOrNull ??
              public.first,
          uri.port,
        );
        // HttpClient expects the connection factory to return an already
        // encrypted socket for HTTPS. Retain the DNS-pinned address while
        // using the original hostname for SNI and certificate validation.
        return ConnectionTask.fromSocket(
          tcp.socket.then(
            (socket) => SecureSocket.secure(socket, host: uri.host),
          ),
          tcp.cancel,
        );
      };
    return IOClient(io);
  }

  static bool _publicAddress(InternetAddress address) {
    final b = address.rawAddress;
    if (b.length == 16) {
      // Global unicast only. Exclude transition and documentation ranges.
      return (b[0] & 0xe0) == 0x20 &&
          !(b[0] == 0x20 && b[1] == 0x02) &&
          !(b[0] == 0x20 && b[1] == 0x01 && b[2] < 2) &&
          !(b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8);
    }
    return b[0] != 0 &&
        b[0] != 10 &&
        b[0] != 127 &&
        b[0] < 224 &&
        !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
        !(b[0] == 169 && b[1] == 254) &&
        !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
        !(b[0] == 192 && (b[1] == 0 || b[1] == 168)) &&
        !(b[0] == 198 && (b[1] == 18 || b[1] == 19 || b[1] == 51)) &&
        !(b[0] == 203 && b[1] == 0 && b[2] == 113);
  }

  Future<ToolResult> run(
    String name,
    Json arguments, {
    Future<void>? abort,
  }) async {
    try {
      final secret = braveKey;
      if (secret != null &&
          secret.isNotEmpty &&
          jsonEncode(arguments).contains(secret)) {
        return ToolResult.error(
          'The request contains a private search credential.',
        );
      }
      switch (name) {
        case 'web_search':
          final query = arguments['query'];
          if (query is! String || query.trim().isEmpty || query.length > 500) {
            return ToolResult.error('Invalid search query (1–500 characters).');
          }
          return await _search(query.trim(), abort);
        case 'web_fetch':
          final url = arguments['url'];
          final uri = url is String ? Uri.tryParse(url) : null;
          if (uri == null || !isPublicUrl(uri)) {
            return ToolResult.error('Only public HTTPS URLs are supported.');
          }
          return await _fetch(uri, abort);
        default:
          return ToolResult.error('Unknown tool: $name');
      }
    } on http.RequestAbortedException {
      rethrow;
    } on TimeoutException {
      return ToolResult.error('Web request timed out.');
    } on ChatError catch (error) {
      return ToolResult.error(error.message);
    } catch (_) {
      return ToolResult.error('Could not retrieve the requested web content.');
    }
  }

  Future<ToolResult> _search(String query, Future<void>? abort) async {
    final key = braveKey?.trim();
    final providers = [
      if (key != null && key.isNotEmpty) 'Brave',
      'DuckDuckGo',
      'Bing RSS',
      'DuckDuckGo Lite',
    ];
    final failures = <String>[];
    for (final provider in providers) {
      try {
        final results = await _searchProvider(provider, query, key, abort);
        if (results.isEmpty) {
          failures.add('$provider: no usable results');
          continue;
        }
        return ToolResult(
          {
            'query': query,
            'provider': provider,
            'results': results,
            'retrieved_at': DateTime.now().toUtc().toIso8601String(),
          },
          sources: [
            for (final result in results)
              WebSource(result['title'] as String, result['url'] as String),
          ],
        );
      } on http.RequestAbortedException {
        rethrow;
      } on ChatError catch (error) {
        failures.add('$provider: ${error.message}');
      } on TimeoutException {
        failures.add('$provider: timeout');
      } on HandshakeException {
        failures.add('$provider: TLS connection failed');
      } catch (_) {
        failures.add('$provider: connection or response error');
      }
    }
    return ToolResult.error(
      'Search unavailable (${failures.join('; ')}).',
      searchUnavailable: true,
    );
  }

  Future<List<Json>> _searchProvider(
    String provider,
    String query,
    String? key,
    Future<void>? abort,
  ) async {
    final uri = switch (provider) {
      'Brave' => Uri.https('api.search.brave.com', '/res/v1/web/search', {
        'q': query,
        'count': '5',
      }),
      'Bing RSS' => Uri.https('www.bing.com', '/search', {
        'q': query,
        'format': 'rss',
      }),
      'DuckDuckGo Lite' => Uri.https('lite.duckduckgo.com', '/lite/', {
        'q': query,
      }),
      _ => Uri.https('html.duckduckgo.com', '/html/', {'q': query}),
    };
    final page = await _get(
      uri,
      abort,
      timeout: const Duration(seconds: 10),
      headers: {
        if (provider == 'Brave') 'X-Subscription-Token': key!,
        'Accept': switch (provider) {
          'Brave' => 'application/json',
          'Bing RSS' => 'application/rss+xml, application/xml, text/xml',
          _ => 'text/html, application/xhtml+xml',
        },
      },
    );
    final results = <Json>[];
    void add(String? url, String? title, String? snippet) {
      final link = Uri.tryParse(url ?? '');
      if (link == null ||
          !isPublicUrl(link) ||
          title == null ||
          title.trim().isEmpty ||
          results.length >= 5) {
        return;
      }
      if (results.any((result) => result['url'] == link.toString())) return;
      results.add({
        'title': _limit(title.trim(), 240),
        'url': link.toString(),
        'snippet': _limit(snippet?.trim() ?? '', 800),
      });
    }

    if (provider == 'Brave') {
      final data = jsonDecode(page.body);
      final items = data is Json && data['web'] is Json
          ? data['web']['results']
          : null;
      if (items is List) {
        for (final item in items.whereType<Json>()) {
          add(
            item['url'] as String?,
            item['title'] as String?,
            item['description'] as String?,
          );
        }
      }
    } else if (provider == 'Bing RSS') {
      final doc = xml.XmlDocument.parse(page.body);
      for (final item in doc.findAllElements('item')) {
        add(
          item.getElement('link')?.innerText,
          item.getElement('title')?.innerText,
          item.getElement('description')?.innerText,
        );
      }
    } else {
      final doc = html.parse(page.body);
      String? url(String? href) {
        if (href == null) return null;
        final link = page.url.resolve(href);
        return link.host == 'duckduckgo.com' ||
                link.host.endsWith('.duckduckgo.com')
            ? link.queryParameters['uddg']
            : link.toString();
      }

      if (provider == 'DuckDuckGo Lite') {
        final snippets = doc.querySelectorAll('.result-snippet');
        for (final (i, link) in doc.querySelectorAll('a.result-link').indexed) {
          add(
            url(link.attributes['href']),
            link.text,
            i < snippets.length ? snippets[i].text : null,
          );
        }
      } else {
        for (final element in doc.querySelectorAll('.result')) {
          final anchor = element.querySelector('.result__a');
          add(
            url(anchor?.attributes['href']),
            anchor?.text,
            element.querySelector('.result__snippet')?.text,
          );
        }
      }
    }
    return results;
  }

  Future<ToolResult> _fetch(Uri uri, Future<void>? abort) async {
    final page = await _get(uri, abort);
    String title = page.url.host;
    String text;
    if (page.mime == 'text/html' || page.mime == 'application/xhtml+xml') {
      final doc = html.parse(page.body);
      title = doc.querySelector('title')?.text.trim() ?? title;
      for (final element in doc.querySelectorAll(
        'script, style, noscript, iframe, nav, footer, header, aside, svg, form',
      )) {
        element.remove();
      }
      final content =
          doc.querySelector('article') ?? doc.querySelector('main') ?? doc.body;
      text = content?.text ?? '';
    } else if (page.mime.startsWith('text/') ||
        page.mime == 'application/json') {
      text = page.body;
    } else {
      return ToolResult.error('This page is not readable text or HTML.');
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) {
      return ToolResult.error('No readable text was found on the page.');
    }
    final source = WebSource(
      _limit(title, 240),
      page.url.toString(),
      read: true,
    );
    return ToolResult(
      {
        'url': source.url,
        'title': source.title,
        'text': _limit(text, _maxText),
        'truncated': text.length > _maxText,
        'retrieved_at': DateTime.now().toUtc().toIso8601String(),
      },
      sources: [source],
    );
  }

  Future<({Uri url, String body, String mime})> _get(
    Uri initial,
    Future<void>? abort, {
    Map<String, String> headers = const {},
    Duration timeout = _timeout,
  }) async {
    var uri = initial;
    final client = _clientFactory();
    try {
      for (var redirects = 0; redirects <= 4; redirects++) {
        if (!isPublicUrl(uri)) {
          throw const ChatError('Redirect to a non-public URL refused.');
        }
        final request = http.AbortableRequest('GET', uri, abortTrigger: abort)
          ..followRedirects = false
          ..headers.addAll({
            'User-Agent': 'MWAPI Chat/1.0 (web reader)',
            if (uri.origin == initial.origin) ...headers,
          });
        final response = await client.send(request).timeout(timeout);
        if (const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
          final location = response.headers['location'];
          // Cancel the body subscription before opening the next connection.
          await response.stream.listen(null).cancel();
          if (location == null) break;
          uri = uri.resolve(location);
          continue;
        }
        if (response.statusCode != 200) {
          await response.stream.listen(null).cancel();
          throw ChatError('Web service returned HTTP ${response.statusCode}.');
        }
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(timeout)) {
          if (bytes.length + chunk.length > _maxBytes) {
            throw const ChatError('Page exceeds the web reader size limit.');
          }
          bytes.addAll(chunk);
        }
        final mime =
            response.headers['content-type']
                ?.split(';')
                .first
                .trim()
                .toLowerCase() ??
            'text/html';
        return (
          url: uri,
          body: utf8.decode(bytes, allowMalformed: true),
          mime: mime,
        );
      }
      throw const ChatError('Too many redirects.');
    } finally {
      client.close();
    }
  }

  static String _limit(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);
}
