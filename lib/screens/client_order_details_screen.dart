import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/debt_helper.dart';
import '../utils/map_url_helper.dart';
import '../utils/store_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/drive_media_widgets.dart';
import '../widgets/responsive_layout.dart';
import 'support_chat_screen.dart';

class ClientOrderDetailsScreen extends StatefulWidget {
  final DocumentSnapshot order;
  final Map<String, dynamic> data;

  const ClientOrderDetailsScreen({
    super.key,
    required this.order,
    required this.data,
  });

  @override
  State<ClientOrderDetailsScreen> createState() =>
      _ClientOrderDetailsScreenState();
}

class _ClientOrderDetailsScreenState extends State<ClientOrderDetailsScreen> {
  late final Stream<DocumentSnapshot> _orderStream;
  int? _selectedOption;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _orderStream = widget.order.reference.snapshots();
  }

  String _formatReceiptTitle(Map<String, dynamic> data) {
    final docNum = (data['doc_number'] ?? '').toString().trim();
    if (docNum.isNotEmpty) return 'Чек № $docNum';
    final cleanId = widget.order.id.trim();
    if (cleanId.isEmpty) return 'Чек';
    final shortId = cleanId.length > 6
        ? cleanId.substring(0, 6).toUpperCase()
        : cleanId.toUpperCase();
    return 'Чек № $shortId';
  }

  String _formatDateTime(DateTime date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    final y = date.year.toString();
    final h = date.hour.toString().padLeft(2, '0');
    final min = date.minute.toString().padLeft(2, '0');
    return '$d.$m.$y в $h:$min';
  }

  String _formatDaysRu(int days) {
    final int absN = days.abs();
    final int mod100 = absN % 100;
    final int mod10 = absN % 10;
    if (mod100 >= 11 && mod100 <= 14) return '$days дней';
    if (mod10 == 1) return '$days день';
    if (mod10 >= 2 && mod10 <= 4) return '$days дня';
    return '$days дней';
  }

  DateTime? _parseTimestamp(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    if (raw is String && raw.trim().isNotEmpty) {
      return DateTime.tryParse(raw.trim());
    }
    return null;
  }

  Map<String, dynamic> _resolveStatusBadge(
    String status,
    AppColors c, {
    required bool isFromStore,
    required bool isJustDelayed,
  }) {
    if (status == 'completed' && isJustDelayed) {
      return {'text': 'Перенесён', 'color': c.warning};
    }
    if (isFromStore) {
      switch (status) {
        case 'new':
          return {'text': 'Ждёт подтверждения', 'color': c.warning};
        case 'in_progress':
        case 'В доставке':
        case 'Выполняется':
          return {'text': 'Выполняется', 'color': c.accentText};
        case 'completed':
          return {'text': 'Доставлен', 'color': c.success};
        case 'canceled':
          return {'text': 'Отменён', 'color': c.danger};
        default:
          return {'text': 'В обработке', 'color': c.textSecondary};
      }
    }
    switch (status) {
      case 'new':
        return {'text': 'Ожидает', 'color': c.textSecondary};
      case 'awaiting_approval':
        return {'text': 'Ждёт ответа', 'color': c.warning};
      case 'in_progress':
        return {'text': 'В работе', 'color': c.accentText};
      case 'completed':
        return {'text': 'Готово', 'color': c.success};
      case 'canceled':
        return {'text': 'Отменён', 'color': c.danger};
      default:
        return {'text': 'В обработке', 'color': c.textSecondary};
    }
  }

  Future<void> _confirmCancelNewOrder({bool isFromStore = false}) async {
    final c = context.appColors;
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          isFromStore ? 'Отменить заказ?' : 'Отменить заявку?',
          style: AppTheme.displayStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: c.textPrimary,
          ),
        ),
        content: Text(
          isFromStore
              ? 'Вы уверены, что хотите отменить этот заказ из магазина? Если вы использовали бонусы, они автоматически вернутся на ваш счёт.'
              : 'Вы уверены, что хотите отменить эту заявку? Отмена доступна только пока заказ находится в статусе «Новый».',
          style: TextStyle(color: c.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Нет', style: TextStyle(color: c.textSecondary)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: c.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Да, отменить'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      final db = FirebaseFirestore.instance;
      await db.runTransaction((tx) async {
        final orderSnap = await tx.get(widget.order.reference);
        if (!orderSnap.exists || orderSnap.data() == null) return;
        final cur = orderSnap.data() as Map<String, dynamic>;
        final String curStatus = (cur['status'] ?? '').toString().trim();
        if (curStatus != 'new') {
          throw Exception(
            'Заказ уже принят в работу и не может быть отменён.',
          );
        }
        final int bonusesUsed =
            ((cur['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
        final bool alreadyHandled = cur['bonuses_refunded'] == true ||
            cur['bonuses_transferred'] == true;
        final String phone = (cur['phone'] ?? '').toString().trim();

        DocumentReference? clientRef;
        int currentClientBonuses = 0;
        if (bonusesUsed > 0 && !alreadyHandled && phone.isNotEmpty) {
          clientRef = db.collection('clients').doc(phone);
          final cSnap = await tx.get(clientRef);
          final cData = cSnap.data() as Map<String, dynamic>?;
          currentClientBonuses =
              ((cData?['bonus_points'] ?? 0) as num?)?.toInt() ?? 0;
        }

        final Map<String, dynamic> cancelUpdates = {
          'status': 'canceled',
          'canceled_by': 'client',
          'has_unread_update': true,
          'has_debt': false,
        };

        if (clientRef != null && bonusesUsed > 0 && !alreadyHandled) {
          cancelUpdates['bonuses_refunded'] = true;
          tx.set(
            clientRef,
            {'bonus_points': currentClientBonuses + bonusesUsed},
            SetOptions(merge: true),
          );
          final histRef = clientRef.collection('bonus_history').doc();
          tx.set(histRef, {
            'type': 'refund',
            'amount': bonusesUsed,
            'description': 'Возврат бонусов за отменённый заказ',
            'created_at': FieldValue.serverTimestamp(),
          });
        }

        tx.update(widget.order.reference, cancelUpdates);
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заявка отменена')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Ошибка отмены: ${e.toString().replaceFirst('Exception: ', '')}',
            ),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Аккуратная зелёная плашка фиксированной гарантии (без обратного отсчёта).
  /// Возвращает `SizedBox.shrink()`, если гарантия стартовая (`days <= 0`).
  Widget _buildFixedWarrantyPill({
    required int days,
    required DateTime? startDate,
    String? itemTitle,
  }) {
    if (days <= 0 || startDate == null) return const SizedBox.shrink();
    final c = context.appColors;
    final DateTime baseDay = normalizeCalendarDay(startDate);
    final DateTime expiryDay = baseDay.add(Duration(days: days));
    final String rangeText =
        'Гарантия ${_formatDaysRu(days)}: с ${formatWarrantyDate(baseDay)} по ${formatWarrantyDate(expiryDay)}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.success.withOpacity(0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.success.withOpacity(0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.verified_user_rounded,
              color: c.success,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (itemTitle != null && itemTitle.isNotEmpty) ...[
                  Text(
                    itemTitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  rangeText,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.success,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Блок гарантии внутри чека: полностью скрыт для стартовых гарантий (`days == 0`).
  Widget _buildFixedWarrantySection(Map<String, dynamic> data) {
    final String status = (data['status'] ?? '').toString();
    final bool isJustDelayed = data['is_just_delayed'] == true;
    if (status != 'completed' || isJustDelayed) {
      return const SizedBox.shrink();
    }

    final DateTime? startDate = resolveWarrantyStartDate(data);
    if (startDate == null) return const SizedBox.shrink();

    final bool isFromStore = data['is_from_store'] == true;
    if (isFromStore) {
      final rawItems = data['store_items'];
      final List<Map<String, dynamic>> warrantyItems = [];
      if (rawItems is List) {
        for (final raw in rawItems) {
          if (raw is Map) {
            final item = Map<String, dynamic>.from(raw);
            final days = parseWarrantyDays(item['warranty_days']);
            if (days > 0) {
              warrantyItems.add(item);
            }
          }
        }
      }
      if (warrantyItems.isNotEmpty) {
        return Padding(
          padding: const EdgeInsets.only(top: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: warrantyItems.asMap().entries.map((entry) {
              final item = entry.value;
              final name = (item['name'] ?? 'Товар').toString().trim();
              final qty = ((item['quantity'] ?? 1) as num).toInt();
              final days = parseWarrantyDays(item['warranty_days']);
              final String? title = warrantyItems.length > 1
                  ? (qty > 1 ? '$name × $qty' : name)
                  : null;
              return Padding(
                padding: EdgeInsets.only(
                  bottom: entry.key < warrantyItems.length - 1 ? 8 : 0,
                ),
                child: _buildFixedWarrantyPill(
                  days: days,
                  startDate: startDate,
                  itemTitle: title,
                ),
              );
            }).toList(),
          ),
        );
      }
    }

    final int days = parseWarrantyDays(data['warranty_days']);
    if (days <= 0) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: _buildFixedWarrantyPill(days: days, startDate: startDate),
    );
  }

  Widget _buildPaymentBreakdown(Map<String, dynamic> data, AppColors c) {
    final String status = (data['status'] ?? '').toString();
    final bool isJustDelayed = data['is_just_delayed'] == true;
    final bool isFromStore = data['is_from_store'] == true;
    if (isJustDelayed) return const SizedBox.shrink();

    final int rawBonuses = ((data['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
    final bool bonusesInvalidated =
        data['bonuses_refunded'] == true || data['bonuses_transferred'] == true;
    final int bonusesUsed = bonusesInvalidated ? 0 : math.max(0, rawBonuses);

    final double totalSum = parseOrderAmount(
      data['total_price'] ??
          data['subtotal'] ??
          data['price_num'] ??
          data['price'],
    );
    final double cashDue = data['cash_due'] != null
        ? parseOrderAmount(data['cash_due'])
        : math.max(0.0, ((totalSum - bonusesUsed) * 100).round() / 100.0);
    final double debtVal = status == 'completed' ? getOrderDebt(data) : 0.0;
    final double paidCash = parseOrderAmount(
      data['paid_cash'] ?? data['paid_amount_num'] ?? data['paid_amount'],
    );

    final bool showPayment = isFromStore
        ? (totalSum > 0 || bonusesUsed > 0)
        : (status == 'completed' || totalSum > 0 || bonusesUsed > 0);
    if (!showPayment) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 22, thickness: 1, color: c.border),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Общая сумма:',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
                color: c.textSecondary,
              ),
            ),
            Text(
              '${formatOrderAmount(totalSum)} TMT',
              style: AppTheme.displayStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: c.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'К оплате деньгами:',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: c.textPrimary,
              ),
            ),
            Text(
              '${formatOrderAmount(cashDue)} TMT',
              style: AppTheme.displayStyle(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: c.success,
              ),
            ),
          ],
        ),
        if (bonusesUsed > 0) ...[
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Бонусами:',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 13.5,
                  color: c.warning,
                ),
              ),
              Text(
                '$bonusesUsed TMT',
                style: AppTheme.displayStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                  color: c.warning,
                ),
              ),
            ],
          ),
        ],
        if (debtVal > 0) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Оплачено:', style: TextStyle(color: c.textSecondary)),
              Text(
                '${formatOrderAmount(paidCash)} TMT',
                style: AppTheme.displayStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Остаток долга:',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: c.danger,
                ),
              ),
              Text(
                '${formatOrderAmount(debtVal)} TMT',
                style: AppTheme.displayStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: c.danger,
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Единый главный верхний блок «Чек № ...» (отдельный порядок полей для Услуг и для Магазина).
  Widget _buildTopReceiptCard(Map<String, dynamic> data, AppColors c) {
    final bool isFromStore = data['is_from_store'] == true;
    final String status = (data['status'] ?? 'unknown').toString();
    final bool isJustDelayed = data['is_just_delayed'] == true;
    final String receiptTitle = _formatReceiptTitle(data);

    final DateTime? deliveryDate = resolveWarrantyStartDate(data);
    final DateTime? createdDate = _parseTimestamp(data['created_at']);
    final statusBadge = _resolveStatusBadge(
      status,
      c,
      isFromStore: isFromStore,
      isJustDelayed: isJustDelayed,
    );
    final String statusLabel = statusBadge['text'] as String;
    final Color statusColor = statusBadge['color'] as Color;

    final List<Map<String, dynamic>> storeItems = [];
    final rawItems = data['store_items'];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is Map) {
          storeItems.add(Map<String, dynamic>.from(item));
        }
      }
    }

    final String problemText = (data['problem'] ?? '').toString().trim();
    final String jobDetails =
        (data['job_details'] ?? data['admin_comment'] ?? '').toString().trim();
    final String deferredTask =
        (data['deferred_next_task'] ?? '').toString().trim();
    final String delayReason = (data['delay_reason'] ?? '').toString().trim();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(color: c.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Заголовок чека: «Чек № [номер заказа]»
          Row(
            children: [
              Icon(
                isFromStore
                    ? Icons.receipt_long_rounded
                    : Icons.receipt_long_outlined,
                color: isFromStore ? c.warning : c.accentText,
                size: 22,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  receiptTitle,
                  style: AppTheme.displayStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          Divider(height: 22, thickness: 1, color: c.border),

          if (!isFromStore) ...[
            // --- ЗАКАЗ УСЛУГИ ---
            // 1. Заявленная проблема
            Text(
              'Заявленная проблема',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              problemText.isNotEmpty
                  ? problemText
                  : (data['device_type'] ?? 'Заявка на услугу').toString(),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: c.textPrimary,
              ),
            ),

            // 2. Выполненные работы (если уже указаны)
            if (jobDetails.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                'Выполненные работы',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                jobDetails,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                  color: c.textPrimary,
                ),
              ),
            ],

            // 3. Дата выдачи (для закрытых) или Дата заявки (для активных)
            if (deliveryDate != null && status == 'completed') ...[
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Дата выдачи:',
                    style: TextStyle(
                      fontSize: 13,
                      color: c.textSecondary,
                    ),
                  ),
                  Text(
                    _formatDateTime(deliveryDate),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ] else if (createdDate != null) ...[
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Дата заявки:',
                    style: TextStyle(
                      fontSize: 13,
                      color: c.textSecondary,
                    ),
                  ),
                  Text(
                    _formatDateTime(createdDate),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ],

            if (deferredTask.isNotEmpty || delayReason.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: c.warning.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.warning.withOpacity(0.45)),
                ),
                child: Text(
                  '+ Перенос: ${deferredTask.isNotEmpty ? deferredTask : delayReason}',
                  style: TextStyle(
                    color: c.warning,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
              ),
            ],

            // 4. Блок оплаты (когда сумма определена / заказ завершён)
            _buildPaymentBreakdown(data, c),

            // 5. Гарантия (ТОЛЬКО если не стартовая и дней > 0)
            _buildFixedWarrantySection(data),
          ] else ...[
            // --- ЗАКАЗ МАГАЗИНА ---
            // 1. Состав заказа (позиции товаров и количество)
            Text(
              'Состав заказа${storeItems.isNotEmpty ? ' (${storeItems.length})' : ''}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            if (storeItems.isNotEmpty)
              ...storeItems.map((item) {
                final name = (item['name'] ?? 'Товар').toString();
                final qty = ((item['quantity'] ?? 1) as num).toInt();
                final unitPrice = parseStorePrice(item['price']);
                final lineSum = unitPrice * qty;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '$name × $qty',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${formatStorePrice(lineSum)} TMT',
                        style: AppTheme.displayStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ],
                  ),
                );
              })
            else if (problemText.isNotEmpty)
              Text(
                problemText,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                ),
              ),

            // 2. Дата выдачи (или дата заказа, пока не доставлен)
            if (deliveryDate != null && status == 'completed') ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Дата выдачи:',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                  Text(
                    _formatDateTime(deliveryDate),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ] else if (createdDate != null) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Дата заказа:',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                  Text(
                    _formatDateTime(createdDate),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
            ],

            // 3. Статус
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Статус:',
                  style: TextStyle(fontSize: 13, color: c.textSecondary),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      color: statusColor,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ],
            ),

            // 4. Общая сумма + К оплате деньгами + Бонусами
            _buildPaymentBreakdown(data, c),

            // 5. Гарантия (скрыта, если стартовая; зелёная фиксированная плашка, если > 0 дней)
            _buildFixedWarrantySection(data),
          ],
        ],
      ),
    );
  }

  Widget _buildHistoryBlock(Map<String, dynamic> data) {
    final c = context.appColors;
    final history = data['history'] as List<dynamic>?;
    if (history == null || history.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'История предложений:',
          style: AppTheme.displayStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: c.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        ...history.asMap().entries.map((entry) {
          final int round = entry.key + 1;
          final List<dynamic> oldOptions = entry.value['options'] ?? [];
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: c.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Раунд $round (Устарело / Отклонено)',
                  style: TextStyle(
                    color: c.danger,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                ...oldOptions.map(
                  (opt) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${opt['description']} — ${opt['price']} TMT',
                      style: TextStyle(
                        color: c.textSecondary,
                        decoration: TextDecoration.lineThrough,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: 16),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Детали заказа'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<DocumentSnapshot>(
            stream: _orderStream,
            builder: (context, snapshot) {
              final Map<String, dynamic> data = (snapshot.hasData &&
                      snapshot.data!.exists &&
                      snapshot.data!.data() != null)
                  ? snapshot.data!.data() as Map<String, dynamic>
                  : widget.data;

              final String status = (data['status'] ?? 'unknown').toString();
              final bool isInProgressStatus = status == 'in_progress' ||
                  status == 'В доставке' ||
                  status == 'Выполняется';
              final bool isActiveOrder = status == 'new' ||
                  status == 'awaiting_approval' ||
                  isInProgressStatus;
              final bool isFromStore = data['is_from_store'] == true;
              final bool isJustDelayed = data['is_just_delayed'] == true;
              final bool useBonusesRequested =
                  data['use_bonuses_requested'] == true;
              final double debtAmount =
                  status == 'completed' ? getOrderDebt(data) : 0.0;
              final bool isNoAddress = data['no_address'] == true;
              final String address =
                  isNoAddress ? '' : (data['address'] ?? '').toString().trim();
              String addressMapUrl = isNoAddress
                  ? ''
                  : (data['address_map_url'] ?? '').toString().trim();
              if (!isNoAddress && addressMapUrl.isEmpty) {
                final rawLat = data['lat'];
                final rawLng = data['lng'];
                final double? lat = rawLat is num
                    ? rawLat.toDouble()
                    : double.tryParse((rawLat ?? '').toString());
                final double? lng = rawLng is num
                    ? rawLng.toDouble()
                    : double.tryParse((rawLng ?? '').toString());
                if (lat != null && lng != null) {
                  addressMapUrl = buildGoogleMapsPointUrl(lat, lng);
                }
              }
              final String driveFileId =
                  (data['drive_file_id'] ?? '').toString().trim();
              final String mediaStatus = (data['media_status'] ?? '').toString();
              final options = data.containsKey('options')
                  ? data['options'] as List<dynamic>?
                  : null;
              final bool hasExtraDetails = address.isNotEmpty ||
                  addressMapUrl.isNotEmpty ||
                  driveFileId.isNotEmpty ||
                  mediaStatus == 'uploading' ||
                  mediaStatus == 'error';

              if (_isLoading) {
                return Center(
                  child: CircularProgressIndicator(color: c.accent),
                );
              }

              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. ГЛАВНЫЙ ВЕРХНИЙ БЛОК: «Чек № [номер заказа]»
                    _buildTopReceiptCard(data, c),

                    // Подсказка о запрошенном списании бонусов для активной услуги
                    if (!isFromStore && isActiveOrder && useBonusesRequested) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: c.warning.withOpacity(0.10),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(
                            color: c.warning.withOpacity(0.4),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.stars_rounded,
                              color: c.warning,
                              size: 19,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Вы отметили списание бонусов — мастер рассчитает скидку при закрытии заказа.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Дополнительные детали (адрес / точка на карте / фото поломки)
                    if (hasExtraDetails) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(color: c.border, width: 1),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (address.isNotEmpty ||
                                addressMapUrl.isNotEmpty) ...[
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 1),
                                    child: Icon(
                                      Icons.location_on_outlined,
                                      size: 18,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      address.isNotEmpty
                                          ? (isFromStore
                                              ? 'Доставка: $address'
                                              : address)
                                          : 'Точка на карте',
                                      softWrap: true,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (addressMapUrl.isNotEmpty) ...[
                                const SizedBox(height: 8),
                                Padding(
                                  padding: const EdgeInsets.only(left: 24),
                                  child: FindOnMapButton(mapUrl: addressMapUrl),
                                ),
                              ],
                            ],
                            if (driveFileId.isNotEmpty) ...[
                              if (address.isNotEmpty ||
                                  addressMapUrl.isNotEmpty)
                                const SizedBox(height: 12),
                              DriveImageWidget(
                                fileId: driveFileId,
                                width: double.infinity,
                                height: 180,
                                fit: BoxFit.cover,
                                thumbnail: true,
                              ),
                            ] else if (mediaStatus == 'uploading' ||
                                mediaStatus == 'error') ...[
                              if (address.isNotEmpty ||
                                  addressMapUrl.isNotEmpty)
                                const SizedBox(height: 12),
                              MediaUploadStatusBox(
                                status: mediaStatus,
                                fileName: data['file_name']?.toString(),
                                errorText: data['media_error']?.toString(),
                                isDark: isDark,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    // Баннер неоплаченного долга
                    if (debtAmount > 0) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.danger.withOpacity(0.10),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(
                            color: c.danger.withOpacity(0.55),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.warning_amber_rounded,
                              color: c.danger,
                              size: 26,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'К оплате по этому заказу: ${formatOrderAmount(debtAmount)} TMT',
                                style: AppTheme.displayStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: c.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 18),

                    // 2. СТАТУС "НОВЫЙ" — ОТМЕНА ДОСТУПНА ТОЛЬКО ЗДЕСЬ
                    if (status == 'new') ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.accent.withOpacity(0.10),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(color: c.accent.withOpacity(0.35)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.access_time_filled, color: c.accentText),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isFromStore
                                    ? 'Заказ принят и ожидает подтверждения менеджером.'
                                    : 'Заявка принята и ожидает обработки мастером.',
                                style: TextStyle(
                                  color: c.accentText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.danger,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: c.danger),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusControl,
                            ),
                          ),
                        ),
                        onPressed: () =>
                            _confirmCancelNewOrder(isFromStore: isFromStore),
                        icon: const Icon(Icons.cancel_outlined),
                        label: Text(
                          isFromStore ? 'ОТМЕНИТЬ ЗАКАЗ' : 'ОТМЕНИТЬ ЗАЯВКУ',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // 3. ИСТОРИЯ ПРЕДЛОЖЕНИЙ (ТОРГ)
                    _buildHistoryBlock(data),

                    // 4. СОГЛАСОВАНИЕ ЦЕНЫ (ТОРГ)
                    if (status == 'awaiting_approval' && options != null) ...[
                      Text(
                        'Варианты ремонта от мастера:',
                        style: AppTheme.displayStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ...options.asMap().entries.map((entry) {
                        final int idx = entry.key;
                        final opt = entry.value as Map<String, dynamic>;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: c.surface,
                            border: Border.all(
                              color:
                                  _selectedOption == idx ? c.warning : c.border,
                              width: _selectedOption == idx ? 1.8 : 1,
                            ),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                          ),
                          child: RadioListTile<int>(
                            title: Text(
                              opt['description'] ?? '',
                              style: TextStyle(
                                fontSize: 15,
                                color: c.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              '${opt['price']} TMT',
                              style: AppTheme.displayStyle(
                                fontWeight: FontWeight.w800,
                                color: c.warning,
                                fontSize: 16,
                              ),
                            ),
                            value: idx,
                            groupValue: _selectedOption,
                            activeColor: c.warning,
                            onChanged: (int? value) =>
                                setState(() => _selectedOption = value),
                          ),
                        );
                      }),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.success,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 15),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.radiusControl,
                                  ),
                                ),
                              ),
                              onPressed: () async {
                                if (_selectedOption == null ||
                                    _selectedOption! >= options.length) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Выберите вариант!'),
                                    ),
                                  );
                                  return;
                                }
                                setState(() => _isLoading = true);
                                final selectedOpt = options[_selectedOption!];

                                await widget.order.reference.update({
                                  'status': 'in_progress',
                                  'price': selectedOpt['price'],
                                  'admin_comment': selectedOpt['description'],
                                  'selected_option_index': _selectedOption,
                                  'has_unread_update': true,
                                });

                                if (mounted) {
                                  setState(() => _isLoading = false);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: const Text('Ремонт согласован!'),
                                      backgroundColor: c.success,
                                    ),
                                  );
                                }
                              },
                              child: const Text(
                                'СОГЛАСИТЬСЯ',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.danger,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 15),
                                side: BorderSide(color: c.danger),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppTheme.radiusControl,
                                  ),
                                ),
                              ),
                              onPressed: () async {
                                setState(() => _isLoading = true);
                                int refundedAmount = 0;
                                try {
                                  final db = FirebaseFirestore.instance;
                                  await db.runTransaction((tx) async {
                                    final orderSnap =
                                        await tx.get(widget.order.reference);
                                    if (!orderSnap.exists ||
                                        orderSnap.data() == null) {
                                      return;
                                    }
                                    final cur = orderSnap.data()
                                        as Map<String, dynamic>;
                                    final String curStatus =
                                        (cur['status'] ?? '').toString().trim();
                                    if (curStatus != 'awaiting_approval') {
                                      throw Exception(
                                        'Статус заказа уже изменился.',
                                      );
                                    }

                                    final int bonusesUsed =
                                        ((cur['bonuses_used'] ?? 0) as num?)
                                                ?.toInt() ??
                                            0;
                                    final bool alreadyHandled =
                                        cur['bonuses_refunded'] == true ||
                                            cur['bonuses_transferred'] == true;
                                    final String phone =
                                        (cur['phone'] ?? '').toString().trim();

                                    DocumentReference? clientRef;
                                    int currentClientBonuses = 0;
                                    if (bonusesUsed > 0 &&
                                        !alreadyHandled &&
                                        phone.isNotEmpty) {
                                      clientRef =
                                          db.collection('clients').doc(phone);
                                      final cSnap = await tx.get(clientRef);
                                      final cData = cSnap.data()
                                          as Map<String, dynamic>?;
                                      currentClientBonuses =
                                          ((cData?['bonus_points'] ?? 0)
                                                      as num?)
                                                  ?.toInt() ??
                                              0;
                                    }

                                    final Map<String, dynamic> cancelUpdates = {
                                      'status': 'canceled',
                                      'canceled_by': 'client',
                                      'has_unread_update': true,
                                      'has_debt': false,
                                    };

                                    if (clientRef != null &&
                                        bonusesUsed > 0 &&
                                        !alreadyHandled) {
                                      cancelUpdates['bonuses_refunded'] = true;
                                      refundedAmount = bonusesUsed;
                                      tx.set(
                                        clientRef,
                                        {
                                          'bonus_points': currentClientBonuses +
                                              bonusesUsed,
                                        },
                                        SetOptions(merge: true),
                                      );
                                      final histRef = clientRef
                                          .collection('bonus_history')
                                          .doc();
                                      tx.set(histRef, {
                                        'type': 'refund',
                                        'amount': bonusesUsed,
                                        'description':
                                            'Возврат бонусов за отменённый заказ',
                                        'created_at':
                                            FieldValue.serverTimestamp(),
                                      });
                                    }

                                    tx.update(
                                      widget.order.reference,
                                      cancelUpdates,
                                    );
                                  });

                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          refundedAmount > 0
                                              ? 'Заказ отменён. Возвращено $refundedAmount TMT бонусами.'
                                              : 'Заказ отменён',
                                        ),
                                      ),
                                    );
                                  }
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Ошибка отмены: ${e.toString().replaceFirst('Exception: ', '')}',
                                        ),
                                        backgroundColor: c.danger,
                                      ),
                                    );
                                  }
                                } finally {
                                  if (mounted) {
                                    setState(() => _isLoading = false);
                                  }
                                }
                              },
                              child: const Text(
                                'ОТКАЗАТЬСЯ',
                                style: TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                    ],

                    // 5. СТАТУС «В РАБОТЕ» / «ВЫПОЛНЯЕТСЯ»
                    if (isInProgressStatus) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.accent.withOpacity(0.10),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(color: c.accent.withOpacity(0.35)),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              isFromStore
                                  ? Icons.inventory_2_outlined
                                  : Icons.handyman_rounded,
                              color: c.accentText,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isFromStore
                                    ? 'Заказ принят и выполняется.'
                                    : 'Мастер уже приступил к ремонту вашего устройства.',
                                style: TextStyle(
                                  color: c.accentText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 6. ПЕРЕНОС
                    if (status == 'completed' && isJustDelayed) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.warning.withOpacity(0.12),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(
                            color: c.warning.withOpacity(0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.redo_rounded, color: c.warning),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isFromStore
                                    ? 'Доставка заказа перенесена — оформлен новый заказ.'
                                    : 'Заказ перенесён — создана новая заявка на дальнейшие работы.',
                                style: TextStyle(
                                  color: c.warning,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 7. ОТМЕНЁН
                    if (status == 'canceled') ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.danger.withOpacity(0.10),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          border: Border.all(color: c.danger.withOpacity(0.4)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.cancel_outlined, color: c.danger),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isFromStore
                                    ? 'Заказ отменён.'
                                    : 'Заказ отменён. Вы можете создать новую заявку.',
                                style: TextStyle(
                                  color: c.danger,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // 8. БЫСТРЫЙ ЧАТ ДЛЯ АКТИВНОГО ЗАКАЗА
                    if (isActiveOrder)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.accentText,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          side: BorderSide(color: c.accent.withOpacity(0.55)),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppTheme.radiusControl,
                            ),
                          ),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            buildAppPageRoute(const SupportChatScreen()),
                          );
                        },
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 18,
                        ),
                        label: const Text(
                          'Написать в чат поддержки',
                          style: TextStyle(fontWeight: FontWeight.w600),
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
