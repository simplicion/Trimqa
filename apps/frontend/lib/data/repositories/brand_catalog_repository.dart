import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Cached offline-ready repository of researched Industries (160+), Social Goals (150+),
/// Tones of Voice (45+), and Content Pillars (1,050+).
class BrandCatalogData {
  const BrandCatalogData({
    required this.industries,
    required this.industriesByCategory,
    required this.goals,
    required this.tones,
    required this.universalPillars,
    required this.pillarsByIndustryCategory,
  });

  final List<String> industries;
  final Map<String, List<String>> industriesByCategory;
  final List<String> goals;
  final List<String> tones;
  final List<String> universalPillars;
  final Map<String, List<String>> pillarsByIndustryCategory;

  /// Returns all 1,050+ unique pillars ordered with matching industry categories + universal
  /// viral formats first, followed by the rest of the library.
  List<String> pillarsForIndustries(List<String> selectedIndustries) {
    final matchedCats = <String>{};
    final lowerSelected = selectedIndustries.map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();
    if (lowerSelected.isNotEmpty) {
      for (final entry in industriesByCategory.entries) {
        if (!pillarsByIndustryCategory.containsKey(entry.key)) continue;
        final catLower = entry.key.toLowerCase();
        for (final sel in lowerSelected) {
          final tokens = sel.split(RegExp(r'[\s&,/]+')).where((t) => t.length >= 2);
          if (catLower.contains(sel) ||
              sel.contains(catLower) ||
              tokens.any((t) => catLower.contains(t)) ||
              entry.value.any((ind) => ind.toLowerCase() == sel || ind.toLowerCase().contains(sel) || sel.contains(ind.toLowerCase()))) {
            matchedCats.add(entry.key);
            break;
          }
        }
      }
    }

    final seen = <String>{};
    final out = <String>[];
    void addAll(Iterable<String> src) {
      for (final item in src) {
        final trimmed = item.trim();
        if (trimmed.isEmpty) continue;
        if (seen.add(trimmed.toLowerCase())) {
          out.add(trimmed);
        }
      }
    }

    for (final cat in matchedCats) {
      final list = pillarsByIndustryCategory[cat];
      if (list != null) addAll(list);
    }
    addAll(universalPillars);
    for (final entry in pillarsByIndustryCategory.entries) {
      if (!matchedCats.contains(entry.key)) addAll(entry.value);
    }
    return out;
  }
}

class BrandCatalogRepository {
  BrandCatalogRepository._();

  static BrandCatalogData? _cached;
  static Future<BrandCatalogData>? _inFlight;

  @visibleForTesting
  static void resetCacheForTest() {
    _cached = null;
    _inFlight = null;
  }

  /// Synchronous snapshot used for initial render before async JSON load finishes.
  static BrandCatalogData get currentOrFallback => _cached ?? fallbackData;

  static Future<BrandCatalogData> load() {
    if (_cached != null) return Future.value(_cached!);
    return _inFlight ??= _loadInternal();
  }

  static Future<BrandCatalogData> _loadInternal() async {
    try {
      final results = await Future.wait([
        rootBundle.loadString('assets/data/industries.json'),
        rootBundle.loadString('assets/data/social_goals.json'),
        rootBundle.loadString('assets/data/tones_of_voice.json'),
        rootBundle.loadString('assets/data/content_pillars.json'),
      ]);

      final indJson = jsonDecode(results[0]) as Map<String, dynamic>;
      final indCats = <String, List<String>>{};
      final allInd = <String>[];
      final seenInd = <String>{};
      for (final rawCat in (indJson['categories'] as List? ?? const [])) {
        if (rawCat is! Map) continue;
        final catName = (rawCat['name'] ?? '').toString().trim();
        final items = <String>[];
        for (final r in (rawCat['items'] as List? ?? const [])) {
          final v = r.toString().trim();
          if (v.isNotEmpty) {
            items.add(v);
            if (seenInd.add(v.toLowerCase())) allInd.add(v);
          }
        }
        if (catName.isNotEmpty && items.isNotEmpty) indCats[catName] = items;
      }

      final goalsJson = jsonDecode(results[1]) as Map<String, dynamic>;
      final allGoals = <String>[];
      final seenGoals = <String>{};
      for (final rawCat in (goalsJson['categories'] as List? ?? const [])) {
        if (rawCat is! Map) continue;
        for (final r in (rawCat['items'] as List? ?? const [])) {
          final v = r.toString().trim();
          if (v.isNotEmpty && seenGoals.add(v.toLowerCase())) allGoals.add(v);
        }
      }

      final tonesJson = jsonDecode(results[2]) as Map<String, dynamic>;
      final allTones = <String>[];
      final seenTones = <String>{};
      for (final r in (tonesJson['tones'] as List? ?? const [])) {
        final v = r.toString().trim();
        if (v.isNotEmpty && seenTones.add(v.toLowerCase())) allTones.add(v);
      }

      final pillarsJson = jsonDecode(results[3]) as Map<String, dynamic>;
      final universal = <String>[];
      for (final r in (pillarsJson['universal'] as List? ?? const [])) {
        final v = r.toString().trim();
        if (v.isNotEmpty) universal.add(v);
      }
      final byInd = <String, List<String>>{};
      final rawByInd = pillarsJson['byIndustry'];
      if (rawByInd is Map) {
        for (final entry in rawByInd.entries) {
          final key = entry.key.toString();
          final list = <String>[];
          if (entry.value is List) {
            for (final item in entry.value as List) {
              final v = item.toString().trim();
              if (v.isNotEmpty) list.add(v);
            }
          }
          if (list.isNotEmpty) byInd[key] = list;
        }
      }

      if (allInd.isNotEmpty && allGoals.isNotEmpty && allTones.isNotEmpty && (universal.isNotEmpty || byInd.isNotEmpty)) {
        _cached = BrandCatalogData(
          industries: allInd,
          industriesByCategory: indCats,
          goals: allGoals,
          tones: allTones,
          universalPillars: universal,
          pillarsByIndustryCategory: byInd,
        );
        return _cached!;
      }
    } catch (_) {
      // Fall through to hardcoded fallback for non-bundle environments
    }
    _cached = fallbackData;
    return _cached!;
  }

  static const BrandCatalogData fallbackData = BrandCatalogData(
    industries: [
      'Tech & AI',
      'Fitness & Health',
      'E-Commerce & DTC',
      'Finance & Investing',
      'Real Estate',
      'Marketing & Agency',
      'AI & Machine Learning Tools',
      'B2B SaaS',
      'Personal Brand & Thought Leadership',
      'DTC Skincare & Beauty',
      'Social Media Marketing Agency',
      'Personal Training & Strength Coaching',
      'Personal Finance & Budgeting',
      'Online Courses & Infoproducts',
      'Residential Real Estate Brokerage',
      'Restaurants, Bistros & Cafes',
    ],
    industriesByCategory: {
      'Tech & AI Software': ['Tech & AI', 'AI & Machine Learning Tools', 'B2B SaaS'],
      'Creators, Media & Entertainment': ['Personal Brand & Thought Leadership'],
    },
    goals: [
      'Audience Growth & Virality',
      'Inbound Lead Generation',
      'Thought Leadership & Authority',
      'Community Building',
      'Direct Sales & Conversions',
    ],
    tones: [
      'Professional & authoritative',
      'Friendly & conversational',
      'Bold & energetic',
      'Witty & playful',
      'Inspirational',
      'Educational',
    ],
    universalPillars: [
      'Myth vs Reality Breakdown',
      'Behind the Scenes of Daily Work',
      'Biggest Mistakes Beginners Make',
      'Step-by-Step How-To Playbook',
      'Client Case Study & Before/After',
      'Unpopular Opinion & Hot Take',
    ],
    pillarsByIndustryCategory: {},
  );
}
