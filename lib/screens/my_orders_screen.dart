import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../utils/debt_helper.dart';
import '../utils/loyalty_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/drive_media_widgets.dart';
import '../widgets/responsive_layout.dart';
import 'client_order_details_screen.dart';

class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});

  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> {
  static const int _pageSize = 20;
  static const List<String> _kMonthsRu = <String>[
    'Январь',
    'Февраль',
    'Март',
    'Апрель',
    'Май',
    'Июнь',
    'Июль',
    'Август',
    'Сентябрь',
    'Октябрь',
    'Ноябрь',
    'Декабрь',
  ];

  String? _phone;
  late DateTime _selectedMonth;

  // Серверная помесячная пагинация (1 составной индекс orders: phone ASC + created_at DESC)
  // + автоматический безопасный fallback при failed-precondition (пока индекс строится)
  final List<DocumentSnapshot<Map<String, dynamic>>> _monthDocs = [];
  DocumentSnapshot<Map<String, dynamic>>? _lastDoc;
  bool _hasMore = false;
  bool _isInitialLoading = true;
  bool _isLoadingMore = false;
  String? _loadError;
  int _requestGeneration = 0;

  // Fallback-кэш (используется только если Firestore вернул failed-precondition)
  bool _usingIndexFallback = false;
  List<DocumentSnapshot<Map<String, dynamic>>>? _fallbackAllDocs;
  int _fallbackVisibleLimit = _pageSize;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    _initAndLoad();
  }

  Future<void> _initAndLoad() async {
    final prefs = await SharedPreferences.getInstance();
    final rawPhone = (prefs.getString('phone') ?? '').trim();
    final resolved =
        rawPhone.isNotEmpty ? (normalizeTmPhone(rawPhone) ?? rawPhone) : null;
    if (!mounted) return;
    setState(() {
      _phone = resolved;
    });
    if (resolved != null) {
      await _loadMonthPage(reset: true);
    } else {
      setState(() {
        _isInitialLoading = false;
        _hasMore = false;
      });
    }
  }

  DateTime get _selectedMonthStart =>
      DateTime(_selectedMonth.year, _selectedMonth.month, 1);

  DateTime get _selectedNextMonthStart =>
      DateTime(_selectedMonth.year, _selectedMonth.month + 1, 1);

  bool _isIndexMissingError(Object error) {
    if (error is FirebaseException && error.code == 'failed-precondition') {
      return true;
    }
    final lower = error.toString().toLowerCase();
    return lower.contains('failed-precondition') ||
        lower.contains('requires an index');
  }

  List<DocumentSnapshot<Map<String, dynamic>>> _filterFallbackForMonth(
    List<DocumentSnapshot<Map<String, dynamic>>> allDocs,
  ) {
    final start = _selectedMonthStart;
    final nextStart = _selectedNextMonthStart;
    final filtered = allDocs.where((doc) {
      final data = doc.data();
      if (data == null) return false;
      final dt = _resolveOrderDate(data);
      return !dt.isBefore(start) && dt.isBefore(nextStart);
    }).toList()
      ..sort(_compareOrders);
    return filtered;
  }

  void _applyFallbackMonthSlice() {
    final all = _fallbackAllDocs ?? const [];
    final filtered = _filterFallbackForMonth(all);
    final int takeCount = filtered.length > _fallbackVisibleLimit
        ? _fallbackVisibleLimit
        : filtered.length;
    _monthDocs
      ..clear()
      ..addAll(filtered.take(takeCount));
    _hasMore = filtered.length > takeCount;
  }

  Future<void> _loadMonthPage({
    bool reset = false,
    bool retryIndexedQuery = false,
  }) async {
    final phone = _phone;
    if (phone == null || phone.isEmpty) return;
    if (_isLoadingMore && !reset) return;

    final int reqId = ++_requestGeneration;

    if (retryIndexedQuery) {
      _usingIndexFallback = false;
      _fallbackAllDocs = null;
    }

    // Если активен fallback (индекс ещё создаётся) и кэш уже загружен — листаем локально
    if (_usingIndexFallback && _fallbackAllDocs != null) {
      setState(() {
        _loadError = null;
        if (reset) {
          _fallbackVisibleLimit = _pageSize;
        } else {
          _fallbackVisibleLimit += _pageSize;
        }
        _applyFallbackMonthSlice();
        _isInitialLoading = false;
        _isLoadingMore = false;
      });
      return;
    }

    if (reset) {
      setState(() {
        _isInitialLoading = true;
        _isLoadingMore = true;
        _loadError = null;
        _monthDocs.clear();
        _lastDoc = null;
        _hasMore = false;
      });
    } else {
      if (!_hasMore) return;
      setState(() {
        _isLoadingMore = true;
        _loadError = null;
      });
    }

    try {
      // Серверный запрос строго за выбранный месяц (составной индекс: phone ASC, created_at DESC)
      Query<Map<String, dynamic>> query = FirebaseFirestore.instance
          .collection('orders')
          .where('phone', isEqualTo: phone)
          .where(
            'created_at',
            isGreaterThanOrEqualTo: Timestamp.fromDate(_selectedMonthStart),
          )
          .where(
            'created_at',
            isLessThan: Timestamp.fromDate(_selectedNextMonthStart),
          )
          .orderBy('created_at', descending: true)
          .limit(_pageSize);

      if (!reset && _lastDoc != null) {
        query = query.startAfterDocument(_lastDoc!);
      }

      final snap = await query.get();
      if (!mounted || reqId != _requestGeneration) return;

      final List<DocumentReference<Map<String, dynamic>>> unreadRefs = [];
      final Set<String> existingIds = _monthDocs.map((d) => d.id).toSet();
      for (final doc in snap.docs) {
        if (!existingIds.contains(doc.id)) {
          _monthDocs.add(doc);
          existingIds.add(doc.id);
        }
        if (doc.data()['has_unread_update'] == true) {
          unreadRefs.add(doc.reference);
        }
      }
      _monthDocs.sort(_compareOrders);

      setState(() {
        if (snap.docs.isNotEmpty) {
          _lastDoc = snap.docs.last;
        }
        _hasMore = snap.docs.length == _pageSize;
        _isInitialLoading = false;
        _isLoadingMore = false;
      });

      if (unreadRefs.isNotEmpty) {
        _clearUnreadFlags(unreadRefs);
      }
    } catch (e) {
      if (!mounted || reqId != _requestGeneration) return;

      // Безопасный fallback, если составной индекс ещё создаётся в Firebase Console
      if (_isIndexMissingError(e)) {
        debugPrint(
          'Составной индекс orders(phone, created_at) ещё не готов, переключаемся на fallback: $e',
        );
        await _loadWithSingleFieldFallback(phone: phone, reqId: reqId);
        return;
      }

      debugPrint('Ошибка загрузки заказов: $e');
      setState(() {
        _isInitialLoading = false;
        _isLoadingMore = false;
        _loadError = 'Не удалось загрузить заказы. Потяните вниз для обновления.';
      });
    }
  }

  Future<void> _loadWithSingleFieldFallback({
    required String phone,
    required int reqId,
  }) async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('orders')
          .where('phone', isEqualTo: phone)
          .get();
      if (!mounted || reqId != _requestGeneration) return;

      final List<DocumentReference<Map<String, dynamic>>> unreadRefs = [];
      for (final doc in snap.docs) {
        if (doc.data()['has_unread_update'] == true) {
          unreadRefs.add(doc.reference);
        }
      }

      setState(() {
        _usingIndexFallback = true;
        _fallbackAllDocs = snap.docs;
        _fallbackVisibleLimit = _pageSize;
        _applyFallbackMonthSlice();
        _isInitialLoading = false;
        _isLoadingMore = false;
        _loadError = null;
      });

      if (unreadRefs.isNotEmpty) {
        _clearUnreadFlags(unreadRefs);
      }
    } catch (fallbackErr) {
      debugPrint('Ошибка fallback-загрузки заказов: $fallbackErr');
      if (!mounted || reqId != _requestGeneration) return;
      setState(() {
        _isInitialLoading = false;
        _isLoadingMore = false;
        _loadError = 'Не удалось загрузить заказы. Потяните вниз для обновления.';
      });
    }
  }

  Future<void> _clearUnreadFlags(
    List<DocumentReference<Map<String, dynamic>>> refs,
  ) async {
    for (final ref in refs) {
      try {
        await ref.update({'has_unread_update': false});
      } catch (_) {}
    }
  }

  int _compareOrders(
    DocumentSnapshot<Map<String, dynamic>> a,
    DocumentSnapshot<Map<String, dynamic>> b,
  ) {
    final dataA = a.data() ?? const <String, dynamic>{};
    final dataB = b.data() ?? const <String, dynamic>{};
    final statusA = (dataA['status'] ?? '').toString();
    final statusB = (dataB['status'] ?? '').toString();

    if (statusA == 'awaiting_approval' && statusB != 'awaiting_approval') {
      return -1;
    }
    if (statusA != 'awaiting_approval' && statusB == 'awaiting_approval') {
      return 1;
    }

    return _resolveOrderDate(dataB).compareTo(_resolveOrderDate(dataA));
  }

  bool get _canGoNextMonth {
    final now = DateTime.now();
    return _selectedMonth.year < now.year ||
        (_selectedMonth.year == now.year && _selectedMonth.month < now.month);
  }

  void _shiftMonth(int delta) {
    final candidate =
        DateTime(_selectedMonth.year, _selectedMonth.month + delta, 1);
    final now = DateTime.now();
    final currentMonthStart = DateTime(now.year, now.month, 1);
    if (candidate.isAfter(currentMonthStart)) return;
    setState(() {
      _selectedMonth = candidate;
    });
    _loadMonthPage(reset: true);
  }

  String _monthTitle(DateTime dt) {
    final idx = (dt.month - 1).clamp(0, 11);
    return '${_kMonthsRu[idx]} ${dt.year}';
  }

  DateTime _resolveOrderDate(Map<String, dynamic> data) {
    for (final key in const ['created_at', 'completed_at', 'updated_at']) {
      final raw = data[key];
      if (raw is Timestamp) return raw.toDate();
      if (raw is DateTime) return raw;
    }
    return DateTime.now();
  }

  String _formatOrderDate(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d.$m.$y, $h:$min';
  }

  String _formatDaysShort(int days) {
    final int absN = days.abs();
    final int mod100 = absN % 100;
    final int mod10 = absN % 10;
    if (mod100 >= 11 && mod100 <= 14) return '$days дней';
    if (mod10 == 1) return '$days день';
    if (mod10 >= 2 && mod10 <= 4) return '$days дня';
    return '$days дней';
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

  String _resolveOrderSummary(Map<String, dynamic> data, bool isFromStore) {
    final String problem = (data['problem'] ?? '').toString().trim();
    if (isFromStore) {
      if (problem.isNotEmpty) return problem;
      final rawItems = data['store_items'];
      if (rawItems is List && rawItems.isNotEmpty) {
        final parts = <String>[];
        for (final raw in rawItems) {
          if (raw is Map) {
            final name = (raw['name'] ?? 'Товар').toString().trim();
            final qty = ((raw['quantity'] ?? 1) as num).toInt();
            if (name.isNotEmpty) {
              parts.add(qty > 1 ? '$name × $qty' : name);
            }
          }
        }
        if (parts.isNotEmpty) return parts.join(', ');
      }
      return 'Заказ из магазина';
    }

    if (problem.isNotEmpty) return problem;
    final String deviceType = (data['device_type'] ?? '').toString().trim();
    if (deviceType.isNotEmpty) return deviceType;
    return 'Заявка на ремонт';
  }

  Widget _buildMonthSwitcher(AppColors c) {
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        side: BorderSide(color: c.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Предыдущий месяц',
              onPressed: () => _shiftMonth(-1),
              icon: Icon(Icons.chevron_left_rounded, color: c.textPrimary),
            ),
            Expanded(
              child: Text(
                _monthTitle(_selectedMonth),
                textAlign: TextAlign.center,
                style: AppTheme.displayStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Следующий месяц',
              onPressed: _canGoNextMonth ? () => _shiftMonth(1) : null,
              icon: Icon(
                Icons.chevron_right_rounded,
                color: _canGoNextMonth
                    ? c.textPrimary
                    : c.textSecondary.withOpacity(0.35),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderCard(
    DocumentSnapshot<Map<String, dynamic>> order,
    AppColors c,
  ) {
    final data = order.data() ?? const <String, dynamic>{};
    final String status = (data['status'] ?? '').toString();
    final bool isFromStore = data['is_from_store'] == true;
    final bool isJustDelayed = data['is_just_delayed'] == true;
    final double debtAmount = status == 'completed' ? getOrderDebt(data) : 0.0;
    final DateTime orderDate = _resolveOrderDate(data);
    final String dateLabel = _formatOrderDate(orderDate);
    final String summaryText = _resolveOrderSummary(data, isFromStore);
    final String? firstThumbId =
        isFromStore ? _firstStoreItemDriveId(data) : null;

    // Стартовая гарантия (warranty_days == 0 / isStarter) в списке заказов полностью скрыта!
    final WarrantyInfo? rawWarranty = (status == 'completed' && !isJustDelayed)
        ? (isFromStore
            ? computeStoreOrderSummaryWarranty(data)
            : computeOrderWarranty(data))
        : null;
    final WarrantyInfo? realWarranty =
        (rawWarranty != null && !rawWarranty.isStarter && rawWarranty.days > 0)
            ? rawWarranty
            : null;

    final style = (status == 'completed' && isJustDelayed)
        ? {
            'color': c.warning,
            'icon': Icons.redo_rounded,
            'text': 'Перенесён',
          }
        : _getStatusStyle(status, c, isFromStore: isFromStore);
    final Color statusColor = style['color'] as Color;
    final IconData statusIcon = style['icon'] as IconData;
    final String statusText = style['text'] as String;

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
              : (isFromStore ? c.warning.withOpacity(0.65) : c.border),
          width: (debtAmount > 0 || isFromStore) ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        onTap: () async {
          await Navigator.push(
            context,
            buildAppPageRoute(
              ClientOrderDetailsScreen(order: order, data: data),
            ),
          );
          if (mounted) {
            // Точечно обновляем карточку после возврата без сброса пагинации
            try {
              final fresh = await order.reference.get();
              if (fresh.exists && fresh.data() != null && mounted) {
                setState(() {
                  final idx = _monthDocs.indexWhere((d) => d.id == order.id);
                  if (idx >= 0) {
                    _monthDocs[idx] = fresh;
                    _monthDocs.sort(_compareOrders);
                  }
                  if (_fallbackAllDocs != null) {
                    final fIdx =
                        _fallbackAllDocs!.indexWhere((d) => d.id == order.id);
                    if (fIdx >= 0) {
                      _fallbackAllDocs![fIdx] = fresh;
                    }
                  }
                });
              }
            } catch (_) {}
          }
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
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isFromStore)
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: c.warning.withOpacity(0.45),
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: firstThumbId != null
                            ? Padding(
                                padding: const EdgeInsets.all(3),
                                child: DriveImageWidget(
                                  fileId: firstThumbId,
                                  width: 46,
                                  height: 46,
                                  fit: BoxFit.contain,
                                  thumbnail: true,
                                  borderRadius: BorderRadius.circular(8),
                                  enableFullScreenTap: false,
                                ),
                              )
                            : Container(
                                color: c.warning,
                                child: const Icon(
                                  Icons.local_mall_rounded,
                                  color: Colors.white,
                                  size: 26,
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
                      color: statusColor.withOpacity(0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(statusIcon, color: statusColor, size: 22),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 1-я строка: аккуратная дата + бейдж МАГАЗИН (при наличии) + статус
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.calendar_today_rounded,
                                      size: 12,
                                      color: c.textSecondary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      dateLabel,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                                if (isFromStore)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.warning.withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'МАГАЗИН',
                                      style: AppTheme.displayStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.5,
                                        color: c.warning,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: statusColor.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              statusText,
                              style: TextStyle(
                                color: statusColor,
                                fontWeight: FontWeight.w700,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      // Суть заказа (проблема / состав магазина)
                      Text(
                        summaryText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.displayStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: c.textPrimary,
                        ),
                      ),
                      if (!isFromStore &&
                          status == 'completed' &&
                          !isJustDelayed) ...[
                        if ((data['job_details'] ?? data['admin_comment'] ?? '')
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
                            padding: const EdgeInsets.only(top: 4),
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
                            padding: const EdgeInsets.only(top: 2),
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
                      if (debtAmount > 0) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.danger.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: c.danger.withOpacity(0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 13,
                                color: c.danger,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Есть неоплаченный остаток',
                                style: TextStyle(
                                  color: c.danger,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (realWarranty != null) ...[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: c.success.withOpacity(0.10),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: c.success.withOpacity(0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.verified_user_rounded,
                                size: 13,
                                color: c.success,
                              ),
                              const SizedBox(width: 5),
                              Flexible(
                                child: Text(
                                  realWarranty.expiryDate != null
                                      ? 'Гарантия ${_formatDaysShort(realWarranty.days)} • до ${formatWarrantyDate(realWarranty.expiryDate!)}'
                                      : 'Гарантия ${_formatDaysShort(realWarranty.days)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: c.success,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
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
        title: const Text('Мои заказы'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: _isInitialLoading
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _buildMonthSwitcher(c),
                    const SizedBox(height: 14),
                    const AppShimmerBox(height: 92, borderRadius: 12),
                    const SizedBox(height: 12),
                    const AppShimmerBox(height: 92, borderRadius: 12),
                    const SizedBox(height: 12),
                    const AppShimmerBox(height: 92, borderRadius: 12),
                  ],
                )
              : RefreshIndicator(
                  onRefresh: () => _loadMonthPage(
                    reset: true,
                    retryIndexedQuery: true,
                  ),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                    children: [
                      _buildMonthSwitcher(c),
                      const SizedBox(height: 14),
                      if (_loadError != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: c.danger.withOpacity(0.10),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            border: Border.all(
                              color: c.danger.withOpacity(0.4),
                            ),
                          ),
                          child: Text(
                            _loadError!,
                            style: TextStyle(
                              color: c.danger,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      if (_monthDocs.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 36,
                          ),
                          decoration: BoxDecoration(
                            color: c.surface,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            border: Border.all(color: c.border),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.inbox_outlined,
                                size: 54,
                                color: c.textSecondary.withOpacity(0.6),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'За ${_monthTitle(_selectedMonth)} заказов нет',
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
                      else ...[
                        for (final doc in _monthDocs) _buildOrderCard(doc, c),
                        if (_hasMore) ...[
                          const SizedBox(height: 4),
                          Center(
                            child: OutlinedButton.icon(
                              onPressed: _isLoadingMore
                                  ? null
                                  : () => _loadMonthPage(),
                              icon: _isLoadingMore
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: c.accent,
                                      ),
                                    )
                                  : const Icon(Icons.expand_more_rounded),
                              label: Text(
                                _isLoadingMore
                                    ? 'Загрузка...'
                                    : 'Показать ещё',
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
