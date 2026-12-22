import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'my_orders_screen.dart';
import 'bonus_history_screen.dart';
import 'support_chat_screen.dart';
import '../login_screen.dart';
import '../main.dart';
import '../theme/app_theme.dart';
import '../utils/debt_helper.dart';
import '../utils/loyalty_helper.dart';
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
  
  // --- ЛОГИКА ВЫХОДА С ПОДТВЕРЖДЕНИЕМ ---
  Future<void> _logout() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: const Row(
            children: [
              Icon(Icons.logout, color: Colors.redAccent),
              SizedBox(width: 8),
              Text('Выход', style: TextStyle(fontWeight: FontWeight.bold)),
            ],
          ),
          content: Text('Вы точно хотите выйти из своего аккаунта?', style: TextStyle(color: isDark ? Colors.white : Colors.black87)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Отмена', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Выйти', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (context) => const LoginScreen()),
      (route) => false,
    );
  }

  // --- ЛОГИКА ПЕРЕВОДА БОНУСОВ ---
  void _showTransferDialog(int currentBalance) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final phoneController = TextEditingController(text: '+993');
    final amountController = TextEditingController();
    bool isTransferring = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Поделиться бонусами', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: isDark ? Colors.white : Colors.black87)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Бонусы будут зачислены другу. Если у него нет приложения, они будут "в ожидании" до регистрации.', style: TextStyle(fontSize: 12, color: isDark ? Colors.white54 : Colors.blueGrey)),
                const SizedBox(height: 16),
                TextField(
                  controller: phoneController,
                  keyboardType: TextInputType.phone,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    labelText: 'Номер телефона (+993...)',
                    labelStyle: TextStyle(color: isDark ? Colors.white54 : Colors.grey[700]),
                    filled: true, fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    prefixIcon: Icon(Icons.phone, color: isDark ? Colors.white54 : Colors.grey[600]),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: amountController,
                  keyboardType: TextInputType.number,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    labelText: 'Количество бонусов',
                    labelStyle: TextStyle(color: isDark ? Colors.white54 : Colors.grey[700]),
                    filled: true, fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    prefixIcon: Icon(Icons.stars_rounded, color: context.appColors.accentText),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена', style: TextStyle(color: Colors.grey))),
              isTransferring
                  ? const CircularProgressIndicator()
                  : ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.blue[600]),
                      onPressed: () async {
                        final recipientPhone = normalizeTmPhone(phoneController.text.trim());
                        final amount = int.tryParse(amountController.text.trim()) ?? 0;

                        if (recipientPhone == null || amount <= 0) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Проверьте номер (+993 + 60–65, 70–72) и сумму'), backgroundColor: Colors.red));
                          return;
                        }
                        if (amount > currentBalance) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Недостаточно бонусов'), backgroundColor: Colors.red));
                          return;
                        }
                        final myNormalized = normalizeTmPhone(widget.phone) ?? widget.phone.trim();
                        if (recipientPhone == myNormalized) {
                          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Нельзя отправить бонусы самому себе'), backgroundColor: Colors.red));
                          return;
                        }

                        setStateDialog(() => isTransferring = true);
                        await _processTransaction(recipientPhone, amount, ctx);
                      },
                      child: const Text('Отправить', style: TextStyle(color: Colors.white)),
                    ),
            ],
          );
        }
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
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Отменить перевод?', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Text(
          'Вернуть $amount бонусов, отправленных на номер $recipientPhone, обратно на ваш баланс?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Нет', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.orange[700]),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Отменить и вернуть', style: TextStyle(color: Colors.white)),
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
  Future<void> _showProfileForm() async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    String? selectedGender;
    DateTime? selectedDate;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Личные данные', style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Укажите данные для получения подарков на День Рождения. Внимание: изменить их позже нельзя!', style: TextStyle(fontSize: 12, color: isDark ? Colors.white54 : Colors.blueGrey)),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  dropdownColor: Theme.of(context).cardColor,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    labelText: 'Ваш пол', 
                    labelStyle: TextStyle(color: isDark ? Colors.white54 : Colors.grey[700]),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: isDark ? Colors.grey[700]! : Colors.grey[400]!)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
                  ),
                  value: selectedGender,
                  items: const [
                    DropdownMenuItem(value: 'Мужской', child: Text('Мужской')),
                    DropdownMenuItem(value: 'Женский', child: Text('Женский')),
                  ],
                  onChanged: (val) => setStateDialog(() => selectedGender = val),
                ),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: DateTime(2000),
                      firstDate: DateTime(1930),
                      lastDate: DateTime.now(),
                    );
                    if (date != null) setStateDialog(() => selectedDate = date);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    decoration: BoxDecoration(
                      border: Border.all(color: isDark ? Colors.grey[700]! : Colors.grey.shade400),
                      borderRadius: BorderRadius.circular(12)
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(selectedDate == null ? 'Дата рождения' : '${selectedDate!.day.toString().padLeft(2,'0')}.${selectedDate!.month.toString().padLeft(2,'0')}.${selectedDate!.year}', style: TextStyle(fontSize: 16, color: selectedDate == null ? (isDark ? Colors.white54 : Colors.grey[600]) : (isDark ? Colors.white : Colors.black87))),
                        Icon(Icons.calendar_today, color: isDark ? Colors.white54 : Colors.blueGrey),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Позже', style: TextStyle(color: Colors.grey))),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.blue[600]),
                onPressed: (selectedGender != null && selectedDate != null) ? () async {
                  final formattedDate = '${selectedDate!.day.toString().padLeft(2,'0')}.${selectedDate!.month.toString().padLeft(2,'0')}.${selectedDate!.year}';
                  await FirebaseFirestore.instance.collection('clients').doc(widget.phone).set({
                    'gender': selectedGender,
                    'birth_date': formattedDate,
                  }, SetOptions(merge: true));
                  if (mounted) Navigator.pop(ctx);
                } : null,
                child: const Text('Сохранить', style: TextStyle(color: Colors.white)),
              )
            ],
          );
        }
      ),
    );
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
        int points = 0;
        int cartridgeRefills = 0;
        String? gender;
        String? birthDate;

        if (snapshot.hasData && snapshot.data!.exists) {
          final data = snapshot.data!.data() as Map<String, dynamic>;
          final rawName = (data['name'] ?? '').toString().trim();
          if (rawName.isNotEmpty) clientName = rawName;
          points = getClientBonuses(data);
          cartridgeRefills = getClientRefills(data);
          gender = data['gender'] as String?;
          birthDate = data['birth_date'] as String?;
        }

        final String avatarLetter =
            clientName.isNotEmpty ? clientName.substring(0, 1).toUpperCase() : 'M';

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 36),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ШАПКА АККАУНТА: Имя и телефон
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.surface,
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
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // КАРТОЧКА БАЛАНСА БОНУСОВ
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFF1E2229),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: isDark ? c.border : const Color(0xFF2F3542),
                    width: 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const BrandMonogram(
                              height: 16,
                              letterColor: Colors.white,
                              dividerColor: Color(0xFF3B82F6),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'BONUS',
                              style: AppTheme.displayStyle(
                                fontSize: 12,
                                color: Colors.white70,
                                letterSpacing: 1.6,
                              ),
                            ),
                          ],
                        ),
                        const Icon(Icons.stars_rounded,
                            color: Color(0xFF3B82F6), size: 24),
                      ],
                    ),
                    const SizedBox(height: 18),
                    const Text('Ваш баланс бонусов:',
                        style: TextStyle(color: Colors.white70, fontSize: 13)),
                    const SizedBox(height: 4),
                    Text(
                      '$points бонусов',
                      style: AppTheme.displayStyle(
                        fontSize: 30,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        if (widget.maxDiscountPercent > 0)
                          Text(
                            'Оплата бонусами до ${widget.maxDiscountPercent}%',
                            style: const TextStyle(
                                color: Colors.white60, fontSize: 11),
                          )
                        else
                          const SizedBox.shrink(),
                        Row(
                          children: [
                            GestureDetector(
                              onTap: () => _showTransferDialog(points),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 11, vertical: 8),
                                margin: const EdgeInsets.only(right: 8),
                                decoration: BoxDecoration(
                                  color: c.accent,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.card_giftcard,
                                        color: Colors.white, size: 14),
                                    SizedBox(width: 5),
                                    Text('Перевести',
                                        style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600)),
                                  ],
                                ),
                              ),
                            ),
                            GestureDetector(
                              onTap: () => Navigator.push(
                                context,
                                buildAppPageRoute(
                                    BonusHistoryScreen(phone: widget.phone)),
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.white12,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Row(
                                  children: [
                                    Text('История',
                                        style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600)),
                                    Icon(Icons.chevron_right,
                                        color: Colors.white, size: 16),
                                  ],
                                ),
                              ),
                            ),
                          ],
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
                      const Text(
                        'Бонусы в пути (ждут регистрации друга):',
                        style: TextStyle(
                          color: Colors.orange,
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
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
                            color: isDark
                                ? Colors.orange[900]?.withOpacity(0.2)
                                : Colors.orange[50],
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.orange[200]!),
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
                                        const Icon(Icons.access_time_filled,
                                            color: Colors.orange, size: 18),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Для $recPhone',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Text(
                                    '$amount бонусов',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.orange,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: Colors.red[700],
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: () => _confirmCancelPendingTransfer(
                                      doc.id, recPhone, amount),
                                  icon: const Icon(Icons.undo, size: 16),
                                  label: const Text(
                                    'Отменить и вернуть',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold, fontSize: 12),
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
                      MaterialPageRoute(builder: (_) => const MyOrdersScreen()),
                    ),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.red[900]?.withOpacity(0.4)
                            : Colors.red[50],
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.red, width: 1.5),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.money_off_csred,
                              color: Colors.red, size: 28),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Незакрытый долг: ${formatOrderAmount(totalDebt)} TMT',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    color: isDark
                                        ? Colors.red[200]
                                        : Colors.red[800],
                                  ),
                                ),
                                Text(
                                  'Заказов с долгом: $debtCount • Нажмите для деталей',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.red[700],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right, color: Colors.red),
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

              // Личные данные (пол / дата рождения)
              if (gender == null || birthDate == null)
                _buildMenuCard(
                  title: 'Заполнить личные данные',
                  subtitle: 'Укажите дату рождения для подарков',
                  icon: Icons.person_add_alt_1_outlined,
                  onTap: _showProfileForm,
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

