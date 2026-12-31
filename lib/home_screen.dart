import 'dart:async';
import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'login_screen.dart';
import 'main.dart';
import 'screens/bonuses_screen.dart';
import 'screens/client_order_details_screen.dart';
import 'screens/contacts_screen.dart';
import 'screens/content_feed_screen.dart';
import 'screens/create_order_screen.dart';
import 'screens/my_orders_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/reviews_screen.dart';
import 'screens/store_screen.dart';
import 'screens/support_chat_screen.dart';
import 'services/push_navigation_service.dart';
import 'theme/app_theme.dart';
import 'utils/debt_helper.dart';
import 'utils/loyalty_helper.dart';
import 'utils/store_helper.dart';
import 'widgets/brand_widgets.dart';
import 'widgets/responsive_layout.dart';

const String CURRENT_APP_VERSION = '1.0.0';

class _HomeTileSpec {
  final String title;
  final IconData icon;
  final Color accentColor;
  final VoidCallback onTap;
  final int redBadgeCount;
  final int accentPillCount;
  final String? subtitle;
  final double? liveRating;

  const _HomeTileSpec({
    required this.title,
    required this.icon,
    required this.accentColor,
    required this.onTap,
    this.redBadgeCount = 0,
    this.accentPillCount = 0,
    this.subtitle,
    this.liveRating,
  });
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _kLastSeenOrdersAt = 'last_seen_orders_at';
  static const String _kLastSeenBonusesAt = 'last_seen_bonuses_at';
  static const String _kLastSeenRefillsCount = 'last_seen_refills_count';
  static const String _kLastSeenPromosAt = 'last_seen_promos_at';
  static const String _kLastSeenContestsAt = 'last_seen_contests_at';
  static const String _kLastSeenReviewsAt = 'last_seen_reviews_at';
  static const String _kSeenApprovedReviewIds = 'seen_approved_review_ids';

  static const Set<String> _activeOrderStatuses = {
    'new',
    'awaiting_approval',
    'in_progress',
    'В доставке',
    'Выполняется',
  };

  String? _phone;
  String? _clientName;
  bool _isLoading = true;
  int _maxDiscountPercentUI = 100;

  // Подписки Firestore (все строго однопольные / без новых составных индексов)
  StreamSubscription<DocumentSnapshot>? _userSubscription;
  StreamSubscription<QuerySnapshot>? _chatRoomsSub;
  StreamSubscription<QuerySnapshot>? _ordersSub;
  StreamSubscription<QuerySnapshot>? _bonusHistorySub;
  StreamSubscription<QuerySnapshot>? _newsFeedSub;
  StreamSubscription<QuerySnapshot>? _reviewsSub;

  // Кэш последних снимков для пересчёта живых бейджей без лишних запросов
  List<QueryDocumentSnapshot> _orderDocs = const [];
  List<QueryDocumentSnapshot> _bonusHistoryDocs = const [];
  List<QueryDocumentSnapshot> _newsFeedDocs = const [];
  List<QueryDocumentSnapshot> _reviewDocs = const [];

  int _currentRefillsCount = 0;

  // Отметки просмотра в SharedPreferences (0 лишних записей в Firestore)
  int _lastSeenOrdersAt = 0;
  int _lastSeenBonusesAt = 0;
  int _lastSeenRefillsCount = -1;
  int _lastSeenPromosAt = 0;
  int _lastSeenContestsAt = 0;
  int _lastSeenReviewsAt = 0;
  Set<String> _seenApprovedReviewIds = <String>{};
  bool _needsSeedReviewIds = false;

  // Живые счётчики красных бейджей и рейтинга
  int _unreadOrdersCount = 0;
  int _unreadBonusesCount = 0;
  int _unreadPromosCount = 0;
  int _unreadContestsCount = 0;
  int _unreadChatCount = 0;
  int _unreadReviewsCount = 0;
  double? _averageApprovedRating;

  @override
  void initState() {
    super.initState();
    _initHome();
  }

  @override
  void dispose() {
    _userSubscription?.cancel();
    _chatRoomsSub?.cancel();
    _ordersSub?.cancel();
    _bonusHistorySub?.cancel();
    _newsFeedSub?.cancel();
    _reviewsSub?.cancel();
    super.dispose();
  }

  Future<void> _initHome() async {
    await _loadUserData();
    _startGlobalStreams();
    _checkForUpdates();
    _fetchLoyaltyConfig();
  }

  Future<void> _fetchLoyaltyConfig() async {
    final cfg = await loadLoyaltySettings();
    if (mounted) {
      setState(() {
        _maxDiscountPercentUI = cfg['max_discount_percent'] as int? ?? 100;
      });
    }
  }

  Future<void> _addBonusHistory(
    String phone,
    int amount,
    String description,
  ) async {
    await FirebaseFirestore.instance
        .collection('clients')
        .doc(phone)
        .collection('bonus_history')
        .add({
      'amount': amount,
      'description': description,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _checkForUpdates() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('app_info')
          .get();
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        final latestVersion = data['latest_version'] as String?;
        final downloadUrl = data['download_url'] as String?;
        final forceUpdate = data['force_update'] as bool? ?? false;

        if (latestVersion != null &&
            latestVersion != CURRENT_APP_VERSION &&
            downloadUrl != null &&
            downloadUrl.isNotEmpty) {
          if (mounted) {
            _showUpdateDialog(downloadUrl, forceUpdate);
          }
        }
      }
    } catch (_) {}
  }

  void _showUpdateDialog(String downloadUrl, bool forceUpdate) {
    final c = context.appColors;
    showDialog(
      context: context,
      barrierDismissible: !forceUpdate,
      builder: (context) {
        return PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            title: Row(
              children: [
                Icon(Icons.system_update_rounded, color: c.accentText),
                const SizedBox(width: 8),
                const Text('Обновление'),
              ],
            ),
            content: Text(
              forceUpdate
                  ? 'Вышла важная новая версия!'
                  : 'Доступна новая версия приложения.',
            ),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('Позже', style: TextStyle(color: c.textSecondary)),
                ),
              ElevatedButton(
                onPressed: () async {
                  final uri = Uri.parse(downloadUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: const Text('Скачать'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _loadUserData() async {
    final prefs = await SharedPreferences.getInstance();
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    Future<int> readOrInitTs(String key) async {
      final existing = prefs.getInt(key);
      if (existing != null) return existing;
      await prefs.setInt(key, nowMs);
      return nowMs;
    }

    final int seenOrders = await readOrInitTs(_kLastSeenOrdersAt);
    final int seenBonuses = await readOrInitTs(_kLastSeenBonusesAt);
    final int seenPromos = await readOrInitTs(_kLastSeenPromosAt);
    final int seenContests = await readOrInitTs(_kLastSeenContestsAt);
    final int? rawSeenReviews = prefs.getInt(_kLastSeenReviewsAt);
    final int seenReviews;
    if (rawSeenReviews == null) {
      await prefs.setInt(_kLastSeenReviewsAt, nowMs);
      seenReviews = nowMs;
      _needsSeedReviewIds = true;
    } else {
      seenReviews = rawSeenReviews;
    }
    final List<String> savedReviewIds =
        prefs.getStringList(_kSeenApprovedReviewIds) ?? const <String>[];
    final int savedRefills = prefs.getInt(_kLastSeenRefillsCount) ?? -1;

    final rawPhone = prefs.getString('phone');
    final trimmedPhone = rawPhone?.trim();
    final loadedPhone = (trimmedPhone != null && trimmedPhone.isNotEmpty)
        ? (normalizeTmPhone(trimmedPhone) ?? trimmedPhone)
        : null;

    if (!mounted) return;
    setState(() {
      _phone = loadedPhone;
      _clientName = prefs.getString('client_name');
      _lastSeenOrdersAt = seenOrders;
      _lastSeenBonusesAt = seenBonuses;
      _lastSeenRefillsCount = savedRefills;
      _lastSeenPromosAt = seenPromos;
      _lastSeenContestsAt = seenContests;
      _lastSeenReviewsAt = seenReviews;
      _seenApprovedReviewIds = savedReviewIds.toSet();
      _isLoading = false;
    });

    if (_phone != null) {
      _startUserStreams(_phone!);
      _setupPushNotifications();
      _listenToBanHammer();
      _checkAndInitClientDoc();
      _updateLastSeen();
      _claimPendingBonusesOnStart();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ClientPushNavigationService.instance.markHomeReady();
        }
      });
    }
  }

  void _startGlobalStreams() {
    final db = FirebaseFirestore.instance;

    _newsFeedSub?.cancel();
    _newsFeedSub = db.collection('news_feed').snapshots().listen((snap) {
      _newsFeedDocs = snap.docs;
      _recomputeFeedBadges();
    }, onError: (_) {});

    _reviewsSub?.cancel();
    _reviewsSub = db.collection('reviews').snapshots().listen((snap) async {
      _reviewDocs = snap.docs;
      if (_needsSeedReviewIds) {
        _needsSeedReviewIds = false;
        final approvedIds = _extractApprovedReviewIds(_reviewDocs);
        _seenApprovedReviewIds = approvedIds;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setStringList(
            _kSeenApprovedReviewIds,
            approvedIds.take(500).toList(),
          );
        } catch (_) {}
      }
      _recomputeReviewsState();
    }, onError: (_) {});
  }

  void _startUserStreams(String phone) {
    final db = FirebaseFirestore.instance;
    final myNorm = normalizeTmPhone(phone) ?? phone.trim();

    // 1. Чат поддержки (непрочитанные входящие)
    _chatRoomsSub?.cancel();
    _chatRoomsSub = db
        .collection('chat_rooms')
        .where('participants', arrayContains: myNorm)
        .snapshots()
        .listen((snap) {
      int unread = 0;
      for (final doc in snap.docs) {
        final d = doc.data();
        final cnt = ((d['unread_count'] ?? 0) as num).toInt();
        final rawSender = (d['last_sender'] ?? '').toString().trim();
        final senderNorm = normalizeTmPhone(rawSender) ?? rawSender;
        if (cnt > 0 && senderNorm != myNorm) {
          unread += cnt;
        }
      }
      if (mounted && unread != _unreadChatCount) {
        setState(() => _unreadChatCount = unread);
      }
    }, onError: (_) {});

    // 2. Заказы клиента (активный блок + долги + отзыв после завершения + бейдж «Заказы»)
    _ordersSub?.cancel();
    _ordersSub = db
        .collection('orders')
        .where('phone', isEqualTo: myNorm)
        .snapshots()
        .listen((snap) {
      _orderDocs = snap.docs;
      _recomputeOrdersBadge();
    }, onError: (_) {});

    // 3. История бонусов клиента (бейдж «Бонусы»)
    _bonusHistorySub?.cancel();
    _bonusHistorySub = db
        .collection('clients')
        .doc(myNorm)
        .collection('bonus_history')
        .orderBy('created_at', descending: true)
        .snapshots()
        .listen((snap) {
      _bonusHistoryDocs = snap.docs;
      _recomputeBonusesBadge();
    }, onError: (_) {});
  }

  int _tsMs(dynamic value) {
    if (value is Timestamp) return value.millisecondsSinceEpoch;
    return 0;
  }

  int _latestOrderEventMs(Map<String, dynamic> data) {
    int latest = 0;
    for (final key in const [
      'completed_at',
      'updated_at',
      'canceled_at',
      'last_debt_payment_at',
      'created_at',
    ]) {
      final ms = _tsMs(data[key]);
      if (ms > latest) latest = ms;
    }
    return latest;
  }

  void _recomputeOrdersBadge() {
    int count = 0;
    for (final doc in _orderDocs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      if (d['is_just_delayed'] == true) continue;
      final status = (d['status'] ?? '').toString().trim();
      final bool hasUnreadFlag = d['has_unread_update'] == true;
      final int eventMs = _latestOrderEventMs(d);
      final int updatedMs = _tsMs(d['updated_at']);
      final int completedMs = _tsMs(d['completed_at']);
      final int canceledMs = _tsMs(d['canceled_at']);

      final bool isUpdatedAfterSeen = hasUnreadFlag ||
          (status == 'completed' &&
              math.max(completedMs, eventMs) > _lastSeenOrdersAt) ||
          (status == 'canceled' &&
              math.max(canceledMs, eventMs) > _lastSeenOrdersAt) ||
          (status == 'awaiting_approval' && eventMs > _lastSeenOrdersAt) ||
          (updatedMs > _lastSeenOrdersAt);

      if (isUpdatedAfterSeen) {
        count++;
      }
    }
    if (mounted) {
      setState(() => _unreadOrdersCount = count);
    }
  }

  void _recomputeBonusesBadge() {
    int historyNew = 0;
    for (final doc in _bonusHistoryDocs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      final ms = _tsMs(d['created_at']);
      if (ms > _lastSeenBonusesAt) {
        historyNew++;
      }
    }
    final int refillsDelta = _lastSeenRefillsCount >= 0
        ? math.max(0, _currentRefillsCount - _lastSeenRefillsCount)
        : 0;
    final int total = historyNew + refillsDelta;
    if (mounted && total != _unreadBonusesCount) {
      setState(() => _unreadBonusesCount = total);
    }
  }

  void _recomputeFeedBadges() {
    int newPromos = 0;
    int newContests = 0;
    for (final doc in _newsFeedDocs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      if (d['is_active'] == false) continue;
      final category = resolveContentFeedCategory(d['type']);
      final int ms = math.max(_tsMs(d['created_at']), _tsMs(d['updated_at']));
      if (category == ContentFeedCategory.promos && ms > _lastSeenPromosAt) {
        newPromos++;
      } else if (category == ContentFeedCategory.contests &&
          ms > _lastSeenContestsAt) {
        newContests++;
      }
    }
    if (mounted &&
        (newPromos != _unreadPromosCount ||
            newContests != _unreadContestsCount)) {
      setState(() {
        _unreadPromosCount = newPromos;
        _unreadContestsCount = newContests;
      });
    }
  }

  Set<String> _extractApprovedReviewIds(List<QueryDocumentSnapshot> docs) {
    final ids = <String>{};
    for (final doc in docs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      if (d['is_approved'] == true) {
        ids.add(doc.id);
      }
    }
    return ids;
  }

  void _recomputeReviewsState() {
    int approvedCount = 0;
    int ratingSum = 0;
    int newApproved = 0;

    for (final doc in _reviewDocs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      // Строго только прошедшие модерацию отзывы (неодобренные в рейтинг и бейдж не попадают)
      if (d['is_approved'] != true) continue;

      approvedCount++;
      final int r = ((d['rating'] ?? 5) as num).toInt().clamp(1, 5);
      ratingSum += r;

      final int ms = math.max(
        _tsMs(d['created_at']),
        math.max(_tsMs(d['approved_at']), _tsMs(d['updated_at'])),
      );
      final bool isNewByTime = ms > _lastSeenReviewsAt;
      final bool isNewById = !_seenApprovedReviewIds.contains(doc.id);
      if (isNewByTime || isNewById) {
        newApproved++;
      }
    }

    final double? avg = approvedCount > 0 ? ratingSum / approvedCount : null;
    if (mounted) {
      setState(() {
        _averageApprovedRating = avg;
        _unreadReviewsCount = newApproved;
      });
    }
  }

  Future<void> _markOrdersSeen() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastSeenOrdersAt = nowMs;
    _recomputeOrdersBadge();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastSeenOrdersAt, nowMs);
    } catch (_) {}
  }

  Future<void> _markBonusesSeen() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastSeenBonusesAt = nowMs;
    _lastSeenRefillsCount = _currentRefillsCount;
    _recomputeBonusesBadge();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastSeenBonusesAt, nowMs);
      await prefs.setInt(_kLastSeenRefillsCount, _currentRefillsCount);
    } catch (_) {}
  }

  Future<void> _markPromosSeen() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastSeenPromosAt = nowMs;
    _recomputeFeedBadges();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastSeenPromosAt, nowMs);
    } catch (_) {}
  }

  Future<void> _markContestsSeen() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _lastSeenContestsAt = nowMs;
    _recomputeFeedBadges();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastSeenContestsAt, nowMs);
    } catch (_) {}
  }

  Future<void> _markReviewsSeen() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final approvedIds = _extractApprovedReviewIds(_reviewDocs);
    _lastSeenReviewsAt = nowMs;
    _seenApprovedReviewIds = approvedIds;
    _recomputeReviewsState();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kLastSeenReviewsAt, nowMs);
      await prefs.setStringList(
        _kSeenApprovedReviewIds,
        approvedIds.take(500).toList(),
      );
    } catch (_) {}
  }

  Future<void> _toggleTheme() async {
    final bool nextIsDark = themeNotifier.value != ThemeMode.dark;
    themeNotifier.value = nextIsDark ? ThemeMode.dark : ThemeMode.light;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_dark_theme', nextIsDark);
    } catch (_) {}
  }

  Future<void> _claimPendingBonusesOnStart() async {
    if (_phone == null) return;
    final claimed = await claimPendingBonusesForPhone(_phone!);
    if (mounted && claimed > 0) {
      final c = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Вам зачислено $claimed TMT подарочных бонусов от друзей! 🎉',
          ),
          backgroundColor: c.success,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  Future<void> _updateLastSeen() async {
    if (_phone == null) return;
    try {
      await FirebaseFirestore.instance.collection('clients').doc(_phone).set({
        'last_seen': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (_) {}
  }

  Future<void> _checkAndInitClientDoc() async {
    if (_phone == null) return;
    final docRef = FirebaseFirestore.instance.collection('clients').doc(_phone);
    final doc = await docRef.get();

    if (!doc.exists) {
      final cfg = await loadLoyaltySettings();
      final int welcomePoints = cfg['welcome_points'] as int? ?? 0;

      await docRef.set({
        'phone': _phone,
        'name': _clientName ?? 'Клиент',
        'bonus_points': welcomePoints,
        if (welcomePoints > 0) 'welcome_bonus_granted': true,
        'created_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (welcomePoints > 0) {
        await _addBonusHistory(_phone!, welcomePoints, 'Приветственный бонус 🎁');
      }
    }
  }

  void _listenToBanHammer() {
    _userSubscription?.cancel();
    _userSubscription = FirebaseFirestore.instance
        .collection('clients')
        .doc(_phone)
        .snapshots()
        .listen((snapshot) async {
      if (!snapshot.exists) {
        _forceLogout('Ваш аккаунт был удален.');
      } else {
        final data = snapshot.data() as Map<String, dynamic>;
        if (data['is_approved'] == false) {
          _forceLogout('Ваш доступ приостановлен.');
          return;
        }
        final freshName = (data['name'] ?? '').toString().trim();
        if (freshName.isNotEmpty && freshName != _clientName) {
          if (mounted) {
            setState(() => _clientName = freshName);
          }
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('client_name', freshName);
            await prefs.setString('user_name', freshName);
          } catch (_) {}
        }

        final int freshRefills = getClientRefills(data);
        _currentRefillsCount = freshRefills;
        if (_lastSeenRefillsCount < 0) {
          _lastSeenRefillsCount = freshRefills;
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setInt(_kLastSeenRefillsCount, freshRefills);
          } catch (_) {}
        }
        _recomputeBonusesBadge();
      }
    });
  }

  Future<void> _forceLogout(String message) async {
    storeCart.clear();
    await ClientPushNavigationService.instance.clearSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('phone');
    await prefs.remove('client_name');
    await prefs.remove('user_phone');
    await prefs.remove('user_name');
    await prefs.remove(_kLastSeenOrdersAt);
    await prefs.remove(_kLastSeenBonusesAt);
    await prefs.remove(_kLastSeenRefillsCount);
    _userSubscription?.cancel();
    _chatRoomsSub?.cancel();
    _ordersSub?.cancel();
    _bonusHistorySub?.cancel();
    if (!mounted) return;
    final c = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: c.danger),
    );
    Navigator.pushReplacement(context, buildAppPageRoute(const LoginScreen()));
  }

  Future<void> _setupPushNotifications() async {
    if (_phone == null || _phone!.isEmpty) return;
    await ClientPushNavigationService.instance.syncClientFcmToken(_phone!);
  }

  // --- ДИАЛОГ ОЦЕНКИ / ОТЗЫВА ПОСЛЕ ЗАВЕРШЕНИЯ ЗАКАЗА ---
  void _showReviewDialog(
    QueryDocumentSnapshot order,
    Map<String, dynamic> data,
  ) {
    final c = context.appColors;
    int rating = 5;
    bool isAnonymous = false;
    final commentController = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            title: const Text('Оцените работу', textAlign: TextAlign.center),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Насколько вы довольны выполнением заказа?',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(5, (index) {
                      return IconButton(
                        iconSize: 34,
                        icon: Icon(
                          index < rating
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          color: c.warning,
                        ),
                        onPressed: () =>
                            setStateDialog(() => rating = index + 1),
                      );
                    }),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: commentController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      hintText: 'Напишите пару слов...',
                    ),
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    title: Text(
                      'Оставить анонимно',
                      style: TextStyle(fontSize: 13, color: c.textPrimary),
                    ),
                    value: isAnonymous,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (val) =>
                        setStateDialog(() => isAnonymous = val ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
              ),
              isSubmitting
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 14),
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : ElevatedButton(
                      onPressed: () async {
                        setStateDialog(() => isSubmitting = true);

                        final String preferredName =
                            (_clientName ?? '').trim().isNotEmpty
                                ? _clientName!.trim()
                                : (data['client_name'] ?? 'Клиент')
                                    .toString()
                                    .trim();
                        String clientName = preferredName.isNotEmpty
                            ? preferredName
                            : 'Клиент';
                        if (isAnonymous) {
                          clientName = clientName.length > 2
                              ? '${clientName.substring(0, 1)}***'
                              : 'Аноним';
                        }

                        try {
                          await FirebaseFirestore.instance
                              .collection('reviews')
                              .add({
                            'rating': rating,
                            'text': commentController.text.trim(),
                            'author_name': clientName,
                            'device_type': data['device_type'] ?? 'Устройство',
                            'created_at': FieldValue.serverTimestamp(),
                            'is_approved': false,
                          });

                          await order.reference.update({
                            'is_reviewed': true,
                            'review_rating': rating,
                          });

                          if (mounted) {
                            Navigator.pop(ctx);
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: const Text('Отзыв отправлен!'),
                                backgroundColor: c.success,
                              ),
                            );
                          }
                        } catch (e) {
                          setStateDialog(() => isSubmitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Ошибка: $e'),
                                backgroundColor: c.danger,
                              ),
                            );
                          }
                        }
                      },
                      child: const Text('Отправить'),
                    ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      Future.delayed(
        const Duration(milliseconds: 300),
        commentController.dispose,
      );
    });
  }

  String _formatOrderNumber(QueryDocumentSnapshot doc, Map<String, dynamic> d) {
    final docNum = (d['doc_number'] ?? '').toString().trim();
    if (docNum.isNotEmpty) return docNum;
    final cleanId = doc.id.trim();
    if (cleanId.isEmpty) return '';
    final shortId = cleanId.length > 6
        ? cleanId.substring(0, 6).toUpperCase()
        : cleanId.toUpperCase();
    return '#$shortId';
  }

  // --- ЗАКРЕПЛЁННЫЙ БЛОК АКТИВНЫХ ЗАКАЗОВ, ДОЛГА И ОЦЕНКИ ЗАВЕРШЁННОГО ЗАКАЗА ---
  Widget _buildPinnedOrdersSection() {
    final c = context.appColors;
    final bool isDark = context.isDarkMode;

    double totalClientDebt = 0;
    int debtOrdersCount = 0;
    final List<QueryDocumentSnapshot> activeOrders = [];
    final List<QueryDocumentSnapshot> pendingReviewOrders = [];

    for (final doc in _orderDocs) {
      final d = doc.data() as Map<String, dynamic>? ?? const {};
      final status = (d['status'] ?? '').toString().trim();

      if (_activeOrderStatuses.contains(status)) {
        activeOrders.add(doc);
      } else if (status == 'completed') {
        final debt = getOrderDebt(d);
        if (debt > 0) {
          totalClientDebt += debt;
          debtOrdersCount++;
        }
        if (d['is_reviewed'] != true && d['is_just_delayed'] != true) {
          pendingReviewOrders.add(doc);
        }
      }
    }

    // Приоритет: сначала торг/согласование цены, затем самые свежие
    activeOrders.sort((a, b) {
      final dA = a.data() as Map<String, dynamic>? ?? const {};
      final dB = b.data() as Map<String, dynamic>? ?? const {};
      final bool negA = dA['status'] == 'awaiting_approval';
      final bool negB = dB['status'] == 'awaiting_approval';
      if (negA != negB) return negA ? -1 : 1;
      return _tsMs(dB['created_at']).compareTo(_tsMs(dA['created_at']));
    });

    pendingReviewOrders.sort((a, b) {
      final dA = a.data() as Map<String, dynamic>? ?? const {};
      final dB = b.data() as Map<String, dynamic>? ?? const {};
      return _latestOrderEventMs(dB).compareTo(_latestOrderEventMs(dA));
    });

    if (activeOrders.isEmpty &&
        pendingReviewOrders.isEmpty &&
        totalClientDebt <= 0) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Активные заказы (включая торг и Магазин) — по тапу открывает ClientOrderDetailsScreen
          ...activeOrders.map((doc) {
            final data = doc.data() as Map<String, dynamic>;
            final String status = (data['status'] ?? 'new').toString();
            final bool isFromStore = data['is_from_store'] == true;
            final bool isNegotiation = status == 'awaiting_approval';
            final String orderNumber = _formatOrderNumber(doc, data);
            final String title = isFromStore
                ? 'Заказ из магазина'
                : (data['device_type'] ?? 'Заявка на ремонт').toString();
            final String problem = (data['problem'] ?? '').toString().trim();

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Material(
                color: isNegotiation
                    ? c.warning.withOpacity(isDark ? 0.14 : 0.08)
                    : c.surface,
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                child: InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      buildAppPageRoute(
                        ClientOrderDetailsScreen(order: doc, data: data),
                      ),
                    );
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(
                        color: isNegotiation
                            ? c.warning
                            : c.accent.withOpacity(isDark ? 0.45 : 0.35),
                        width: isNegotiation ? 1.5 : 1.1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            StatusBadge.fromOrderStatus(
                              status,
                              isFromStore: isFromStore,
                              compact: true,
                            ),
                            if (orderNumber.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  orderNumber,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                              color: isNegotiation ? c.warning : c.accentText,
                            ),
                          ],
                        ),
                        const SizedBox(height: 7),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTheme.displayStyle(
                            fontSize: 15,
                            color: c.textPrimary,
                          ),
                        ),
                        if (isNegotiation) ...[
                          const SizedBox(height: 3),
                          Text(
                            'Предложение цены — нажмите, чтобы согласовать',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: c.warning,
                            ),
                          ),
                        ] else if (problem.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            problem,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: c.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),

          // 2. Карточки «Ваш заказ завершён → Оставить отзыв / крестик»
          ...pendingReviewOrders.map((doc) {
            final data = doc.data() as Map<String, dynamic>;
            final bool isFromStore = data['is_from_store'] == true;
            final String title = isFromStore
                ? 'Заказ из магазина'
                : (data['device_type'] ?? 'Заявка на ремонт').toString();

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(
                    color: c.success.withOpacity(0.5),
                    width: 1.1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        StatusBadge.fromOrderStatus(
                          'completed',
                          isFromStore: isFromStore,
                          compact: true,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Ваш заказ завершён',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: c.success,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Скрыть',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: c.textSecondary,
                          ),
                          onPressed: () async {
                            await doc.reference.update({'is_reviewed': true});
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTheme.displayStyle(
                        fontSize: 15,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    AppButton(
                      label: 'Оставить отзыв',
                      icon: Icons.star_rounded,
                      minHeight: 42,
                      onPressed: () => _showReviewDialog(doc, data),
                    ),
                  ],
                ),
              ),
            );
          }),

          // 3. Баннер незакрытого долга (если есть)
          if (totalClientDebt > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Material(
                color: c.danger.withOpacity(isDark ? 0.16 : 0.08),
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                child: InkWell(
                  onTap: () async {
                    await _markOrdersSeen();
                    if (!mounted) return;
                    await Navigator.push(
                      context,
                      buildAppPageRoute(const MyOrdersScreen()),
                    );
                    await _markOrdersSeen();
                  },
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  child: Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(
                        color: c.danger.withOpacity(0.55),
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: c.danger.withOpacity(0.16),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            Icons.warning_amber_rounded,
                            color: c.danger,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'К оплате',
                                style: TextStyle(
                                  color: c.danger,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                '${formatOrderAmount(totalClientDebt)} TMT (заказов: $debtOrdersCount)',
                                style: AppTheme.displayStyle(
                                  fontSize: 15.5,
                                  color: c.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.chevron_right_rounded, color: c.danger),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRedBadge(int count) {
    final c = context.appColors;
    final String label = count > 99 ? '99+' : '$count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      decoration: BoxDecoration(
        color: c.danger,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.surface, width: 1.5),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          height: 1.0,
        ),
      ),
    );
  }

  Widget _buildAccentPill(int count) {
    final c = context.appColors;
    final String label = count > 99 ? '99+' : '$count';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      decoration: BoxDecoration(
        color: c.accent,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.surface, width: 1.5),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w800,
          height: 1.0,
        ),
      ),
    );
  }

  Widget _buildTileCard(_HomeTileSpec tile) {
    final c = context.appColors;
    final bool isDark = context.isDarkMode;

    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: tile.onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: c.border, width: 1),
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: SizedBox.expand(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: tile.accentColor
                              .withOpacity(isDark ? 0.18 : 0.11),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Icon(
                          tile.icon,
                          size: 25,
                          color: tile.accentColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        tile.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppTheme.displayStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                      if (tile.subtitle != null &&
                          tile.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          tile.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: c.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                      if (tile.liveRating != null) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.warning.withOpacity(isDark ? 0.18 : 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '★ ${tile.liveRating!.toStringAsFixed(1)}',
                            style: AppTheme.displayStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c.warning,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (tile.redBadgeCount > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: _buildRedBadge(tile.redBadgeCount),
                )
              else if (tile.accentPillCount > 0)
                Positioned(
                  top: 8,
                  right: 8,
                  child: _buildAccentPill(tile.accentPillCount),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<_HomeTileSpec> _buildTiles(AppColors c, int cartCount) {
    final String phone = _phone!;
    final String clientName = _clientName ?? 'Клиент';

    // Строгий порядок 10 симметричных плиток (5 рядов × 2 колонки):
    return [
      // 1. Услуги
      _HomeTileSpec(
        title: 'Услуги',
        icon: Icons.build_rounded,
        accentColor: c.accentText,
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(const CreateOrderScreen()),
          );
        },
      ),
      // 2. Магазин
      _HomeTileSpec(
        title: 'Магазин',
        icon: Icons.storefront_rounded,
        accentColor: c.accentText,
        accentPillCount: cartCount,
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(const StoreScreen()),
          );
        },
      ),
      // 3. Бонусы
      _HomeTileSpec(
        title: 'Бонусы',
        icon: Icons.stars_rounded,
        accentColor: c.warning,
        redBadgeCount: _unreadBonusesCount,
        onTap: () async {
          await _markBonusesSeen();
          if (!mounted) return;
          await Navigator.push(
            context,
            buildAppPageRoute(
              BonusesScreen(
                phone: phone,
                maxDiscountPercent: _maxDiscountPercentUI,
              ),
            ),
          );
          await _markBonusesSeen();
        },
      ),
      // 4. Заказы
      _HomeTileSpec(
        title: 'Заказы',
        icon: Icons.receipt_long_rounded,
        accentColor: c.inProgress,
        redBadgeCount: _unreadOrdersCount,
        onTap: () async {
          await _markOrdersSeen();
          if (!mounted) return;
          await Navigator.push(
            context,
            buildAppPageRoute(const MyOrdersScreen()),
          );
          await _markOrdersSeen();
        },
      ),
      // 5. Акции
      _HomeTileSpec(
        title: 'Акции',
        icon: Icons.local_offer_rounded,
        accentColor: c.warning,
        redBadgeCount: _unreadPromosCount,
        onTap: () async {
          await _markPromosSeen();
          if (!mounted) return;
          await Navigator.push(
            context,
            buildAppPageRoute(
              ContentFeedScreen(
                category: ContentFeedCategory.promos,
                phone: phone,
                clientName: clientName,
              ),
            ),
          );
          await _markPromosSeen();
        },
      ),
      // 6. Конкурсы
      _HomeTileSpec(
        title: 'Конкурсы',
        icon: Icons.emoji_events_rounded,
        accentColor: c.success,
        redBadgeCount: _unreadContestsCount,
        onTap: () async {
          await _markContestsSeen();
          if (!mounted) return;
          await Navigator.push(
            context,
            buildAppPageRoute(
              ContentFeedScreen(
                category: ContentFeedCategory.contests,
                phone: phone,
                clientName: clientName,
              ),
            ),
          );
          await _markContestsSeen();
        },
      ),
      // 7. Контакты
      _HomeTileSpec(
        title: 'Контакты',
        icon: Icons.call_rounded,
        accentColor: c.accentText,
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(const ContactsScreen()),
          );
        },
      ),
      // 8. Чат поддержки
      _HomeTileSpec(
        title: 'Чат поддержки',
        subtitle: 'Есть вопрос? Напишите нам',
        icon: Icons.support_agent_rounded,
        accentColor: c.success,
        redBadgeCount: _unreadChatCount,
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(const SupportChatScreen()),
          );
        },
      ),
      // 9. Отзывы о нас
      _HomeTileSpec(
        title: 'Отзывы о нас',
        icon: Icons.star_rounded,
        accentColor: c.warning,
        liveRating: _averageApprovedRating,
        redBadgeCount: _unreadReviewsCount,
        onTap: () async {
          await _markReviewsSeen();
          if (!mounted) return;
          await Navigator.push(
            context,
            buildAppPageRoute(const ReviewsScreen()),
          );
          await _markReviewsSeen();
        },
      ),
      // 10. Профиль
      _HomeTileSpec(
        title: 'Профиль',
        icon: Icons.person_rounded,
        accentColor: c.accentText,
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(ProfileScreen(phone: phone)),
          );
        },
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final bool isDark = context.isDarkMode;

    if (_phone == null || _isLoading) {
      return Scaffold(
        backgroundColor: c.background,
        body: Center(child: CircularProgressIndicator(color: c.accent)),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 16,
        title: const BrandMonogram(height: 20, showWordmark: true),
        actions: [
          IconButton(
            tooltip: isDark ? 'Светлая тема' : 'Тёмная тема',
            onPressed: _toggleTheme,
            icon: Icon(
              isDark
                  ? Icons.light_mode_outlined
                  : Icons.dark_mode_outlined,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: AnimatedBuilder(
            animation: storeCart,
            builder: (context, _) {
              final tiles = _buildTiles(c, storeCart.totalCount);
              return LayoutBuilder(
                builder: (context, constraints) {
                  final double width = constraints.maxWidth.isFinite
                      ? constraints.maxWidth
                      : MediaQuery.sizeOf(context).width;
                  // Симметричная сетка 5×2: подбираем высоту карточки адаптивно под ширину
                  final double cardWidth = ((width - 32 - 12) / 2).clamp(130.0, 340.0);
                  final double desiredHeight = width < 380 ? 124.0 : 128.0;
                  final double aspectRatio =
                      (cardWidth / desiredHeight).clamp(1.15, 2.4);

                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildPinnedOrdersSection(),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: tiles.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: aspectRatio,
                          ),
                          itemBuilder: (_, index) =>
                              _buildTileCard(tiles[index]),
                        ),
                      ],
                    ),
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
