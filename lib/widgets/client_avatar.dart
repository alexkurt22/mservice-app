import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'responsive_layout.dart';

/// Описание безопасного встроенного пресета аватара клиента.
/// Загрузка пользовательских фото строго запрещена: в `clients/{phone}.avatar_preset`
/// хранится только короткий строковый ключ (`letter_blue`, `preset_laptop` и т.д.).
class ClientAvatarPresetOption {
  final String key;
  final String label;
  final Color color;
  final String? emoji;
  final bool isLetter;

  const ClientAvatarPresetOption({
    required this.key,
    required this.label,
    required this.color,
    this.emoji,
    this.isLetter = false,
  });
}

class ClientAvatarPresets {
  ClientAvatarPresets._();

  static const String defaultKey = 'letter_blue';

  /// Варианты «Буква имени» с выбором цвета фона.
  static const List<ClientAvatarPresetOption> letterOptions = [
    ClientAvatarPresetOption(
      key: 'letter_blue',
      label: 'Синий',
      color: Color(0xFF0066FF),
      isLetter: true,
    ),
    ClientAvatarPresetOption(
      key: 'letter_emerald',
      label: 'Изумруд',
      color: Color(0xFF16A34A),
      isLetter: true,
    ),
    ClientAvatarPresetOption(
      key: 'letter_amber',
      label: 'Янтарь',
      color: Color(0xFFD97706),
      isLetter: true,
    ),
    ClientAvatarPresetOption(
      key: 'letter_violet',
      label: 'Фиолет',
      color: Color(0xFF7C3AED),
      isLetter: true,
    ),
    ClientAvatarPresetOption(
      key: 'letter_rose',
      label: 'Малина',
      color: Color(0xFFE11D48),
      isLetter: true,
    ),
    ClientAvatarPresetOption(
      key: 'letter_teal',
      label: 'Бирюза',
      color: Color(0xFF0D9488),
      isLetter: true,
    ),
  ];

  /// 14 аккуратных встроенных значков/эмодзи без загрузки файлов и сетевых запросов.
  static const List<ClientAvatarPresetOption> iconOptions = [
    ClientAvatarPresetOption(
      key: 'preset_laptop',
      label: 'Ноутбук',
      color: Color(0xFF0066FF),
      emoji: '💻',
    ),
    ClientAvatarPresetOption(
      key: 'preset_rocket',
      label: 'Ракета',
      color: Color(0xFF6366F1),
      emoji: '🚀',
    ),
    ClientAvatarPresetOption(
      key: 'preset_cat',
      label: 'Кот',
      color: Color(0xFFD97706),
      emoji: '🐱',
    ),
    ClientAvatarPresetOption(
      key: 'preset_dog',
      label: 'Пёс',
      color: Color(0xFFEA580C),
      emoji: '🐶',
    ),
    ClientAvatarPresetOption(
      key: 'preset_fox',
      label: 'Лиса',
      color: Color(0xFFE11D48),
      emoji: '🦊',
    ),
    ClientAvatarPresetOption(
      key: 'preset_panda',
      label: 'Панда',
      color: Color(0xFF0D9488),
      emoji: '🐼',
    ),
    ClientAvatarPresetOption(
      key: 'preset_owl',
      label: 'Сова',
      color: Color(0xFF7C3AED),
      emoji: '🦉',
    ),
    ClientAvatarPresetOption(
      key: 'preset_star',
      label: 'Звезда',
      color: Color(0xFFCA8A04),
      emoji: '⭐',
    ),
    ClientAvatarPresetOption(
      key: 'preset_coffee',
      label: 'Кофе',
      color: Color(0xFF92400E),
      emoji: '☕',
    ),
    ClientAvatarPresetOption(
      key: 'preset_game',
      label: 'Геймпад',
      color: Color(0xFF2563EB),
      emoji: '🎮',
    ),
    ClientAvatarPresetOption(
      key: 'preset_music',
      label: 'Музыка',
      color: Color(0xFF9333EA),
      emoji: '🎧',
    ),
    ClientAvatarPresetOption(
      key: 'preset_flower',
      label: 'Цветок',
      color: Color(0xFFDB2777),
      emoji: '🌸',
    ),
    ClientAvatarPresetOption(
      key: 'preset_crown',
      label: 'Корона',
      color: Color(0xFFD97706),
      emoji: '👑',
    ),
    ClientAvatarPresetOption(
      key: 'preset_bolt',
      label: 'Молния',
      color: Color(0xFF16A34A),
      emoji: '⚡',
    ),
  ];

  static final Map<String, ClientAvatarPresetOption> _byKey = {
    for (final opt in letterOptions) opt.key: opt,
    for (final opt in iconOptions) opt.key: opt,
  };

  static ClientAvatarPresetOption resolve(String? rawKey) {
    final cleaned = (rawKey ?? '').trim();
    return _byKey[cleaned] ?? letterOptions.first;
  }
}

/// Круглый аватар клиента по безопасному ключу `avatar_preset`.
class ClientAvatar extends StatelessWidget {
  final String? presetKey;
  final String clientName;
  final double size;
  final bool showEditBadge;
  final VoidCallback? onTap;

  const ClientAvatar({
    super.key,
    required this.presetKey,
    required this.clientName,
    this.size = 64,
    this.showEditBadge = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final isDark = context.isDarkMode;
    final option = ClientAvatarPresets.resolve(presetKey);
    final trimmed = clientName.trim();
    final String letter =
        trimmed.isNotEmpty ? trimmed.substring(0, 1).toUpperCase() : 'M';

    final Color bgColor = option.isLetter
        ? option.color
        : option.color.withOpacity(isDark ? 0.24 : 0.14);

    final Color borderColor = option.isLetter
        ? option.color.withOpacity(0.35)
        : option.color.withOpacity(isDark ? 0.45 : 0.30);

    final Widget circle = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bgColor,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1.5),
      ),
      alignment: Alignment.center,
      child: option.isLetter
          ? Text(
              letter,
              style: AppTheme.displayStyle(
                fontSize: size * 0.42,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                height: 1.0,
              ),
            )
          : Text(
              option.emoji ?? '⭐',
              style: TextStyle(fontSize: size * 0.46, height: 1.1),
            ),
    );

    final Widget avatar = showEditBadge
        ? Stack(
            clipBehavior: Clip.none,
            children: [
              circle,
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  width: (size * 0.34).clamp(20.0, 26.0),
                  height: (size * 0.34).clamp(20.0, 26.0),
                  decoration: BoxDecoration(
                    color: c.accent,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.surface, width: 2),
                  ),
                  child: const Icon(
                    Icons.edit_rounded,
                    size: 12,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          )
        : circle;

    if (onTap == null) return avatar;

    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: avatar,
      ),
    );
  }
}

/// Шторка выбора безопасного встроенного аватара (без загрузки фото).
Future<String?> showAvatarPresetPickerSheet({
  required BuildContext context,
  required String? currentPresetKey,
  required String clientName,
}) {
  final String activeKey = ClientAvatarPresets.resolve(currentPresetKey).key;

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final c = ctx.appColors;
      final isDark = ctx.isDarkMode;
      final trimmed = clientName.trim();
      final String letter =
          trimmed.isNotEmpty ? trimmed.substring(0, 1).toUpperCase() : 'M';

      return SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Выберите аватар',
                        style: AppTheme.displayStyle(
                          fontSize: 18,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: Icon(Icons.close_rounded, color: c.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'БУКВА ИМЕНИ',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.textSecondary,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: ClientAvatarPresets.letterOptions.map((opt) {
                    final bool isSelected = opt.key == activeKey;
                    return InkWell(
                      borderRadius: BorderRadius.circular(28),
                      onTap: () => Navigator.pop(ctx, opt.key),
                      child: Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: opt.color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected ? c.textPrimary : Colors.transparent,
                            width: isSelected ? 2.5 : 0,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          letter,
                          style: AppTheme.displayStyle(
                            fontSize: 20,
                            color: Colors.white,
                            height: 1.0,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 20),
                Text(
                  'ЗНАЧКИ',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: c.textSecondary,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 10),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: ClientAvatarPresets.iconOptions.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 5,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemBuilder: (_, index) {
                    final opt = ClientAvatarPresets.iconOptions[index];
                    final bool isSelected = opt.key == activeKey;
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => Navigator.pop(ctx, opt.key),
                      child: Container(
                        decoration: BoxDecoration(
                          color: opt.color.withOpacity(isDark ? 0.22 : 0.13),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isSelected
                                ? c.accent
                                : opt.color.withOpacity(0.28),
                            width: isSelected ? 2.2 : 1,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          opt.emoji ?? '⭐',
                          style: const TextStyle(fontSize: 26),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
