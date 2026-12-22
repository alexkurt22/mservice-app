import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';
import '../utils/loyalty_helper.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  String? _phone;
  Stream<QuerySnapshot>? _notificationsStream;
  bool _isMarkingAll = false;

  @override
  void initState() {
    super.initState();
    _loadPhone();
  }

  Future<void> _loadPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('phone')?.trim();
    final normalized = (raw != null && raw.isNotEmpty)
        ? (normalizeTmPhone(raw) ?? raw)
        : null;
    if (!mounted) return;
    setState(() {
      _phone = normalized;
      _notificationsStream = normalized != null
          ? FirebaseFirestore.instance
              .collection('clients')
              .doc(normalized)
              .collection('notifications')
              .orderBy('created_at', descending: true)
              .snapshots()
          : null;
    });
  }

  Future<void> _markAllAsRead(List<QueryDocumentSnapshot> unreadDocs) async {
    if (_isMarkingAll || unreadDocs.isEmpty) return;
    setState(() => _isMarkingAll = true);
    try {
      final db = FirebaseFirestore.instance;
      for (int i = 0; i < unreadDocs.length; i += 450) {
        final chunk = unreadDocs.sublist(
          i,
          i + 450 > unreadDocs.length ? unreadDocs.length : i + 450,
        );
        final batch = db.batch();
        for (final doc in chunk) {
          batch.update(doc.reference, {'is_read': true});
        }
        await batch.commit();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Не удалось отметить прочитанными: $e'),
            backgroundColor: context.appColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isMarkingAll = false);
      }
    }
  }

  String _formatDate(DateTime date) {
    return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final c = context.appColors;

    if (_phone == null || _notificationsStream == null) {
      return Scaffold(
        backgroundColor: c.background,
        appBar: AppBar(title: const Text('Уведомления')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return StreamBuilder<QuerySnapshot>(
      stream: _notificationsStream,
      builder: (context, snapshot) {
        final docs = snapshot.hasData ? snapshot.data!.docs : <QueryDocumentSnapshot>[];
        final unreadDocs = docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>?;
          return data != null && data['is_read'] != true;
        }).toList();

        return Scaffold(
          backgroundColor: c.background,
          appBar: AppBar(
            title: const Text('Уведомления'),
            actions: [
              if (unreadDocs.isNotEmpty)
                TextButton.icon(
                  onPressed: _isMarkingAll
                      ? null
                      : () => _markAllAsRead(unreadDocs),
                  icon: _isMarkingAll
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.accentText,
                          ),
                        )
                      : Icon(
                          Icons.done_all_rounded,
                          size: 18,
                          color: c.accentText,
                        ),
                  label: Text(
                    'Прочитать все',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: c.accentText,
                    ),
                  ),
                ),
            ],
          ),
          body: snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData
              ? const Center(child: CircularProgressIndicator())
              : docs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.notifications_off_outlined,
                              size: 72,
                              color: c.textSecondary.withOpacity(0.55),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'У вас пока нет уведомлений',
                              style: AppTheme.displayStyle(
                                color: c.textSecondary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : SafeArea(
                      top: false,
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                        itemCount: docs.length,
                        itemBuilder: (context, index) {
                          final data =
                              docs[index].data() as Map<String, dynamic>;
                          final title = data['title'] ?? 'Уведомление';
                          final body = data['body'] ?? '';
                          final bool isRead = data['is_read'] == true;
                          final timestamp = data['created_at'] as Timestamp?;
                          final dateStr = timestamp != null
                              ? _formatDate(timestamp.toDate())
                              : '';

                          return Card(
                            color: isRead
                                ? c.surface
                                : c.accent.withOpacity(isDark ? 0.14 : 0.07),
                            margin: const EdgeInsets.only(bottom: 12),
                            elevation: 0,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusCard),
                              side: BorderSide(
                                color: isRead
                                    ? c.border
                                    : c.accent.withOpacity(0.45),
                                width: isRead ? 1 : 1.2,
                              ),
                            ),
                            child: ListTile(
                              contentPadding: const EdgeInsets.all(14),
                              leading: CircleAvatar(
                                backgroundColor: isRead
                                    ? c.surfaceSubtle
                                    : c.accent.withOpacity(0.16),
                                child: Icon(
                                  isRead
                                      ? Icons.notifications_none_rounded
                                      : Icons.notifications_active_rounded,
                                  color:
                                      isRead ? c.textSecondary : c.accentText,
                                ),
                              ),
                              title: Text(
                                title,
                                style: AppTheme.displayStyle(
                                  fontSize: 15,
                                  fontWeight: isRead
                                      ? FontWeight.w600
                                      : FontWeight.w700,
                                  color: c.textPrimary,
                                ),
                              ),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const SizedBox(height: 6),
                                  Text(
                                    body,
                                    style: TextStyle(
                                      color: c.textPrimary,
                                      fontSize: 14,
                                      height: 1.35,
                                    ),
                                  ),
                                  if (dateStr.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      dateStr,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              onTap: () {
                                // Делаем уведомление "прочитанным" при нажатии
                                if (!isRead) {
                                  docs[index]
                                      .reference
                                      .update({'is_read': true});
                                }
                              },
                            ),
                          );
                        },
                      ),
                    ),
        );
      },
    );
  }
}
