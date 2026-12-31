import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../utils/loyalty_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/drive_media_widgets.dart';
import '../widgets/responsive_layout.dart';

/// Категория публикаций Контент-завода (`news_feed`).
/// Категория [news] сохранена в модели на будущее, но в текущем UI не выводится.
enum ContentFeedCategory {
  promos,
  contests,
  news,
}

/// Единая нормализация типа поста Контент-завода (`news_feed.type`).
ContentFeedCategory resolveContentFeedCategory(dynamic rawType) {
  final t = (rawType ?? '').toString().trim().toLowerCase();
  if (t == 'акция' || t == 'акции' || t == 'promo' || t == 'promos') {
    return ContentFeedCategory.promos;
  }
  if (t == 'конкурс' || t == 'конкурсы' || t == 'contest' || t == 'contests') {
    return ContentFeedCategory.contests;
  }
  return ContentFeedCategory.news;
}

/// Экран ленты Контент-завода с фильтрацией в памяти Dart (0 новых составных индексов):
/// - «Акции» (`ContentFeedCategory.promos`);
/// - «Конкурсы» (`ContentFeedCategory.contests`);
/// Сохраняет фото (Google Drive), описание, лайки, комментарии с ветками и опросы/участие.
class ContentFeedScreen extends StatefulWidget {
  final ContentFeedCategory category;
  final String? phone;
  final String? clientName;

  const ContentFeedScreen({
    super.key,
    required this.category,
    this.phone,
    this.clientName,
  });

  @override
  State<ContentFeedScreen> createState() => _ContentFeedScreenState();
}

class _ContentFeedScreenState extends State<ContentFeedScreen> {
  late final Stream<QuerySnapshot> _newsFeedStream;
  String? _phone;
  String _clientName = 'Клиент';

  @override
  void initState() {
    super.initState();
    _newsFeedStream =
        FirebaseFirestore.instance.collection('news_feed').snapshots();
    final initialPhone = widget.phone?.trim();
    if (initialPhone != null && initialPhone.isNotEmpty) {
      _phone = normalizeTmPhone(initialPhone) ?? initialPhone;
    }
    final initialName = widget.clientName?.trim();
    if (initialName != null && initialName.isNotEmpty) {
      _clientName = initialName;
    }
    if (_phone == null || _clientName == 'Клиент') {
      _loadUserIdentity();
    }
  }

  Future<void> _loadUserIdentity() async {
    final prefs = await SharedPreferences.getInstance();
    final rawPhone = (prefs.getString('phone') ?? '').trim();
    final rawName = (prefs.getString('client_name') ?? '').trim();
    if (!mounted) return;
    setState(() {
      if ((_phone == null || _phone!.isEmpty) && rawPhone.isNotEmpty) {
        _phone = normalizeTmPhone(rawPhone) ?? rawPhone;
      }
      if (rawName.isNotEmpty) {
        _clientName = rawName;
      }
    });
  }

  String get _screenTitle {
    switch (widget.category) {
      case ContentFeedCategory.promos:
        return 'Акции';
      case ContentFeedCategory.contests:
        return 'Конкурсы';
      case ContentFeedCategory.news:
        return 'Новости';
    }
  }

  String get _emptyTitle {
    switch (widget.category) {
      case ContentFeedCategory.promos:
        return 'Сейчас активных акций нет — загляните позже';
      case ContentFeedCategory.contests:
        return 'Сейчас активных конкурсов нет — загляните позже';
      case ContentFeedCategory.news:
        return 'Сейчас новостей нет — загляните позже';
    }
  }

  IconData get _emptyIcon {
    switch (widget.category) {
      case ContentFeedCategory.promos:
        return Icons.local_offer_outlined;
      case ContentFeedCategory.contests:
        return Icons.emoji_events_outlined;
      case ContentFeedCategory.news:
        return Icons.article_outlined;
    }
  }

  Future<void> _toggleLike(String docId, List<dynamic> likedBy) async {
    if (_phone == null || _phone!.isEmpty) return;
    final docRef = FirebaseFirestore.instance.collection('news_feed').doc(docId);
    try {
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
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Не удалось обновить лайк: $e'),
          backgroundColor: context.appColors.danger,
        ),
      );
    }
  }

  Future<void> _voteInPoll(
    String docId,
    Map<String, dynamic> pollData,
    int optionIndex,
  ) async {
    if (_phone == null || _phone!.isEmpty) return;
    final c = context.appColors;
    final List<dynamic> votedUsers =
        List<dynamic>.from(pollData['voted_users'] as List<dynamic>? ?? []);
    if (votedUsers.contains(_phone)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Вы уже проголосовали!')),
      );
      return;
    }

    final List<Map<String, dynamic>> options =
        (pollData['options'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    if (optionIndex < 0 || optionIndex >= options.length) return;

    options[optionIndex]['votes'] =
        (((options[optionIndex]['votes'] ?? 0) as num).toInt()) + 1;
    votedUsers.add(_phone);

    try {
      await FirebaseFirestore.instance.collection('news_feed').doc(docId).update({
        'poll.options': options,
        'poll.voted_users': votedUsers,
        'poll.total_votes': FieldValue.increment(1),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Ваш голос учтён!'),
            backgroundColor: c.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка голосования: $e'),
            backgroundColor: c.danger,
          ),
        );
      }
    }
  }

  Future<void> _toggleContestParticipation(
    String docId,
    List<dynamic> participants,
  ) async {
    if (_phone == null || _phone!.isEmpty) return;
    final c = context.appColors;
    if (participants.contains(_phone)) return;

    try {
      await FirebaseFirestore.instance.collection('news_feed').doc(docId).update({
        'participants': FieldValue.arrayUnion([_phone]),
        'participants_count': FieldValue.increment(1),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Вы участвуете в конкурсе!'),
            backgroundColor: c.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось зарегистрировать участие: $e'),
            backgroundColor: c.danger,
          ),
        );
      }
    }
  }

  void _showCommentsBottomSheet(String postId) {
    final c = context.appColors;
    final TextEditingController commentController = TextEditingController();
    final Stream<QuerySnapshot> commentsStream = FirebaseFirestore.instance
        .collection('news_feed')
        .doc(postId)
        .collection('comments')
        .orderBy('created_at', descending: true)
        .snapshots();
    bool isSubmitting = false;
    String? replyToId;
    String? replyToName;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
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
                      stream: commentsStream,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                                ConnectionState.waiting &&
                            !snapshot.hasData) {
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
                                Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 46,
                                  color: c.textSecondary,
                                ),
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
                                    as Map<String, dynamic>)['created_at']
                                as Timestamp?;
                            final tB = (b.data()
                                    as Map<String, dynamic>)['created_at']
                                as Timestamp?;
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
                            if (cData['created_at'] is Timestamp) {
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
                                  left: leftMargin,
                                  bottom: 8,
                                ),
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
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: c.accent.withOpacity(0.12),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(10),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.reply_rounded,
                            size: 18,
                            color: c.accentText,
                          ),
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
                            icon: Icon(
                              Icons.close,
                              size: 18,
                              color: c.textSecondary,
                            ),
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
                      padding: const EdgeInsets.only(bottom: 12, top: 6),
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
                                  horizontal: 14,
                                  vertical: 10,
                                ),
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
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              : Container(
                                  decoration: BoxDecoration(
                                    color: c.accent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: IconButton(
                                    icon: const Icon(
                                      Icons.send_rounded,
                                      color: Colors.white,
                                      size: 20,
                                    ),
                                    onPressed: () async {
                                      if (commentController.text
                                          .trim()
                                          .isEmpty) {
                                        return;
                                      }
                                      setModalState(() => isSubmitting = true);
                                      try {
                                        final Map<String, dynamic> commentData =
                                            {
                                          'text': commentController.text.trim(),
                                          'author_name': _clientName,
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
                                            SnackBar(
                                              content: Text('Ошибка: $e'),
                                            ),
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
    ).whenComplete(() {
      Future.delayed(
        const Duration(milliseconds: 300),
        commentController.dispose,
      );
    });
  }

  Widget _buildPostImage(Map<String, dynamic> data) {
    final driveFileId =
        (data['image_drive_id'] ?? data['drive_file_id'] ?? '')
            .toString()
            .trim();

    if (driveFileId.isNotEmpty) {
      return DriveImageWidget(
        fileId: driveFileId,
        width: double.infinity,
        height: 200,
        fit: BoxFit.cover,
        thumbnail: false,
        borderRadius: BorderRadius.zero,
        enableFullScreenTap: true,
      );
    }

    final imageUrl = (data['image_url'] ?? '').toString().trim();
    if (imageUrl.isNotEmpty) {
      return Image.network(
        imageUrl,
        width: double.infinity,
        height: 200,
        fit: BoxFit.cover,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const SizedBox(
            height: 200,
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          );
        },
        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildPostCard(QueryDocumentSnapshot doc) {
    final c = context.appColors;
    final data = doc.data() as Map<String, dynamic>;
    final type = (data['type'] ?? _screenTitle).toString();
    final title = (data['title'] ?? 'Без заголовка').toString();
    final content = (data['content'] ?? '').toString();

    final bool allowLikes = data['allow_likes'] ?? true;
    final bool allowComments = data['allow_comments'] ?? true;
    final int likesCount = ((data['likes_count'] ?? 0) as num).toInt();
    final int commentsCount = ((data['comments_count'] ?? 0) as num).toInt();

    final List<dynamic> likedBy = data['liked_by'] as List<dynamic>? ?? [];
    final bool isLikedByMe = _phone != null && likedBy.contains(_phone);

    final bool allowParticipate = data['allow_participate'] == true;
    final List<dynamic> participants =
        data['participants'] as List<dynamic>? ?? [];
    final bool hasParticipated =
        _phone != null && participants.contains(_phone);

    final Map<String, dynamic>? poll = data['poll'] is Map
        ? Map<String, dynamic>.from(data['poll'] as Map)
        : null;
    final bool hasPoll = poll != null;
    final bool hasVoted = hasPoll &&
        _phone != null &&
        (poll['voted_users'] as List<dynamic>? ?? []).contains(_phone);

    String dateStr = 'Недавно';
    if (data['created_at'] is Timestamp) {
      final dt = (data['created_at'] as Timestamp).toDate();
      dateStr = DateFormat('dd.MM.yyyy').format(dt);
    }

    final StatusBadgeTone typeTone = widget.category == ContentFeedCategory.promos
        ? StatusBadgeTone.warning
        : (widget.category == ContentFeedCategory.contests
            ? StatusBadgeTone.success
            : StatusBadgeTone.inProgress);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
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
                  style: TextStyle(color: c.textSecondary, fontSize: 12),
                ),
              ],
            ),
          ),
          _buildPostImage(data),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTheme.displayStyle(
                    fontSize: 16.5,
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
          if (widget.category == ContentFeedCategory.contests &&
              allowParticipate)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: AppButton(
                label: hasParticipated
                    ? 'Вы участвуете'
                    : 'Участвовать в конкурсе',
                icon: hasParticipated
                    ? Icons.check_circle_rounded
                    : Icons.emoji_events_rounded,
                variant: hasParticipated
                    ? AppButtonVariant.success
                    : AppButtonVariant.primary,
                minHeight: 44,
                onPressed: hasParticipated
                    ? null
                    : () => _toggleContestParticipation(doc.id, participants),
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
                  ...(poll['options'] as List<dynamic>? ?? [])
                      .asMap()
                      .entries
                      .map((entry) {
                    final int idx = entry.key;
                    final Map<String, dynamic> opt =
                        Map<String, dynamic>.from(entry.value as Map);
                    final int votes = ((opt['votes'] ?? 0) as num).toInt();
                    final int total =
                        ((poll['total_votes'] ?? 0) as num).toInt();
                    final double percent = total == 0 ? 0 : votes / total;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: hasVoted
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        (opt['text'] ?? '').toString(),
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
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
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ],
                            )
                          : OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(double.infinity, 40),
                              ),
                              onPressed: () => _voteInPoll(doc.id, poll, idx),
                              child: Text((opt['text'] ?? '').toString()),
                            ),
                    );
                  }),
                  if (hasVoted)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Всего голосов: ${poll['total_votes'] ?? 0}',
                        style: TextStyle(
                          fontSize: 12,
                          color: c.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (allowLikes || allowComments)
            Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.border)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
                          color: isLikedByMe ? c.danger : c.textSecondary,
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
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: Text(_screenTitle),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<QuerySnapshot>(
            stream: _newsFeedStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: const [
                    AppShimmerBox(height: 180, borderRadius: 12),
                    SizedBox(height: 12),
                    AppShimmerBox(height: 160, borderRadius: 12),
                  ],
                );
              }

              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Не удалось загрузить данные',
                      style: TextStyle(color: c.textSecondary, fontSize: 15),
                    ),
                  ),
                );
              }

              final filteredDocs = (snapshot.data?.docs ?? []).where((doc) {
                final data = doc.data() as Map<String, dynamic>? ?? const {};
                if (data['is_active'] == false) return false;
                return resolveContentFeedCategory(data['type']) ==
                    widget.category;
              }).toList()
                ..sort((a, b) {
                  final aData = a.data() as Map<String, dynamic>? ?? const {};
                  final bData = b.data() as Map<String, dynamic>? ?? const {};
                  final Timestamp? aTs = aData['created_at'] as Timestamp?;
                  final Timestamp? bTs = bData['created_at'] as Timestamp?;
                  if (aTs == null && bTs == null) return 0;
                  if (aTs == null) return 1;
                  if (bTs == null) return -1;
                  return bTs.compareTo(aTs);
                });

              if (filteredDocs.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            color: c.accent.withOpacity(0.10),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            _emptyIcon,
                            size: 36,
                            color: c.accentText,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          _emptyTitle,
                          textAlign: TextAlign.center,
                          style: AppTheme.displayStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: c.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                itemCount: filteredDocs.length,
                itemBuilder: (_, index) => _buildPostCard(filteredDocs[index]),
              );
            },
          ),
        ),
      ),
    );
  }
}
