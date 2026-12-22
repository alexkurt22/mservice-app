import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../theme/app_theme.dart';

class BonusHistoryScreen extends StatelessWidget {
  final String phone;

  const BonusHistoryScreen({super.key, required this.phone});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('История бонусов'),
      ),
      body: StreamBuilder<QuerySnapshot>(
        // Читаем подколлекцию bonus_history у конкретного клиента
        stream: FirebaseFirestore.instance
            .collection('clients')
            .doc(phone)
            .collection('bonus_history')
            .orderBy('created_at', descending: true)
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (!snapshot.hasData || snapshot.data!.docs.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.history_rounded,
                      size: 64,
                      color: c.textSecondary.withOpacity(0.55),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'История операций пуста',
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

          final docs = snapshot.data!.docs;

          return SafeArea(
            top: false,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              itemCount: docs.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final data = docs[index].data() as Map<String, dynamic>;
                final int amount = ((data['amount'] ?? 0) as num).toInt();
                final String description = data['description'] ?? 'Операция';
                final Timestamp? time = data['created_at'] as Timestamp?;

                String timeStr = '';
                if (time != null) {
                  final date = time.toDate();
                  timeStr =
                      '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                }

                final isPositive = amount > 0;
                final opColor = isPositive ? c.success : c.warning;

                return Container(
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                    border: Border.all(color: c.border, width: 1),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    leading: CircleAvatar(
                      backgroundColor: opColor.withOpacity(0.14),
                      child: Icon(
                        isPositive
                            ? Icons.add_circle_outline_rounded
                            : Icons.remove_circle_outline_rounded,
                        color: opColor,
                      ),
                    ),
                    title: Text(
                      description,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: c.textPrimary,
                      ),
                    ),
                    subtitle: timeStr.isNotEmpty
                        ? Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              timeStr,
                              style: TextStyle(
                                color: c.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          )
                        : null,
                    trailing: Text(
                      isPositive ? '+$amount' : amount.toString(),
                      style: AppTheme.displayStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                        color: opColor,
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
