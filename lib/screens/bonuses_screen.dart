import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../utils/loyalty_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/responsive_layout.dart';

/// Выделенный экран «Бонусы» (Этап 5.18):
/// 1) Карточка MS Bonus (живой баланс + максимальный процент списания + кнопка перевода).
/// 2) Пунш-карта «5-я заправка картриджа бесплатно» — ПОЛНОСТЬЮ скрыта,
///    если клиент ни разу не делал заправку (счётчик == 0 и нет истории заправок).
/// 3) Ожидающие переводы («Бонусы в пути») с отменой и возвратом + встроенная история операций.
class BonusesScreen extends StatefulWidget {
  final String phone;
  final int maxDiscountPercent;

  const BonusesScreen({
    super.key,
    required this.phone,
    this.maxDiscountPercent = 100,
  });

  @override
  State<BonusesScreen> createState() => _BonusesScreenState();
}

class _BonusesScreenState extends State<BonusesScreen> {
  late final String _normalizedPhone;
  late final Stream<DocumentSnapshot> _clientStream;
  late final Stream<DocumentSnapshot> _loyaltyStream;
  late final Stream<QuerySnapshot> _pendingTransfersStream;
  late final Stream<QuerySnapshot> _historyStream;

  @override
  void initState() {
    super.initState();
    _normalizedPhone = normalizeTmPhone(widget.phone) ?? widget.phone.trim();
    final db = FirebaseFirestore.instance;

    _clientStream = db.collection('clients').doc(_normalizedPhone).snapshots();
    _loyaltyStream = db.collection('settings').doc('loyalty').snapshots();
    // Однопольный запрос без составного индекса: фильтрация status == 'pending' в памяти Dart
    _pendingTransfersStream = db
        .collection('bonus_transactions')
        .where('sender_phone', isEqualTo: _normalizedPhone)
        .snapshots();
    // Однопольная сортировка по подколлекции (0 новых составных индексов)
    _historyStream = db
        .collection('clients')
        .doc(_normalizedPhone)
        .collection('bonus_history')
        .orderBy('created_at', descending: true)
        .snapshots();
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
              'Перевести бонусы другу',
              style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
            ),
            content: SingleChildScrollView(
              child: Column(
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
                      labelText: 'Сумма перевода (TMT)',
                      prefixIcon: Icon(Icons.stars_rounded, color: c.accentText),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isTransferring ? null : () => Navigator.pop(ctx),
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
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'Проверьте номер (+993 + 60–65, 70–72) и сумму',
                              ),
                              backgroundColor: c.danger,
                            ),
                          );
                          return;
                        }
                        if (amount > currentBalance) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text('Недостаточно бонусов'),
                              backgroundColor: c.danger,
                            ),
                          );
                          return;
                        }
                        if (recipientPhone == _normalizedPhone) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: const Text(
                                'Нельзя отправить бонусы самому себе',
                              ),
                              backgroundColor: c.danger,
                            ),
                          );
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
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 300), () {
        phoneController.dispose();
        amountController.dispose();
      });
    });
  }

  Future<void> _processTransaction(
    String recipientPhone,
    int amount,
    BuildContext dialogContext,
  ) async {
    final db = FirebaseFirestore.instance;
    final senderRef = db.collection('clients').doc(_normalizedPhone);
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
        if (currentBalance < amount) {
          throw Exception('Недостаточно бонусов');
        }

        transaction.update(senderRef, {'bonus_points': currentBalance - amount});
        transaction.set(senderHistoryRef, {
          'amount': -amount,
          'description': 'Перевод другу: $recipientPhone',
          'created_at': FieldValue.serverTimestamp(),
        });

        if (recipientDoc.exists && isRegisteredAppClient(recipientDoc.data())) {
          final int recipientBalance = getClientBonuses(recipientDoc.data());
          transaction.update(
            recipientRef,
            {'bonus_points': recipientBalance + amount},
          );

          final recipientHistoryRef =
              recipientRef.collection('bonus_history').doc();
          transaction.set(recipientHistoryRef, {
            'amount': amount,
            'description': 'Подарок от $_normalizedPhone',
            'created_at': FieldValue.serverTimestamp(),
          });

          transaction.set(transactionRef, {
            'sender_phone': _normalizedPhone,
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
            'sender_phone': _normalizedPhone,
            'recipient_phone': recipientPhone,
            'amount': amount,
            'status': 'pending',
            'type': 'referral',
            'created_at': FieldValue.serverTimestamp(),
          });
          statusText =
              'Бонусы заморожены. Друг получит их после регистрации в приложении!';
        }
      });

      if (mounted) {
        final c = context.appColors;
        Navigator.pop(dialogContext);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(statusText), backgroundColor: c.success),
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
        final c = context.appColors;
        Navigator.pop(dialogContext);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: c.danger,
          ),
        );
      }
    }
  }

  Future<void> _confirmCancelPendingTransfer(
    String txId,
    String recipientPhone,
    int amount,
  ) async {
    final c = context.appColors;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          'Отменить перевод?',
          style: AppTheme.displayStyle(fontSize: 18, color: c.textPrimary),
        ),
        content: Text(
          'Вернуть $amount TMT, отправленных на номер $recipientPhone, обратно на ваш баланс?',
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
      final returned = await cancelPendingBonusTransfer(
        transactionId: txId,
        senderPhone: _normalizedPhone,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Перевод отменён! Возвращено $returned TMT.'),
            backgroundColor: c.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Exception: ', '')),
            backgroundColor: c.danger,
          ),
        );
      }
    }
  }

  Widget _buildPunchCard(int refills, int cycle) {
    final c = context.appColors;
    final int safeCycle = cycle >= 2 ? cycle : 5;
    final int progress = refills % safeCycle;
    final int completedCards = refills ~/ safeCycle;
    final bool isNextFree = progress == safeCycle - 1;

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        side: BorderSide(
          color: isNextFree ? c.success : c.border,
          width: isNextFree ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.print_outlined,
                  color: isNextFree ? c.success : c.accentText,
                ),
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

  bool _hasAnyRefillHistory(
    Map<String, dynamic>? clientData,
    List<QueryDocumentSnapshot> historyDocs,
  ) {
    if (clientData != null) {
      final totalRaw = clientData['total_refills'];
      if (totalRaw is num && totalRaw.toInt() > 0) return true;
      final histRaw = clientData['refills_history'];
      if (histRaw is List && histRaw.isNotEmpty) return true;
    }
    for (final doc in historyDocs) {
      final data = doc.data() as Map<String, dynamic>? ?? const {};
      final type = (data['type'] ?? '').toString().toLowerCase();
      final desc = (data['description'] ?? '').toString().toLowerCase();
      if (type == 'refill' || desc.contains('заправк')) {
        return true;
      }
    }
    return false;
  }

  String _formatDate(Timestamp? ts) {
    if (ts == null) return '';
    final date = ts.toDate();
    return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year} '
        '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final isDark = context.isDarkMode;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Бонусы'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<DocumentSnapshot>(
            stream: _clientStream,
            builder: (context, clientSnap) {
              Map<String, dynamic>? clientData;
              if (clientSnap.hasData && clientSnap.data!.exists) {
                clientData = clientSnap.data!.data() as Map<String, dynamic>?;
              }

              final int points = getClientBonuses(clientData);
              final int cartridgeRefills = getClientRefills(clientData);

              return StreamBuilder<DocumentSnapshot>(
                stream: _loyaltyStream,
                builder: (context, loyaltySnap) {
                  int punchCycle = 5;
                  int maxDiscount = widget.maxDiscountPercent;
                  if (loyaltySnap.hasData && loyaltySnap.data!.exists) {
                    final lData =
                        loyaltySnap.data!.data() as Map<String, dynamic>?;
                    final rawCycle = ((lData?['punch_cycle'] ?? 5) as num).toInt();
                    if (rawCycle >= 2) punchCycle = rawCycle;
                    final rawMax = lData?['max_discount_percent'];
                    if (rawMax is num) {
                      maxDiscount = rawMax.toInt().clamp(0, 100);
                    }
                  }

                  return StreamBuilder<QuerySnapshot>(
                    stream: _historyStream,
                    builder: (context, historySnap) {
                      final historyDocs = historySnap.data?.docs ??
                          const <QueryDocumentSnapshot>[];
                      // Важное правило: при 0 заправках и отсутствии истории заправок
                      // пунш-карта полностью скрыта!
                      final bool showPunchCard = cartridgeRefills > 0 ||
                          _hasAnyRefillHistory(clientData, historyDocs);

                      return ListView(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                        children: [
                          // 1. КАРТОЧКА MS BONUS
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  c.surface,
                                  Color.alphaBlend(
                                    c.accent.withOpacity(isDark ? 0.12 : 0.06),
                                    c.surface,
                                  ),
                                ],
                              ),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              border: Border.all(
                                color: c.accent.withOpacity(isDark ? 0.45 : 0.35),
                                width: 1.2,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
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
                                    Icon(
                                      Icons.stars_rounded,
                                      color: c.accentText,
                                      size: 22,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'Ваши бонусы:',
                                  style: TextStyle(
                                    color: c.textSecondary,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$points TMT',
                                  style: AppTheme.displayStyle(
                                    fontSize: 30,
                                    color: c.textPrimary,
                                  ),
                                ),
                                if (maxDiscount > 0) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Вы можете оплатить бонусами до $maxDiscount% от цены заказа',
                                    style: TextStyle(
                                      color: c.accentText,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 16),
                                AppButton(
                                  label: 'Перевести бонусы другу',
                                  icon: Icons.card_giftcard_rounded,
                                  minHeight: 46,
                                  onPressed: () => _showTransferDialog(points),
                                ),
                              ],
                            ),
                          ),

                          // 2. ПУНШ-КАРТА ЗАПРАВОК (строго после >= 1 заправки)
                          if (showPunchCard) ...[
                            const SizedBox(height: 16),
                            _buildPunchCard(cartridgeRefills, punchCycle),
                          ],

                          // 3. ОЖИДАЮЩИЕ ПЕРЕВОДЫ («Бонусы в пути»)
                          StreamBuilder<QuerySnapshot>(
                            stream: _pendingTransfersStream,
                            builder: (context, pendingSnapshot) {
                              if (!pendingSnapshot.hasData) {
                                return const SizedBox.shrink();
                              }
                              final pendingDocs = pendingSnapshot.data!.docs
                                  .where((doc) =>
                                      ((doc.data() as Map<String, dynamic>)[
                                                  'status'] ??
                                              '')
                                          .toString() ==
                                      'pending')
                                  .toList();
                              if (pendingDocs.isEmpty) {
                                return const SizedBox.shrink();
                              }

                              pendingDocs.sort((a, b) {
                                final aTs = (a.data()
                                        as Map<String, dynamic>)['created_at']
                                    as Timestamp?;
                                final bTs = (b.data()
                                        as Map<String, dynamic>)['created_at']
                                    as Timestamp?;
                                if (aTs == null && bTs == null) return 0;
                                if (aTs == null) return 1;
                                if (bTs == null) return -1;
                                return bTs.compareTo(aTs);
                              });

                              return Padding(
                                padding: const EdgeInsets.only(top: 18),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'БОНУСЫ В ПУТИ',
                                      style: TextStyle(
                                        color: c.warning,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    ...pendingDocs.map((doc) {
                                      final data =
                                          doc.data() as Map<String, dynamic>;
                                      final recPhone =
                                          (data['recipient_phone'] ?? '')
                                              .toString();
                                      final amount =
                                          ((data['amount'] ?? 0) as num).toInt();
                                      return Container(
                                        margin: const EdgeInsets.only(bottom: 8),
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: c.warning.withOpacity(
                                              isDark ? 0.14 : 0.08),
                                          borderRadius: BorderRadius.circular(
                                              AppTheme.radiusCard),
                                          border: Border.all(
                                            color: c.warning.withOpacity(0.45),
                                            width: 1,
                                          ),
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Row(
                                                    children: [
                                                      Icon(
                                                        Icons.access_time_filled,
                                                        color: c.warning,
                                                        size: 18,
                                                      ),
                                                      const SizedBox(width: 8),
                                                      Expanded(
                                                        child: Text(
                                                          'Для $recPhone',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            fontSize: 13,
                                                            color:
                                                                c.textPrimary,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Text(
                                                  '$amount TMT',
                                                  style: AppTheme.displayStyle(
                                                    fontSize: 14,
                                                    color: c.warning,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 6),
                                            Text(
                                              'Ожидают регистрации друга в приложении',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: c.textSecondary,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            Align(
                                              alignment: Alignment.centerRight,
                                              child: TextButton.icon(
                                                style: TextButton.styleFrom(
                                                  foregroundColor: c.danger,
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 10,
                                                    vertical: 4,
                                                  ),
                                                  minimumSize: Size.zero,
                                                  tapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                ),
                                                onPressed: () =>
                                                    _confirmCancelPendingTransfer(
                                                  doc.id,
                                                  recPhone,
                                                  amount,
                                                ),
                                                icon: const Icon(
                                                  Icons.undo_rounded,
                                                  size: 16,
                                                ),
                                                label: const Text(
                                                  'Отменить и вернуть',
                                                  style: TextStyle(
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              );
                            },
                          ),

                          // 4. ИСТОРИЯ БОНУСОВ И ПЕРЕВОДОВ
                          const SizedBox(height: 20),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10, left: 2),
                            child: Text(
                              'ИСТОРИЯ ОПЕРАЦИЙ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: c.textSecondary,
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                          if (historySnap.connectionState ==
                                  ConnectionState.waiting &&
                              !historySnap.hasData)
                            const Column(
                              children: [
                                AppShimmerBox(height: 66, borderRadius: 12),
                                SizedBox(height: 10),
                                AppShimmerBox(height: 66, borderRadius: 12),
                              ],
                            )
                          else if (historyDocs.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 28,
                              ),
                              decoration: BoxDecoration(
                                color: c.surface,
                                borderRadius:
                                    BorderRadius.circular(AppTheme.radiusCard),
                                border: Border.all(color: c.border, width: 1),
                              ),
                              child: Column(
                                children: [
                                  Icon(
                                    Icons.history_rounded,
                                    size: 44,
                                    color: c.textSecondary.withOpacity(0.55),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'Операций с бонусами пока нет',
                                    textAlign: TextAlign.center,
                                    style: AppTheme.displayStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          else
                            ...historyDocs.map((doc) {
                              final data =
                                  doc.data() as Map<String, dynamic>? ??
                                      const {};
                              final int amount =
                                  ((data['amount'] ?? 0) as num).toInt();
                              final String description =
                                  (data['description'] ?? 'Операция')
                                      .toString();
                              final String timeStr =
                                  _formatDate(data['created_at'] as Timestamp?);
                              final bool isPositive = amount > 0;
                              final Color opColor =
                                  isPositive ? c.success : c.warning;

                              return Container(
                                margin: const EdgeInsets.only(bottom: 10),
                                decoration: BoxDecoration(
                                  color: c.surface,
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.radiusCard,
                                  ),
                                  border: Border.all(color: c.border, width: 1),
                                ),
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 4,
                                  ),
                                  leading: CircleAvatar(
                                    backgroundColor: opColor.withOpacity(0.14),
                                    child: Icon(
                                      isPositive
                                          ? Icons.add_circle_outline_rounded
                                          : Icons.remove_circle_outline_rounded,
                                      color: opColor,
                                    ),
                                  ),
                                  title: Text(
                                    description,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                  subtitle: timeStr.isNotEmpty
                                      ? Padding(
                                          padding:
                                              const EdgeInsets.only(top: 3),
                                          child: Text(
                                            timeStr,
                                            style: TextStyle(
                                              color: c.textSecondary,
                                              fontSize: 12,
                                            ),
                                          ),
                                        )
                                      : null,
                                  trailing: Text(
                                    isPositive
                                        ? '+$amount TMT'
                                        : '$amount TMT',
                                    style: AppTheme.displayStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 15,
                                      color: opColor,
                                    ),
                                  ),
                                ),
                              );
                            }),
                        ],
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
