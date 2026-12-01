import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'song_cache.dart';

/// Searches kept.
const searchHistoryLength = 15;

/// [history] (newest first) after searching for [text]: it moves to the
/// front without duplicates, ignoring case. Typing searches whenever the
/// user pauses, so a search that extends or shortens the newest one
/// ("tinh ta", then "tinh ta hai nga") replaces it rather than adding a
/// half-typed entry.
List<String> addSearch(List<String> history, String text) {
  final query = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (query.length < 2) return history;
  final lower = query.toLowerCase();
  final rest = [
    for (final h in history)
      if (h.toLowerCase() != lower) h,
  ];
  if (rest.isNotEmpty) {
    final newest = rest.first.toLowerCase();
    if (lower.startsWith(newest) || newest.startsWith(lower)) {
      rest.removeAt(0);
    }
  }
  return [query, ...rest].take(searchHistoryLength).toList();
}

/// What the user searched YouTube for, newest first, kept on the device.
class SearchHistory extends ValueNotifier<List<String>> {
  SearchHistory._() : super(const []);

  static final instance = SearchHistory._();

  bool _loaded = false;

  static Future<File> _file() async =>
      File('${(await cacheRoot()).path}/youtube_searches.json');

  /// Reads the saved searches, once.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final saved = jsonDecode(await (await _file()).readAsString()) as List;
      // Searches made while reading come first.
      var merged = [for (final s in saved) '$s'];
      for (final s in value.reversed) {
        merged = addSearch(merged, s);
      }
      value = merged;
    } on Object {
      // Nothing saved yet, or no storage (tests): start empty.
    }
  }

  void add(String text) => _set(addSearch(value, text));

  void remove(String text) => _set([
    for (final s in value)
      if (s != text) s,
  ]);

  void clear() => _set(const []);

  void _set(List<String> searches) {
    if (listEquals(searches, value)) return;
    value = searches;
    _save(searches);
  }

  Future<void> _save(List<String> searches) async {
    try {
      await (await _file()).writeAsString(jsonEncode(searches));
    } on Object {
      // Only means the history is not kept this time.
    }
  }
}
