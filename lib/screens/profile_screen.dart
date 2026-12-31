import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../login_screen.dart';
import '../services/push_navigation_service.dart';
import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/loyalty_helper.dart';
import '../utils/store_helper.dart';
import '../widgets/client_avatar.dart';
import '../widgets/responsive_layout.dart';

/// Облегчённый экран «Профиль» (Этап 5.18):
/// - безопасный аватар-пресет (`avatar_preset` в `clients/{phone}`, без загрузки фото);
/// - редактируемый никнейм + номер телефона;
/// - «Мои адреса» (полный мультиадресный функционал 5.16–5.17);
/// - личные данные с замочком (Пол, Дата рождения, ФИО для актов);
/// - кнопка «Выход из аккаунта».
class ProfileScreen extends StatefulWidget {
  final String phone;

  const ProfileScreen({
    super.key,
    required this.phone,
  });

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final String _normalizedPhone;
  late final Stream<DocumentSnapshot> _clientStream;

  @override
  void initState() {
    super.initState();
    _normalizedPhone = normalizeTmPhone(widget.phone) ?? widget.phone.trim();
    _clientStream = FirebaseFirestore.instance
        .collection('clients')
        .doc(_normalizedPhone)
        .snapshots();
  }

  // --- ВЫБОР БЕЗОПАСНОГО ПРЕСЕТА АВАТАРА (без загрузки файлов) ---
  Future<void> _pickAvatarPreset(
    String? currentPresetKey,
    String clientName,
  ) async {
    final selectedKey = await showAvatarPresetPickerSheet(
      context: context,
      currentPresetKey: currentPresetKey,
      clientName: clientName,
    );
    if (selectedKey == null || !mounted) return;

    try {
      await FirebaseFirestore.instance
          .collection('clients')
          .doc(_normalizedPhone)
          .set(
        {
          'avatar_preset': selectedKey,
          'updated_at': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Аватар обновлён'),
            backgroundColor: context.appColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось сохранить аватар: $e'),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    }
  }

  // --- УПРАВЛЕНИЕ НЕСКОЛЬКИМИ АДРЕСАМИ КЛИЕНТА ---
  Future<void> _addClientAddress(List<ClientAddress> currentList) async {
    final added = await showClientAddressEditorDialog(
      context: context,
      title: 'Добавить адрес',
    );
    if (added == null || !mounted) return;

    final updated = mergeClientAddressIntoList(
      currentList,
      address: added.address,
      mapUrl: added.effectiveMapUrl,
      overwriteExistingMapPoint: true,
    );
    try {
      await saveClientAddressesList(
        db: FirebaseFirestore.instance,
        phone: _normalizedPhone,
        addresses: updated,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Адрес сохранён'),
            backgroundColor: context.appColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось сохранить адрес: $e'),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _editClientAddress(
    List<ClientAddress> currentList,
    int index,
  ) async {
    if (index < 0 || index >= currentList.length) return;
    final edited = await showClientAddressEditorDialog(
      context: context,
      initial: currentList[index],
      title: 'Редактировать адрес',
    );
    if (edited == null || !mounted) return;

    final updated = List<ClientAddress>.from(currentList);
    updated[index] = edited;
    try {
      await saveClientAddressesList(
        db: FirebaseFirestore.instance,
        phone: _normalizedPhone,
        addresses: updated,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Адрес обновлён'),
            backgroundColor: context.appColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось обновить адрес: $e'),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _deleteClientAddress(
    List<ClientAddress> currentList,
    int index,
  ) async {
    if (index < 0 || index >= currentList.length) return;
    final target = currentList[index];
    final c = context.appColors;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Удалить адрес?',
          style: AppTheme.displayStyle(
            fontSize: 17.5,
            color: c.textPrimary,
          ),
        ),
        content: Text(
          'Удалить «${target.displayText}» из сохранённых адресов?',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    final updated = List<ClientAddress>.from(currentList)..removeAt(index);
    try {
      await saveClientAddressesList(
        db: FirebaseFirestore.instance,
        phone: _normalizedPhone,
        addresses: updated,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Адрес удалён'),
            backgroundColor: context.appColors.warning,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось удалить адрес: $e'),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    }
  }

  // --- РЕДАКТИРОВАНИЕ ИМЕНИ / НИКНЕЙМА (свободно в любой момент) ---
  Future<void> _showEditNameDialog(String currentName) async {
    final c = context.appColors;
    final initialName = currentName == 'Клиент' ? '' : currentName;
    final nameController = TextEditingController(text: initialName);
    String? errorText;
    bool isSaving = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setStateDialog) {
          return AlertDialog(
            title: Text(
              'Имя / Никнейм',
              style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Отображается в профиле, чатах, комментариях и новых заявках. Можно менять в любой момент.',
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameController,
                  autofocus: true,
                  maxLength: 50,
                  textCapitalization: TextCapitalization.words,
                  style: TextStyle(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Имя / Никнейм *',
                    hintText: 'Например, Марат или Marat_TM',
                    prefixIcon: const Icon(Icons.person_outline_rounded),
                    errorText: errorText,
                  ),
                  onChanged: (_) {
                    if (errorText != null) {
                      setStateDialog(() => errorText = null);
                    }
                  },
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final trimmedName = nameController.text
                            .trim()
                            .replaceAll(RegExp(r'\s+'), ' ');
                        if (trimmedName.isEmpty) {
                          setStateDialog(
                              () => errorText = 'Имя не может быть пустым');
                          return;
                        }
                        if (trimmedName.length < 2) {
                          setStateDialog(
                              () => errorText = 'Минимум 2 символа');
                          return;
                        }
                        if (trimmedName.length > 50) {
                          setStateDialog(
                              () => errorText = 'Максимум 50 символов');
                          return;
                        }

                        setStateDialog(() => isSaving = true);
                        try {
                          await FirebaseFirestore.instance
                              .collection('clients')
                              .doc(_normalizedPhone)
                              .set(
                            {
                              'name': trimmedName,
                              'updated_at': FieldValue.serverTimestamp(),
                            },
                            SetOptions(merge: true),
                          );
                          final prefs = await SharedPreferences.getInstance();
                          await prefs.setString('client_name', trimmedName);
                          await prefs.setString('user_name', trimmedName);

                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: const Text('Имя успешно обновлено!'),
                                backgroundColor: c.success,
                              ),
                            );
                          }
                        } catch (e) {
                          setStateDialog(() {
                            isSaving = false;
                            errorText = 'Не удалось сохранить: $e';
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), nameController.dispose);
  }

  // --- ОДНОКРАТНОЕ УКАЗАНИЕ ФИО ДЛЯ PDF-АКТОВ (с замочком после сохранения) ---
  Future<void> _showFullNameOnceDialog() async {
    final c = context.appColors;
    final fullNameController = TextEditingController();
    String? errorText;
    bool isSaving = false;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setStateDialog) {
          return AlertDialog(
            title: Text(
              'ФИО для актов (необязательно)',
              style: AppTheme.displayStyle(fontSize: 17.5, color: c.textPrimary),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Используется только при печати актов выполненных работ. Если оставить пустым — в акте будет пустая строка для подписи от руки.\n\nВнимание: после сохранения изменить ФИО самостоятельно нельзя!',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: c.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: fullNameController,
                    autofocus: true,
                    maxLength: 80,
                    textCapitalization: TextCapitalization.words,
                    style: TextStyle(color: c.textPrimary),
                    decoration: InputDecoration(
                      labelText: 'Фамилия Имя Отчество',
                      hintText: 'Например, Аманов Марат',
                      prefixIcon: const Icon(Icons.badge_outlined),
                      errorText: errorText,
                    ),
                    onChanged: (_) {
                      if (errorText != null) {
                        setStateDialog(() => errorText = null);
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(ctx),
                child: Text('Позже', style: TextStyle(color: c.textSecondary)),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final trimmed = fullNameController.text
                            .trim()
                            .replaceAll(RegExp(r'\s+'), ' ');
                        if (trimmed.length < 3) {
                          setStateDialog(
                              () => errorText = 'Введите ФИО (от 3 символов)');
                          return;
                        }
                        if (trimmed.length > 80) {
                          setStateDialog(
                              () => errorText = 'Максимум 80 символов');
                          return;
                        }
                        setStateDialog(() => isSaving = true);
                        try {
                          await FirebaseFirestore.instance
                              .collection('clients')
                              .doc(_normalizedPhone)
                              .set(
                            {
                              'full_name': trimmed,
                              'updated_at': FieldValue.serverTimestamp(),
                            },
                            SetOptions(merge: true),
                          );
                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content:
                                    const Text('ФИО для актов сохранено!'),
                                backgroundColor: c.success,
                              ),
                            );
                          }
                        } catch (e) {
                          setStateDialog(() {
                            isSaving = false;
                            errorText = 'Не удалось сохранить: $e';
                          });
                        }
                      },
                child: isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
    Future.delayed(
        const Duration(milliseconds: 300), fullNameController.dispose);
  }

  // --- ОКНО ВВОДА ЛИЧНЫХ ДАННЫХ ---
  Future<void> _showProfileForm({String currentFullName = ''}) async {
    final c = context.appColors;
    String? selectedGender;
    DateTime? selectedDate;
    final fullNameCtrl = TextEditingController();
    final bool hasLockedFullName = currentFullName.trim().isNotEmpty;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            title: Text(
              'Личные данные',
              style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Укажите данные для получения подарков на День Рождения. Внимание: изменить их позже нельзя!',
                    style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    dropdownColor: c.surface,
                    style: TextStyle(color: c.textPrimary),
                    decoration: const InputDecoration(
                      labelText: 'Ваш пол',
                    ),
                    value: selectedGender,
                    items: const [
                      DropdownMenuItem(value: 'Мужской', child: Text('Мужской')),
                      DropdownMenuItem(value: 'Женский', child: Text('Женский')),
                    ],
                    onChanged: (val) =>
                        setStateDialog(() => selectedGender = val),
                  ),
                  const SizedBox(height: 12),
                  InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.radiusControl),
                    onTap: () async {
                      final date = await showDatePicker(
                        context: context,
                        initialDate: DateTime(2000),
                        firstDate: DateTime(1930),
                        lastDate: DateTime.now(),
                      );
                      if (date != null) {
                        setStateDialog(() => selectedDate = date);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        border: Border.all(color: c.border),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusControl),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            selectedDate == null
                                ? 'Дата рождения'
                                : '${selectedDate!.day.toString().padLeft(2, '0')}.${selectedDate!.month.toString().padLeft(2, '0')}.${selectedDate!.year}',
                            style: TextStyle(
                              fontSize: 15,
                              color: selectedDate == null
                                  ? c.textSecondary
                                  : c.textPrimary,
                            ),
                          ),
                          Icon(Icons.calendar_today_outlined,
                              size: 19, color: c.textSecondary),
                        ],
                      ),
                    ),
                  ),
                  if (!hasLockedFullName) ...[
                    const SizedBox(height: 14),
                    TextField(
                      controller: fullNameCtrl,
                      maxLength: 80,
                      textCapitalization: TextCapitalization.words,
                      style: TextStyle(color: c.textPrimary),
                      decoration: const InputDecoration(
                        labelText: 'ФИО для актов (необязательно)',
                        hintText: 'Можно оставить пустым',
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                    ),
                    Text(
                      'Необязательно. Используется только при печати PDF-актов; после сохранения изменить нельзя.',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: c.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Позже', style: TextStyle(color: c.textSecondary)),
              ),
              ElevatedButton(
                onPressed: (selectedGender != null && selectedDate != null)
                    ? () async {
                        final formattedDate =
                            '${selectedDate!.day.toString().padLeft(2, '0')}.${selectedDate!.month.toString().padLeft(2, '0')}.${selectedDate!.year}';
                        final trimmedFull = fullNameCtrl.text
                            .trim()
                            .replaceAll(RegExp(r'\s+'), ' ');
                        await FirebaseFirestore.instance
                            .collection('clients')
                            .doc(_normalizedPhone)
                            .set({
                          'gender': selectedGender,
                          'birth_date': formattedDate,
                          if (!hasLockedFullName && trimmedFull.length >= 3)
                            'full_name': trimmedFull,
                        }, SetOptions(merge: true));
                        if (mounted) Navigator.pop(ctx);
                      }
                    : null,
                child: const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
    Future.delayed(const Duration(milliseconds: 300), fullNameCtrl.dispose);
  }

  // --- ВЫХОД ИЗ АККАУНТА С ПОДТВЕРЖДЕНИЕМ ---
  Future<void> _logout() async {
    final c = context.appColors;

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogCtx) {
        return AlertDialog(
          title: Row(
            children: [
              Icon(Icons.logout_rounded, color: c.danger),
              const SizedBox(width: 8),
              Text(
                'Выход из аккаунта',
                style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
              ),
            ],
          ),
          content: Text(
            'Вы точно хотите выйти из своего аккаунта?',
            style: TextStyle(color: c.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: c.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: const Text('Выйти'),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    storeCart.clear();
    await ClientPushNavigationService.instance.clearSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('phone');
    await prefs.remove('client_name');
    await prefs.remove('user_phone');
    await prefs.remove('user_name');
    await prefs.remove('last_seen_orders_at');
    await prefs.remove('last_seen_bonuses_at');
    await prefs.remove('last_seen_refills_count');
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  Widget _buildSectionTitle(String text) {
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, left: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: c.textSecondary,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  Widget _buildActionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final c = context.appColors;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        side: BorderSide(color: c.border, width: 1),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: c.accent.withOpacity(0.11),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: c.accentText, size: 21),
            ),
            title: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            subtitle: Text(
              subtitle,
              style: TextStyle(color: c.textSecondary, fontSize: 12.5),
            ),
            trailing: Icon(Icons.chevron_right_rounded, color: c.textSecondary),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Профиль'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<DocumentSnapshot>(
            stream: _clientStream,
            builder: (context, snapshot) {
              String clientName = 'Клиент';
              String clientFullName = '';
              String? avatarPreset;
              String? gender;
              String? birthDate;
              List<ClientAddress> clientAddresses = const [];

              if (snapshot.hasData && snapshot.data!.exists) {
                final data = snapshot.data!.data() as Map<String, dynamic>;
                final rawName = (data['name'] ?? '').toString().trim();
                if (rawName.isNotEmpty) clientName = rawName;
                clientFullName = (data['full_name'] ?? '').toString().trim();
                avatarPreset = (data['avatar_preset'] ?? '').toString().trim();
                gender = data['gender'] as String?;
                birthDate = data['birth_date'] as String?;
                clientAddresses = parseClientAddresses(data);
              }

              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. АВАТАР-ПРЕСЕТ + НИКНЕЙМ + ТЕЛЕФОН
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(color: c.border, width: 1),
                      ),
                      child: Row(
                        children: [
                          ClientAvatar(
                            presetKey: avatarPreset,
                            clientName: clientName,
                            size: 62,
                            showEditBadge: true,
                            onTap: () =>
                                _pickAvatarPreset(avatarPreset, clientName),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _showEditNameDialog(clientName),
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 4),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      clientName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTheme.displayStyle(
                                        fontSize: 17.5,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _normalizedPhone,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Нажмите на аватар для выбора значка',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: c.accentText,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Изменить имя / никнейм',
                            onPressed: () => _showEditNameDialog(clientName),
                            icon: Icon(
                              Icons.edit_outlined,
                              color: c.accentText,
                              size: 20,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // 2. МОИ АДРЕСА (мультиадресный функционал 5.16–5.17)
                    _buildSectionTitle('МОИ АДРЕСА'),
                    Card(
                      elevation: 0,
                      margin: EdgeInsets.zero,
                      color: c.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusCard),
                        side: BorderSide(color: c.border, width: 1),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: c.accent.withOpacity(0.11),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    Icons.location_on_outlined,
                                    color: c.accentText,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Мои адреса',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            if (clientAddresses.isEmpty)
                              Text(
                                'Сохранённых адресов пока нет. Добавьте адрес, чтобы быстро выбирать его при заказе.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: c.textSecondary,
                                ),
                              )
                            else
                              ...List.generate(clientAddresses.length, (idx) {
                                final addr = clientAddresses[idx];
                                return Padding(
                                  padding: EdgeInsets.only(
                                    bottom: idx == clientAddresses.length - 1
                                        ? 0
                                        : 8,
                                  ),
                                  child: ClientAddressRow(
                                    item: addr,
                                    leading: const Icon(
                                      Icons.location_on,
                                      size: 18,
                                      color: Colors.redAccent,
                                    ),
                                    trailing: PopupMenuButton<String>(
                                      padding: EdgeInsets.zero,
                                      icon: Icon(
                                        Icons.more_vert_rounded,
                                        size: 19,
                                        color: c.textSecondary,
                                      ),
                                      onSelected: (action) {
                                        if (action == 'edit') {
                                          _editClientAddress(
                                              clientAddresses, idx);
                                        } else if (action == 'delete') {
                                          _deleteClientAddress(
                                              clientAddresses, idx);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        const PopupMenuItem(
                                          value: 'edit',
                                          child: Row(
                                            children: [
                                              Icon(Icons.edit_outlined,
                                                  size: 18),
                                              SizedBox(width: 8),
                                              Text('Редактировать'),
                                            ],
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.delete_outline_rounded,
                                                size: 18,
                                                color: c.danger,
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                'Удалить',
                                                style:
                                                    TextStyle(color: c.danger),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            const SizedBox(height: 10),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: c.accentText,
                                  side: BorderSide(
                                      color: c.accent.withOpacity(0.55)),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () =>
                                    _addClientAddress(clientAddresses),
                                icon: const Icon(
                                  Icons.add_location_alt_outlined,
                                  size: 17,
                                ),
                                label: const Text(
                                  '+ Добавить адрес',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // 3. ЛИЧНЫЕ ДАННЫЕ С ЗАМОЧКОМ (Пол, Дата рождения, ФИО для актов)
                    _buildSectionTitle('ЛИЧНЫЕ ДАННЫЕ'),
                    if (gender == null || birthDate == null) ...[
                      _buildActionCard(
                        title: 'Заполнить личные данные',
                        subtitle: 'Пол, дата рождения (подарки) и ФИО для актов',
                        icon: Icons.person_add_alt_1_outlined,
                        onTap: () =>
                            _showProfileForm(currentFullName: clientFullName),
                      ),
                      const SizedBox(height: 8),
                      if (clientFullName.isEmpty)
                        _buildActionCard(
                          title: 'ФИО для актов (необязательно)',
                          subtitle:
                              'Только для PDF-актов • после сохранения изменить нельзя',
                          icon: Icons.badge_outlined,
                          onTap: _showFullNameOnceDialog,
                        )
                      else
                        Card(
                          elevation: 0,
                          margin: EdgeInsets.zero,
                          color: c.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            side: BorderSide(color: c.border, width: 1),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 12),
                            child: Row(
                              children: [
                                Icon(Icons.badge_outlined,
                                    color: c.accentText, size: 20),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'ФИО для актов: $clientFullName',
                                    style: TextStyle(
                                        fontSize: 14, color: c.textPrimary),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Icon(Icons.lock_outline,
                                    size: 15, color: c.textSecondary),
                              ],
                            ),
                          ),
                        ),
                    ] else
                      Card(
                        elevation: 0,
                        margin: EdgeInsets.zero,
                        color: c.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          side: BorderSide(color: c.border, width: 1),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.person_outline,
                                      color: c.accentText, size: 20),
                                  const SizedBox(width: 12),
                                  Text(
                                    'Пол: $gender',
                                    style: TextStyle(
                                        fontSize: 14, color: c.textPrimary),
                                  ),
                                  const Spacer(),
                                  Icon(Icons.lock_outline,
                                      size: 15, color: c.textSecondary),
                                ],
                              ),
                              Divider(height: 20, color: c.border),
                              Row(
                                children: [
                                  Icon(Icons.cake_outlined,
                                      color: c.accentText, size: 20),
                                  const SizedBox(width: 12),
                                  Text(
                                    'Дата рождения: $birthDate',
                                    style: TextStyle(
                                        fontSize: 14, color: c.textPrimary),
                                  ),
                                  const Spacer(),
                                  Icon(Icons.lock_outline,
                                      size: 15, color: c.textSecondary),
                                ],
                              ),
                              Divider(height: 20, color: c.border),
                              if (clientFullName.isNotEmpty)
                                Row(
                                  children: [
                                    Icon(Icons.badge_outlined,
                                        color: c.accentText, size: 20),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        'ФИО для актов: $clientFullName',
                                        style: TextStyle(
                                            fontSize: 14, color: c.textPrimary),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Icon(Icons.lock_outline,
                                        size: 15, color: c.textSecondary),
                                  ],
                                )
                              else
                                InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: _showFullNameOnceDialog,
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 2),
                                    child: Row(
                                      children: [
                                        Icon(Icons.badge_outlined,
                                            color: c.accentText, size: 20),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'ФИО для актов (необязательно)',
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w600,
                                                  color: c.accentText,
                                                ),
                                              ),
                                              Text(
                                                'Для PDF-актов • после сохранения изменить нельзя',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  color: c.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(Icons.chevron_right_rounded,
                                            size: 20, color: c.textSecondary),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                    const SizedBox(height: 24),

                    // 4. КНОПКА ВЫХОДА ИЗ АККАУНТА
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.danger,
                          side: BorderSide(color: c.danger.withOpacity(0.45)),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusControl),
                          ),
                        ),
                        onPressed: _logout,
                        icon: Icon(Icons.logout_rounded,
                            color: c.danger, size: 20),
                        label: Text(
                          'Выход из аккаунта',
                          style: TextStyle(
                            color: c.danger,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
