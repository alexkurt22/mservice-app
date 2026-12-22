import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../widgets/brand_widgets.dart';
import 'create_order_screen.dart';

class ServicesCatalogScreen extends StatelessWidget {
  const ServicesCatalogScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    final List<Map<String, dynamic>> categories = [
      {
        'title': 'Ноутбуки и Макбуки',
        'subtitle':
            'Чистка от пыли, замена термопасты, замена матриц, клавиатур, ремонт питания.',
        'icon': Icons.laptop_mac_rounded,
      },
      {
        'title': 'Смартфоны и Планшеты',
        'subtitle':
            'Замена дисплеев, аккумуляторов, разъёмов зарядки, восстановление после воды.',
        'icon': Icons.smartphone_rounded,
      },
      {
        'title': 'Компьютеры (ПК)',
        'subtitle':
            'Диагностика неисправностей, сборка на заказ, апгрейд комплектующих, установка ПО.',
        'icon': Icons.desktop_windows_rounded,
      },
      {
        'title': 'Оргтехника и Принтеры',
        'subtitle':
            'Заправка картриджей, ремонт МФУ, устранение замятия бумаги.',
        'icon': Icons.print_outlined,
      },
      {
        'title': 'Игровые приставки',
        'subtitle':
            'Чистка систем охлаждения (PlayStation, Xbox), замена термоинтерфейса.',
        'icon': Icons.sports_esports_outlined,
      },
      {
        'title': 'Другая техника',
        'subtitle':
            'Любые электронные устройства и гаджеты. Проконсультируем по телефону.',
        'icon': Icons.devices_other_rounded,
      },
    ];

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Наши услуги'),
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border, width: 1),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: c.accent.withOpacity(0.11),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.verified_user_outlined,
                        size: 34,
                        color: c.accentText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Профессиональный ремонт',
                      textAlign: TextAlign.center,
                      style: AppTheme.displayStyle(
                        fontSize: 18,
                        color: c.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Точная стоимость определяется мастером после бесплатной диагностики.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: c.textSecondary,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 0.84,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final cat = categories[index];
                    return Material(
                      color: c.surface,
                      borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                      child: InkWell(
                        onTap: () {
                          Navigator.push(
                            context,
                            buildAppPageRoute(const CreateOrderScreen()),
                          );
                        },
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusCard),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            border: Border.all(color: c.border, width: 1),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: c.accent.withOpacity(0.11),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  cat['icon'] as IconData,
                                  color: c.accentText,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                cat['title'] as String,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTheme.displayStyle(
                                  fontSize: 14,
                                  height: 1.2,
                                  color: c.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Expanded(
                                child: Text(
                                  cat['subtitle'] as String,
                                  style: TextStyle(
                                    color: c.textSecondary,
                                    fontSize: 11.5,
                                    height: 1.35,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                  maxLines: 4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                  childCount: categories.length,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
