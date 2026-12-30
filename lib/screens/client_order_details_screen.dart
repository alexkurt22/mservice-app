import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/debt_helper.dart';
import '../utils/map_url_helper.dart';
import '../utils/store_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/drive_media_widgets.dart';

class ClientOrderDetailsScreen extends StatefulWidget {
  final DocumentSnapshot order;
  final Map<String, dynamic> data;

  const ClientOrderDetailsScreen(
      {super.key, required this.order, required this.data});

  @override
  State<ClientOrderDetailsScreen> createState() =>
      _ClientOrderDetailsScreenState();
}

class _ClientOrderDetailsScreenState extends State<ClientOrderDetailsScreen> {
  int? _selectedOption;
  bool _isLoading = false;

  String _formatOrderNumberLabel(Map<String, dynamic> data) {
    final docNum = (data['doc_number'] ?? '').toString().trim();
    if (docNum.isNotEmpty) return docNum;
    final cleanId = widget.order.id.trim();
    if (cleanId.isEmpty) return '#—';
    final shortId = cleanId.length > 6
        ? cleanId.substring(0, 6).toUpperCase()
        : cleanId.toUpperCase();
    return '#$shortId';
  }

  String _formatDate(DateTime date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    final y = date.year.toString();
    final h = date.hour.toString().padLeft(2, '0');
    final min = date.minute.toString().padLeft(2, '0');
    return '$d.$m.$y в $h:$min';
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
              'Заказ уже принят в работу и не может быть отменён.');
        }
        final int bonusesUsed = ((cur['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
        final bool alreadyHandled = cur['bonuses_refunded'] == true ||
            cur['bonuses_transferred'] == true;
        final String phone = (cur['phone'] ?? '').toString().trim();

        DocumentReference? clientRef;
        int currentClientBonuses = 0;
        if (bonusesUsed > 0 && !alreadyHandled && phone.isNotEmpty) {
          clientRef = db.collection('clients').doc(phone);
          final cSnap = await tx.get(clientRef);
          final cData = cSnap.data() as Map<String, dynamic>?;
          currentClientBonuses = ((cData?['bonus_points'] ?? 0) as num?)?.toInt() ?? 0;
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

  Widget _buildClientStoreItemsBlock(Map<String, dynamic> data, bool isDark) {
    final bool isFromStore = data['is_from_store'] == true;
    final rawItems = data['store_items'];
    final List<Map<String, dynamic>> items = [];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is Map) {
          items.add(Map<String, dynamic>.from(item));
        }
      }
    }
    if (!isFromStore && items.isEmpty) return const SizedBox.shrink();

    final String deliveryLabel = 'Доставка';
    final double totalSum = parseStorePrice(
        data['total_price'] ?? data['subtotal'] ?? data['price']);
    final int bonusesUsed =
        ((data['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
    final bool hasCashDue = data['cash_due'] != null;
    final double cashDue = hasCashDue
        ? parseStorePrice(data['cash_due'])
        : (totalSum - bonusesUsed > 0 ? totalSum - bonusesUsed : 0);

    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.surfaceSubtle,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.shopping_bag_outlined,
                    size: 18, color: c.accentText),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Состав заказа (${items.length})',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                      color: c.textPrimary,
                    ),
                  ),
                ),
                if (deliveryLabel.isNotEmpty)
                  Text(
                    deliveryLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: c.accentText,
                    ),
                  ),
              ],
            ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...items.map((item) {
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
                            fontSize: 13,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${formatStorePrice(lineSum)} TMT',
                        style: AppTheme.displayStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (totalSum > 0 || bonusesUsed > 0) ...[
              Divider(height: 16, color: c.border),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Общая сумма:',
                      style: TextStyle(fontSize: 12, color: c.textSecondary)),
                  Text(
                    '${formatStorePrice(totalSum)} TMT',
                    style: AppTheme.displayStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                ],
              ),
              if (bonusesUsed > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Оплачено бонусами:',
                          style: TextStyle(fontSize: 12, color: c.warning)),
                      Text(
                        '−$bonusesUsed',
                        style: AppTheme.displayStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: c.warning,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'К оплате деньгами:',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary,
                    ),
                  ),
                  Text(
                    cashDue < 0.009
                        ? '0 TMT (бонусами)'
                        : '${formatStorePrice(cashDue)} TMT',
                    style: AppTheme.displayStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: c.success,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHistoryBlock(Map<String, dynamic> data, bool isDark) {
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
          int round = entry.key + 1;
          List<dynamic> oldOptions = entry.value['options'] ?? [];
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
                ...oldOptions
                    .map((opt) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '${opt['description']} — ${opt['price']} TMT',
                            style: TextStyle(
                              color: c.textSecondary,
                              decoration: TextDecoration.lineThrough,
                              fontSize: 13,
                            ),
                          ),
                        ))
                    .toList(),
              ],
            ),
          );
        }).toList(),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildSingleWarrantyTile(
    WarrantyInfo info, {
    String? title,
    bool compact = false,
  }) {
    final c = context.appColors;
    final Color statusColor = info.isActive
        ? c.success
        : (info.isExpired ? c.danger : c.textSecondary);
    final IconData statusIcon = info.isActive
        ? Icons.verified_user_rounded
        : (info.isExpired
            ? Icons.gpp_bad_outlined
            : Icons.verified_user_outlined);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 10 : 12),
      decoration: BoxDecoration(
        color: info.isStarter
            ? c.surfaceSubtle
            : statusColor.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: info.isStarter ? c.border : statusColor.withOpacity(0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(statusIcon, color: statusColor, size: compact ? 20 : 24),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title ??
                          (info.isStarter
                              ? 'Электронная гарантия'
                              : 'Гарантия • ${info.days} дн.'),
                      style: TextStyle(
                        fontSize: compact ? 13 : 14,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      info.clientLabel,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: compact ? 12 : 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!info.isStarter) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: info.progress,
                minHeight: 6,
                backgroundColor: c.border,
                valueColor: AlwaysStoppedAnimation<Color>(statusColor),
              ),
            ),
            if (info.startDate != null && info.expiryDate != null) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Выдана: ${formatWarrantyDate(info.startDate!)}',
                    style: TextStyle(fontSize: 11, color: c.textSecondary),
                  ),
                  Text(
                    'До: ${formatWarrantyDate(info.expiryDate!)}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildWarrantySection(Map<String, dynamic> data) {
    final c = context.appColors;
    final bool isFromStore = data['is_from_store'] == true;
    final DateTime? startDate = resolveWarrantyStartDate(data);

    if (isFromStore) {
      final rawItems = data['store_items'];
      final List<Map<String, dynamic>> items = [];
      if (rawItems is List) {
        for (final raw in rawItems) {
          if (raw is Map) {
            items.add(Map<String, dynamic>.from(raw));
          }
        }
      }
      if (items.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_outlined,
                    size: 16, color: c.accentText),
                const SizedBox(width: 6),
                Text(
                  'Электронная гарантия по товарам',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...items.asMap().entries.map((entry) {
              final item = entry.value;
              final name = (item['name'] ?? 'Товар').toString();
              final qty = ((item['quantity'] ?? 1) as num).toInt();
              final days = parseWarrantyDays(item['warranty_days']);
              final info = computeWarrantyInfo(
                days: days,
                startDate: startDate,
              );
              return Padding(
                padding: EdgeInsets.only(
                  bottom: entry.key < items.length - 1 ? 8 : 0,
                ),
                child: _buildSingleWarrantyTile(
                  info,
                  title: qty > 1 ? '$name × $qty' : name,
                  compact: true,
                ),
              );
            }),
          ],
        );
      }
    }

    final WarrantyInfo info = computeOrderWarranty(data);
    return _buildSingleWarrantyTile(info);
  }

  // --- УМНЫЙ ЭЛЕКТРОННЫЙ ЧЕК И ГАРАНТИЯ ---
  Widget _buildReceiptCard(Map<String, dynamic> data, bool isDark) {
    final c = context.appColors;
    final DateTime? startDate = resolveWarrantyStartDate(data);
    final String dateStr =
        startDate != null ? _formatDate(startDate) : 'Дата не указана';
    final String docNumber = (data['doc_number'] ?? '').toString().trim();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        border: Border.all(color: c.border, width: 1),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ЭЛЕКТРОННЫЙ ЧЕК',
                      style: AppTheme.displayStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                        color: c.textSecondary,
                        letterSpacing: 1.1,
                      ),
                    ),
                    if (docNumber.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        '№ $docNumber',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: c.accentText,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.receipt_long, color: c.textSecondary),
            ],
          ),
          Divider(height: 24, thickness: 1, color: c.border),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Дата выдачи:', style: TextStyle(color: c.textSecondary)),
              Text(
                dateStr,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                data['is_from_store'] == true ? 'Тип заказа:' : 'Категория:',
                style: TextStyle(color: c.textSecondary),
              ),
              Text(
                data['is_from_store'] == true
                    ? 'Заказ из магазина'
                    : '${data['device_type'] ?? 'Категория'}',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                data['is_from_store'] == true
                    ? 'Статус:'
                    : 'Выполненные работы:',
                style: TextStyle(color: c.textSecondary),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  data['is_from_store'] == true
                      ? 'Заказ доставлен и выдан'
                      : '${data['job_details'] ?? data['admin_comment'] ?? 'Ремонт'}',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: c.textPrimary,
                  ),
                  textAlign: TextAlign.right,
                ),
              ),
            ],
          ),
          if ((data['deferred_next_task'] ?? '').toString().trim().isNotEmpty ||
              (data['delay_reason'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: c.warning.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: c.warning.withOpacity(0.45)),
              ),
              child: Text(
                '+ Перенос: ${(data['deferred_next_task'] ?? '').toString().trim().isNotEmpty ? data['deferred_next_task'].toString().trim() : data['delay_reason'].toString().trim()}',
                style: TextStyle(
                  color: c.warning,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ],
          Divider(height: 24, thickness: 1, color: c.border),
          Builder(
            builder: (_) {
              final int bonusesUsed =
                  ((data['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
              final double totalSum = parseOrderAmount(
                  data['total_price'] ?? data['subtotal'] ?? data['price_num'] ?? data['price']);
              final double cashDue = data['cash_due'] != null
                  ? parseOrderAmount(data['cash_due'])
                  : (bonusesUsed > 0
                      ? (totalSum - bonusesUsed > 0 ? totalSum - bonusesUsed : 0)
                      : totalSum);
              final double paidCash = parseOrderAmount(
                  data['paid_cash'] ?? data['paid_amount_num'] ?? data['paid_amount']);
              final double debtVal = getOrderDebt(data);

              return Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'ОБЩАЯ СУММА:',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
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
                  if (bonusesUsed > 0) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Оплачено бонусами:',
                          style: TextStyle(
                            color: c.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          '−$bonusesUsed',
                          style: AppTheme.displayStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                            color: c.warning,
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        debtVal > 0
                            ? 'К ОПЛАТЕ ДЕНЬГАМИ:'
                            : 'ОПЛАЧЕНО ДЕНЬГАМИ:',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: c.textPrimary,
                        ),
                      ),
                      Text(
                        '${formatOrderAmount(debtVal > 0 ? cashDue : (data['paid_cash'] != null || data['paid_amount_num'] != null ? paidCash : cashDue))} TMT',
                        style: AppTheme.displayStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 20,
                          color: c.success,
                        ),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
          if (getOrderDebt(data) > 0) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Оплачено:', style: TextStyle(color: c.textSecondary)),
                Text(
                  '${formatOrderAmount(parseOrderAmount(data['paid_cash'] ?? data['paid_amount_num'] ?? data['paid_amount']))} TMT',
                  style: AppTheme.displayStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                    color: c.textPrimary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'К ОПЛАТЕ:',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: c.danger,
                  ),
                ),
                Text(
                  '${formatOrderAmount(getOrderDebt(data))} TMT',
                  style: AppTheme.displayStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                    color: c.danger,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 20),
          _buildWarrantySection(data),
        ],
      ),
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
      body: StreamBuilder<DocumentSnapshot>(
        stream: widget.order.reference.snapshots(),
        builder: (context, snapshot) {
          final Map<String, dynamic> data =
              (snapshot.hasData && snapshot.data!.exists && snapshot.data!.data() != null)
                  ? snapshot.data!.data() as Map<String, dynamic>
                  : widget.data;

          final status = data['status'] ?? 'unknown';
          final bool isInProgressStatus = status == 'in_progress' ||
              status == 'В доставке' ||
              status == 'Выполняется';
          final bool isFromStore = data['is_from_store'] == true;
          final bool isJustDelayed = data['is_just_delayed'] == true;
          final double debtAmount = getOrderDebt(data);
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

          if (_isLoading) {
            return Center(child: CircularProgressIndicator(color: c.accent));
          }

          return SingleChildScrollView(
            padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(context).padding.bottom + 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. БАЗОВАЯ ИНФОРМАЦИЯ
                Card(
                  elevation: 0,
                  color: c.surface,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      side: BorderSide(color: c.border, width: 1)),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Builder(
                          builder: (_) {
                            final bool hasDocNum = (data['doc_number'] ?? '')
                                .toString()
                                .trim()
                                .isNotEmpty;
                            final String numLabel =
                                _formatOrderNumberLabel(data);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: hasDocNum
                                      ? c.accent.withOpacity(0.12)
                                      : c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(7),
                                  border: Border.all(
                                    color: hasDocNum
                                        ? c.accent.withOpacity(0.4)
                                        : c.border,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.confirmation_number_outlined,
                                      size: 14,
                                      color: hasDocNum
                                          ? c.accentText
                                          : c.textSecondary,
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'Заказ $numLabel',
                                      style: AppTheme.displayStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: hasDocNum
                                            ? c.accentText
                                            : c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                        Row(
                          children: [
                            Icon(
                              isFromStore
                                  ? Icons.local_mall_outlined
                                  : Icons.devices_outlined,
                              color: isFromStore ? c.warning : c.accentText,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                isFromStore
                                    ? 'Заказ из магазина'
                                    : '${data['device_type'] ?? 'Устройство'}',
                                style: AppTheme.displayStyle(
                                  fontSize: 18,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (!isFromStore) ...[
                          Text(
                            'Заявленная проблема:',
                            style: TextStyle(
                              fontSize: 12,
                              color: c.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${data['problem'] ?? ''}',
                            style: TextStyle(
                              fontSize: 15,
                              color: c.textPrimary,
                            ),
                          ),
                        ],
                        _buildClientStoreItemsBlock(data, isDark),
                        if (address.isNotEmpty || addressMapUrl.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(top: 1),
                                    child: Icon(Icons.location_on_outlined,
                                        size: 17, color: c.textSecondary),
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
                                        fontSize: 13,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (addressMapUrl.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Padding(
                                  padding: const EdgeInsets.only(left: 23),
                                  child: FindOnMapButton(mapUrl: addressMapUrl),
                                ),
                              ],
                            ],
                          ),
                        ],
                        if (driveFileId.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          DriveImageWidget(
                            fileId: driveFileId,
                            width: double.infinity,
                            height: 180,
                            fit: BoxFit.cover,
                            thumbnail: true,
                          ),
                        ] else if (mediaStatus == 'uploading' ||
                            mediaStatus == 'error') ...[
                          const SizedBox(height: 14),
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
                ),
                if (debtAmount > 0) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: c.danger.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(
                        color: c.danger.withOpacity(0.55),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            color: c.danger, size: 26),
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
                const SizedBox(height: 24),

                // 1.5 СТАТУС "НОВЫЙ" — ЕДИНСТВЕННЫЙ СТАТУС, ГДЕ КЛИЕНТ МОЖЕТ САМ ОТМЕНИТЬ ЗАЯВКУ
                if (status == 'new') ...[
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.accent.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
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
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.danger,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: BorderSide(color: c.danger),
                      shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusControl)),
                    ),
                    onPressed: () =>
                        _confirmCancelNewOrder(isFromStore: isFromStore),
                    icon: const Icon(Icons.cancel_outlined),
                    label: Text(
                        isFromStore ? 'ОТМЕНИТЬ ЗАКАЗ' : 'ОТМЕНИТЬ ЗАЯВКУ',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 24),
                ],

                // 2. ИСТОРИЯ И ТОРГИ
                _buildHistoryBlock(data, isDark),

                // 3. БЛОК ОЖИДАНИЯ ОТВЕТА (ТОРГ)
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
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: c.success,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  AppTheme.radiusControl),
                            ),
                          ),
                          onPressed: () async {
                            if (_selectedOption == null ||
                                _selectedOption! >= options.length) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Выберите вариант!')));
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
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            side: BorderSide(color: c.danger),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  AppTheme.radiusControl),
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
                                final cur =
                                    orderSnap.data() as Map<String, dynamic>;
                                final String curStatus =
                                    (cur['status'] ?? '').toString().trim();
                                if (curStatus != 'awaiting_approval') {
                                  throw Exception(
                                      'Статус заказа уже изменился.');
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
                                  final cData =
                                      cSnap.data() as Map<String, dynamic>?;
                                  currentClientBonuses =
                                      ((cData?['bonus_points'] ?? 0) as num?)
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
                                      'bonus_points':
                                          currentClientBonuses + bonusesUsed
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
                                    'created_at': FieldValue.serverTimestamp(),
                                  });
                                }

                                tx.update(
                                    widget.order.reference, cancelUpdates);
                              });

                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      refundedAmount > 0
                                          ? 'Заказ отменён. Возвращено $refundedAmount бонусов.'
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
                              if (mounted) setState(() => _isLoading = false);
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
                ],

                // 4. БЛОК В РАБОТЕ И ЗАВЕРШЕНО
                if (isInProgressStatus || status == 'completed') ...[
                  if (isInProgressStatus)
                    Container(
                      padding: const EdgeInsets.all(16),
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
                  if (status == 'completed' && isJustDelayed)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: c.warning.withOpacity(0.12),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(color: c.warning.withOpacity(0.45)),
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
                    )
                  else if (status == 'completed')
                    _buildReceiptCard(data, isDark),
                ],

                // 5. БЛОК ОТМЕНЕНО
                if (status == 'canceled')
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.danger.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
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
              ],
            ),
          );
        },
      ),
    );
  }
}
