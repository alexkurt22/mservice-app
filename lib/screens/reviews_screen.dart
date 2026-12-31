import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/responsive_layout.dart';

class ReviewsScreen extends StatefulWidget {
  const ReviewsScreen({super.key});

  @override
  State<ReviewsScreen> createState() => _ReviewsScreenState();
}

class _ReviewsScreenState extends State<ReviewsScreen> {
  late final Stream<QuerySnapshot> _reviewsStream;

  @override
  void initState() {
    super.initState();
    _reviewsStream =
        FirebaseFirestore.instance.collection('reviews').snapshots();
  }

  String _pluralReviews(int count) {
    final int mod100 = count % 100;
    final int mod10 = count % 10;
    if (mod100 >= 11 && mod100 <= 14) return '$count отзывов';
    if (mod10 == 1) return '$count отзыв';
    if (mod10 >= 2 && mod10 <= 4) return '$count отзыва';
    return '$count отзывов';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Отзывы о нас'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<QuerySnapshot>(
            stream: _reviewsStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'Не удалось загрузить отзывы',
                      style: TextStyle(color: c.textSecondary, fontSize: 15),
                    ),
                  ),
                );
              }

              final docs = (snapshot.data?.docs ?? []).where((doc) {
                final data = doc.data() as Map<String, dynamic>? ?? {};
                return data['is_approved'] == true;
              }).toList()
                ..sort((a, b) {
                  final aData = a.data() as Map<String, dynamic>? ?? {};
                  final bData = b.data() as Map<String, dynamic>? ?? {};
                  final aTs = aData['created_at'] is Timestamp
                      ? (aData['created_at'] as Timestamp)
                          .millisecondsSinceEpoch
                      : 0;
                  final bTs = bData['created_at'] is Timestamp
                      ? (bData['created_at'] as Timestamp)
                          .millisecondsSinceEpoch
                      : 0;
                  return bTs.compareTo(aTs);
                });

              if (docs.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.forum_outlined,
                          size: 64,
                          color: c.textSecondary.withOpacity(0.55),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Пока нет отзывов',
                          style: AppTheme.displayStyle(
                            fontSize: 17,
                            color: c.textSecondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              int ratingSum = 0;
              for (final doc in docs) {
                final d = doc.data() as Map<String, dynamic>? ?? const {};
                final int r = ((d['rating'] ?? 5) as num).toInt().clamp(1, 5);
                ratingSum += r;
              }
              final double avgRating = ratingSum / docs.length;

              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                itemCount: docs.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(color: c.border, width: 1),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: c.warning.withOpacity(0.14),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.star_rounded,
                              color: c.warning,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Средняя оценка',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: c.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Text(
                                      avgRating.toStringAsFixed(1),
                                      style: AppTheme.displayStyle(
                                        fontSize: 24,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'на основе ${_pluralReviews(docs.length)}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }

                  final data = docs[index - 1].data() as Map<String, dynamic>;
                  final int rating =
                      ((data['rating'] ?? 5) as num).toInt().clamp(1, 5);
                  final String deviceType =
                      (data['device_type'] ?? '').toString().trim();

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      border: Border.all(color: c.border, width: 1),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                data['author_name'] ?? 'Клиент',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.displayStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 16,
                                  color: c.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(
                                5,
                                (starIdx) => Icon(
                                  starIdx < rating
                                      ? Icons.star_rounded
                                      : Icons.star_border_rounded,
                                  color: c.warning,
                                  size: 18,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (deviceType.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            deviceType,
                            style: TextStyle(
                              color: c.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Text(
                          data['text'] ?? '',
                          style: TextStyle(
                            fontSize: 14,
                            height: 1.45,
                            color: c.textPrimary,
                          ),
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
