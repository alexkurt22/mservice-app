import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../theme/brand_config.dart';
import '../widgets/brand_widgets.dart';

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  Future<void> _launchURL(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openMap(String address) async {
    final url =
        'https://www.google.com/maps/search/?api=1&query=${Uri.encodeComponent(address)}';
    await _launchURL(url);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Контакты и Карта'),
      ),
      body: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance
            .collection('settings')
            .doc('company_info')
            .snapshots(),
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: const [
                AppShimmerBox(height: 82, borderRadius: 12),
                SizedBox(height: 12),
                AppShimmerBox(height: 82, borderRadius: 12),
                SizedBox(height: 12),
                AppShimmerBox(height: 82, borderRadius: 12),
              ],
            );
          }

          Map<String, dynamic> data = {};
          if (snapshot.hasData && snapshot.data!.exists) {
            data = snapshot.data!.data() as Map<String, dynamic>;
          }

          final String rawPhone = (data['phone'] ?? '').toString().trim();
          final String phone =
              rawPhone.isNotEmpty && !rawPhone.contains('+993 60')
                  ? rawPhone
                  : BrandConfig.primaryPhone;
          final String secondaryPhone =
              (data['secondary_phone'] ?? '').toString().trim().isNotEmpty
                  ? data['secondary_phone'].toString().trim()
                  : BrandConfig.secondaryPhone;
          final String address =
              (data['address'] ?? '').toString().trim().isNotEmpty
                  ? data['address'].toString().trim()
                  : BrandConfig.address;
          final String schedule =
              (data['schedule'] ?? '').toString().trim().isNotEmpty
                  ? data['schedule'].toString().trim()
                  : BrandConfig.schedule;

          return SafeArea(
            top: false,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: BrandLogo(height: 86),
                ),
              ),
              _buildCard(
                context,
                Icons.phone_outlined,
                'Основной телефон',
                phone,
                onTap: () => _launchURL('tel:${phone.replaceAll(RegExp(r'[^+\d]'), '')}'),
              ),
              const SizedBox(height: 12),
              _buildCard(
                context,
                Icons.phone_in_talk_outlined,
                'Дополнительный телефон',
                secondaryPhone,
                onTap: () => _launchURL(
                    'tel:${secondaryPhone.replaceAll(RegExp(r'[^+\d]'), '')}'),
              ),
              const SizedBox(height: 12),
              _buildCard(
                context,
                Icons.access_time_rounded,
                'Режим работы',
                schedule,
              ),
              const SizedBox(height: 12),
              _buildCard(
                context,
                Icons.location_on_outlined,
                'Адрес',
                address,
              ),
              const SizedBox(height: 22),
              AppButton(
                label: 'Открыть на карте',
                icon: Icons.map_outlined,
                onPressed: () => _openMap(address),
              ),
            ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildCard(
    BuildContext context,
    IconData icon,
    String title,
    String value, {
    VoidCallback? onTap,
  }) {
    final c = context.appColors;
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.radiusCard),
            border: Border.all(color: c.border, width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: c.accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: c.accentText, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 12, color: c.textSecondary),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      style: AppTheme.displayStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(Icons.chevron_right_rounded, color: c.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
