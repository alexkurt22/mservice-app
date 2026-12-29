import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'my_orders_screen.dart';
import 'bonus_history_screen.dart';
import 'support_chat_screen.dart';
import '../login_screen.dart';
import '../main.dart';
import '../services/push_navigation_service.dart';
import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/debt_helper.dart';
import '../utils/loyalty_helper.dart';
import '../utils/store_helper.dart';
import '../widgets/brand_widgets.dart';

class ProfileScreen extends StatefulWidget {
  final String phone;
  final int maxDiscountPercent;

  const ProfileScreen({
    Key? key,
    required this.phone,
    required this.maxDiscountPercent,
  }) : super(key: key);

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  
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
        phone: widget.phone,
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
        phone: widget.phone,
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
        phone: widget.phone,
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
                          final docId = normalizeTmPhone(widget.phone) ??
                              widget.phone.trim();
                          await FirebaseFirestore.instance
                              .collection('clients')
                              .doc(docId)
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
                          final docId = normalizeTmPhone(widget.phone) ??
                              widget.phone.trim();
                          await FirebaseFirestore.instance
                              .collection('clients')
                              .doc(docId)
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

  // --- ЛОГИКА ВЫХОДА С ПОДТВЕРЖДЕНИЕМ ---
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
                'Выход',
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
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  // --- ЛОГИКА ПЕРЕВОДА БОНУСОВ ---
  void _showTransferDialog(int currentBalance) {
    final c = context.appColors;
    final phoneController = TextEditingController(text: '+993');
    final amountController = TextEditingController();
    bool isTransferring = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            title: Text(
              'Поделиться бонусами',
              style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Бонусы будут зачислены другу. Если у него нет приложения, они будут «в ожидании» до регистрации.',
                  style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  style: TextStyle(color: c.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Номер телефона (+993...)',
                    prefixIcon: Icon(Icons.phone_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  style: TextStyle(color: c.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Количество бонусов',
                    prefixIcon: Icon(Icons.stars_rounded, color: c.accentText),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
              ),
              isTransferring
                  ? SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: c.accent,
                      ),
                    )
                  : ElevatedButton(
                      onPressed: () async {
                        final recipientPhone =
                            normalizeTmPhone(phoneController.text.trim());
                        final amount =
                            int.tryParse(amountController.text.trim()) ?? 0;

                        if (recipientPhone == null || amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: const Text(
                                'Проверьте номер (+993 + 60–65, 70–72) и сумму'),
                            backgroundColor: c.danger,
                          ));
                          return;
                        }
                        if (amount > currentBalance) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: const Text('Недостаточно бонусов'),
                            backgroundColor: c.danger,
                          ));
                          return;
                        }
                        final myNormalized =
                            normalizeTmPhone(widget.phone) ?? widget.phone.trim();
                        if (recipientPhone == myNormalized) {
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: const Text(
                                'Нельзя отправить бонусы самому себе'),
                            backgroundColor: c.danger,
                          ));
                          return;
                        }

                        setStateDialog(() => isTransferring = true);
                        await _processTransaction(recipientPhone, amount, ctx);
                      },
                      child: const Text('Отправить'),
                    ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _processTransaction(String recipientPhone, int amount, BuildContext dialogContext) async {
    final db = FirebaseFirestore.instance;
    final senderPhone = normalizeTmPhone(widget.phone) ?? widget.phone.trim();
    final senderRef = db.collection('clients').doc(senderPhone);
    final recipientRef = db.collection('clients').doc(recipientPhone);
    final transactionRef = db.collection('bonus_transactions').doc();
    final senderHistoryRef = senderRef.collection('bonus_history').doc();

    try {
      String statusText = '';
      bool isPending = false;

      await db.runTransaction((transaction) async {
        final senderDoc = await transaction.get(senderRef);
        final recipientDoc = await transaction.get(recipientRef);

        final int currentBalance = getClientBonuses(senderDoc.data());
        if (currentBalance < amount) throw Exception('Недостаточно бонусов');

        transaction.update(senderRef, {'bonus_points': currentBalance - amount});
        transaction.set(senderHistoryRef, {
          'amount': -amount,
          'description': 'Перевод другу: $recipientPhone',
          'created_at': FieldValue.serverTimestamp(),
        });

        // Важно: проверяем не просто recipientDoc.exists, а что получатель РЕАЛЬНО
        // зарегистрирован и одобрен в приложении (не оффлайн-заглушка из CRM!)
        if (recipientDoc.exists && isRegisteredAppClient(recipientDoc.data())) {
          final int recipientBalance = getClientBonuses(recipientDoc.data());
          transaction.update(recipientRef, {'bonus_points': recipientBalance + amount});

          final recipientHistoryRef = recipientRef.collection('bonus_history').doc();
          transaction.set(recipientHistoryRef, {
            'amount': amount,
            'description': 'Подарок от $senderPhone',
            'created_at': FieldValue.serverTimestamp(),
          });

          transaction.set(transactionRef, {
            'sender_phone': senderPhone,
            'recipient_phone': recipientPhone,
            'amount': amount,
            'status': 'completed',
            'type': 'internal',
            'created_at': FieldValue.serverTimestamp(),
          });
          statusText = 'Бонусы успешно переведены!';
        } else {
          isPending = true;
          transaction.set(transactionRef, {
            'sender_phone': senderPhone,
            'recipient_phone': recipientPhone,
            'amount': amount,
            'status': 'pending',
            'type': 'referral',
            'created_at': FieldValue.serverTimestamp(),
          });
          statusText = 'Бонусы заморожены. Друг получит их после регистрации в приложении!';
        }
      });

      if (mounted) {
        Navigator.pop(dialogContext);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(statusText), backgroundColor: Colors.green),
        );

        if (isPending) {
          final cfg = await loadLoyaltySettings();
          final smsBody = formatInviteSmsText(
            cfg['invite_sms_template'] as String?,
            amount,
          );
          final smsUrl = buildSmsUri(recipientPhone, smsBody);
          if (await canLaunchUrl(smsUrl)) {
            await launchUrl(smsUrl);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        Navigator.pop(dialogContext);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _confirmCancelPendingTransfer(
      String txId, String recipientPhone, int amount) async {
    final c = context.appColors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Отменить перевод?',
          style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
        ),
        content: Text(
          'Вернуть $amount бонусов, отправленных на номер $recipientPhone, обратно на ваш баланс?',
          style: TextStyle(color: c.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Нет', style: TextStyle(color: c.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: c.warning,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Отменить и вернуть'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    try {
      final senderPhone = normalizeTmPhone(widget.phone) ?? widget.phone.trim();
      final returned = await cancelPendingBonusTransfer(
        transactionId: txId,
        senderPhone: senderPhone,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Перевод отменён! Возвращено $returned бонусов.'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // --- ОКНО ВВОДА ДАННЫХ ПРОФИЛЯ ---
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
                        final docId = normalizeTmPhone(widget.phone) ??
                            widget.phone.trim();
                        await FirebaseFirestore.instance
                            .collection('clients')
                            .doc(docId)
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

  // --- ВИДЖЕТ PUNCH-КАРТЫ (динамический цикл из settings/loyalty) ---
  Widget _buildPunchCard(int refills, int cycle, bool isDark) {
    final c = context.appColors;
    final int safeCycle = cycle >= 2 ? cycle : 5;
    final int progress = refills % safeCycle;
    final int completedCards = refills ~/ safeCycle;
    final bool isNextFree = progress == safeCycle - 1;

    return Card(
      elevation: 0,
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        side: BorderSide(
          color: isNextFree ? c.success : c.border,
          width: isNextFree ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.print_outlined,
                    color: isNextFree ? c.success : c.accentText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Заправка картриджей',
                    style: AppTheme.displayStyle(
                      fontSize: 15.5,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (isNextFree ? c.success : c.accent).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$progress / $safeCycle',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                      color: isNextFree ? c.success : c.accentText,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Каждая $safeCycle-я заправка — БЕСПЛАТНО!',
              style: TextStyle(fontSize: 12, color: c.textSecondary),
            ),
            if (isNextFree) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: c.success,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.card_giftcard, color: Colors.white, size: 20),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Следующая заправка — БЕСПЛАТНО!',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              children: List.generate(safeCycle, (index) {
                final bool isFilled = index < progress;
                final bool isLast = index == safeCycle - 1;
                final bool highlightGift = isLast && isNextFree;

                return Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: highlightGift
                        ? c.success
                        : (isFilled ? c.accent : c.surfaceSubtle),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: highlightGift
                          ? c.success
                          : (isLast ? c.accent : c.border),
                      width: isLast ? 1.8 : 1,
                    ),
                  ),
                  child: Center(
                    child: isLast
                        ? Icon(
                            Icons.card_giftcard,
                            color: highlightGift ? Colors.white : c.accentText,
                            size: 19,
                          )
                        : Icon(
                            Icons.check_rounded,
                            color: isFilled ? Colors.white : Colors.transparent,
                            size: 19,
                          ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 12),
            Text(
              'Всего заправок: $refills шт. • Закрыто карт: $completedCards',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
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

  Widget _buildMenuCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback onTap,
    Color? iconColor,
    int unreadCount = 0,
    bool showUnreadDot = false,
  }) {
    final c = context.appColors;
    final Color effectiveIconColor = iconColor ?? c.accentText;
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
          padding: const EdgeInsets.symmetric(vertical: 4.0),
          child: ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: effectiveIconColor.withOpacity(0.11),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: effectiveIconColor, size: 21),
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
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (unreadCount > 0)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    margin: const EdgeInsets.only(right: 6),
                    decoration: BoxDecoration(
                      color: c.danger,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$unreadCount',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  )
                else if (showUnreadDot)
                  Container(
                    width: 9,
                    height: 9,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: c.danger,
                      shape: BoxShape.circle,
                    ),
                  ),
                Icon(Icons.chevron_right_rounded, color: c.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = context.appColors;

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance.collection('clients').doc(widget.phone).snapshots(),
      builder: (context, snapshot) {
        String clientName = 'Клиент';
        String clientFullName = '';
        int points = 0;
        int cartridgeRefills = 0;
        String? gender;
        String? birthDate;
        List<ClientAddress> clientAddresses = const [];

        if (snapshot.hasData && snapshot.data!.exists) {
          final data = snapshot.data!.data() as Map<String, dynamic>;
          final rawName = (data['name'] ?? '').toString().trim();
          if (rawName.isNotEmpty) clientName = rawName;
          clientFullName = (data['full_name'] ?? '').toString().trim();
          points = getClientBonuses(data);
          cartridgeRefills = getClientRefills(data);
          gender = data['gender'] as String?;
          birthDate = data['birth_date'] as String?;
          clientAddresses = parseClientAddresses(data);
        }

        final String avatarLetter =
            clientName.isNotEmpty ? clientName.substring(0, 1).toUpperCase() : 'M';

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ШАПКА АККАУНТА: Имя/никнейм (свободно редактируемое) и телефон
              Material(
                color: c.surface,
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  onTap: () => _showEditNameDialog(clientName),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(color: c.border, width: 1),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            color: c.accent.withOpacity(0.12),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            avatarLetter,
                            style: AppTheme.displayStyle(
                              fontSize: 20,
                              color: c.accentText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                clientName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.displayStyle(
                                  fontSize: 16.5,
                                  color: c.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.phone,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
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
                ),
              ),
              const SizedBox(height: 14),

              // КАРТОЧКА БАЛАНСА БОНУСОВ (адаптивная для Light/Dark, без переполнения на 360px)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      c.surface,
                      Color.alphaBlend(
                        c.accent.withOpacity(isDark ? 0.11 : 0.06),
                        c.surface,
                      ),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(
                    color: c.accent.withOpacity(isDark ? 0.45 : 0.35),
                    width: 1.2,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const BrandMonogram(height: 16),
                            const SizedBox(width: 8),
                            Text(
                              'BONUS',
                              style: AppTheme.displayStyle(
                                fontSize: 12,
                                color: c.textSecondary,
                                letterSpacing: 1.6,
                              ),
                            ),
                          ],
                        ),
                        Icon(Icons.stars_rounded,
                            color: c.accentText, size: 22),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Ваш баланс бонусов:',
                      style: TextStyle(color: c.textSecondary, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$points бонусов',
                      style: AppTheme.displayStyle(
                        fontSize: 28,
                        color: c.textPrimary,
                      ),
                    ),
                    if (widget.maxDiscountPercent > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Оплата бонусами до ${widget.maxDiscountPercent}%',
                        style: TextStyle(
                          color: c.accentText,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Material(
                            color: c.accent,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusControl),
                            child: InkWell(
                              onTap: () => _showTransferDialog(points),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusControl),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 10),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.card_giftcard_rounded,
                                        color: Colors.white, size: 16),
                                    SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Перевести',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Material(
                            color: c.surfaceSubtle,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusControl),
                            child: InkWell(
                              onTap: () => Navigator.push(
                                context,
                                buildAppPageRoute(
                                  BonusHistoryScreen(phone: widget.phone),
                                ),
                              ),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusControl),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 10),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                      AppTheme.radiusControl),
                                  border: Border.all(color: c.border, width: 1),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        'История',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: c.textPrimary,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.chevron_right_rounded,
                                        color: c.textSecondary, size: 17),
                                  ],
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
              const SizedBox(height: 16),

              // БЛОК ОЖИДАЮЩИХ ПЕРЕВОДОВ (сразу под карточкой M-SERVICE BONUS; 1 where + фильтр в памяти)
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('bonus_transactions')
                    .where('sender_phone',
                        isEqualTo:
                            normalizeTmPhone(widget.phone) ?? widget.phone)
                    .snapshots(),
                builder: (context, pendingSnapshot) {
                  if (!pendingSnapshot.hasData) return const SizedBox.shrink();
                  final pendingDocs = pendingSnapshot.data!.docs
                      .where((doc) =>
                          ((doc.data() as Map<String, dynamic>)['status'] ?? '')
                              .toString() ==
                          'pending')
                      .toList();
                  if (pendingDocs.isEmpty) return const SizedBox.shrink();

                  pendingDocs.sort((a, b) {
                    final aTs = (a.data() as Map<String, dynamic>)['created_at']
                        as Timestamp?;
                    final bTs = (b.data() as Map<String, dynamic>)['created_at']
                        as Timestamp?;
                    if (aTs == null && bTs == null) return 0;
                    if (aTs == null) return 1;
                    if (bTs == null) return -1;
                    return bTs.compareTo(aTs);
                  });

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Бонусы в пути (ждут регистрации друга):',
                        style: TextStyle(
                          color: c.warning,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ...pendingDocs.map((doc) {
                        final data = doc.data() as Map<String, dynamic>;
                        final recPhone = (data['recipient_phone'] ?? '').toString();
                        final amount = ((data['amount'] ?? 0) as num).toInt();
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: c.warning.withOpacity(isDark ? 0.14 : 0.08),
                            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                            border: Border.all(
                              color: c.warning.withOpacity(0.45),
                              width: 1,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Row(
                                      children: [
                                        Icon(Icons.access_time_filled,
                                            color: c.warning, size: 18),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Для $recPhone',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13,
                                              color: c.textPrimary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '$amount бонусов',
                                    style: AppTheme.displayStyle(
                                      fontSize: 14,
                                      color: c.warning,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: c.danger,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _confirmCancelPendingTransfer(
                                      doc.id, recPhone, amount),
                                  icon: const Icon(Icons.undo_rounded, size: 16),
                                  label: const Text(
                                    'Отменить и вернуть',
                                    style: TextStyle(
                                        fontWeight: FontWeight.w600, fontSize: 12),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                      const SizedBox(height: 16),
                    ],
                  );
                },
              ),

              // БАННЕР НЕЗАКРЫТОГО ДОЛГА (если есть заказы с долгом > 0)
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('orders')
                    .where('phone', isEqualTo: widget.phone)
                    .snapshots(),
                builder: (context, debtSnap) {
                  if (!debtSnap.hasData) return const SizedBox.shrink();
                  double totalDebt = 0;
                  int debtCount = 0;
                  for (final d in debtSnap.data!.docs) {
                    final dMap = d.data() as Map<String, dynamic>;
                    if (dMap['status'] != 'completed') continue;
                    final val = getOrderDebt(dMap);
                    if (val > 0) {
                      totalDebt += val;
                      debtCount++;
                    }
                  }
                  if (totalDebt <= 0) return const SizedBox.shrink();

                  return GestureDetector(
                    onTap: () => Navigator.push(
                      context,
                      buildAppPageRoute(const MyOrdersScreen()),
                    ),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.danger.withOpacity(isDark ? 0.16 : 0.08),
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(
                            color: c.danger.withOpacity(0.55), width: 1.2),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded,
                              color: c.danger, size: 26),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'К оплате: ${formatOrderAmount(totalDebt)} TMT',
                                  style: AppTheme.displayStyle(
                                    fontSize: 15,
                                    color: c.danger,
                                  ),
                                ),
                                Text(
                                  'Заказов к оплате: $debtCount • Нажмите для деталей',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: c.danger),
                        ],
                      ),
                    ),
                  );
                },
              ),

              // КАРТА ЗАПРАВОК (динамический цикл из settings/loyalty)
              StreamBuilder<DocumentSnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('settings')
                    .doc('loyalty')
                    .snapshots(),
                builder: (context, loyaltySnap) {
                  int punchCycle = 5;
                  if (loyaltySnap.hasData && loyaltySnap.data!.exists) {
                    final lData =
                        loyaltySnap.data!.data() as Map<String, dynamic>?;
                    final raw = ((lData?['punch_cycle'] ?? 5) as num).toInt();
                    if (raw >= 2) punchCycle = raw;
                  }
                  return _buildPunchCard(cartridgeRefills, punchCycle, isDark);
                },
              ),
              const SizedBox(height: 16),

              // === РАЗДЕЛ: ЛИЧНОЕ ===
              _buildSectionTitle('ЛИЧНОЕ'),
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('orders')
                    .where('phone', isEqualTo: widget.phone)
                    .where('has_unread_update', isEqualTo: true)
                    .snapshots(),
                builder: (context, orderSnap) {
                  final int unreadOrders =
                      orderSnap.hasData ? orderSnap.data!.docs.length : 0;
                  return _buildMenuCard(
                    title: 'Мои заказы и гарантии',
                    subtitle: 'Статусы, чеки и электронная гарантия',
                    icon: Icons.receipt_long_outlined,
                    unreadCount: unreadOrders,
                    onTap: () => Navigator.push(
                      context,
                      buildAppPageRoute(const MyOrdersScreen()),
                    ),
                  );
                },
              ),
              const SizedBox(height: 8),
              _buildMenuCard(
                title: 'Бонусы и переводы',
                subtitle: 'История начислений и списаний',
                icon: Icons.stars_outlined,
                onTap: () => Navigator.push(
                  context,
                  buildAppPageRoute(BonusHistoryScreen(phone: widget.phone)),
                ),
              ),
              const SizedBox(height: 8),

              // МОИ АДРЕСА (единая строка + «Найти на карте» + добавление/редактирование/удаление)
              Card(
                elevation: 0,
                margin: EdgeInsets.zero,
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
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
                              bottom: idx == clientAddresses.length - 1 ? 0 : 8,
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
                                    _editClientAddress(clientAddresses, idx);
                                  } else if (action == 'delete') {
                                    _deleteClientAddress(clientAddresses, idx);
                                  }
                                },
                                itemBuilder: (_) => [
                                  const PopupMenuItem(
                                    value: 'edit',
                                    child: Row(
                                      children: [
                                        Icon(Icons.edit_outlined, size: 18),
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
                                          style: TextStyle(color: c.danger),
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
                            side: BorderSide(color: c.accent.withOpacity(0.55)),
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: () => _addClientAddress(clientAddresses),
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
              const SizedBox(height: 8),

              // Личные данные (пол, дата рождения и необязательное ФИО для актов — с замочком после сохранения)
              if (gender == null || birthDate == null) ...[
                _buildMenuCard(
                  title: 'Заполнить личные данные',
                  subtitle: 'Пол, дата рождения (подарки) и ФИО для актов',
                  icon: Icons.person_add_alt_1_outlined,
                  onTap: () =>
                      _showProfileForm(currentFullName: clientFullName),
                ),
                const SizedBox(height: 8),
                if (clientFullName.isEmpty)
                  _buildMenuCard(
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
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      side: BorderSide(color: c.border, width: 1),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16.0, vertical: 12.0),
                      child: Row(
                        children: [
                          Icon(Icons.badge_outlined,
                              color: c.accentText, size: 20),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'ФИО для актов: $clientFullName',
                              style:
                                  TextStyle(fontSize: 14, color: c.textPrimary),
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
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                    side: BorderSide(color: c.border, width: 1),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16.0, vertical: 12.0),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(Icons.person_outline,
                                color: c.accentText, size: 20),
                            const SizedBox(width: 12),
                            Text('Пол: $gender',
                                style: TextStyle(
                                    fontSize: 14, color: c.textPrimary)),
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
                            Text('Дата рождения: $birthDate',
                                style: TextStyle(
                                    fontSize: 14, color: c.textPrimary)),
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
                                  const EdgeInsets.symmetric(vertical: 2.0),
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

              const SizedBox(height: 20),

              // === РАЗДЕЛ: ПОМОЩЬ ===
              _buildSectionTitle('ПОМОЩЬ'),
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('chat_rooms')
                    .where('participants', arrayContains: widget.phone)
                    .snapshots(),
                builder: (context, chatSnap) {
                  int unreadChat = 0;
                  if (chatSnap.hasData) {
                    for (final doc in chatSnap.data!.docs) {
                      final d = doc.data() as Map<String, dynamic>;
                      final cnt = ((d['unread_count'] ?? 0) as num).toInt();
                      if (cnt > 0 && d['last_sender'] != widget.phone) {
                        unreadChat += cnt;
                      }
                    }
                  }
                  return _buildMenuCard(
                    title: 'Чат с поддержкой',
                    subtitle: 'Написать специалисту MService',
                    icon: Icons.chat_bubble_outline_rounded,
                    unreadCount: unreadChat,
                    onTap: () => Navigator.push(
                      context,
                      buildAppPageRoute(const SupportChatScreen()),
                    ),
                  );
                },
              ),

              const SizedBox(height: 20),

              // === РАЗДЕЛ: НАСТРОЙКИ ===
              _buildSectionTitle('НАСТРОЙКИ'),
              Card(
                elevation: 0,
                margin: EdgeInsets.zero,
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  side: BorderSide(color: c.border, width: 1),
                ),
                child: SwitchListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  ),
                  title: Text(
                    'Тёмная тема',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: c.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Оформление приложения',
                    style: TextStyle(color: c.textSecondary, fontSize: 12.5),
                  ),
                  secondary: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: c.accent.withOpacity(0.11),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      isDark
                          ? Icons.dark_mode_outlined
                          : Icons.light_mode_outlined,
                      color: c.accentText,
                    ),
                  ),
                  value: isDark,
                  onChanged: (val) async {
                    themeNotifier.value =
                        val ? ThemeMode.dark : ThemeMode.light;
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('is_dark_theme', val);
                  },
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.danger.withOpacity(0.45)),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppTheme.radiusControl),
                    ),
                  ),
                  onPressed: _logout,
                  icon: Icon(Icons.logout_rounded, color: c.danger, size: 20),
                  label: Text(
                    'Выйти',
                    style: TextStyle(
                      color: c.danger,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}

