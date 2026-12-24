import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'history.dart';
import 'localization.dart';
import 'workspace.dart';

class ChatSearchPage extends StatefulWidget {
  const ChatSearchPage(
    this.history, {
    super.key,
    this.projects = const [],
    this.onFavorite,
  });

  final History history;
  final List<ChatProject> projects;
  final Future<void> Function(ChatSearchHit)? onFavorite;

  @override
  State<ChatSearchPage> createState() => _ChatSearchPageState();
}

class _ChatSearchPageState extends State<ChatSearchPage> {
  Timer? debounce;
  int revision = 0;
  bool searching = false;
  bool failed = false;
  bool hasQuery = false;
  List<ChatSearchHit> results = [];
  ChatSearchFilter filter = const ChatSearchFilter();
  String query = '';

  Future<void> filters() async {
    final selected = await showDialog<ChatSearchFilter>(
      context: context,
      builder: (_) => _SearchFilters(filter, widget.projects),
    );
    if (selected == null || !mounted) return;
    filter = selected;
    search(query);
  }

  void search(String value) {
    debounce?.cancel();
    final request = ++revision;
    query = value.trim();
    final requestedQuery = query;
    final requestedFilter = filter;
    setState(() {
      hasQuery = query.isNotEmpty || filter.active;
      searching = hasQuery;
      failed = false;
      results = [];
    });
    if (!hasQuery) return;
    debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final matches = await widget.history.search(
          requestedQuery,
          filter: requestedFilter,
        );
        if (mounted && revision == request) {
          setState(() {
            results = matches;
            searching = false;
          });
        }
      } catch (_) {
        if (mounted && revision == request) {
          setState(() {
            failed = true;
            searching = false;
          });
        }
      }
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('البحث في المحادثات')),
        actions: [
          IconButton(
            tooltip: context.tr('فلاتر البحث'),
            isSelected: filter.active,
            onPressed: filters,
            icon: const Icon(Icons.filter_list_outlined),
            selectedIcon: const Icon(Icons.filter_list),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                    autofocus: true,
                    onChanged: search,
                    maxLength: 160,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: context.tr('ابحث في العناوين والرسائل…'),
                      counterText: '',
                    ),
                  ),
                ),
                if (searching) const LinearProgressIndicator(),
                if (hasQuery && !searching && results.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      context.tr(
                        failed
                            ? 'تعذّر البحث في المحادثات.'
                            : 'لا توجد محادثات مطابقة.',
                      ),
                    ),
                  ),
                Expanded(
                  child: ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (context, index) {
                      final hit = results[index];
                      return ListTile(
                        leading: const Icon(Icons.chat_bubble_outline),
                        title: Text(
                          hit.thread.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text.rich(
                          highlightedExcerpt(context, hit.excerpt, query),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: widget.onFavorite == null
                            ? null
                            : IconButton(
                                tooltip: context.tr('حفظ في المفضلة'),
                                icon: const Icon(Icons.bookmark_add_outlined),
                                onPressed: () => widget.onFavorite!(hit),
                              ),
                        onTap: () => Navigator.pop(context, hit),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

TextSpan highlightedExcerpt(BuildContext context, String text, String query) {
  final words = query.split(RegExp(r'\s+')).where((word) => word.isNotEmpty);
  if (words.isEmpty) return TextSpan(text: text);
  final pattern = RegExp(
    words.map(RegExp.escape).join('|'),
    caseSensitive: false,
  );
  var offset = 0;
  final spans = <TextSpan>[];
  for (final match in pattern.allMatches(text)) {
    spans.add(TextSpan(text: text.substring(offset, match.start)));
    spans.add(
      TextSpan(
        text: match[0],
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.onTertiaryContainer,
          backgroundColor: Theme.of(context).colorScheme.tertiaryContainer,
        ),
      ),
    );
    offset = match.end;
  }
  return TextSpan(
    children: [
      ...spans,
      TextSpan(text: text.substring(offset)),
    ],
  );
}

class _SearchFilters extends StatefulWidget {
  const _SearchFilters(this.value, this.projects);
  final ChatSearchFilter value;
  final List<ChatProject> projects;

  @override
  State<_SearchFilters> createState() => _SearchFiltersState();
}

class _SearchFiltersState extends State<_SearchFilters> {
  late int? project = widget.value.projectId;
  late final model = TextEditingController(text: widget.value.model);
  late DateTimeRange? range =
      widget.value.from != null && widget.value.until != null
      ? DateTimeRange(
          start: widget.value.from!,
          end: widget.value.until!.subtract(const Duration(hours: 12)),
        )
      : null;

  @override
  void dispose() {
    model.dispose();
    super.dispose();
  }

  Future<void> chooseDates() async {
    final selection = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDateRange: range,
    );
    if (selection != null && mounted) setState(() => range = selection);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('فلاتر البحث')),
    scrollable: true,
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 12,
        children: [
          DropdownButtonFormField<int>(
            initialValue: project ?? 0,
            decoration: InputDecoration(labelText: context.tr('المشروع')),
            isExpanded: true,
            items: [
              DropdownMenuItem(
                value: 0,
                child: Text(context.tr('كل المشاريع')),
              ),
              DropdownMenuItem(
                value: -1,
                child: Text(context.tr('المحادثات العامة')),
              ),
              for (final option in widget.projects)
                DropdownMenuItem(
                  value: option.id,
                  child: Text(option.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) =>
                setState(() => project = value == 0 ? null : value),
          ),
          TextField(
            controller: model,
            maxLength: 120,
            decoration: InputDecoration(labelText: context.tr('معرّف النموذج')),
          ),
          ListTile(
            leading: const Icon(Icons.date_range_outlined),
            title: Text(context.tr('تاريخ آخر تحديث')),
            subtitle: range == null
                ? null
                : Text(
                    '${MaterialLocalizations.of(context).formatShortDate(range!.start)} – '
                    '${MaterialLocalizations.of(context).formatShortDate(range!.end)}',
                  ),
            onTap: chooseDates,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, const ChatSearchFilter()),
        child: Text(context.tr('مسح الفلاتر')),
      ),
      FilledButton(
        onPressed: () {
          final end = range?.end;
          Navigator.pop(
            context,
            ChatSearchFilter(
              projectId: project,
              model: model.text.trim(),
              from: range?.start,
              until: end == null
                  ? null
                  : DateTime(end.year, end.month, end.day + 1),
            ),
          );
        },
        child: Text(context.tr('تطبيق')),
      ),
    ],
  );
}
