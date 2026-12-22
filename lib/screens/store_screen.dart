import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../utils/store_helper.dart';
import '../widgets/brand_widgets.dart';
import 'cart_screen.dart';
import 'product_details_screen.dart';

/// Гибридная витрина магазина в `mservice-app`:
/// - живой поиск (название/артикул) + переключатель Все / Новые / Б/У;
/// - быстрые чипсы категорий + шторка «☰ Каталог» (категории и 1 уровень подкатегорий);
/// - условная горизонтальная полка «🔥 Хиты и скидки»;
/// - единая сетка 2 в ряд с одинаковой высотой мини-карточек (фото 1:1 BoxFit.contain,
///   «Б/У», макс. 1 стикер, название в 2 строки, цена/старая цена, кнопка + В корзину / - 1 +);
/// - плавающая нижняя полоса корзины «Корзина (N) • X TMT →».
class StoreScreen extends StatefulWidget {
  const StoreScreen({super.key});

  @override
  State<StoreScreen> createState() => _StoreScreenState();
}

class _StoreScreenState extends State<StoreScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _conditionFilter = 'Все'; // 'Все' | 'Новый' | 'Б/У'
  String? _selectedCategoryId;

  late Stream<QuerySnapshot> _categoriesStream;
  late Stream<QuerySnapshot> _productsStream;

  @override
  void initState() {
    super.initState();
    _initStreams();
  }

  void _initStreams() {
    _categoriesStream =
        FirebaseFirestore.instance.collection('shop_categories').snapshots();
    _productsStream =
        FirebaseFirestore.instance.collection('products').snapshots();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _compareCats(QueryDocumentSnapshot a, QueryDocumentSnapshot b) {
    final aMap = a.data() as Map<String, dynamic>;
    final bMap = b.data() as Map<String, dynamic>;
    final aSort = ((aMap['sort_order'] ?? 0) as num).toInt();
    final bSort = ((bMap['sort_order'] ?? 0) as num).toInt();
    if (aSort != bSort) return aSort.compareTo(bSort);
    return (aMap['name'] ?? '')
        .toString()
        .toLowerCase()
        .compareTo((bMap['name'] ?? '').toString().toLowerCase());
  }

  void _openCatalogSheet(
    List<QueryDocumentSnapshot> allCategories,
    Map<String, String?> parentById,
  ) {
    final c = context.appColors;
    final roots =
        allCategories.where((cat) => parentById[cat.id] == null).toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => FractionallySizedBox(
        heightFactor: 0.78,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 44,
                height: 4,
                decoration: BoxDecoration(
                  color: c.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                child: Row(
                  children: [
                    Icon(Icons.menu_book_outlined, color: c.accentText),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Каталог категорий',
                        style: AppTheme.displayStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: c.textSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.border),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                  children: [
                    ListTile(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                      selected: _selectedCategoryId == null,
                      selectedTileColor: c.accent.withOpacity(0.12),
                      selectedColor: c.accentText,
                      leading: Icon(
                        Icons.apps_rounded,
                        color: _selectedCategoryId == null
                            ? c.accentText
                            : c.textSecondary,
                      ),
                      title: Text(
                        'Все товары',
                        style: AppTheme.displayStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: _selectedCategoryId == null
                              ? c.accentText
                              : c.textPrimary,
                        ),
                      ),
                      onTap: () {
                        setState(() => _selectedCategoryId = null);
                        Navigator.pop(ctx);
                      },
                    ),
                    const SizedBox(height: 6),
                    if (roots.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            'Категории скоро появятся',
                            style: TextStyle(color: c.textSecondary),
                          ),
                        ),
                      )
                    else
                      ...roots.map((root) {
                        final rData = root.data() as Map<String, dynamic>;
                        final rName = (rData['name'] ?? '').toString();
                        final subs = allCategories
                            .where((cat) => parentById[cat.id] == root.id)
                            .toList();

                        if (subs.isEmpty) {
                          final bool isSel = _selectedCategoryId == root.id;
                          return ListTile(
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12)),
                            selected: isSel,
                            selectedTileColor: c.accent.withOpacity(0.12),
                            leading: Icon(
                              Icons.folder_outlined,
                              color: isSel ? c.accentText : c.textSecondary,
                            ),
                            title: Text(
                              rName,
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: isSel ? c.accentText : c.textPrimary,
                              ),
                            ),
                            onTap: () {
                              setState(() => _selectedCategoryId = root.id);
                              Navigator.pop(ctx);
                            },
                          );
                        }

                        return Card(
                          elevation: 0,
                          color: c.surfaceSubtle,
                          margin: const EdgeInsets.only(bottom: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: c.border),
                          ),
                          child: ExpansionTile(
                            shape: const Border(),
                            collapsedShape: const Border(),
                            iconColor: c.accentText,
                            collapsedIconColor: c.textSecondary,
                            initiallyExpanded: _selectedCategoryId == root.id ||
                                subs.any((s) => s.id == _selectedCategoryId),
                            leading: Icon(
                              Icons.folder_outlined,
                              color: c.textSecondary,
                            ),
                            title: Text(
                              rName,
                              style: AppTheme.displayStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: c.textPrimary,
                              ),
                            ),
                            children: [
                              ListTile(
                                dense: true,
                                contentPadding: const EdgeInsets.only(left: 44),
                                selected: _selectedCategoryId == root.id,
                                selectedTileColor: c.accent.withOpacity(0.10),
                                title: Text(
                                  'Все в «$rName»',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: c.accentText,
                                  ),
                                ),
                                onTap: () {
                                  setState(() => _selectedCategoryId = root.id);
                                  Navigator.pop(ctx);
                                },
                              ),
                              ...subs.map((sub) {
                                final sName = ((sub.data()
                                            as Map<String, dynamic>)['name'] ??
                                        '')
                                    .toString();
                                final bool isSubSel =
                                    _selectedCategoryId == sub.id;
                                return ListTile(
                                  dense: true,
                                  contentPadding:
                                      const EdgeInsets.only(left: 44),
                                  selected: isSubSel,
                                  selectedTileColor: c.accent.withOpacity(0.10),
                                  leading: Icon(
                                    Icons.subdirectory_arrow_right,
                                    size: 16,
                                    color: isSubSel
                                        ? c.accentText
                                        : c.textSecondary,
                                  ),
                                  title: Text(
                                    sName,
                                    style: TextStyle(
                                      color: isSubSel
                                          ? c.accentText
                                          : c.textPrimary,
                                      fontWeight: isSubSel
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                    ),
                                  ),
                                  onTap: () {
                                    setState(
                                        () => _selectedCategoryId = sub.id);
                                    Navigator.pop(ctx);
                                  },
                                );
                              }),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Единый стандарт мини-карточки товара (строго одинаковая высота в сетке 2 в ряд и в полке).
  Widget _buildProductMiniCard(
    QueryDocumentSnapshot doc,
    bool isDark, {
    double? fixedWidth,
  }) {
    final data = doc.data() as Map<String, dynamic>;
    final name = (data['name'] ?? 'Товар').toString();
    final price = parseStorePrice(data['price']);
    final oldPrice = parseStorePrice(data['old_price']);
    final discount = calcDiscountPercent(price, oldPrice);
    final isUsed = (data['condition'] ?? 'Новый').toString() == 'Б/У';
    final isHit = data['is_hit'] == true;
    final availability = ProductAvailability.normalize(data);
    final isOutOfStock = availability == ProductAvailability.outOfStock;
    final isOnOrder = availability == ProductAvailability.onOrder;

    final driveIds = extractProductDriveIds(data);
    final primaryDriveId = driveIds.isNotEmpty ? driveIds.first : null;

    final c = context.appColors;
    // Максимум 1 дополнительный стикер в углу фото (приоритет: -X% > Хит > Под заказ)
    String? stickerText;
    Color? stickerColor;
    if (discount > 0) {
      stickerText = '-$discount%';
      stickerColor = c.danger;
    } else if (isHit) {
      stickerText = 'Хит';
      stickerColor = c.warning;
    } else if (isOnOrder) {
      stickerText = 'Под заказ';
      stickerColor = c.accent;
    }

    final card = Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        side: BorderSide(color: c.border, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            buildAppPageRoute(
              ProductDetailsScreen(
                productId: doc.id,
                data: data,
              ),
            ),
          );
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Квадратное фото 1:1 с Hero-переходом в карточку товара
            AspectRatio(
              aspectRatio: 1.0,
              child: Hero(
                tag: 'product_photo_${doc.id}${fixedWidth != null ? '_hit' : ''}',
                child: ProductPhotoCardBox(
                  driveFileId: primaryDriveId,
                  isUsed: isUsed,
                  topStickerText: stickerText,
                  topStickerColor: stickerColor,
                  thumbnail: true,
                  enableFullScreenTap: false,
                  borderRadius: BorderRadius.zero,
                ),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 8, 9, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Название строго в 2 строки фиксированной высоты
                    SizedBox(
                      height: 34,
                      child: Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                          height: 1.3,
                          color: c.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Цена в Exo 2 + мелкая перечёркнутая старая цена
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            '${formatStorePrice(price)} TMT',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.displayStyle(
                              fontSize: 15,
                              color: c.success,
                            ),
                          ),
                        ),
                        if (oldPrice > price) ...[
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              formatStorePrice(oldPrice),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: c.textSecondary,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const Spacer(),
                    // Кнопка «+ В корзину» -> «- 1 +» (или «Нет в наличии»)
                    AnimatedBuilder(
                      animation: storeCart,
                      builder: (_, __) {
                        final qty = storeCart.quantityOf(doc.id);
                        if (isOutOfStock) {
                          return SizedBox(
                            width: double.infinity,
                            height: 32,
                            child: ElevatedButton(
                              onPressed: null,
                              style: ElevatedButton.styleFrom(
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: const Text(
                                'Нет в наличии',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          );
                        }

                        if (qty == 0) {
                          return SizedBox(
                            width: double.infinity,
                            height: 32,
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: c.accent,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: EdgeInsets.zero,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              onPressed: () => storeCart.addProduct(doc.id, data),
                              child: const Text(
                                '+ В корзину',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          );
                        }

                        return Container(
                          height: 32,
                          decoration: BoxDecoration(
                            color: c.accent,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () => storeCart.decrement(doc.id),
                                child: const SizedBox(
                                  width: 34,
                                  height: 32,
                                  child: Icon(Icons.remove,
                                      size: 16, color: Colors.white),
                                ),
                              ),
                              Text(
                                '$qty',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                ),
                              ),
                              InkWell(
                                borderRadius: BorderRadius.circular(9),
                                onTap: () => storeCart.increment(doc.id),
                                child: const SizedBox(
                                  width: 34,
                                  height: 32,
                                  child: Icon(Icons.add,
                                      size: 16, color: Colors.white),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (fixedWidth != null) {
      return SizedBox(width: fixedWidth, child: card);
    }
    return card;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return StreamBuilder<QuerySnapshot>(
      stream: _categoriesStream,
      builder: (context, catSnap) {
        final allCategories = (catSnap.data?.docs.toList() ?? [])
          ..sort(_compareCats);
        final Map<String, String> catNameById = {
          for (final c in allCategories)
            c.id: ((c.data() as Map<String, dynamic>)['name'] ?? '').toString(),
        };
        final Map<String, String?> parentById = {
          for (final c in allCategories)
            c.id: ((c.data() as Map<String, dynamic>)['parent_id'] ?? '')
                    .toString()
                    .trim()
                    .isNotEmpty
                ? ((c.data() as Map<String, dynamic>)['parent_id'])
                    .toString()
                    .trim()
                : null,
        };
        final rootCategories =
            allCategories.where((c) => parentById[c.id] == null).toList();

        return StreamBuilder<QuerySnapshot>(
          stream: _productsStream,
          builder: (context, prodSnap) {
            final allProducts = (prodSnap.data?.docs.toList() ?? [])
              ..sort((a, b) {
                final aData = a.data() as Map<String, dynamic>;
                final bData = b.data() as Map<String, dynamic>;
                // Товары "Нет в наличии" опускаем в конец списка, но не прячем
                final aOut = ProductAvailability.normalize(aData) ==
                    ProductAvailability.outOfStock;
                final bOut = ProductAvailability.normalize(bData) ==
                    ProductAvailability.outOfStock;
                if (aOut != bOut) return aOut ? 1 : -1;

                final aTs = aData['created_at'] as Timestamp?;
                final bTs = bData['created_at'] as Timestamp?;
                if (aTs == null && bTs == null) return 0;
                if (aTs == null) return 1;
                if (bTs == null) return -1;
                return bTs.compareTo(aTs);
              });

            // Фильтрация по состоянию, категории и поиску
            var filtered = allProducts;

            if (_conditionFilter != 'Все') {
              filtered = filtered.where((doc) {
                final cond = ((doc.data() as Map<String, dynamic>)['condition'] ??
                        'Новый')
                    .toString();
                return cond == _conditionFilter;
              }).toList();
            }

            if (_selectedCategoryId != null) {
              filtered = filtered.where((doc) {
                final cid = ((doc.data()
                            as Map<String, dynamic>)['category_id'] ??
                        '')
                    .toString()
                    .trim();
                if (cid == _selectedCategoryId) return true;
                if (cid.isNotEmpty && parentById[cid] == _selectedCategoryId) {
                  return true;
                }
                return false;
              }).toList();
            }

            if (_searchQuery.isNotEmpty) {
              filtered = filtered.where((doc) {
                final data = doc.data() as Map<String, dynamic>;
                final name = (data['name'] ?? '').toString().toLowerCase();
                final barcode =
                    (data['barcode'] ?? '').toString().toLowerCase();
                return name.contains(_searchQuery) ||
                    barcode.contains(_searchQuery);
              }).toList();
            }

            // Полка «🔥 Хиты и скидки» (показывается только если есть хиты или скидки)
            final hitsAndDiscounts = filtered.where((doc) {
              final data = doc.data() as Map<String, dynamic>;
              if (ProductAvailability.normalize(data) ==
                  ProductAvailability.outOfStock) {
                return false;
              }
              final price = parseStorePrice(data['price']);
              final oldPrice = parseStorePrice(data['old_price']);
              return data['is_hit'] == true || oldPrice > price;
            }).toList();

            final bool showHitsShelf = _searchQuery.isEmpty &&
                _selectedCategoryId == null &&
                hitsAndDiscounts.isNotEmpty;

            final selectedCatTitle = _selectedCategoryId != null
                ? (catNameById[_selectedCategoryId!] ?? '')
                : '';

            final c = context.appColors;
            return Scaffold(
              backgroundColor: c.background,
              appBar: AppBar(
                title: const Text('Магазин техники'),
                actions: [
                  AnimatedBuilder(
                    animation: storeCart,
                    builder: (_, __) {
                      final count = storeCart.totalCount;
                      return IconButton(
                        tooltip: 'Корзина',
                        icon: Badge(
                          isLabelVisible: count > 0,
                          backgroundColor: c.accent,
                          label: Text('$count'),
                          child: const Icon(Icons.shopping_cart_outlined),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            buildAppPageRoute(const CartScreen()),
                          );
                        },
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ),
              body: Stack(
                children: [
                  Column(
                    children: [
                      // Шапка: Поиск + Все / Новые / Б/У + чипсы категорий + ☰ Каталог
                      Container(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                        decoration: BoxDecoration(
                          color: c.surface,
                          border: Border(
                            bottom: BorderSide(color: c.border, width: 1),
                          ),
                        ),
                        child: Column(
                          children: [
                            // Живой поиск
                            TextField(
                              controller: _searchController,
                              style: TextStyle(color: c.textPrimary),
                              onChanged: (val) => setState(() =>
                                  _searchQuery = val.trim().toLowerCase()),
                              decoration: InputDecoration(
                                hintText: 'Поиск по названию или артикулу...',
                                hintStyle: TextStyle(
                                  fontSize: 13,
                                  color: c.textSecondary,
                                ),
                                prefixIcon: Icon(Icons.search_rounded,
                                    size: 20, color: c.textSecondary),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon:
                                            const Icon(Icons.close, size: 18),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                isDense: true,
                                contentPadding:
                                    const EdgeInsets.symmetric(vertical: 10),
                              ),
                            ),
                            const SizedBox(height: 8),

                            // Компактный переключатель Все / Новые / Б/У
                            Row(
                              children: ['Все', 'Новый', 'Б/У'].map((cond) {
                                final selected = _conditionFilter == cond;
                                final label =
                                    cond == 'Новый' ? 'Новые' : cond;
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 3),
                                    child: ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      label: Center(
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                            color: selected
                                                ? Colors.white
                                                : c.textPrimary,
                                          ),
                                        ),
                                      ),
                                      selected: selected,
                                      selectedColor: cond == 'Б/У'
                                          ? c.warning
                                          : c.accent,
                                      backgroundColor: c.surfaceSubtle,
                                      side: BorderSide(
                                        color: selected
                                            ? Colors.transparent
                                            : c.border,
                                      ),
                                      showCheckmark: false,
                                      onSelected: (_) => setState(
                                          () => _conditionFilter = cond),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 8),

                            // Кнопка «☰ Каталог» + быстрые чипсы категорий
                            SizedBox(
                              height: 36,
                              child: ListView(
                                scrollDirection: Axis.horizontal,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ActionChip(
                                      avatar: const Icon(Icons.menu_rounded,
                                          size: 16, color: Colors.white),
                                      label: const Text(
                                        'Каталог',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                      backgroundColor: c.accent,
                                      side: BorderSide.none,
                                      onPressed: () => _openCatalogSheet(
                                        allCategories,
                                        parentById,
                                      ),
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: FilterChip(
                                      label: const Text('Все',
                                          style: TextStyle(fontSize: 12)),
                                      selected: _selectedCategoryId == null,
                                      showCheckmark: false,
                                      onSelected: (_) => setState(
                                          () => _selectedCategoryId = null),
                                    ),
                                  ),
                                  ...rootCategories.map((c) {
                                    final cName = catNameById[c.id] ?? '';
                                    final isSel = _selectedCategoryId == c.id;
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: FilterChip(
                                        label: Text(cName,
                                            style:
                                                const TextStyle(fontSize: 12)),
                                        selected: isSel,
                                        showCheckmark: false,
                                        onSelected: (_) => setState(() =>
                                            _selectedCategoryId =
                                                isSel ? null : c.id),
                                      ),
                                    );
                                  }),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Основной контент: полка «🔥 Хиты и скидки» + сетка 2 в ряд
                      Expanded(
                        child: prodSnap.hasError
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.cloud_off_rounded,
                                          size: 52, color: c.textSecondary),
                                      const SizedBox(height: 12),
                                      Text(
                                        'Не удалось загрузить товары',
                                        style: AppTheme.displayStyle(
                                          fontSize: 16,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'Проверьте подключение к интернету и попробуйте снова.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 14),
                                      ElevatedButton.icon(
                                        onPressed: () =>
                                            setState(_initStreams),
                                        icon: const Icon(Icons.refresh_rounded,
                                            size: 18),
                                        label: const Text('Повторить'),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : (prodSnap.connectionState ==
                                        ConnectionState.waiting &&
                                    !prodSnap.hasData)
                                ? GridView.builder(
                                    padding: const EdgeInsets.all(12),
                                    itemCount: 6,
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 2,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                      mainAxisExtent: 260,
                                    ),
                                    itemBuilder: (_, __) => const AppShimmerBox(
                                      height: 260,
                                      borderRadius: 12,
                                    ),
                                  )
                                : filtered.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(24),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.storefront_outlined,
                                            size: 64,
                                            color: c.textSecondary
                                                .withOpacity(0.55),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            allProducts.isEmpty
                                                ? 'Товаров пока нет'
                                                : 'Ничего не найдено',
                                            style: AppTheme.displayStyle(
                                              color: c.textSecondary,
                                              fontSize: 17,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          if (_selectedCategoryId != null ||
                                              _searchQuery.isNotEmpty ||
                                              _conditionFilter != 'Все') ...[
                                            const SizedBox(height: 10),
                                            TextButton(
                                              onPressed: () {
                                                _searchController.clear();
                                                setState(() {
                                                  _searchQuery = '';
                                                  _conditionFilter = 'Все';
                                                  _selectedCategoryId = null;
                                                });
                                              },
                                              child: const Text(
                                                  'Сбросить фильтры'),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                  )
                                : AnimatedBuilder(
                                    animation: storeCart,
                                    builder: (_, __) {
                                      final double sysBottom =
                                          MediaQuery.of(context).padding.bottom;
                                      final double bottomSpace =
                                          (storeCart.isEmpty ? 28 : 96) +
                                              sysBottom;
                                      return CustomScrollView(
                                        slivers: [
                                          if (selectedCatTitle.isNotEmpty)
                                            SliverToBoxAdapter(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                        14, 12, 14, 4),
                                                child: Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        'Категория: $selectedCatTitle',
                                                        style: AppTheme
                                                            .displayStyle(
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          fontSize: 14,
                                                          color: c.textPrimary,
                                                        ),
                                                      ),
                                                    ),
                                                    TextButton(
                                                      onPressed: () => setState(
                                                          () =>
                                                              _selectedCategoryId =
                                                                  null),
                                                      child: const Text(
                                                          'Показать все',
                                                          style: TextStyle(
                                                              fontSize: 12)),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),

                                          // ПОЛКА «🔥 Хиты и скидки» (только если есть такие товары)
                                          if (showHitsShelf) ...[
                                            SliverToBoxAdapter(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                        14, 14, 14, 8),
                                                child: Text(
                                                  '🔥 Хиты и скидки',
                                                  style: AppTheme.displayStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w800,
                                                    color: c.textPrimary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            SliverToBoxAdapter(
                                              child: SizedBox(
                                                height: 274,
                                                child: ListView.separated(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 12),
                                                  scrollDirection:
                                                      Axis.horizontal,
                                                  itemCount:
                                                      hitsAndDiscounts.length,
                                                  separatorBuilder: (_, __) =>
                                                      const SizedBox(width: 10),
                                                  itemBuilder: (_, idx) =>
                                                      _buildProductMiniCard(
                                                    hitsAndDiscounts[idx],
                                                    isDark,
                                                    fixedWidth: 162,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            SliverToBoxAdapter(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                        14, 16, 14, 8),
                                                child: Text(
                                                  'Все товары',
                                                  style: AppTheme.displayStyle(
                                                    fontSize: 16,
                                                    fontWeight: FontWeight.w800,
                                                    color: c.textPrimary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],

                                          // СЕТКА 2 В РЯД СО СТРОГО ОДИНАКОВОЙ ВЫСОТОЙ КАРТОЧЕК
                                          SliverPadding(
                                            padding: EdgeInsets.fromLTRB(
                                              12,
                                              showHitsShelf ? 0 : 12,
                                              12,
                                              bottomSpace,
                                            ),
                                            sliver: SliverGrid(
                                              gridDelegate:
                                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: 2,
                                                crossAxisSpacing: 10,
                                                mainAxisSpacing: 10,
                                                mainAxisExtent: 294,
                                              ),
                                              delegate:
                                                  SliverChildBuilderDelegate(
                                                (context, index) =>
                                                    _buildProductMiniCard(
                                                  filtered[index],
                                                  isDark,
                                                ),
                                                childCount: filtered.length,
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                      ),
                    ],
                  ),

                  // ПЛАВАЮЩАЯ ПОЛОСА КОРЗИНЫ СНИЗУ («Корзина (N) • X TMT →»)
                  Positioned(
                    left: 14,
                    right: 14,
                    bottom: 14,
                    child: SafeArea(
                      top: false,
                      child: AnimatedBuilder(
                        animation: storeCart,
                        builder: (_, __) {
                          if (storeCart.isEmpty) return const SizedBox.shrink();
                          return Material(
                            elevation: 3,
                            borderRadius: BorderRadius.circular(12),
                            color: c.accent,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: () {
                                Navigator.push(
                                  context,
                                  buildAppPageRoute(const CartScreen()),
                                );
                              },
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 14),
                                child: Row(
                                  children: [
                                    const Icon(Icons.shopping_bag_outlined,
                                        color: Colors.white, size: 22),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Корзина (${storeCart.totalCount}) • ${formatStorePrice(storeCart.subtotal)} TMT',
                                        style: AppTheme.displayStyle(
                                          color: Colors.white,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                    const Icon(Icons.arrow_forward_rounded,
                                        color: Colors.white, size: 20),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
