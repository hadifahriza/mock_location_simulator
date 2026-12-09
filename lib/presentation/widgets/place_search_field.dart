import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/entities/geo_point.dart';
import '../../domain/services/place_search_service.dart';
import '../providers.dart';

/// Search bar with debounced place autocomplete.
class PlaceSearchField extends ConsumerStatefulWidget {
  /// Creates the field. [onSelected] receives the chosen place; [near]
  /// biases results toward the current map center.
  const PlaceSearchField({
    super.key,
    required this.onSelected,
    this.near,
    this.leading,
  });

  /// Called when a suggestion is chosen.
  final void Function(PlaceSuggestion) onSelected;

  /// Location to prefer results around.
  final GeoPoint? Function()? near;

  /// Widget shown before the text field, e.g. a menu button.
  final Widget? leading;

  @override
  ConsumerState<PlaceSearchField> createState() => _PlaceSearchFieldState();
}

class _PlaceSearchFieldState extends ConsumerState<PlaceSearchField> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  List<PlaceSuggestion> _results = const [];
  bool _loading = false;
  String? _error;
  int _query = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    // 800 ms keeps us well within Nominatim's one-request-per-second policy.
    _debounce = Timer(const Duration(milliseconds: 800), () => _search(text));
  }

  Future<void> _search(String text) async {
    final id = ++_query;
    if (text.trim().length < 3) {
      setState(() {
        _results = const [];
        _error = null;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final r = await ref
          .read(placeSearchProvider)
          .search(text, near: widget.near?.call());
      if (!mounted || id != _query) return;
      setState(() {
        _results = r;
        _error = r.isEmpty ? 'No places found' : null;
      });
    } catch (_) {
      if (!mounted || id != _query) return;
      setState(() => _error = 'Search failed. Check your connection.');
    } finally {
      if (mounted && id == _query) setState(() => _loading = false);
    }
  }

  void _clear() {
    _controller.clear();
    _query++;
    setState(() {
      _results = const [];
      _error = null;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          elevation: 3,
          borderRadius: BorderRadius.circular(28),
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            children: [
              ?widget.leading,
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  onChanged: _onChanged,
                  onSubmitted: _search,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search places or addresses',
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: widget.leading == null ? 20 : 4,
                      vertical: 14,
                    ),
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else if (_controller.text.isNotEmpty)
                IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: _clear,
                ),
            ],
          ),
        ),
        if (_results.isNotEmpty || _error != null)
          Card(
            margin: const EdgeInsets.only(top: 6),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 300),
              child: _error != null && _results.isEmpty
                  ? ListTile(title: Text(_error!))
                  : ListView(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      children: [
                        for (final r in _results)
                          ListTile(
                            leading: const Icon(Icons.place_outlined),
                            title: Text(r.name),
                            subtitle: Text(
                              r.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () {
                              widget.onSelected(r);
                              _focus.unfocus();
                              _clear();
                            },
                          ),
                      ],
                    ),
            ),
          ),
      ],
    );
  }
}
