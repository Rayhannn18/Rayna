import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Persists and manages Rayna's Light / Dark / System theme preference.
class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier() : super(ThemeMode.light);

  bool _hasUserOverriddenLocally = false;

  static ThemeMode parse(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'dark':
        return ThemeMode.dark;
      case 'system':
        return ThemeMode.system;
      case 'light':
      default:
        return ThemeMode.light;
    }
  }

  static String serialize(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.dark:
        return 'dark';
      case ThemeMode.system:
        return 'system';
      case ThemeMode.light:
        return 'light';
    }
  }

  static String labelFor(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.dark:
        return 'Mode Gelap';
      case ThemeMode.system:
        return 'Ikuti Sistem';
      case ThemeMode.light:
        return 'Mode Terang';
    }
  }

  /// Hydrates the user's saved theme from Firestore on startup without
  /// overwriting a manual toggle made during the current session.
  void hydrateFromFirestore(String? rawValue) {
    if (_hasUserOverriddenLocally || rawValue == null || rawValue.isEmpty) {
      return;
    }
    final parsed = parse(rawValue);
    if (state != parsed) {
      state = parsed;
    }
  }

  /// Switches theme immediately and persists to `users/{uid}.themeMode`.
  Future<void> setThemeMode(ThemeMode mode) async {
    _hasUserOverriddenLocally = true;
    state = mode;

    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || uid.isEmpty) return;
      await FirebaseFirestore.instance.collection('users').doc(uid).set({
        'themeMode': serialize(mode),
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {
      // Keep local theme applied even if offline
    }
  }
}

final themeModeProvider = StateNotifierProvider<ThemeModeNotifier, ThemeMode>(
  (ref) => ThemeModeNotifier(),
);
