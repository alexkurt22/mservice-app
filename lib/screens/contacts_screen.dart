import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';
import '../theme/brand_config.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/responsive_layout.dart';

/// Облегчённый экран «Контакты» (Этап 5.18):
/// - только фирменный логотип, основной и дополнительный номера телефонов
///   (кликабельные для звонка и копирования);
/// - без физического адреса, карты офиса и режима работы.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  late final Stream<DocumentSnapshot> _companyInfoStream;

  @override
  void initState() {
    super.initState();
    _companyInfoStream = FirebaseFirestore.instance
        .collection('settings')
        .doc('company_info')
        .snapshots();
  }

  Future<void> _callPhone(String phone) async {
    final clean = phone.replaceAll(RegExp(r'[^+\d]'), '');
    if (clean.isEmpty) return;
    final uri = Uri.parse('tel:$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _copyPhone(String phone) async {
    await Clipboard.setData(ClipboardData(text: phone));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Номер $phone скопирован'),
        backgroundColor: context.appColors.success,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildPhoneCard({
    required IconData icon,
    required String title,
    required String phone,
  }) {
    final c = context.appColors;
    return Material(
      color: c.surface,
      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
      child: InkWell(
        onTap: () => _callPhone(phone),
        onLongPress: () => _copyPhone(phone),
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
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
                  color: c.accent.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(11),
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
                      phone,
                      style: AppTheme.displayStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Скопировать номер',
                onPressed: () => _copyPhone(phone),
                icon: Icon(
                  Icons.copy_rounded,
                  size: 20,
                  color: c.textSecondary,
                ),
              ),
              IconButton(
                tooltip: 'Позвонить',
                onPressed: () => _callPhone(phone),
                icon: Icon(
                  Icons.call_rounded,
                  size: 21,
                  color: c.accentText,
                ),
              ),
            ],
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
        title: const Text('Контакты'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: StreamBuilder<DocumentSnapshot>(
            stream: _companyInfoStream,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting &&
                  !snapshot.hasData) {
                return ListView(
                  padding: const EdgeInsets.all(16),
                  children: const [
                    AppShimmerBox(height: 84, borderRadius: 12),
                    SizedBox(height: 12),
                    AppShimmerBox(height: 84, borderRadius: 12),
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

              final String rawSecondary =
                  (data['secondary_phone'] ?? '').toString().trim();
              final String secondaryPhone =
                  rawSecondary.isNotEmpty && !rawSecondary.contains('+993 60')
                      ? rawSecondary
                      : BrandConfig.secondaryPhone;

              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 22, 16, 28),
                children: [
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: 24),
                      child: BrandLogo(height: 88),
                    ),
                  ),
                  _buildPhoneCard(
                    icon: Icons.phone_outlined,
                    title: 'Основной телефон',
                    phone: phone,
                  ),
                  const SizedBox(height: 12),
                  _buildPhoneCard(
                    icon: Icons.phone_in_talk_outlined,
                    title: 'Дополнительный телефон',
                    phone: secondaryPhone,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
