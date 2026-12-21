import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/store_helper.dart';
import '../widgets/drive_media_widgets.dart';
import 'cart_screen.dart';

/// Полная карточка товара в клиентском приложении `mservice-app`.
/// Показывает только витринные данные (поставщик и закупочная цена строго скрыты).
class ProductDetailsScreen extends StatefulWidget {
  final String productId;
  final Map<String, dynamic> data;

  const ProductDetailsScreen({
    super.key,
    required this.productId,
    required this.data,
  });

  @override
  State<ProductDetailsScreen> createState() => _ProductDetailsScreenState();
}

class _ProductDetailsScreenState extends State<ProductDetailsScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _openFullScreenGallery(
    List<String> driveIds,
    bool isUsed,
    int initialIndex,
  ) {
    if (driveIds.isEmpty) return;

    final galleryController = PageController(initialPage: initialIndex);
    int activeIdx = initialIndex;
    final total = driveIds.length;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, setModalState) => Dialog(
          backgroundColor: Colors.black,
          insetPadding: EdgeInsets.zero,
          child: Stack(
            children: [
              PageView.builder(
                controller: galleryController,
                itemCount: total,
                onPageChanged: (i) => setModalState(() => activeIdx = i),
                itemBuilder: (_, idx) {
                  return Center(
                    child: InteractiveViewer(
                      minScale: 0.7,
                      maxScale: 4.0,
                      child: DriveImageWidget(
                        fileId: driveIds[idx],
                        thumbnail: false,
                        fit: BoxFit.contain,
                        enableFullScreenTap: false,
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                  );
                },
              ),
              if (isUsed)
                Positioned(
                  left: 16,
                  bottom: 24,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.orange[800]!.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.white, width: 1.2),
                    ),
                    child: const Text(
                      'Б/У',
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ),
              Positioned(
                top: 16,
                left: 16,
                child: SafeArea(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${activeIdx + 1} / $total',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 12,
                right: 12,
                child: SafeArea(
                  child: IconButton(
                    style:
                        IconButton.styleFrom(backgroundColor: Colors.black54),
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(ctx),
                  ),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final data = widget.data;

    final name = (data['name'] ?? 'Товар').toString();
    final price = parseStorePrice(data['price']);
    final oldPrice = parseStorePrice(data['old_price']);
    final discount = calcDiscountPercent(price, oldPrice);
    final condition = (data['condition'] ?? 'Новый').toString();
    final bool isUsed = condition == 'Б/У';
    final availability = ProductAvailability.normalize(data);
    final availLabel = ProductAvailability.label(availability);
    final availColor = ProductAvailability.color(availability);
    final isOutOfStock = availability == ProductAvailability.outOfStock;
    final isHit = data['is_hit'] == true;
    final barcode = (data['barcode'] ?? '').toString().trim();
    final description = (data['description'] ?? '').toString().trim();
    final specs = extractProductSpecs(data);

    final driveIds = extractProductDriveIds(data);
    final int photoCount = driveIds.length;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).cardColor,
        foregroundColor: isDark ? Colors.white : Colors.black87,
        elevation: 0.5,
        title: const Text(
          'Карточка товара',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
        actions: [
          AnimatedBuilder(
            animation: storeCart,
            builder: (_, __) {
              final count = storeCart.totalCount;
              return IconButton(
                tooltip: 'Корзина',
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CartScreen()),
                  );
                },
                icon: Badge(
                  isLabelVisible: count > 0,
                  label: Text('$count'),
                  child: const Icon(Icons.shopping_cart_outlined),
                ),
              );
            },
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          // КАРУСЕЛЬ ФОТО
          AspectRatio(
            aspectRatio: 1.05,
            child: Container(
              color: const Color(0xFFF6F7F9),
              child: Stack(
                children: [
                  if (photoCount == 0)
                    Center(
                      child: Icon(
                        Icons.image_outlined,
                        size: 72,
                        color: Colors.grey[400],
                      ),
                    )
                  else
                    PageView.builder(
                      controller: _pageController,
                      itemCount: photoCount,
                      onPageChanged: (i) => setState(() => _currentPage = i),
                      itemBuilder: (_, idx) {
                        final fid = driveIds[idx];
                        return GestureDetector(
                          onTap: () => _openFullScreenGallery(
                            driveIds,
                            isUsed,
                            idx,
                          ),
                          child: ProductPhotoCardBox(
                            driveFileId: fid,
                            isUsed: isUsed,
                            thumbnail: false,
                            enableFullScreenTap: false,
                            borderRadius: BorderRadius.zero,
                          ),
                        );
                      },
                    ),

                  // Индикатор точек при нескольких фото
                  if (photoCount > 1)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 12,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(photoCount, (idx) {
                          final active = idx == _currentPage;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: active ? 18 : 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: active
                                  ? Colors.blue[700]
                                  : Colors.black26,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          );
                        }),
                      ),
                    ),

                  // Подсказка зума
                  if (photoCount > 0)
                    Positioned(
                      top: 10,
                      right: 10,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.black45,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Icon(
                            Icons.zoom_in,
                            size: 18,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          // ОСНОВНАЯ ИНФОРМАЦИЯ
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Плашки: Состояние, Наличие, Хит, Скидка
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: isUsed
                            ? Colors.orange[800]
                            : Colors.blue[700]!.withOpacity(0.14),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        condition,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isUsed ? Colors.white : Colors.blue[700],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: availColor.withOpacity(0.14),
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        availLabel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: availColor,
                        ),
                      ),
                    ),
                    if (discount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Text(
                          '-$discount%',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    if (isHit)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.deepOrange,
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: const Text(
                          '🔥 Хит',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),

                // Полное название
                Text(
                  name,
                  style: TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    height: 1.25,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                const SizedBox(height: 12),

                // Цена и старая цена
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      '${formatStorePrice(price)} TMT',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: isDark ? Colors.green[400] : Colors.green[700],
                      ),
                    ),
                    if (oldPrice > price) ...[
                      const SizedBox(width: 10),
                      Text(
                        '${formatStorePrice(oldPrice)} TMT',
                        style: const TextStyle(
                          fontSize: 16,
                          color: Colors.grey,
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                    ],
                  ],
                ),

                // Артикул с кнопкой копирования
                if (barcode.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: barcode));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Артикул скопирован!'),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isDark ? Colors.grey[850] : Colors.grey[100],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Артикул: $barcode',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white70 : Colors.blueGrey,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.copy, size: 14, color: Colors.blue),
                        ],
                      ),
                    ),
                  ),
                ],

                // Таблица характеристик «Параметр — Значение»
                if (specs.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Характеристики',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).cardColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color:
                            isDark ? Colors.grey[800]! : Colors.grey.shade200,
                      ),
                    ),
                    child: Column(
                      children: specs.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final sp = entry.value;
                        return Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 5,
                                    child: Text(
                                      sp['key'] ?? '',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: isDark
                                            ? Colors.white60
                                            : Colors.grey[600],
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    flex: 6,
                                    child: Text(
                                      sp['value'] ?? '',
                                      textAlign: TextAlign.right,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (idx < specs.length - 1)
                              Divider(
                                height: 1,
                                color: isDark
                                    ? Colors.grey[850]
                                    : Colors.grey.shade200,
                              ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ],

                // Текстовое описание
                if (description.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    'Описание',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.5,
                      color: isDark ? Colors.white70 : Colors.black87,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),

      // ПРИЛИПАЮЩАЯ НИЖНЯЯ ПАНЕЛЬ: Цена слева + кнопка В корзину / - 1 + справа
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: AnimatedBuilder(
            animation: storeCart,
            builder: (_, __) {
              final qty = storeCart.quantityOf(widget.productId);
              return Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${formatStorePrice(price)} TMT',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            color: isDark
                                ? Colors.green[400]
                                : Colors.green[700],
                          ),
                        ),
                        if (oldPrice > price)
                          Text(
                            '${formatStorePrice(oldPrice)} TMT',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Colors.grey,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (isOutOfStock)
                    ElevatedButton(
                      onPressed: null,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'Нет в наличии',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    )
                  else if (qty == 0)
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue[700],
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 22, vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () =>
                          storeCart.addProduct(widget.productId, data),
                      icon: const Icon(Icons.add_shopping_cart, size: 20),
                      label: const Text(
                        'В корзину',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                    )
                  else
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.blue[700],
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            onPressed: () =>
                                storeCart.decrement(widget.productId),
                            icon: const Icon(Icons.remove, color: Colors.white),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              '$qty',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w900,
                                fontSize: 17,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () =>
                                storeCart.increment(widget.productId),
                            icon: const Icon(Icons.add, color: Colors.white),
                          ),
                        ],
                      ),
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
