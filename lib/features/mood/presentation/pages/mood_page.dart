import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_text_styles.dart';
import '../../../pairing/providers/pairing_providers.dart';
import '../../data/mood_config.dart';
import '../../data/mood_service.dart';
import '../../providers/mood_providers.dart';
import '../widgets/mood_history_section.dart';

class MoodPage extends ConsumerStatefulWidget {
  const MoodPage({super.key});

  @override
  ConsumerState<MoodPage> createState() => _MoodPageState();
}

class _MoodPageState extends ConsumerState<MoodPage> {
  final noteController = TextEditingController();
  final _customEmojiController = TextEditingController();
  final _customLabelController = TextEditingController();
  String? selected;
  bool saving = false;

  @override
  void dispose() {
    noteController.dispose();
    _customEmojiController.dispose();
    _customLabelController.dispose();
    super.dispose();
  }

  Future<void> save() async {
    final customEmoji = _customEmojiController.text.trim();
    final customLabel = _customLabelController.text.trim();

    if (selected == null && customEmoji.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih mood atau ketik emote bebas dulu ya.'),
        ),
      );
      return;
    }

    final resolvedMood = customLabel.isNotEmpty
        ? customLabel
        : (selected ?? customEmoji);

    final userData = ref.read(currentUserDocumentProvider).valueOrNull?.data();
    final pair = userData?['activePairId'] as String?;

    if (pair == null || pair.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pair with your partner first.')),
      );
      return;
    }

    final displayName = userData?['displayName'] as String?;

    setState(() => saving = true);
    try {
      await ref
          .read(moodServiceProvider)
          .setMood(
            pairId: pair,
            mood: resolvedMood,
            customEmoji: customEmoji.isNotEmpty ? customEmoji : null,
            note: noteController.text,
            displayName: displayName,
          );
      if (mounted) {
        noteController.clear();
        _customEmojiController.clear();
        _customLabelController.clear();
        FocusScope.of(context).unfocus();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Mood shared with your partner!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } on MoodException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: AppColors.error),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not share mood. Please try again.'),
            backgroundColor: AppColors.error,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final userDoc = ref.watch(currentUserDocumentProvider);
    final activePairId =
        userDoc.valueOrNull?.data()?['activePairId'] as String?;

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text('Mood Check-In', style: AppTextStyles.h3),
        centerTitle: true,
        leading: Navigator.of(context).canPop()
            ? IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
              )
            : null,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 120),
        children: [
          Text('How are you feeling?', style: AppTextStyles.h2),
          const SizedBox(height: 6),
          Text(
            'Keep your partner in tune with your emotions today.',
            style: AppTextStyles.bodyMedium.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 24),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: MoodConfig.checkInMoods.map((m) {
              final isChosen = selected == m.name;
              final accent = AppColors.accentOf(context);

              return ChoiceChip(
                avatar: Text(m.emoji, style: const TextStyle(fontSize: 16)),
                label: Text(m.name),
                selected: isChosen,
                selectedColor: accent.withValues(alpha: 0.22),
                backgroundColor: AppColors.cardOf(context),
                side: BorderSide(
                  color: isChosen ? accent : AppColors.dividerOf(context),
                  width: isChosen ? 1.5 : 1,
                ),
                labelStyle: TextStyle(
                  color: isChosen ? accent : AppColors.textPrimaryOf(context),
                  fontWeight: isChosen ? FontWeight.w600 : FontWeight.w500,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                onSelected: (_) => setState(() => selected = m.name),
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.cardOf(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppColors.dividerOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Atau pakai emote bebas sesukamu ✨',
                  style: AppTextStyles.labelLarge.copyWith(
                    fontSize: 13,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    SizedBox(
                      width: 72,
                      child: TextField(
                        controller: _customEmojiController,
                        textAlign: TextAlign.center,
                        maxLength: 8,
                        style: const TextStyle(fontSize: 26),
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: '🫶',
                          filled: true,
                          fillColor: AppColors.inputFillOf(context),
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.accentOf(context),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _customLabelController,
                        maxLength: 30,
                        decoration: InputDecoration(
                          counterText: '',
                          labelText: 'Nama mood (opsional)',
                          hintText: 'Misal: Laper, Kangen, Gabut...',
                          filled: true,
                          fillColor: AppColors.inputFillOf(context),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.dividerOf(context),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: AppColors.accentOf(context),
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: noteController,
            maxLength: 300,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'A little note (optional)',
              hintText: 'Tell your partner why or what you need...',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: AppColors.dividerOf(context)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: AppColors.dividerOf(context)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(
                  color: AppColors.accentOf(context),
                  width: 1.5,
                ),
              ),
              filled: true,
              fillColor: AppColors.cardOf(context),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: saving ? null : save,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.dustyRose,
              foregroundColor: AppColors.white,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: saving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.white,
                    ),
                  )
                : const Text('Share Mood with Partner'),
          ),
          const SizedBox(height: 28),
          const Divider(color: AppColors.divider, height: 1),
          const SizedBox(height: 24),
          MoodHistorySection(
            pairId: activePairId,
            isUserDocLoading: userDoc.isLoading,
          ),
        ],
      ),
    );
  }
}
