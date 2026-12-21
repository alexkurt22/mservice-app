import 'package:flutter/material.dart';
import '../widgets/drive_media_widgets.dart';

/// Статусы наличия товара в магазине.
class ProductAvailability {
  static const String inStock = 'in_stock';
  static const String onOrder = 'on_order';
  static const String outOfStock = 'out_of_stock';

  static String normalize(Map<String, dynamic> data) {
    final raw = (data['availability'] ?? '').toString().trim();
    if (raw == inStock || raw == onOrder || raw == outOfStock) {
      return raw;
    }
    final stockVal = data['stock'];
    final int stock = stockVal is num
        ? stockVal.toInt()
        : (int.tryParse(stockVal?.toString() ?? '') ?? 1);
    return stock > 0 ? inStock : outOfStock;
  }

  static String label(String status) {
    switch (status) {
      case onOrder:
        return 'Под заказ';
      case outOfStock:
        return 'Нет в наличии';
      case inStock:
      default:
        return 'В наличии';
    }
  }

  static Color color(String status) {
    switch (status) {
      case onOrder:
        return Colors.deepPurple;
      case outOfStock:
        return Colors.red;
      case inStock:
      default:
        return Colors.green;
    }
  }
}

double parseStorePrice(dynamic value) {
  if (value == null) return 0;
  if (value is num) return value.toDouble();
  final cleaned =
      value.toString().replaceAll(',', '.').replaceAll(' ', '').trim();
  return double.tryParse(cleaned) ?? 0;
}

String formatStorePrice(double value) {
  if ((value - value.roundToDouble()).abs() < 0.001) {
    return value.round().toString();
  }
  return value.toStringAsFixed(2);
}

int calcDiscountPercent(double price, double oldPrice) {
  if (oldPrice <= 0 || price <= 0 || oldPrice <= price) return 0;
  return (((oldPrice - price) / oldPrice) * 100).round().clamp(1, 99);
}

List<String> extractProductDriveIds(Map<String, dynamic> data) {
  final result = <String>[];
  final rawList = data['drive_file_ids'];
  if (rawList is List) {
    for (final item in rawList) {
      final id = item?.toString().trim() ?? '';
      if (id.isNotEmpty && !result.contains(id)) {
        result.add(id);
      }
    }
  }
  final single = (data['drive_file_id'] ?? '').toString().trim();
  if (single.isNotEmpty && !result.contains(single)) {
    result.insert(0, single);
  }
  return result;
}

List<Map<String, String>> extractProductSpecs(Map<String, dynamic> data) {
  final result = <Map<String, String>>[];
  final raw = data['specs'];
  if (raw is List) {
    for (final item in raw) {
      if (item is Map) {
        final k = (item['key'] ?? '').toString().trim();
        final v = (item['value'] ?? '').toString().trim();
        if (k.isNotEmpty && v.isNotEmpty) {
          result.add({'key': k, 'value': v});
        }
      }
    }
  }
  return result;
}

/// Позиция в корзине клиентского магазина.
/// Поля [_crmSupplier] и [_crmPurchasePrice] хранятся исключительно для передачи
/// в документ заказа CRM (`orders.store_items`) и НИКОГДА не показываются клиенту.
class StoreCartItem {
  final String productId;
  final String name;
  final double price;
  final double oldPrice;
  final String condition;
  final String availability;
  final String barcode;
  final String? primaryDriveId;
  final String _crmSupplier;
  final double _crmPurchasePrice;
  int quantity;

  StoreCartItem({
    required this.productId,
    required this.name,
    required this.price,
    required this.oldPrice,
    required this.condition,
    required this.availability,
    required this.barcode,
    required this.primaryDriveId,
    required String crmSupplier,
    required double crmPurchasePrice,
    this.quantity = 1,
  })  : _crmSupplier = crmSupplier,
        _crmPurchasePrice = crmPurchasePrice;

  double get lineTotal => price * quantity;

  factory StoreCartItem.fromProductDoc(
    String productId,
    Map<String, dynamic> data,
  ) {
    final driveIds = extractProductDriveIds(data);
    return StoreCartItem(
      productId: productId,
      name: (data['name'] ?? 'Товар').toString(),
      price: parseStorePrice(data['price']),
      oldPrice: parseStorePrice(data['old_price']),
      condition: (data['condition'] ?? 'Новый').toString(),
      availability: ProductAvailability.normalize(data),
      barcode: (data['barcode'] ?? '').toString().trim(),
      primaryDriveId: driveIds.isNotEmpty ? driveIds.first : null,
      crmSupplier: (data['supplier'] ?? '').toString().trim(),
      crmPurchasePrice: parseStorePrice(data['purchase_price']),
      quantity: 1,
    );
  }

  Map<String, dynamic> toOrderItemMap() {
    return {
      'product_id': productId,
      'name': name,
      'quantity': quantity,
      'price': price,
      if (oldPrice > price) 'old_price': oldPrice,
      'condition': condition,
      'availability': availability,
      if (barcode.isNotEmpty) 'barcode': barcode,
      if (primaryDriveId != null && primaryDriveId!.isNotEmpty)
        'drive_file_id': primaryDriveId,
      // Служебные поля для CRM (не показываются в клиентском UI)
      if (_crmSupplier.isNotEmpty) 'supplier': _crmSupplier,
      if (_crmPurchasePrice > 0) 'purchase_price': _crmPurchasePrice,
    };
  }
}

/// Глобальный контроллер корзины (живёт между витриной, карточкой товара и экраном корзины).
class StoreCartController extends ChangeNotifier {
  final Map<String, StoreCartItem> _items = {};

  List<StoreCartItem> get items => _items.values.toList();
  bool get isEmpty => _items.isEmpty;

  int get totalCount =>
      _items.values.fold(0, (sum, item) => sum + item.quantity);

  double get subtotal =>
      _items.values.fold(0.0, (sum, item) => sum + item.lineTotal);

  int quantityOf(String productId) => _items[productId]?.quantity ?? 0;

  void addProduct(String productId, Map<String, dynamic> data) {
    final availability = ProductAvailability.normalize(data);
    if (availability == ProductAvailability.outOfStock) return;

    if (_items.containsKey(productId)) {
      _items[productId]!.quantity += 1;
    } else {
      _items[productId] = StoreCartItem.fromProductDoc(productId, data);
    }
    notifyListeners();
  }

  void increment(String productId) {
    final item = _items[productId];
    if (item == null) return;
    item.quantity += 1;
    notifyListeners();
  }

  void decrement(String productId) {
    final item = _items[productId];
    if (item == null) return;
    if (item.quantity <= 1) {
      _items.remove(productId);
    } else {
      item.quantity -= 1;
    }
    notifyListeners();
  }

  void remove(String productId) {
    if (_items.remove(productId) != null) {
      notifyListeners();
    }
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    notifyListeners();
  }
}

final StoreCartController storeCart = StoreCartController();

/// Единый виджет фото товара для клиентской витрины (строго Google Drive):
/// - светлая подложка + `BoxFit.contain` (без обрезки фото разных пропорций);
/// - для Б/У-товаров — заметный аккуратный водяной знак / плашка «Б/У»;
/// - максимум 1 дополнительный стикер в верхнем левом углу (`-X%` / `Хит` / `Под заказ`).
class ProductPhotoCardBox extends StatelessWidget {
  final String? driveFileId;
  final bool isUsed;
  final String? topStickerText;
  final Color? topStickerColor;
  final bool thumbnail;
  final bool enableFullScreenTap;
  final BorderRadius borderRadius;

  const ProductPhotoCardBox({
    super.key,
    required this.driveFileId,
    required this.isUsed,
    this.topStickerText,
    this.topStickerColor,
    this.thumbnail = true,
    this.enableFullScreenTap = false,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius,
      child: Container(
        color: const Color(0xFFF6F7F9),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (driveFileId != null && driveFileId!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(6),
                child: DriveImageWidget(
                  fileId: driveFileId!,
                  width: double.infinity,
                  height: double.infinity,
                  fit: BoxFit.contain,
                  thumbnail: thumbnail,
                  borderRadius: BorderRadius.circular(6),
                  enableFullScreenTap: enableFullScreenTap,
                ),
              )
            else
              Center(
                child: Icon(
                  Icons.image_outlined,
                  size: 42,
                  color: Colors.grey[400],
                ),
              ),

            // Максимум 1 дополнительный стикер в углу (-15% / Хит / Под заказ)
            if (topStickerText != null && topStickerText!.isNotEmpty)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: topStickerColor ?? Colors.red,
                    borderRadius: BorderRadius.circular(6),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.15),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  child: Text(
                    topStickerText!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),

            // Водяной знак / плашка «Б/У» для Б/У-товаров
            if (isUsed)
              Positioned(
                right: 8,
                bottom: 8,
                child: IgnorePointer(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.orange[800]!.withOpacity(0.92),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.85),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.22),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: const Text(
                      'Б/У',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
