import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../utils/debt_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/drive_media_widgets.dart';
import 'client_order_details_screen.dart';

class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});

  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> {
  String? _phone;

  @override
  void initState() {
    super.initState();
    _loadUserPhone();
  }

  Future<void> _loadUserPhone() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _phone = prefs.getString('phone');
    });
    if (_phone != null) {
      _clearBadges();
    }
  }

  Future<void> _clearBadges() async {
    try {
      final querySnapshot = await FirebaseFirestore.instance
          .collection('orders')
          .where('phone', isEqualTo: _phone)
          .where('has_unread_update', isEqualTo: true)
          .get();

      for (var doc in querySnapshot.docs) {
        await doc.reference.update({'has_unread_update': false});
      }
    } catch (e) {
      debugPrint('Ошибка при очистке бейджей: $e');
    }
  }

  Map<String, dynamic> _getStatusStyle(
    String status,
    AppColors c, {
    bool isFromStore = false,
  }) {
    if (isFromStore) {
      switch (status) {
        case 'new':
          return {
            'color': c.warning,
            'icon': Icons.hourglass_top_rounded,
            'text': 'Ждёт подтверждения',
          };
        case 'in_progress':
        case 'В доставке':
        case 'Выполняется':
          return {
            'color': c.accentText,
            'icon': Icons.inventory_2_outlined,
            'text': 'Выполняется',
          };
        case 'completed':
          return {
            'color': c.success,
            'icon': Icons.check_circle,
            'text': 'Доставлен',
          };
        case 'canceled':
          return {
            'color': c.danger,
            'icon': Icons.cancel,
            'text': 'Отменён',
          };
        default:
          return {
            'color': c.textSecondary,
            'icon': Icons.help_outline_rounded,
            'text': 'Неизвестно',
          };
      }
    }

    switch (status) {
      case 'new':
        return {
          'color': c.textSecondary,
          'icon': Icons.inbox_rounded,
          'text': 'Ожидает',
        };
      case 'awaiting_approval':
        return {
          'color': c.warning,
          'icon': Icons.error_outline_rounded,
          'text': 'Ждёт ответа',
        };
      case 'in_progress':
        return {
          'color': c.accentText,
          'icon': Icons.build_rounded,
          'text': 'В работе',
        };
      case 'completed':
        return {
          'color': c.success,
          'icon': Icons.check_circle,
          'text': 'Готово',
        };
      case 'canceled':
        return {
          'color': c.danger,
          'icon': Icons.cancel,
          'text': 'Отменён',
        };
      default:
        return {
          'color': c.textSecondary,
          'icon': Icons.help_outline_rounded,
          'text': 'Неизвестно',
        };
    }
  }

  String _formatOrderNumberLabel(String orderId, Map<String, dynamic> data) {
    final docNum = (data['doc_number'] ?? '').toString().trim();
    if (docNum.isNotEmpty) return docNum;
    final cleanId = orderId.trim();
    if (cleanId.isEmpty) return '#—';
    final shortId = cleanId.length > 6
        ? cleanId.substring(0, 6).toUpperCase()
        : cleanId.toUpperCase();
    return '#$shortId';
  }

  Widget _buildDocNumberBadge(
    String orderId,
    Map<String, dynamic> data,
    AppColors c,
  ) {
    final bool hasDocNum =
        (data['doc_number'] ?? '').toString().trim().isNotEmpty;
    final String label = _formatOrderNumberLabel(orderId, data);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: hasDocNum ? c.accent.withOpacity(0.12) : c.surfaceSubtle,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: hasDocNum ? c.accent.withOpacity(0.38) : c.border,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: AppTheme.displayStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: hasDocNum ? c.accentText : c.textSecondary,
        ),
      ),
    );
  }

  String? _firstStoreItemDriveId(Map<String, dynamic> data) {
    final items = data['store_items'];
    if (items is List) {
      for (final raw in items) {
        if (raw is Map) {
          final fid = (raw['drive_file_id'] ?? '').toString().trim();
          if (fid.isNotEmpty) return fid;
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Мои заказы'),
      ),
      body: _phone == null
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: const [
                AppShimmerBox(height: 96, borderRadius: 12),
                SizedBox(height: 12),
                AppShimmerBox(height: 96, borderRadius: 12),
                SizedBox(height: 12),
                AppShimmerBox(height: 96, borderRadius: 12),
              ],
            )
          : StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('orders')
                  .where('phone', isEqualTo: _phone)
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: const [
                      AppShimmerBox(height: 96, borderRadius: 12),
                      SizedBox(height: 12),
                      AppShimmerBox(height: 96, borderRadius: 12),
                      SizedBox(height: 12),
                      AppShimmerBox(height: 96, borderRadius: 12),
                    ],
                  );
                }

                if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.inbox_outlined,
                            size: 64, color: c.textSecondary),
                        const SizedBox(height: 16),
                        Text(
                          'У вас пока нет заказов',
                          style: TextStyle(fontSize: 16, color: c.textSecondary),
                        ),
                      ],
                    ),
                  );
                }

                final docs = snapshot.data!.docs.toList();
                
                docs.sort((a, b) {
                  final dataA = a.data() as Map<String, dynamic>;
                  final dataB = b.data() as Map<String, dynamic>;
                  final statusA = dataA['status'] ?? '';
                  final statusB = dataB['status'] ?? '';

                  if (statusA == 'awaiting_approval' && statusB != 'awaiting_approval') return -1;
                  if (statusA != 'awaiting_approval' && statusB == 'awaiting_approval') return 1;

                  final Timestamp? timeA = dataA['created_at'] as Timestamp?;
                  final Timestamp? timeB = dataB['created_at'] as Timestamp?;

                  if (timeA == null && timeB == null) return 0;
                  if (timeA == null) return 1;
                  if (timeB == null) return -1;

                  return timeB.compareTo(timeA);
                });

                return SafeArea(
                  top: false,
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: docs.length,
                    itemBuilder: (context, index) {
                      final order = docs[index];
                      final data = order.data() as Map<String, dynamic>;
                      final status = data['status'] ?? '';
                      final bool isFromStore = data['is_from_store'] == true;
                      final bool isJustDelayed = data['is_just_delayed'] == true;
                      final double debtAmount =
                          status == 'completed' ? getOrderDebt(data) : 0.0;
                      final int bonusesUsed =
                          ((data['bonuses_used'] ?? 0) as num?)?.toInt() ?? 0;
                      final double totalPrice = parseOrderAmount(
                        data['total_price'] ??
                            data['subtotal'] ??
                            data['price_num'] ??
                            data['price'],
                      );
                      final String? firstThumbId =
                          isFromStore ? _firstStoreItemDriveId(data) : null;
                      final WarrantyInfo? completedWarranty =
                          (status == 'completed' && !isJustDelayed)
                              ? (isFromStore
                                  ? computeStoreOrderSummaryWarranty(data)
                                  : computeOrderWarranty(data))
                              : null;
                      final style = (status == 'completed' && isJustDelayed)
                          ? {
                              'color': c.warning,
                              'icon': Icons.redo_rounded,
                              'text': 'Перенесён'
                            }
                          : _getStatusStyle(
                              status,
                              c,
                              isFromStore: isFromStore,
                            );

                    return Card(
                      elevation: 0,
                      margin: const EdgeInsets.only(bottom: 12.0),
                      color: c.surface,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        side: BorderSide(
                          color: debtAmount > 0
                              ? c.danger.withOpacity(0.65)
                              : (isFromStore
                                  ? c.warning.withOpacity(0.65)
                                  : c.border),
                          width: (debtAmount > 0 || isFromStore) ? 1.4 : 1,
                        ),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        onTap: () {
                          Navigator.push(
                            context,
                            buildAppPageRoute(
                              ClientOrderDetailsScreen(order: order, data: data),
                            ),
                          );
                        },
                        child: Container(
                          decoration: isFromStore
                              ? BoxDecoration(
                                  border: Border(
                                    left: BorderSide(
                                      color: c.warning,
                                      width: 4,
                                    ),
                                  ),
                                )
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(14.0),
                            child: Row(
                              children: [
                                if (isFromStore)
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      Container(
                                        width: 54,
                                        height: 54,
                                        decoration: BoxDecoration(
                                          color: c.surfaceSubtle,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                            color: c.warning.withOpacity(0.45),
                                          ),
                                        ),
                                        clipBehavior: Clip.antiAlias,
                                        child: firstThumbId != null
                                            ? Padding(
                                                padding:
                                                    const EdgeInsets.all(3),
                                                child: DriveImageWidget(
                                                  fileId: firstThumbId,
                                                  width: 48,
                                                  height: 48,
                                                  fit: BoxFit.contain,
                                                  thumbnail: true,
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  enableFullScreenTap: false,
                                                ),
                                              )
                                            : Container(
                                                decoration: BoxDecoration(
                                                  color: c.warning,
                                                ),
                                                child: const Icon(
                                                  Icons.local_mall_rounded,
                                                  color: Colors.white,
                                                  size: 28,
                                                ),
                                              ),
                                      ),
                                      Positioned(
                                        right: -4,
                                        bottom: -4,
                                        child: Container(
                                          padding: const EdgeInsets.all(3),
                                          decoration: BoxDecoration(
                                            color: c.warning,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: c.surface,
                                              width: 1.5,
                                            ),
                                          ),
                                          child: const Icon(
                                            Icons.shopping_bag,
                                            color: Colors.white,
                                            size: 11,
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: (style['color'] as Color)
                                          .withOpacity(0.12),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(style['icon'],
                                        color: style['color'], size: 24),
                                  ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 4),
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            _buildDocNumberBadge(
                                                order.id, data, c),
                                            if (isFromStore)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: c.warning
                                                      .withOpacity(0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  'МАГАЗИН',
                                                  style: AppTheme.displayStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: 0.5,
                                                    color: c.warning,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        isFromStore
                                            ? (data['problem'] ??
                                                'Заказ из магазина')
                                            : (data['device_type'] ??
                                                'Устройство'),
                                        maxLines: isFromStore ? 2 : 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTheme.displayStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 15,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      if (!isFromStore) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          data['problem'] ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.textSecondary,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ] else if (bonusesUsed > 0) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          'Бонусами: $bonusesUsed',
                                          style: TextStyle(
                                            color: c.warning,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                      if (!isFromStore &&
                                          status == 'completed' &&
                                          !isJustDelayed) ...[
                                        if ((data['job_details'] ??
                                                    data['admin_comment'] ??
                                                    '')
                                                .toString()
                                                .trim()
                                                .isNotEmpty &&
                                            ((data['deferred_next_task'] ?? '')
                                                    .toString()
                                                    .trim()
                                                    .isNotEmpty ||
                                                (data['delay_reason'] ?? '')
                                                    .toString()
                                                    .trim()
                                                    .isNotEmpty))
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 3),
                                            child: Text(
                                              'Выполнено: ${(data['job_details'] ?? data['admin_comment']).toString().trim()}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: c.success,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        if ((data['deferred_next_task'] ?? '')
                                                .toString()
                                                .trim()
                                                .isNotEmpty ||
                                            (data['delay_reason'] ?? '')
                                                .toString()
                                                .trim()
                                                .isNotEmpty)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(top: 2),
                                            child: Text(
                                              '+ Перенос: ${(data['deferred_next_task'] ?? '').toString().trim().isNotEmpty ? data['deferred_next_task'].toString().trim() : data['delay_reason'].toString().trim()}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: c.warning,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                      ],
                                      if (completedWarranty != null) ...[
                                        const SizedBox(height: 5),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              completedWarranty.isActive
                                                  ? Icons.verified_user_rounded
                                                  : (completedWarranty.isExpired
                                                      ? Icons.gpp_bad_outlined
                                                      : Icons
                                                          .verified_user_outlined),
                                              size: 13,
                                              color: completedWarranty.isActive
                                                  ? c.success
                                                  : c.textSecondary,
                                            ),
                                            const SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                completedWarranty.isStarter
                                                    ? 'Гарантия: Стартовая'
                                                    : completedWarranty
                                                        .shortLabel,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color:
                                                      completedWarranty.isActive
                                                          ? c.success
                                                          : c.textSecondary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      style['text'],
                                      style: TextStyle(
                                        color: style['color'],
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    if (debtAmount > 0)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: c.danger,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          'К оплате: ${formatOrderAmount(debtAmount)} TMT',
                                          style: AppTheme.displayStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 11,
                                          ),
                                        ),
                                      )
                                    else if (!isJustDelayed && totalPrice > 0)
                                      Text(
                                        '${formatOrderAmount(totalPrice)} TMT',
                                        style: AppTheme.displayStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 15,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                  ),
                );
              },
            ),
    );
  }
}
