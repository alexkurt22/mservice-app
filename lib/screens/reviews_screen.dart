import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../theme/app_theme.dart';

class ReviewsScreen extends StatelessWidget {
  const ReviewsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Отзывы клиентов'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: FirebaseFirestore.instance.collection('reviews').snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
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
                  ? (aData['created_at'] as Timestamp).millisecondsSinceEpoch
                  : 0;
              final bTs = bData['created_at'] is Timestamp
                  ? (bData['created_at'] as Timestamp).millisecondsSinceEpoch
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

          return SafeArea(
            top: false,
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              itemCount: docs.length,
              itemBuilder: (context, index) {
                final data = docs[index].data() as Map<String, dynamic>;
                final int rating = ((data['rating'] ?? 5) as num).toInt();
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
            ),
          );
        },
      ),
    );
  }
}
