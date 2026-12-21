import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:intl/intl.dart';

import 'screens/my_orders_screen.dart';
import 'screens/create_order_screen.dart';
import 'login_screen.dart';
import 'screens/support_chat_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/notifications_screen.dart';
import 'screens/store_screen.dart'; 

import 'screens/reviews_screen.dart'; 
import 'screens/about_screen.dart'; 
import 'screens/contacts_screen.dart'; 
import 'screens/faq_screen.dart'; 
import 'utils/debt_helper.dart';
import 'utils/loyalty_helper.dart';

const String CURRENT_APP_VERSION = "1.0.0";

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key}) : super(key: key);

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
      });
    }
  }

  Future<void> _addBonusHistory(String phone, int amount, String description) async {
    await FirebaseFirestore.instance.collection('clients').doc(phone).collection('bonus_history').add({
      'amount': amount,
      'description': description,
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _checkForUpdates() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('settings').doc('app_info').get();
      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        final latestVersion = data['latest_version'] as String?;
        final downloadUrl = data['download_url'] as String?;
        final forceUpdate = data['force_update'] as bool? ?? false;

        if (latestVersion != null && latestVersion != CURRENT_APP_VERSION && downloadUrl != null && downloadUrl.isNotEmpty) {
          _showUpdateDialog(downloadUrl, forceUpdate);
        }
      }
    } catch (e) {}
  }

  void _showUpdateDialog(String downloadUrl, bool forceUpdate) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      barrierDismissible: !forceUpdate,
      builder: (context) {
        return PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            title: Row(children: [Icon(Icons.system_update, color: isDark ? Colors.blue[300] : Colors.blue), const SizedBox(width: 8), Text('Обновление', style: TextStyle(color: isDark ? Colors.white : Colors.black87))]),
            content: Text(forceUpdate ? 'Вышла важная новая версия!' : 'Доступна новая версия приложения.', style: TextStyle(color: isDark ? Colors.white70 : Colors.black54)),
            actions: [
              if (!forceUpdate) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Позже', style: TextStyle(color: Colors.grey))),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.blue[600]),
                onPressed: () async {
                  final uri = Uri.parse(downloadUrl);
                  if (await canLaunchUrl(uri)) await launchUrl(uri, mode: LaunchMode.externalApplication);
                },
                child: const Text('Скачать', style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        );
      }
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Вам зачислено $claimed подарочных бонусов от друзей! 🎉'),
          backgroundColor: Colors.green,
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

      if (welcomePoints > 0) await _addBonusHistory(_phone!, welcomePoints, 'Приветственный бонус 🎁');
    }
  }

  void _listenToBanHammer() {
    _userSubscription = FirebaseFirestore.instance.collection('clients').doc(_phone).snapshots().listen((snapshot) {
      if (!snapshot.exists) {
        _forceLogout('Ваш аккаунт был удален.');
      } else {
        final data = snapshot.data() as Map<String, dynamic>;
        if (data['is_approved'] == false) _forceLogout('Ваш доступ приостановлен.');
      }
    });
  }

  Future<void> _forceLogout(String message) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    _userSubscription?.cancel();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), backgroundColor: Colors.red[800]));
    Navigator.pushReplacement(context, MaterialPageRoute(builder: (context) => const LoginScreen()));
  }

  Future<void> _setupPushNotifications() async {
    FirebaseMessaging messaging = FirebaseMessaging.instance;
    await messaging.requestPermission();
    String? token = await messaging.getToken();
    if (token != null && _phone != null) {
      await FirebaseFirestore.instance.collection('clients').doc(_phone).set({'fcm_token': token}, SetOptions(merge: true));
    }
    await messaging.subscribeToTopic('all_users');

    // ДОБАВЛЕНО: Перехват пушей, когда приложение открыто на экране!
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      HapticFeedback.heavyImpact(); // Вибрация
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(message.notification?.title ?? 'Новое уведомление!', style: const TextStyle(fontWeight: FontWeight.bold)),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Colors.blueGrey[800],
            duration: const Duration(seconds: 4),
          )
        );
      }
    });
  }

  void _showCreateActionSheet() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Container(
          decoration: BoxDecoration(color: Theme.of(context).cardColor, borderRadius: const BorderRadius.vertical(top: Radius.circular(24))),
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(width: 40, height: 4, margin: const EdgeInsets.only(bottom: 24), decoration: BoxDecoration(color: isDark ? Colors.grey[700] : Colors.grey[300], borderRadius: BorderRadius.circular(10))),
                Text('Что вы хотите сделать?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                const SizedBox(height: 24),
                
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), tileColor: isDark ? Colors.red[900]?.withOpacity(0.3) : Colors.red[50],
                  leading: CircleAvatar(backgroundColor: isDark ? Colors.red[900]?.withOpacity(0.5) : Colors.red[100], child: Icon(Icons.sos, color: isDark ? Colors.red[300] : Colors.red[700])),
                  title: Text('Вызвать мастера / SOS', style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                  subtitle: Text('Сломалось устройство? Оставьте заявку', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54)),
                  onTap: () { 
                    Navigator.pop(context); 
                    Navigator.push(context, MaterialPageRoute(builder: (context) => const CreateOrderScreen())); 
                  },
                ),
                const SizedBox(height: 12),

                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), tileColor: isDark ? Colors.orange[900]?.withOpacity(0.3) : Colors.orange[50],
                  leading: CircleAvatar(backgroundColor: isDark ? Colors.orange[900]?.withOpacity(0.5) : Colors.orange[100], child: Icon(Icons.shopping_bag, color: isDark ? Colors.orange[300] : Colors.orange[700])),
                  title: Text('Магазин техники', style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                  subtitle: Text('Новые и Б/У устройства', style: TextStyle(fontSize: 12, color: isDark ? Colors.white70 : Colors.black54)),
                  onTap: () { 
                    Navigator.pop(context); 
                    Navigator.push(context, MaterialPageRoute(builder: (context) => const StoreScreen())); 
                  },
                ),
              ],
            ),
          ),
        );
      }
    );
  }

  void _showReviewDialog(QueryDocumentSnapshot order, Map<String, dynamic> data) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
            backgroundColor: Theme.of(context).cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Оцените работу', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: isDark ? Colors.white : Colors.black87), textAlign: TextAlign.center),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Насколько вы довольны ремонтом?', style: TextStyle(fontSize: 13, color: isDark ? Colors.white70 : Colors.blueGrey)),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(5, (index) {
                    return IconButton(
                      iconSize: 36,
                      icon: Icon(index < rating ? Icons.star_rounded : Icons.star_border_rounded, color: Colors.orangeAccent),
                      onPressed: () => setStateDialog(() => rating = index + 1),
                    );
                  }),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: commentController,
                  maxLines: 3,
                  style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                  decoration: InputDecoration(
                    hintText: 'Напишите пару слов...',
                    hintStyle: TextStyle(color: isDark ? Colors.white54 : Colors.black54),
                    filled: true, fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  ),
                ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  title: Text('Оставить анонимно', style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black87)),
                  value: isAnonymous, dense: true, contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading, activeColor: isDark ? Colors.blueGrey[300] : Colors.blueGrey,
                  onChanged: (val) => setStateDialog(() => isAnonymous = val ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Отмена', style: TextStyle(color: Colors.grey))),
              isSubmitting 
                ? const CircularProgressIndicator()
                : ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.blue[600]),
                    onPressed: () async {
                      setStateDialog(() => isSubmitting = true);
                      
                      String clientName = data['client_name'] ?? 'Клиент';
                      if (isAnonymous) {
                         clientName = clientName.length > 2 ? '${clientName.substring(0, 1)}***' : 'Аноним';
                      }

                      try {
                        await FirebaseFirestore.instance.collection('reviews').add({
                          'rating': rating,
                          'text': commentController.text.trim(),
                          'author_name': clientName,
                          'device_type': data['device_type'] ?? 'Устройство',
                          'created_at': FieldValue.serverTimestamp(),
                          'is_approved': false, 
                        });

                        await order.reference.update({'is_reviewed': true, 'review_rating': rating});

                        if (mounted) {
                           Navigator.pop(ctx);
                           ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Отзыв отправлен!'), backgroundColor: Colors.green));
                        }
                      } catch(e) {
                         setStateDialog(() => isSubmitting = false);
                         if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ошибка: $e'), backgroundColor: Colors.red));
                      }
                    },
                    child: const Text('Отправить', style: TextStyle(color: Colors.white)),
                  ),
            ],
          );
        }
      ),
    );
  }

  Map<String, dynamic> _getStatusInfo(String status) {
    switch (status) {
      case 'new': return {'text': 'Принята, ожидайте', 'color': Colors.blue, 'icon': Icons.access_time_filled};
      case 'awaiting_approval': return {'text': 'Требует ответа!', 'color': Colors.orange, 'icon': Icons.notification_important};
      case 'in_progress': return {'text': 'В ремонте', 'color': Colors.teal, 'icon': Icons.handyman};
      case 'completed': return {'text': 'Завершен!', 'color': Colors.green, 'icon': Icons.check_circle};
      default: return {'text': 'Обработка...', 'color': Colors.grey, 'icon': Icons.info};
    }
  }

  Future<void> _toggleLike(String docId, List<dynamic> likedBy) async {
    if (_phone == null) return;
    final docRef = FirebaseFirestore.instance.collection('news_feed').doc(docId);
    if (likedBy.contains(_phone)) {
      await docRef.update({'liked_by': FieldValue.arrayRemove([_phone]), 'likes_count': FieldValue.increment(-1)});
    } else {
      await docRef.update({'liked_by': FieldValue.arrayUnion([_phone]), 'likes_count': FieldValue.increment(1)});
    }
  }

  Future<void> _voteInPoll(String docId, Map<String, dynamic> pollData, int optionIndex) async {
    if (_phone == null) return;
    List<dynamic> votedUsers = pollData['voted_users'] ?? [];
    if (votedUsers.contains(_phone)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Вы уже проголосовали!')));
      return; 
    }
    List<dynamic> options = pollData['options'];
    options[optionIndex]['votes'] = (options[optionIndex]['votes'] ?? 0) + 1;
    votedUsers.add(_phone);
    await FirebaseFirestore.instance.collection('news_feed').doc(docId).update({
      'poll.options': options, 'poll.voted_users': votedUsers, 'poll.total_votes': FieldValue.increment(1),
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ваш голос учтен!'), backgroundColor: Colors.green));
  }

  void _showCommentsBottomSheet(String postId, bool isDark) {
    final TextEditingController commentController = TextEditingController();
    bool isSubmitting = false;
    String? replyToId;
    String? replyToName;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, left: 16, right: 16, top: 16),
            child: FractionallySizedBox(
              heightFactor: 0.85, 
              child: Column(
                children: [
                  Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey[400], borderRadius: BorderRadius.circular(2))),
                  const SizedBox(height: 16),
                  Text('Комментарии', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                  const Divider(),
                  Expanded(
                    child: StreamBuilder<QuerySnapshot>(
                      stream: FirebaseFirestore.instance.collection('news_feed').doc(postId).collection('comments').orderBy('created_at', descending: true).snapshots(),
                      builder: (context, snapshot) {
                        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
                        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
                          return Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.chat_bubble_outline, size: 48, color: Colors.grey[400]),
                                const SizedBox(height: 16),
                                Text('Пока нет комментариев.\nБудьте первым!', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey[500])),
                              ],
                            ),
                          );
                        }

                        final docs = snapshot.data!.docs;
                        List<QueryDocumentSnapshot> roots = [];
                        Map<String, List<QueryDocumentSnapshot>> replies = {};

                        for (var doc in docs) {
                          final data = doc.data() as Map<String, dynamic>;
                          final parentId = data['reply_to_id'] as String?;
                          if (parentId == null) { roots.add(doc); } else { replies.putIfAbsent(parentId, () => []).add(doc); }
                        }

                        replies.forEach((key, list) {
                          list.sort((a, b) {
                            final tA = (a.data() as Map<String, dynamic>)['created_at'] as Timestamp?;
                            final tB = (b.data() as Map<String, dynamic>)['created_at'] as Timestamp?;
                            if (tA == null || tB == null) return 0;
                            return tA.compareTo(tB); 
                          });
                        });

                        List<Map<String, dynamic>> flatTree = [];
                        void buildTree(String parentId, int depth) {
                          if (replies.containsKey(parentId)) {
                            for (var reply in replies[parentId]!) {
                              flatTree.add({'doc': reply, 'depth': depth});
                              buildTree(reply.id, depth + 1);
                            }
                          }
                        }

                        for (var root in roots) {
                          flatTree.add({'doc': root, 'depth': 0});
                          buildTree(root.id, 1);
                        }

                        return ListView.builder(
                          itemCount: flatTree.length,
                          itemBuilder: (context, index) {
                            final item = flatTree[index];
                            final cDoc = item['doc'] as QueryDocumentSnapshot;
                            final depth = item['depth'] as int;
                            final cData = cDoc.data() as Map<String, dynamic>;
                            
                            final author = cData['author_name'] ?? 'Пользователь';
                            final text = cData['text'] ?? '';
                            String timeStr = '';
                            if (cData['created_at'] != null) timeStr = DateFormat('dd.MM HH:mm').format((cData['created_at'] as Timestamp).toDate());

                            double leftMargin = depth * 30.0;
                            if (leftMargin > 90.0) leftMargin = 90.0;

                            return GestureDetector(
                              onTap: () => setModalState(() { replyToId = cDoc.id; replyToName = author; }),
                              child: Container(
                                margin: EdgeInsets.only(left: leftMargin, bottom: 8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isDark ? Colors.grey[800] : Colors.grey[100],
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: replyToId == cDoc.id ? Colors.blue : Colors.transparent, width: 1.5)
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Row(
                                          children: [
                                            if (depth > 0) const Icon(Icons.subdirectory_arrow_right, size: 14, color: Colors.blueGrey),
                                            if (depth > 0) const SizedBox(width: 4),
                                            Text(author, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? Colors.blue[300] : Colors.blue[700])),
                                          ],
                                        ),
                                        Text(timeStr, style: TextStyle(fontSize: 11, color: Colors.grey[500])),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(text, style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontSize: 14)),
                                  ],
                                ),
                              ),
                            );
                          }
                        );
                      }
                    )
                  ),
                  
                  if (replyToName != null)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      decoration: BoxDecoration(color: isDark ? Colors.grey[800] : Colors.blue[50], borderRadius: const BorderRadius.vertical(top: Radius.circular(12))),
                      child: Row(
                        children: [
                          const Icon(Icons.reply, color: Colors.blue),
                          const SizedBox(width: 8),
                          Expanded(child: Text('Ответ пользователю: $replyToName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.blue))),
                          IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setModalState(() { replyToId = null; replyToName = null; }))
                        ],
                      ),
                    ),

                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12.0, top: 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: commentController,
                              style: TextStyle(color: isDark ? Colors.white : Colors.black87),
                              decoration: InputDecoration(
                                hintText: replyToName != null ? 'Написать ответ...' : 'Написать комментарий...',
                                hintStyle: TextStyle(color: isDark ? Colors.white54 : Colors.grey),
                                filled: true, fillColor: isDark ? Colors.grey[800] : Colors.grey[200],
                                border: OutlineInputBorder(borderRadius: replyToName != null ? const BorderRadius.vertical(bottom: Radius.circular(16)) : BorderRadius.circular(24), borderSide: BorderSide.none),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          isSubmitting 
                            ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                            : CircleAvatar(
                                backgroundColor: Colors.blue[600],
                                child: IconButton(
                                  icon: const Icon(Icons.send, color: Colors.white, size: 20),
                                  onPressed: () async {
                                    if (commentController.text.trim().isEmpty) return;
                                    setModalState(() => isSubmitting = true);
                                    try {
                                      Map<String, dynamic> commentData = {
                                        'text': commentController.text.trim(),
                                        'author_name': _clientName ?? 'Клиент',
                                        'created_at': FieldValue.serverTimestamp(),
                                      };
                                      if (replyToId != null) {
                                        commentData['reply_to_id'] = replyToId;
                                        commentData['reply_to_name'] = replyToName;
                                      }

                                      await FirebaseFirestore.instance.collection('news_feed').doc(postId).collection('comments').add(commentData);
                                      await FirebaseFirestore.instance.collection('news_feed').doc(postId).update({'comments_count': FieldValue.increment(1)});
                                      
                                      commentController.clear();
                                      setModalState(() { replyToId = null; replyToName = null; });
                                    } catch (e) {
                                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ошибка: $e')));
                                    } finally {
                                      setModalState(() => isSubmitting = false);
                                    }
                                  }
                                )
                              )
                        ],
                      ),
                    )
                  )
                ],
              )
            )
          );
        }
      )
    );
  }

  Widget _buildNewsFeed(bool isDark) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance.collection('news_feed').snapshots(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()));
        if (!snapshot.hasData || snapshot.data!.docs.isEmpty) return const SizedBox.shrink(); 

        List<QueryDocumentSnapshot> rawDocs = snapshot.data!.docs;
        rawDocs.sort((a, b) {
          final dataA = a.data() as Map<String, dynamic>;
          final dataB = b.data() as Map<String, dynamic>;
          Timestamp? timeA = dataA['created_at'] as Timestamp?;
          Timestamp? timeB = dataB['created_at'] as Timestamp?;
          if (timeA == null && timeB == null) return 0;
          if (timeA == null) return 1;
          if (timeB == null) return -1;
          return timeB.compareTo(timeA); 
        });

        final docs = rawDocs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          if (data.containsKey('is_active') && data['is_active'] == false) return false; 
          return true; 
        }).toList();
        
        if (docs.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Text('События и Акции', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: isDark ? Colors.white70 : Colors.blueGrey)),
            ),
            const SizedBox(height: 12),
            ...docs.map((doc) {
              final data = doc.data() as Map<String, dynamic>;
              final type = data['type'] ?? 'Новость';
              final title = data['title'] ?? 'Без заголовка';
              final content = data['content'] ?? '';
              final imageBase64 = data['image_base64'];
              
              final allowLikes = data['allow_likes'] ?? true;
              final allowComments = data['allow_comments'] ?? true;
              
              final likesCount = data['likes_count'] ?? 0;
              final commentsCount = data['comments_count'] ?? 0;

              final likedBy = data['liked_by'] as List<dynamic>? ?? [];
              final isLikedByMe = _phone != null && likedBy.contains(_phone);
              
              final poll = data['poll'] as Map<String, dynamic>?;
              final hasPoll = poll != null;
              final hasVoted = hasPoll && _phone != null && (poll['voted_users'] as List<dynamic>? ?? []).contains(_phone);

              String dateStr = 'Недавно';
              if (data['created_at'] != null) {
                final dt = (data['created_at'] as Timestamp).toDate();
                dateStr = DateFormat('dd.MM').format(dt);
              }

              return Container(
                margin: const EdgeInsets.only(left: 16, right: 16, bottom: 20),
                decoration: BoxDecoration(
                  color: Theme.of(context).cardColor,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 5))],
                  border: Border.all(color: isDark ? Colors.grey[800]! : Colors.transparent)
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(color: type == 'Акция' ? Colors.orange[100] : (type == 'Конкурс' ? Colors.pink[100] : Colors.blue[100]), borderRadius: BorderRadius.circular(8)),
                            child: Text(type, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: type == 'Акция' ? Colors.orange[900] : (type == 'Конкурс' ? Colors.pink[900] : Colors.blue[900]))),
                          ),
                          Text(dateStr, style: TextStyle(color: Colors.grey[500], fontSize: 12)),
                        ],
                      ),
                    ),

                    if (imageBase64 != null && imageBase64.toString().isNotEmpty)
                      Image.memory(base64Decode(imageBase64), width: double.infinity, height: 200, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => const SizedBox(height: 50, child: Center(child: Text('Ошибка фото')))),
                    
                    Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                          const SizedBox(height: 8),
                          Text(content, style: TextStyle(fontSize: 14, height: 1.4, color: isDark ? Colors.grey[300] : Colors.black87)),
                        ],
                      ),
                    ),

                    if (hasPoll)
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: isDark ? Colors.grey[800] : Colors.grey[100], borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(poll['question'] ?? 'Опрос', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: isDark ? Colors.white : Colors.black87)),
                            const SizedBox(height: 12),
                            ...(poll['options'] as List<dynamic>).asMap().entries.map((entry) {
                              int idx = entry.key;
                              Map<String, dynamic> opt = entry.value;
                              int votes = opt['votes'] ?? 0;
                              int total = poll['total_votes'] ?? 0;
                              double percent = total == 0 ? 0 : votes / total;

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: hasVoted
                                  ? Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Text(opt['text'], style: TextStyle(fontSize: 13, color: isDark ? Colors.white70 : Colors.black87)),
                                            Text('${(percent * 100).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        LinearProgressIndicator(value: percent, backgroundColor: Colors.grey[300], color: Colors.deepPurple, borderRadius: BorderRadius.circular(4)),
                                      ],
                                    )
                                  : OutlinedButton(
                                      style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 40), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                                      onPressed: () => _voteInPoll(doc.id, poll, idx),
                                      child: Text(opt['text']),
                                    ),
                              );
                            }).toList(),
                            if (hasVoted)
                              Padding(padding: const EdgeInsets.only(top: 8.0), child: Text('Всего голосов: ${poll['total_votes']}', style: TextStyle(fontSize: 12, color: Colors.grey[500])))
                          ],
                        ),
                      ),

                    Container(
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: isDark ? Colors.grey[800]! : Colors.grey[200]!))),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (allowLikes)
                            TextButton.icon(
                              onPressed: () => _toggleLike(doc.id, likedBy),
                              icon: Icon(isLikedByMe ? Icons.favorite : Icons.favorite_border, color: isLikedByMe ? Colors.red : Colors.grey),
                              label: Text('$likesCount', style: TextStyle(color: isLikedByMe ? Colors.red : Colors.grey, fontWeight: FontWeight.bold)),
                            )
                          else
                            const SizedBox.shrink(),

                          if (allowComments)
                            TextButton.icon(
                              onPressed: () => _showCommentsBottomSheet(doc.id, isDark),
                              icon: const Icon(Icons.chat_bubble_outline, color: Colors.blue),
                              label: Text('Комментарии' + (commentsCount > 0 ? ' ($commentsCount)' : ''), style: const TextStyle(color: Colors.blue)),
                            )
                          else
                            const SizedBox.shrink(),
                        ],
                      ),
                    )
                  ],
                ),
              );
            }).toList(),
          ],
        );
      },
    );
  }

  // --- БОКОВОЕ МЕНЮ (DRAWER) ---
  Widget _buildDrawer(bool isDark) {
    return Drawer(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          UserAccountsDrawerHeader(
            decoration: BoxDecoration(color: isDark ? Colors.blueGrey[900] : Colors.blueGrey[800]),
            accountName: Text(_clientName ?? 'Клиент', style: const TextStyle(fontWeight: FontWeight.bold)),
            accountEmail: Text(_phone ?? ''),
            currentAccountPicture: const CircleAvatar(
              backgroundColor: Colors.white,
              child: Icon(Icons.person, color: Colors.blueGrey, size: 40),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.star_rate, color: Colors.orange),
            title: const Text('Отзывы клиентов', style: TextStyle(fontWeight: FontWeight.bold)),
            onTap: () {
              Navigator.pop(context); 
              Navigator.push(context, MaterialPageRoute(builder: (_) => const ReviewsScreen()));
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline, color: Colors.blue),
            title: const Text('О нас', style: TextStyle(fontWeight: FontWeight.bold)),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const AboutScreen()));
            },
          ),
          ListTile(
            leading: const Icon(Icons.contact_phone, color: Colors.green),
            title: const Text('Контакты и Карта', style: TextStyle(fontWeight: FontWeight.bold)),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const ContactsScreen()));
            },
          ),
          ListTile(
            leading: const Icon(Icons.help_outline, color: Colors.purple),
            title: const Text('Частые вопросы (FAQ)', style: TextStyle(fontWeight: FontWeight.bold)),
            onTap: () {
              Navigator.pop(context);
              Navigator.push(context, MaterialPageRoute(builder: (_) => const FaqScreen()));
            },
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.exit_to_app, color: Colors.red),
            title: const Text('Выйти', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            onTap: () => _forceLogout('Вы вышли из аккаунта'),
          ),
        ],
      ),
    );
  }

  Widget _buildHomeTab(bool isDark) {
    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.only(bottom: 100), 
          children: [
            if (_phone != null)
              StreamBuilder<QuerySnapshot>(
                // ИСПРАВЛЕНИЕ БАГА: ДОБАВЛЕН 'completed' !!!
                stream: FirebaseFirestore.instance.collection('orders').where('phone', isEqualTo: _phone).where('status', whereIn: ['new', 'awaiting_approval', 'in_progress', 'completed']).snapshots(),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) return const SizedBox.shrink(); 

                  // Считаем незакрытый долг по всем завершённым заказам клиента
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
                        GestureDetector(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => const MyOrdersScreen()),
                          ),
                          child: Container(
                            margin: const EdgeInsets.only(
                                left: 16, right: 16, top: 16),
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Colors.red[800]!, Colors.red[600]!],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              borderRadius: BorderRadius.circular(18),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.red.withOpacity(0.25),
                                  blurRadius: 8,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                const CircleAvatar(
                                  backgroundColor: Colors.white24,
                                  child: Icon(Icons.warning_amber_rounded,
                                      color: Colors.white),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Незакрытый долг',
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Text(
                                        '${formatOrderAmount(totalClientDebt)} TMT (заказов: $debtOrdersCount)',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Icon(Icons.chevron_right,
                                    color: Colors.white),
                              ],
                            ),
                          ),
                        ),
                      ...docs.map((doc) {
                      final data = doc.data() as Map<String, dynamic>;
                      String status = data['status'] ?? 'new';
                      final statusInfo = _getStatusInfo(status);

                      return GestureDetector(
                        onTap: () {
                           if (status != 'completed') Navigator.push(context, MaterialPageRoute(builder: (context) => const MyOrdersScreen()));
                        },
                        child: Container(
                          margin: const EdgeInsets.only(left: 16, right: 16, top: 16),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(colors: [(statusInfo['color'] as Color).withOpacity(0.8), statusInfo['color']], begin: Alignment.topLeft, end: Alignment.bottomRight),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(backgroundColor: Colors.white24, child: Icon(statusInfo['icon'], color: Colors.white)),
                                  const SizedBox(width: 16),
                                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                    Text(data['device_type'] ?? 'Устройство', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                                    Text(statusInfo['text'], style: const TextStyle(color: Colors.white, fontSize: 13)),
                                  ])),
                                  if (status != 'completed') const Icon(Icons.chevron_right, color: Colors.white),
                                ],
                              ),
                              if (status == 'completed') ...[
                                const SizedBox(height: 16),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.green[800], shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                                        onPressed: () => _showReviewDialog(doc, data), icon: const Icon(Icons.star, color: Colors.orange), label: const Text('Оставить отзыв'),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () async { await doc.reference.update({'is_reviewed': true}); }),
                                  ],
                                )
                              ]
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                    ],
                  );
                },
              ),
              
              const SizedBox(height: 24),
              _buildNewsFeed(isDark), 
          ],
        ),
        if (_phone != null)
          Positioned(
            bottom: 24, 
            right: 16,
            child: StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance.collection('chat_rooms').where('participants', arrayContains: _phone).snapshots(),
              builder: (context, snapshot) {
                int unread = 0; 
                if (snapshot.hasData) {
                  for (var doc in snapshot.data!.docs) {
                    final data = doc.data() as Map<String, dynamic>;
                    if ((data['unread_count'] as int? ?? 0) > 0 && data['last_sender'] != _phone) unread += (data['unread_count'] as int);
                  }
                }
                return Badge(
                  isLabelVisible: unread > 0, label: Text(unread.toString()), offset: const Offset(-4, -4), backgroundColor: Colors.red,
                  child: FloatingActionButton(
                    heroTag: 'chat_btn', 
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportChatScreen())), 
                    backgroundColor: isDark ? Colors.blueGrey[700] : Colors.blueGrey[900], 
                    child: const Icon(Icons.chat, color: Colors.white)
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
    if (_phone == null || _isLoading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      drawer: _buildDrawer(isDark),
      appBar: AppBar(
        backgroundColor: Theme.of(context).cardColor, 
        elevation: 1,
        title: Text(_currentIndex == 0 ? 'M-Service' : 'Профиль', style: TextStyle(color: isDark ? Colors.white : Colors.black87, fontWeight: FontWeight.w900, fontSize: 24)),
        actions: [
          IconButton(
            icon: Icon(Icons.notifications_none, color: isDark ? Colors.white : Colors.blueGrey[900]),
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const NotificationsScreen())); 
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: IndexedStack(
        index: _currentIndex, 
        children: [
          _buildHomeTab(isDark), 
          ProfileScreen(phone: _phone!, maxDiscountPercent: _maxDiscountPercentUI),
        ]
      ),
      
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          boxShadow: [BoxShadow(color: isDark ? Colors.black38 : Colors.black12, blurRadius: 10, offset: const Offset(0, -2))]
        ),
        child: SafeArea( 
          child: SizedBox(
            height: 60,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => setState(() => _currentIndex = 0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.home_filled, color: _currentIndex == 0 ? (isDark ? Colors.blue[300] : Colors.blueGrey[900]) : Colors.grey[500]),
                        Text('Главная', style: TextStyle(fontSize: 10, color: _currentIndex == 0 ? (isDark ? Colors.blue[300] : Colors.blueGrey[900]) : Colors.grey[500], fontWeight: _currentIndex == 0 ? FontWeight.bold : FontWeight.normal)),
                      ]
                    ),
                  ),
                ),
                
                Expanded(
                  child: Center(
                    child: InkWell(
                      onTap: _showCreateActionSheet,
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.blueGrey[700] : Colors.blueGrey[900],
                          borderRadius: BorderRadius.circular(16),
                          boxShadow: [BoxShadow(color: (isDark ? Colors.black : Colors.blueGrey).withOpacity(0.3), blurRadius: 8, offset: const Offset(0, 4))]
                        ),
                        child: const Icon(Icons.add, color: Colors.white, size: 28),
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
                        Icon(Icons.person, color: _currentIndex == 1 ? (isDark ? Colors.blue[300] : Colors.blueGrey[900]) : Colors.grey[500]),
                        Text('Профиль', style: TextStyle(fontSize: 10, color: _currentIndex == 1 ? (isDark ? Colors.blue[300] : Colors.blueGrey[900]) : Colors.grey[500], fontWeight: _currentIndex == 1 ? FontWeight.bold : FontWeight.normal)),
                      ]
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

