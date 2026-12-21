import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';

import 'main.dart';
import 'login_screen.dart';
import 'screens/my_orders_screen.dart';
import 'screens/create_order_screen.dart';
import 'screens/support_chat_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/store_screen.dart';
import 'screens/cart_screen.dart';
import 'screens/services_catalog_screen.dart';
import 'screens/reviews_screen.dart';
import 'screens/about_screen.dart';
import 'screens/contacts_screen.dart';
import 'screens/faq_screen.dart';
import 'theme/app_theme.dart';
import 'theme/brand_config.dart';
import 'utils/debt_helper.dart';
import 'utils/loyalty_helper.dart';
import 'utils/store_helper.dart';
import 'widgets/brand_widgets.dart';

const String CURRENT_APP_VERSION = "1.0.0";

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;
  String? _phone;
  String? _clientName;
  bool _isLoading = true;
  StreamSubscription<DocumentSnapshot>? _userSubscription;
  int _maxDiscountPercentUI = 100;
  int _punchCycle = 5;

  @override
  void initState() {
    super.initState();
    _loadUserData();
    _checkForUpdates();
    _fetchLoyaltyConfig();
  }

  @override
  void dispose() {
    _userSubscription?.cancel();
    super.dispose();
  }

  Future<void> _fetchLoyaltyConfig() async {
    final cfg = await loadLoyaltySettings();
    if (mounted) {
      setState(() {
        _maxDiscountPercentUI = cfg['max_discount_percent'] as int? ?? 100;
        _punchCycle = (cfg['punch_cycle'] as int? ?? 5).clamp(2, 20);
      });
    }
  }

  Future<void> _addBonusHistory(
      String phone, int amount, String description) async {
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
          _showUpdateDialog(downloadUrl, forceUpdate);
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
    setState(() {
      _phone = prefs.getString('phone');
      _clientName = prefs.getString('client_name');
      _isLoading = false;
    });

    if (_phone != null) {
      _setupPushNotifications();
      _listenToBanHammer();
      _checkAndInitClientDoc();
      _updateLastSeen();
      _claimPendingBonusesOnStart();
    }
  }

  Future<void> _claimPendingBonusesOnStart() async {
    if (_phone == null) return;
    final claimed = await claimPendingBonusesForPhone(_phone!);
    if (mounted && claimed > 0) {
      final c = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text('Вам зачислено $claimed подарочных бонусов от друзей! 🎉'),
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
    _userSubscription = FirebaseFirestore.instance
        .collection('clients')
        .doc(_phone)
        .snapshots()
        .listen((snapshot) {
      if (!snapshot.exists) {
        _forceLogout('Ваш аккаунт был удален.');
      } else {
        final data = snapshot.data() as Map<String, dynamic>;
        if (data['is_approved'] == false) {
          _forceLogout('Ваш доступ приостановлен.');
        }
      }
    });
  }

  Future<void> _forceLogout(String message) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _userSubscription?.cancel();
    if (!mounted) return;
    final c = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: c.danger),
    );
    Navigator.pushReplacement(context, buildAppPageRoute(const LoginScreen()));
  }

  Future<void> _setupPushNotifications() async {
    final messaging = FirebaseMessaging.instance;
    await messaging.requestPermission();
    final token = await messaging.getToken();
    if (token != null && _phone != null) {
      await FirebaseFirestore.instance
          .collection('clients')
          .doc(_phone)
          .set({'fcm_token': token}, SetOptions(merge: true));
    }
    await messaging.subscribeToTopic('all_users');

    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      HapticFeedback.heavyImpact();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              message.notification?.title ?? 'Новое уведомление!',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    });
  }

  Future<void> _toggleTheme() async {
    final isDark = context.isDarkMode;
    themeNotifier.value = isDark ? ThemeMode.light : ThemeMode.dark;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_dark_theme', !isDark);
  }

  void _showCreateActionSheet() {
    final c = context.appColors;
    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 18),
                  decoration: BoxDecoration(
                    color: c.border,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                Text(
                  'Что вы хотите сделать?',
                  style: AppTheme.displayStyle(
                    fontSize: 18,
                    color: c.textPrimary,
                  ),
                ),
                const SizedBox(height: 18),
                _buildActionSheetTile(
                  icon: Icons.build_circle_outlined,
                  iconColor: c.accent,
                  title: 'Вызвать мастера / Ремонт',
                  subtitle: 'Сломался компьютер или принтер? Оставьте заявку',
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      buildAppPageRoute(const CreateOrderScreen()),
                    );
                  },
                ),
                const SizedBox(height: 10),
                _buildActionSheetTile(
                  icon: Icons.shopping_bag_outlined,
                  iconColor: c.warning,
                  title: 'Магазин техники',
                  subtitle: 'Новые и Б/У устройства, комплектующие, расходники',
                  onTap: () {
                    Navigator.pop(ctx);
                    Navigator.push(
                      context,
                      buildAppPageRoute(const StoreScreen()),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildActionSheetTile({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final c = context.appColors;
    return Material(
      color: c.surfaceSubtle,
      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            border: Border.all(color: c.border, width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.textSecondary),
            ],
          ),
        ),
      ),
    );
  }

  void _showReviewDialog(
      QueryDocumentSnapshot order, Map<String, dynamic> data) {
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
            content: Column(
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
                      onPressed: () => setStateDialog(() => rating = index + 1),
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
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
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

                        String clientName = data['client_name'] ?? 'Клиент';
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
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: const Text('Отзыв отправлен!'),
                              backgroundColor: c.success,
                            ));
                          }
                        } catch (e) {
                          setStateDialog(() => isSubmitting = false);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text('Ошибка: $e'),
                              backgroundColor: c.danger,
                            ));
                          }
                        }
                      },
                      child: const Text('Отправить'),
                    ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _toggleLike(String docId, List<dynamic> likedBy) async {
    if (_phone == null) return;
    final docRef = FirebaseFirestore.instance.collection('news_feed').doc(docId);
    if (likedBy.contains(_phone)) {
      await docRef.update({
        'liked_by': FieldValue.arrayRemove([_phone]),
        'likes_count': FieldValue.increment(-1),
      });
    } else {
      await docRef.update({
        'liked_by': FieldValue.arrayUnion([_phone]),
        'likes_count': FieldValue.increment(1),
      });
    }
  }

  Future<void> _voteInPoll(
      String docId, Map<String, dynamic> pollData, int optionIndex) async {
    if (_phone == null) return;
    final c = context.appColors;
    final List<dynamic> votedUsers = pollData['voted_users'] ?? [];
    if (votedUsers.contains(_phone)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Вы уже проголосовали!')),
      );
      return;
    }
    final List<dynamic> options = pollData['options'];
    options[optionIndex]['votes'] = (options[optionIndex]['votes'] ?? 0) + 1;
    votedUsers.add(_phone);
    await FirebaseFirestore.instance.collection('news_feed').doc(docId).update({
      'poll.options': options,
      'poll.voted_users': votedUsers,
      'poll.total_votes': FieldValue.increment(1),
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Ваш голос учтен!'),
          backgroundColor: c.success,
        ),
      );
    }
  }

  void _showCommentsBottomSheet(String postId) {
    final c = context.appColors;
    final TextEditingController commentController = TextEditingController();
    bool isSubmitting = false;
    String? replyToId;
    String? replyToName;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
              left: 16,
              right: 16,
              top: 14,
            ),
            child: FractionallySizedBox(
              heightFactor: 0.85,
              child: Column(
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Комментарии',
                    style: AppTheme.displayStyle(
                      fontSize: 18,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Divider(),
                  Expanded(
                    child: StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance
                          .collection('news_feed')
                          .doc(postId)
                          .collection('comments')
                          .orderBy('created_at', descending: true)
                          .snapshots(),
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return ListView(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            children: const [
                              AppShimmerBox(height: 64),
                              SizedBox(height: 10),
                              AppShimmerBox(height: 64),
                            ],
                          );
                        }
                        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.chat_bubble_outline_rounded,
                                    size: 46, color: c.textSecondary),
                                const SizedBox(height: 12),
                                Text(
                                  'Пока нет комментариев.\nБудьте первым!',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: c.textSecondary),
                                ),
                              ],
                            ),
                          );
                        }

                        final docs = snapshot.data!.docs;
                        final List<QueryDocumentSnapshot> roots = [];
                        final Map<String, List<QueryDocumentSnapshot>> replies =
                            {};

                        for (final doc in docs) {
                          final data = doc.data() as Map<String, dynamic>;
                          final parentId = data['reply_to_id'] as String?;
                          if (parentId == null) {
                            roots.add(doc);
                          } else {
                            replies.putIfAbsent(parentId, () => []).add(doc);
                          }
                        }

                        replies.forEach((key, list) {
                          list.sort((a, b) {
                            final tA = (a.data()
                                as Map<String, dynamic>)['created_at'] as Timestamp?;
                            final tB = (b.data()
                                as Map<String, dynamic>)['created_at'] as Timestamp?;
                            if (tA == null || tB == null) return 0;
                            return tA.compareTo(tB);
                          });
                        });

                        final List<Map<String, dynamic>> flatTree = [];
                        void buildTree(String parentId, int depth) {
                          if (replies.containsKey(parentId)) {
                            for (final reply in replies[parentId]!) {
                              flatTree.add({'doc': reply, 'depth': depth});
                              buildTree(reply.id, depth + 1);
                            }
                          }
                        }

                        for (final root in roots) {
                          flatTree.add({'doc': root, 'depth': 0});
                          buildTree(root.id, 1);
                        }

                        return ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          itemCount: flatTree.length,
                          itemBuilder: (context, index) {
                            final item = flatTree[index];
                            final cDoc = item['doc'] as QueryDocumentSnapshot;
                            final depth = item['depth'] as int;
                            final cData = cDoc.data() as Map<String, dynamic>;

                            final author =
                                (cData['author_name'] ?? 'Пользователь')
                                    .toString();
                            final text = (cData['text'] ?? '').toString();
                            String timeStr = '';
                            if (cData['created_at'] != null) {
                              timeStr = DateFormat('dd.MM HH:mm').format(
                                (cData['created_at'] as Timestamp).toDate(),
                              );
                            }

                            final double leftMargin =
                                (depth * 26.0).clamp(0.0, 78.0);

                            return GestureDetector(
                              onTap: () => setModalState(() {
                                replyToId = cDoc.id;
                                replyToName = author;
                              }),
                              child: Container(
                                margin: EdgeInsets.only(
                                    left: leftMargin, bottom: 8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: c.surfaceSubtle,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: replyToId == cDoc.id
                                        ? c.accent
                                        : c.border,
                                    width: replyToId == cDoc.id ? 1.5 : 1,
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
                                          children: [
                                            if (depth > 0) ...[
                                              Icon(
                                                Icons.subdirectory_arrow_right,
                                                size: 14,
                                                color: c.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                            ],
                                            Text(
                                              author,
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 13,
                                                color: c.accentText,
                                              ),
                                            ),
                                          ],
                                        ),
                                        Text(
                                          timeStr,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: c.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      text,
                                      style: TextStyle(
                                        color: c.textPrimary,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                  if (replyToName != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        color: c.accent.withOpacity(0.12),
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(10)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.reply_rounded,
                              size: 18, color: c.accentText),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Ответ: $replyToName',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13,
                                color: c.accentText,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close,
                                size: 18, color: c.textSecondary),
                            onPressed: () => setModalState(() {
                              replyToId = null;
                              replyToName = null;
                            }),
                          ),
                        ],
                      ),
                    ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12.0, top: 6),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: commentController,
                              decoration: InputDecoration(
                                hintText: replyToName != null
                                    ? 'Написать ответ...'
                                    : 'Написать комментарий...',
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          isSubmitting
                              ? const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                )
                              : Container(
                                  decoration: BoxDecoration(
                                    color: c.accent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: IconButton(
                                    icon: const Icon(Icons.send_rounded,
                                        color: Colors.white, size: 20),
                                    onPressed: () async {
                                      if (commentController.text.trim().isEmpty) {
                                        return;
                                      }
                                      setModalState(() => isSubmitting = true);
                                      try {
                                        final Map<String, dynamic> commentData =
                                            {
                                          'text': commentController.text.trim(),
                                          'author_name':
                                              _clientName ?? 'Клиент',
                                          'created_at':
                                              FieldValue.serverTimestamp(),
                                        };
                                        if (replyToId != null) {
                                          commentData['reply_to_id'] = replyToId;
                                          commentData['reply_to_name'] =
                                              replyToName;
                                        }

                                        await FirebaseFirestore.instance
                                            .collection('news_feed')
                                            .doc(postId)
                                            .collection('comments')
                                            .add(commentData);
                                        await FirebaseFirestore.instance
                                            .collection('news_feed')
                                            .doc(postId)
                                            .update({
                                          'comments_count':
                                              FieldValue.increment(1),
                                        });

                                        commentController.clear();
                                        setModalState(() {
                                          replyToId = null;
                                          replyToName = null;
                                        });
                                      } catch (e) {
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(content: Text('Ошибка: $e')),
                                          );
                                        }
                                      } finally {
                                        setModalState(
                                            () => isSubmitting = false);
                                      }
                                    },
                                  ),
                                ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// Компактная карточка лояльности (бонусы в Exo 2 + прогресс карты заправок).
  Widget _buildLoyaltySummaryCard() {
    if (_phone == null) return const SizedBox.shrink();
    final c = context.appColors;

    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection('clients')
          .doc(_phone)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: AppShimmerBox(height: 92, borderRadius: 12),
          );
        }
        final data = snapshot.data?.data() as Map<String, dynamic>?;
        final int bonuses = getClientBonuses(data);
        final int refills = getClientRefills(data);
        final int cycle = _punchCycle;
        final int progress = refills % cycle;
        final bool freeReady = refills > 0 && progress == 0;
        final int filledCount = freeReady ? cycle : progress;

        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            child: InkWell(
              onTap: () => setState(() => _currentIndex = 1),
              borderRadius: BorderRadius.circular(AppTheme.radiusCard),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border, width: 1),
                ),
                child: Row(
                  children: [
                    // Левая часть — Бонусы в Exo 2
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.stars_rounded,
                                  size: 16, color: c.warning),
                              const SizedBox(width: 5),
                              Text(
                                'Бонусы',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text(
                                '$bonuses',
                                style: AppTheme.displayStyle(
                                  fontSize: 26,
                                  color: c.textPrimary,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'TMT',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
                          ),
                          if (_maxDiscountPercentUI > 0)
                            Text(
                              'Оплата до $_maxDiscountPercentUI%',
                              style: TextStyle(
                                fontSize: 11,
                                color: c.accentText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Container(
                      width: 1,
                      height: 52,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: c.border,
                    ),
                    // Правая часть — Карта заправок
                    Expanded(
                      flex: 6,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: Text(
                                  'Карта заправок',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                              Text(
                                '$filledCount/$cycle',
                                style: AppTheme.displayStyle(
                                  fontSize: 13,
                                  color: freeReady ? c.success : c.accentText,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: List.generate(
                              cycle.clamp(1, 8),
                              (i) => Expanded(
                                child: Container(
                                  height: 7,
                                  margin: EdgeInsets.only(
                                      right: i < cycle - 1 ? 4 : 0),
                                  decoration: BoxDecoration(
                                    color: i < filledCount
                                        ? (freeReady ? c.success : c.accent)
                                        : c.surfaceSubtle,
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: i < filledCount
                                          ? Colors.transparent
                                          : c.border,
                                      width: 0.7,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            freeReady
                                ? 'Бесплатная заправка готова!'
                                : 'Осталось ${cycle - filledCount} до подарка',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: freeReady ? c.success : c.textSecondary,
                              fontWeight: freeReady
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Заметная карточка «Магазин» с живым бейджем корзины (короткий scale-отклик).
  Widget _buildStoreBannerCard() {
    final c = context.appColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: AnimatedBuilder(
        animation: storeCart,
        builder: (_, __) {
          final int count = storeCart.totalCount;
          final double subtotal = storeCart.subtotal;

          return Material(
            color: c.surface,
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            child: InkWell(
              onTap: () => Navigator.push(
                context,
                buildAppPageRoute(const StoreScreen()),
              ),
              borderRadius: BorderRadius.circular(AppTheme.radiusCard),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(
                    color: c.accent.withOpacity(0.45),
                    width: 1.2,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: c.accent.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.storefront_outlined,
                        color: c.accentText,
                        size: 26,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Магазин техники',
                            style: AppTheme.displayStyle(
                              fontSize: 16,
                              color: c.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            count > 0
                                ? 'В корзине: $count шт. • ${formatStorePrice(subtotal)} TMT'
                                : 'Новые и Б/У ПК, принтеры и картриджи',
                            style: TextStyle(
                              fontSize: 12,
                              color: count > 0 ? c.accentText : c.textSecondary,
                              fontWeight: count > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (count > 0)
                      GestureDetector(
                        onTap: () => Navigator.push(
                          context,
                          buildAppPageRoute(const CartScreen()),
                        ),
                        child: TweenAnimationBuilder<double>(
                          key: ValueKey('cart_badge_$count'),
                          tween: Tween(begin: 0.78, end: 1.0),
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutBack,
                          builder: (_, scale, child) =>
                              Transform.scale(scale: scale, child: child),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: c.accent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.shopping_cart_outlined,
                                    color: Colors.white, size: 15),
                                const SizedBox(width: 4),
                                Text(
                                  '$count',
                                  style: AppTheme.displayStyle(
                                    fontSize: 13,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else
                      Icon(Icons.chevron_right_rounded, color: c.textSecondary),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Аккуратная сетка блока «Услуги» (2x2).
  Widget _buildServicesGrid() {
    final c = context.appColors;

    final items = [
      (
        icon: Icons.build_outlined,
        color: c.accent,
        title: 'Вызвать мастера',
        subtitle: 'Ремонт и выезд',
        onTap: () => Navigator.push(
            context, buildAppPageRoute(const CreateOrderScreen())),
      ),
      (
        icon: Icons.receipt_long_outlined,
        color: c.success,
        title: 'Мои заказы',
        subtitle: 'Статусы и история',
        onTap: () =>
            Navigator.push(context, buildAppPageRoute(const MyOrdersScreen())),
      ),
      (
        icon: Icons.miscellaneous_services_outlined,
        color: c.warning,
        title: 'Прайс и услуги',
        subtitle: 'Каталог работ',
        onTap: () => Navigator.push(
            context, buildAppPageRoute(const ServicesCatalogScreen())),
      ),
      (
        icon: Icons.support_agent_rounded,
        color: c.accentText,
        title: 'Поддержка',
        subtitle: 'Чат с сервисом',
        onTap: () => Navigator.push(
            context, buildAppPageRoute(const SupportChatScreen())),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Услуги',
            style: AppTheme.displayStyle(fontSize: 17, color: c.textPrimary),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: items.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.95,
            ),
            itemBuilder: (_, idx) {
              final it = items[idx];
              return Material(
                color: c.surface,
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                child: InkWell(
                  onTap: it.onTap,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(color: c.border, width: 1),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: it.color.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(it.icon, color: it.color, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                it.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13,
                                  color: c.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                it.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNewsFeed() {
    final c = context.appColors;
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('news_feed').snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                AppShimmerBox(height: 150, borderRadius: 12),
                SizedBox(height: 12),
                AppShimmerBox(height: 120, borderRadius: 12),
              ],
            ),
          );
        }
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
          return const SizedBox.shrink();
        }

        final List<QueryDocumentSnapshot> rawDocs = snapshot.data!.docs.toList();
        rawDocs.sort((a, b) {
          final dataA = a.data() as Map<String, dynamic>;
          final dataB = b.data() as Map<String, dynamic>;
          final Timestamp? timeA = dataA['created_at'] as Timestamp?;
          final Timestamp? timeB = dataB['created_at'] as Timestamp?;
          if (timeA == null && timeB == null) return 0;
          if (timeA == null) return 1;
          if (timeB == null) return -1;
          return timeB.compareTo(timeA);
        });

        final docs = rawDocs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          if (data.containsKey('is_active') && data['is_active'] == false) {
            return false;
          }
          return true;
        }).toList();

        if (docs.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Text(
                'События и акции',
                style: AppTheme.displayStyle(fontSize: 17, color: c.textPrimary),
              ),
            ),
            const SizedBox(height: 10),
            ...docs.map((doc) {
              final data = doc.data() as Map<String, dynamic>;
              final type = (data['type'] ?? 'Новость').toString();
              final title = (data['title'] ?? 'Без заголовка').toString();
              final content = (data['content'] ?? '').toString();
              final imageBase64 = data['image_base64'];

              final allowLikes = data['allow_likes'] ?? true;
              final allowComments = data['allow_comments'] ?? true;
              final likesCount = data['likes_count'] ?? 0;
              final commentsCount = data['comments_count'] ?? 0;

              final likedBy = data['liked_by'] as List<dynamic>? ?? [];
              final isLikedByMe = _phone != null && likedBy.contains(_phone);

              final poll = data['poll'] as Map<String, dynamic>?;
              final hasPoll = poll != null;
              final hasVoted = hasPoll &&
                  _phone != null &&
                  (poll['voted_users'] as List<dynamic>? ?? [])
                      .contains(_phone);

              String dateStr = 'Недавно';
              if (data['created_at'] != null) {
                final dt = (data['created_at'] as Timestamp).toDate();
                dateStr = DateFormat('dd.MM').format(dt);
              }

              final StatusBadgeTone typeTone = type == 'Акция'
                  ? StatusBadgeTone.warning
                  : (type == 'Конкурс'
                      ? StatusBadgeTone.success
                      : StatusBadgeTone.inProgress);

              return Container(
                margin: const EdgeInsets.only(left: 16, right: 16, bottom: 14),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border, width: 1),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          StatusBadge(
                            label: type,
                            tone: typeTone,
                            compact: true,
                          ),
                          Text(
                            dateStr,
                            style: TextStyle(
                              color: c.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (imageBase64 != null &&
                        imageBase64.toString().isNotEmpty)
                      Image.memory(
                        base64Decode(imageBase64.toString()),
                        width: double.infinity,
                        height: 190,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    Padding(
                      padding: const EdgeInsets.all(14.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: AppTheme.displayStyle(
                              fontSize: 16,
                              color: c.textPrimary,
                            ),
                          ),
                          if (content.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              content,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.45,
                                color: c.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (hasPoll)
                      Container(
                        margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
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
                              (poll['question'] ?? 'Опрос').toString(),
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 14,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 10),
                            ...(poll['options'] as List<dynamic>)
                                .asMap()
                                .entries
                                .map((entry) {
                              final int idx = entry.key;
                              final Map<String, dynamic> opt = entry.value;
                              final int votes = opt['votes'] ?? 0;
                              final int total = poll['total_votes'] ?? 0;
                              final double percent =
                                  total == 0 ? 0 : votes / total;

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: hasVoted
                                    ? Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                opt['text'].toString(),
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  color: c.textPrimary,
                                                ),
                                              ),
                                              Text(
                                                '${(percent * 100).toStringAsFixed(1)}%',
                                                style: AppTheme.displayStyle(
                                                  fontSize: 12,
                                                  color: c.accentText,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 4),
                                          LinearProgressIndicator(
                                            value: percent,
                                            backgroundColor: c.border,
                                            color: c.accent,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                        ],
                                      )
                                    : OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          minimumSize:
                                              const Size(double.infinity, 40),
                                        ),
                                        onPressed: () =>
                                            _voteInPoll(doc.id, poll, idx),
                                        child: Text(opt['text'].toString()),
                                      ),
                              );
                            }),
                            if (hasVoted)
                              Padding(
                                padding: const EdgeInsets.only(top: 4.0),
                                child: Text(
                                  'Всего голосов: ${poll['total_votes']}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Container(
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: c.border)),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (allowLikes)
                            TextButton.icon(
                              onPressed: () => _toggleLike(doc.id, likedBy),
                              icon: Icon(
                                isLikedByMe
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                size: 19,
                                color: isLikedByMe ? c.danger : c.textSecondary,
                              ),
                              label: Text(
                                '$likesCount',
                                style: TextStyle(
                                  color:
                                      isLikedByMe ? c.danger : c.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                          if (allowComments)
                            TextButton.icon(
                              onPressed: () => _showCommentsBottomSheet(doc.id),
                              icon: Icon(
                                Icons.chat_bubble_outline_rounded,
                                size: 18,
                                color: c.accentText,
                              ),
                              label: Text(
                                'Комментарии${commentsCount > 0 ? ' ($commentsCount)' : ''}',
                                style: TextStyle(color: c.accentText),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        );
      },
    );
  }

  Widget _buildDrawer() {
    final c = context.appColors;
    return Drawer(
      backgroundColor: c.surface,
      child: SafeArea(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: c.surfaceSubtle,
                border: Border(bottom: BorderSide(color: c.border)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const BrandMonogram(height: 26, showWordmark: true),
                  const SizedBox(height: 14),
                  Text(
                    _clientName ?? 'Клиент',
                    style: AppTheme.displayStyle(
                      fontSize: 16,
                      color: c.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _phone ?? '',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.star_outline_rounded, color: c.warning),
              title: Text('Отзывы клиентов',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: c.textPrimary)),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                    context, buildAppPageRoute(const ReviewsScreen()));
              },
            ),
            ListTile(
              leading: Icon(Icons.info_outline_rounded, color: c.accentText),
              title: Text('О нас',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: c.textPrimary)),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, buildAppPageRoute(const AboutScreen()));
              },
            ),
            ListTile(
              leading: Icon(Icons.location_on_outlined, color: c.success),
              title: Text('Контакты и Карта',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: c.textPrimary)),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(
                    context, buildAppPageRoute(const ContactsScreen()));
              },
            ),
            ListTile(
              leading: Icon(Icons.help_outline_rounded, color: c.textSecondary),
              title: Text('Частые вопросы (FAQ)',
                  style: TextStyle(
                      fontWeight: FontWeight.w600, color: c.textPrimary)),
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, buildAppPageRoute(const FaqScreen()));
              },
            ),
            const Divider(),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: c.danger),
              title: Text('Выйти',
                  style:
                      TextStyle(color: c.danger, fontWeight: FontWeight.w600)),
              onTap: () => _forceLogout('Вы вышли из аккаунта'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeTab() {
    final c = context.appColors;
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.only(bottom: 100),
          children: [
            // 1. Активный заказ и незакрытый долг (если есть)
            if (_phone != null)
              StreamBuilder<QuerySnapshot>(
                stream: FirebaseFirestore.instance
                    .collection('orders')
                    .where('phone', isEqualTo: _phone)
                    .where('status', whereIn: [
                  'new',
                  'awaiting_approval',
                  'in_progress',
                  'completed'
                ]).snapshots(),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) return const SizedBox.shrink();

                  double totalClientDebt = 0;
                  int debtOrdersCount = 0;
                  for (final doc in snapshot.data!.docs) {
                    final d = doc.data() as Map<String, dynamic>;
                    if (d['status'] == 'completed') {
                      final debt = getOrderDebt(d);
                      if (debt > 0) {
                        totalClientDebt += debt;
                        debtOrdersCount++;
                      }
                    }
                  }

                  final docs = snapshot.data!.docs.where((doc) {
                    final data = doc.data() as Map<String, dynamic>;
                    if (data['status'] == 'completed' &&
                        (data['is_reviewed'] == true ||
                            data['is_just_delayed'] == true)) {
                      return false;
                    }
                    return true;
                  }).toList();

                  if (docs.isEmpty && totalClientDebt <= 0) {
                    return const SizedBox.shrink();
                  }

                  return Column(
                    children: [
                      if (totalClientDebt > 0)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                          child: Material(
                            color: c.danger.withOpacity(
                                context.isDarkMode ? 0.16 : 0.08),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            child: InkWell(
                              onTap: () => Navigator.push(
                                context,
                                buildAppPageRoute(const MyOrdersScreen()),
                              ),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                      AppTheme.radiusCard),
                                  border: Border.all(
                                      color: c.danger.withOpacity(0.55),
                                      width: 1.2),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: c.danger.withOpacity(0.16),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(Icons.warning_amber_rounded,
                                          color: c.danger),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Незакрытый долг',
                                            style: TextStyle(
                                              color: c.danger,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            '${formatOrderAmount(totalClientDebt)} TMT (заказов: $debtOrdersCount)',
                                            style: AppTheme.displayStyle(
                                              fontSize: 16,
                                              color: c.textPrimary,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(Icons.chevron_right_rounded,
                                        color: c.danger),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ...docs.map((doc) {
                        final data = doc.data() as Map<String, dynamic>;
                        final String status =
                            (data['status'] ?? 'new').toString();
                        final bool isFromStore = data['is_from_store'] == true;
                        final String title = isFromStore
                            ? 'Заказ из магазина'
                            : (data['device_type'] ?? 'Заявка на ремонт')
                                .toString();
                        final String problem =
                            (data['problem'] ?? '').toString().trim();

                        return Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Material(
                            color: c.surface,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            child: InkWell(
                              onTap: () {
                                if (status != 'completed') {
                                  Navigator.push(
                                    context,
                                    buildAppPageRoute(const MyOrdersScreen()),
                                  );
                                }
                              },
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                      AppTheme.radiusCard),
                                  border: Border.all(
                                    color: status == 'awaiting_approval'
                                        ? c.warning
                                        : c.border,
                                    width:
                                        status == 'awaiting_approval' ? 1.4 : 1,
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
                                        const Spacer(),
                                        if (status != 'completed')
                                          Icon(Icons.chevron_right_rounded,
                                              size: 20, color: c.textSecondary),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      title,
                                      style: AppTheme.displayStyle(
                                        fontSize: 15,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                    if (problem.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        problem,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                    ],
                                    if (status == 'completed') ...[
                                      const SizedBox(height: 12),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: AppButton(
                                              label: 'Оставить отзыв',
                                              icon: Icons.star_rounded,
                                              minHeight: 42,
                                              onPressed: () =>
                                                  _showReviewDialog(doc, data),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          IconButton(
                                            tooltip: 'Скрыть',
                                            icon: Icon(Icons.close_rounded,
                                                color: c.textSecondary),
                                            onPressed: () async {
                                              await doc.reference
                                                  .update({'is_reviewed': true});
                                            },
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  );
                },
              ),

            // 2. Карточка лояльности (бонусы + карта заправок)
            _buildLoyaltySummaryCard(),

            // 3. Карточка «Магазин» с живым бейджем корзины
            _buildStoreBannerCard(),

            // 4. Сетка блока «Услуги»
            _buildServicesGrid(),

            // 5. Лента событий и акций
            const SizedBox(height: 20),
            _buildNewsFeed(),
          ],
        ),

        // Кнопка чата с бейджем непрочитанных
        if (_phone != null)
          Positioned(
            bottom: 20,
            right: 16,
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('chat_rooms')
                  .where('participants', arrayContains: _phone)
                  .snapshots(),
              builder: (context, snapshot) {
                int unread = 0;
                if (snapshot.hasData) {
                  for (final doc in snapshot.data!.docs) {
                    final data = doc.data() as Map<String, dynamic>;
                    if ((data['unread_count'] as int? ?? 0) > 0 &&
                        data['last_sender'] != _phone) {
                      unread += (data['unread_count'] as int);
                    }
                  }
                }
                return Badge(
                  isLabelVisible: unread > 0,
                  label: Text(unread.toString()),
                  offset: const Offset(-4, -4),
                  backgroundColor: c.danger,
                  child: FloatingActionButton(
                    heroTag: 'chat_btn',
                    onPressed: () => Navigator.push(
                      context,
                      buildAppPageRoute(const SupportChatScreen()),
                    ),
                    backgroundColor: c.accent,
                    foregroundColor: Colors.white,
                    child: const Icon(Icons.chat_bubble_outline_rounded),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final isDark = context.isDarkMode;

    if (_phone == null || _isLoading) {
      return Scaffold(
        backgroundColor: c.background,
        body: Center(child: CircularProgressIndicator(color: c.accent)),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      drawer: _buildDrawer(),
      appBar: AppBar(
        title: _currentIndex == 0
            ? const BrandMonogram(height: 22, showWordmark: true)
            : Text(
                'Профиль',
                style: AppTheme.displayStyle(fontSize: 19, color: c.textPrimary),
              ),
        actions: [
          IconButton(
            tooltip: isDark ? 'Светлая тема' : 'Тёмная тема',
            icon: Icon(
              isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
              color: isDark ? c.warning : c.textPrimary,
              size: 21,
            ),
            onPressed: _toggleTheme,
          ),
          IconButton(
            tooltip: 'Уведомления',
            icon: Icon(Icons.notifications_none_rounded, color: c.textPrimary),
            onPressed: () {
              Navigator.push(
                context,
                buildAppPageRoute(const NotificationsScreen()),
              );
            },
          ),
          IconButton(
            tooltip: 'Профиль',
            icon: Icon(
              _currentIndex == 1
                  ? Icons.person_rounded
                  : Icons.person_outline_rounded,
              color: _currentIndex == 1 ? c.accentText : c.textPrimary,
            ),
            onPressed: () => setState(() => _currentIndex = 1),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: IndexedStack(
        index: _currentIndex,
        children: [
          _buildHomeTab(),
          ProfileScreen(
            phone: _phone!,
            maxDiscountPercent: _maxDiscountPercentUI,
          ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.surface,
          border: Border(top: BorderSide(color: c.border, width: 1)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 62,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _currentIndex = 0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _currentIndex == 0
                              ? Icons.home_rounded
                              : Icons.home_outlined,
                          color: _currentIndex == 0
                              ? c.accentText
                              : c.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Главная',
                          style: TextStyle(
                            fontSize: 11,
                            color: _currentIndex == 0
                                ? c.accentText
                                : c.textSecondary,
                            fontWeight: _currentIndex == 0
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: InkWell(
                      onTap: _showCreateActionSheet,
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: 48,
                        height: 44,
                        decoration: BoxDecoration(
                          color: c.accent,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _currentIndex = 1),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          _currentIndex == 1
                              ? Icons.person_rounded
                              : Icons.person_outline_rounded,
                          color: _currentIndex == 1
                              ? c.accentText
                              : c.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Профиль',
                          style: TextStyle(
                            fontSize: 11,
                            color: _currentIndex == 1
                                ? c.accentText
                                : c.textSecondary,
                            fontWeight: _currentIndex == 1
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
