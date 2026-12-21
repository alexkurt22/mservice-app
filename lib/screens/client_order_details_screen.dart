import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/app_theme.dart';
import '../utils/debt_helper.dart';
import '../utils/store_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/drive_media_widgets.dart';

class ClientOrderDetailsScreen extends StatefulWidget {
  final QueryDocumentSnapshot order;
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

  String _formatDate(DateTime date) {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    final y = date.year.toString();
    final h = date.hour.toString().padLeft(2, '0');
    final min = date.minute.toString().padLeft(2, '0');
    return '$d.$m.$y в $h:$min';
  }

  Future<void> _confirmCancelNewOrder({bool isFromStore = false}) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          isFromStore ? 'Отменить заказ?' : 'Отменить заявку?',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        content: Text(
          isFromStore
              ? 'Вы уверены, что хотите отменить этот заказ из магазина? Если вы использовали бонусы, они автоматически вернутся на ваш счёт.'
              : 'Вы уверены, что хотите отменить эту заявку? Отмена доступна только пока заказ находится в статусе «Новый».',
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Нет', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red[700]),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Да, отменить',
                style: TextStyle(color: Colors.white)),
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
          SnackBar(content: Text('Ошибка отмены: $e'), backgroundColor: Colors.red),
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
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${formatStorePrice(lineSum)} TMT',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (totalSum > 0 || bonusesUsed > 0) ...[
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Общая сумма:',
                      style: TextStyle(fontSize: 12, color: Colors.grey)),
                  Text(
                    '${formatStorePrice(totalSum)} TMT',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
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
                      const Text('Оплачено бонусами:',
                          style: TextStyle(fontSize: 12, color: Colors.orange)),
                      Text(
                        '−$bonusesUsed',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.orange,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('К оплате деньгами:',
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.bold)),
                  Text(
                    cashDue < 0.009
                        ? '0 TMT (бонусами)'
                        : '${formatStorePrice(cashDue)} TMT',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: isDark ? Colors.green[400] : Colors.green[700],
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
    final history = data['history'] as List<dynamic>?;
    if (history == null || history.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('История предложений:',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
                color: isDark ? Colors.white70 : Colors.blueGrey)),
        const SizedBox(height: 8),
        ...history.asMap().entries.map((entry) {
          int round = entry.key + 1;
          List<dynamic> oldOptions = entry.value['options'] ?? [];
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: isDark ? Colors.grey[800] : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Раунд $round (Устарело / Отклонено)',
                    style: TextStyle(
                        color: Colors.red[400],
                        fontWeight: FontWeight.bold,
                        fontSize: 12)),
                const SizedBox(height: 6),
                ...oldOptions
                    .map((opt) => Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                              '${opt['description']} — ${opt['price']} TMT',
                              style: TextStyle(
                                  color: isDark ? Colors.grey[400] : Colors.grey,
                                  decoration: TextDecoration.lineThrough,
                                  fontSize: 13)),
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
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: c.border),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 10,
              offset: const Offset(0, 5))
        ],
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
                    Text('ЭЛЕКТРОННЫЙ ЧЕК',
                        style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: c.textSecondary,
                            letterSpacing: 1.2)),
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
          Divider(
              height: 24,
              thickness: 1,
              color: isDark ? Colors.grey[800] : Colors.grey[300]),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Дата выдачи:',
                  style: TextStyle(
                      color: isDark ? Colors.grey[400] : Colors.grey)),
              Text(dateStr,
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isDark ? Colors.white : Colors.black87)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                  data['is_from_store'] == true ? 'Тип заказа:' : 'Устройство:',
                  style: TextStyle(
                      color: isDark ? Colors.grey[400] : Colors.grey)),
              Text(
                  data['is_from_store'] == true
                      ? 'Заказ из магазина'
                      : '${data['device_type'] ?? 'Устройство'}',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87)),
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
                  style: TextStyle(
                      color: isDark ? Colors.grey[400] : Colors.grey)),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  data['is_from_store'] == true
                      ? 'Заказ доставлен и выдан'
                      : '${data['job_details'] ?? data['admin_comment'] ?? 'Ремонт'}',
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87),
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
                color: Colors.orange.withOpacity(0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.withOpacity(0.5)),
              ),
              child: Text(
                '+ Перенос: ${(data['deferred_next_task'] ?? '').toString().trim().isNotEmpty ? data['deferred_next_task'].toString().trim() : data['delay_reason'].toString().trim()}',
                style: TextStyle(
                  color: isDark ? Colors.orange[200] : Colors.orange[900],
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
          ],
          Divider(
              height: 24,
              thickness: 1,
              color: isDark ? Colors.grey[800] : Colors.grey[300]),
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
                      Text('ОБЩАЯ СУММА:',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              color: isDark ? Colors.white70 : Colors.blueGrey)),
                      Text('${formatOrderAmount(totalSum)} TMT',
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: isDark ? Colors.white : Colors.black87)),
                    ],
                  ),
                  if (bonusesUsed > 0) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Оплачено бонусами:',
                            style: TextStyle(
                                color: Colors.orange,
                                fontWeight: FontWeight.w600)),
                        Text('−$bonusesUsed',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                                color: Colors.orange)),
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
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: isDark ? Colors.white : Colors.black87)),
                      Text(
                          '${formatOrderAmount(debtVal > 0 ? cashDue : (data['paid_cash'] != null || data['paid_amount_num'] != null ? paidCash : cashDue))} TMT',
                          style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 20,
                              color: isDark ? Colors.green[400] : Colors.green)),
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
                Text('Оплачено:',
                    style: TextStyle(
                        color: isDark ? Colors.grey[400] : Colors.grey)),
                Text(
                    '${formatOrderAmount(parseOrderAmount(data['paid_amount_num'] ?? data['paid_amount']))} TMT',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('ОСТАТОК ДОЛГА:',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.red)),
                Text('${formatOrderAmount(getOrderDebt(data))} TMT',
                    style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                        color: Colors.red)),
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
          final bool isFromStore = data['is_from_store'] == true;
          final bool isJustDelayed = data['is_just_delayed'] == true;
          final double debtAmount = getOrderDebt(data);
          final String address = (data['address'] ?? '').toString().trim();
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
                          Text('Заявленная проблема:',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: isDark
                                      ? Colors.grey[500]
                                      : Colors.grey,
                                  fontWeight: FontWeight.bold)),
                          const SizedBox(height: 4),
                          Text('${data['problem'] ?? ''}',
                              style: TextStyle(
                                  fontSize: 16,
                                  color: isDark
                                      ? Colors.white
                                      : Colors.black87)),
                        ],
                        _buildClientStoreItemsBlock(data, isDark),
                        if (address.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              const Icon(Icons.location_on_outlined,
                                  size: 16, color: Colors.grey),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  isFromStore ? 'Доставка: $address' : address,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: isDark
                                        ? Colors.white70
                                        : Colors.blueGrey[700],
                                  ),
                                ),
                              ),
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
                      color: isDark
                          ? Colors.red[900]?.withOpacity(0.4)
                          : Colors.red[50],
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.red, width: 1.5),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded,
                            color: Colors.red, size: 28),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'По этому заказу есть незакрытый долг: ${formatOrderAmount(debtAmount)} TMT',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.red[200] : Colors.red[800],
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
                        color: isDark
                            ? Colors.blueGrey[900]?.withOpacity(0.5)
                            : Colors.blue[50],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: isDark
                                ? Colors.blueGrey[700]!
                                : Colors.blue[200]!)),
                    child: Row(
                      children: [
                        Icon(Icons.access_time_filled,
                            color: isDark ? Colors.blue[300] : Colors.blue),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            isFromStore
                                ? 'Заказ принят и ожидает подтверждения менеджером.'
                                : 'Заявка принята и ожидает обработки мастером.',
                            style: TextStyle(
                                color:
                                    isDark ? Colors.blue[200] : Colors.blue[900],
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      side: const BorderSide(color: Colors.red),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: () =>
                        _confirmCancelNewOrder(isFromStore: isFromStore),
                    icon: const Icon(Icons.cancel_outlined),
                    label: Text(
                        isFromStore ? 'ОТМЕНИТЬ ЗАКАЗ' : 'ОТМЕНИТЬ ЗАЯВКУ',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(height: 24),
                ],

                // 2. ИСТОРИЯ И ТОРГИ
                _buildHistoryBlock(data, isDark),

                // 3. БЛОК ОЖИДАНИЯ ОТВЕТА (ТОРГ)
                if (status == 'awaiting_approval' && options != null) ...[
                  Text('Варианты ремонта от мастера:',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: isDark ? Colors.white : Colors.black87)),
                  const SizedBox(height: 12),
                  ...options.asMap().entries.map((entry) {
                    final int idx = entry.key;
                    final opt = entry.value as Map<String, dynamic>;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardColor,
                        border: Border.all(
                            color: _selectedOption == idx
                                ? Colors.orange
                                : (isDark
                                    ? Colors.grey[800]!
                                    : Colors.grey.shade300),
                            width: _selectedOption == idx ? 2 : 1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: RadioListTile<int>(
                        title: Text(opt['description'] ?? '',
                            style: TextStyle(
                                fontSize: 15,
                                color:
                                    isDark ? Colors.white : Colors.black87)),
                        subtitle: Text('${opt['price']} TMT',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                color: Colors.deepOrange,
                                fontSize: 16)),
                        value: idx,
                        groupValue: _selectedOption,
                        activeColor: Colors.orange,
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
                              backgroundColor: Colors.green[600],
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12))),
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
                                  const SnackBar(
                                      content: Text('Ремонт согласован!'),
                                      backgroundColor: Colors.green));
                            }
                          },
                          child: const Text('СОГЛАСИТЬСЯ',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              side: const BorderSide(color: Colors.red),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12))),
                          onPressed: () async {
                            setState(() => _isLoading = true);
                            await widget.order.reference.update({
                              'status': 'canceled',
                              'canceled_by': 'client',
                              'has_unread_update': true,
                            });

                            if (mounted) {
                              setState(() => _isLoading = false);
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text('Заказ отменен')));
                            }
                          },
                          child: const Text('ОТКАЗАТЬСЯ',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                    ],
                  ),
                ],

                // 4. БЛОК В РАБОТЕ И ЗАВЕРШЕНО
                if (status == 'in_progress' || status == 'completed') ...[
                  if (status == 'in_progress')
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                          color: isDark
                              ? Colors.blue[900]?.withOpacity(0.3)
                              : Colors.blue[50],
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.blue[200]!)),
                      child: Row(
                        children: [
                          Icon(
                              isFromStore
                                  ? Icons.local_shipping_outlined
                                  : Icons.handyman,
                              color: isDark ? Colors.blue[300] : Colors.blue),
                          const SizedBox(width: 12),
                          Expanded(
                              child: Text(
                                  isFromStore
                                      ? 'Заказ собирается / передан в доставку.'
                                      : 'Мастер уже приступил к ремонту вашего устройства.',
                                  style: TextStyle(
                                      color: isDark
                                          ? Colors.blue[300]
                                          : Colors.blue,
                                      fontWeight: FontWeight.bold))),
                        ],
                      ),
                    ),
                  if (status == 'completed' && isJustDelayed)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDark
                            ? Colors.orange[900]?.withOpacity(0.3)
                            : Colors.orange[50],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.orange[300]!),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.redo_rounded,
                              color: isDark ? Colors.orange[300] : Colors.orange),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              isFromStore
                                  ? 'Доставка заказа перенесена — оформлен новый заказ.'
                                  : 'Заказ перенесён — создана новая заявка на дальнейшие работы.',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.orange[200]
                                    : Colors.orange[900],
                                fontWeight: FontWeight.bold,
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
                        color: isDark
                            ? Colors.red[900]?.withOpacity(0.3)
                            : Colors.red[50],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.red[200]!)),
                    child: Row(
                      children: [
                        Icon(Icons.cancel,
                            color: isDark ? Colors.red[300] : Colors.red),
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(
                                isFromStore
                                    ? 'Заказ отменён.'
                                    : 'Заказ отменен. Вы можете создать новую заявку.',
                                style: TextStyle(
                                    color:
                                        isDark ? Colors.red[300] : Colors.red,
                                    fontWeight: FontWeight.bold))),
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
