import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../widgets/drive_media_widgets.dart';
import 'loyalty_helper.dart';
import 'warranty_helper.dart';

/// Статусы наличия товара в магазине.
class ProductAvailability {
  static const String inStock = 'in_stock';
  static const String onOrder = 'on_order';
  static const String outOfStock = 'out_of_stock';

  static String normalize(Map<String, dynamic> data) {
    if (data['is_active'] == false) {
      return outOfStock;
    }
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

  static Color color(String status, {AppColors? colors}) {
    final c = colors ?? AppColors.light;
    switch (status) {
      case onOrder:
        return c.warning;
      case outOfStock:
        return c.danger;
      case inStock:
      default:
        return c.success;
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
/// Клиентское приложение строго не читает и не передаёт внутренние закупочные поля CRM.
class StoreCartItem {
  final String productId;
  final String name;
  final double price;
  final double oldPrice;
  final String condition;
  final String availability;
  final String barcode;
  final String? primaryDriveId;
  final int warrantyDays;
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
    this.warrantyDays = 0,
    this.quantity = 1,
  });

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
      warrantyDays: parseWarrantyDays(data['warranty_days']),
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
      'warranty_days': warrantyDays,
      if (barcode.isNotEmpty) 'barcode': barcode,
      if (primaryDriveId != null && primaryDriveId!.isNotEmpty)
        'drive_file_id': primaryDriveId,
    };
  }
}

/// Глобальный контроллер корзины (живёт между витриной, карточкой товара и экраном корзины).
/// Синхронизирует состояние корзины в `clients/{phone}` для мягкого напоминания о «брошенной корзине».
class StoreCartController extends ChangeNotifier {
  final Map<String, StoreCartItem> _items = {};
  Timer? _syncTimer;
  int _syncSeq = 0;

  List<StoreCartItem> get items => _items.values.toList();
  bool get isEmpty => _items.isEmpty;

  int get totalCount =>
      _items.values.fold(0, (sum, item) => sum + item.quantity);

  double get subtotal =>
      _items.values.fold(0.0, (sum, item) => sum + item.lineTotal);

  int quantityOf(String productId) => _items[productId]?.quantity ?? 0;

  void _scheduleRemoteCartSync({bool immediate = false}) {
    _syncTimer?.cancel();
    _syncTimer = null;
    final int seq = ++_syncSeq;
    final int count = totalCount;

    if (immediate) {
      _writeRemoteCartState(count, seq);
      return;
    }

    _syncTimer = Timer(const Duration(milliseconds: 600), () {
      _writeRemoteCartState(count, seq);
    });
  }

  Future<void> _writeRemoteCartState(int count, int seq) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (seq != _syncSeq) return;
      final raw =
          (prefs.getString('phone') ?? prefs.getString('user_phone') ?? '')
              .trim();
      if (raw.isEmpty) return;

      final phone = normalizeTmPhone(raw) ?? raw;
      final clientRef =
          FirebaseFirestore.instance.collection('clients').doc(phone);

      if (count > 0) {
        await clientRef.update({
          'cart_updated_at': FieldValue.serverTimestamp(),
          'cart_items_count': count,
          'cart_reminder_sent': false,
        });
      } else {
        await clientRef.update({
          'cart_items_count': 0,
          'cart_updated_at': null,
          'cart_reminder_sent': false,
        });
      }
    } catch (_) {
      // Не мешаем работе пользователя при отсутствии сети или неавторизованной сессии
    }
  }

  void addProduct(String productId, Map<String, dynamic> data) {
    if (data['is_active'] == false) return;
    final availability = ProductAvailability.normalize(data);
    if (availability == ProductAvailability.outOfStock) return;

    if (_items.containsKey(productId)) {
      _items[productId]!.quantity += 1;
    } else {
      _items[productId] = StoreCartItem.fromProductDoc(productId, data);
    }
    notifyListeners();
    _scheduleRemoteCartSync();
  }

  void increment(String productId) {
    final item = _items[productId];
    if (item == null) return;
    item.quantity += 1;
    notifyListeners();
    _scheduleRemoteCartSync();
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
    _scheduleRemoteCartSync(immediate: _items.isEmpty);
  }

  void remove(String productId) {
    if (_items.remove(productId) != null) {
      notifyListeners();
      _scheduleRemoteCartSync(immediate: _items.isEmpty);
    }
  }

  void clear({bool syncRemote = true}) {
    _syncTimer?.cancel();
    _syncTimer = null;
    final int seq = ++_syncSeq;
    final bool hadItems = _items.isNotEmpty;
    if (hadItems) {
      _items.clear();
      notifyListeners();
    }
    if (syncRemote && hadItems) {
      _writeRemoteCartState(0, seq);
    }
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
    final c = context.appColors;
    return ClipRRect(
      borderRadius: borderRadius,
      child: Container(
        color: c.surfaceSubtle,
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
                  color: c.textSecondary.withOpacity(0.55),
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
                    color: topStickerColor ?? c.danger,
                    borderRadius: BorderRadius.circular(6),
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
                      color: c.warning.withOpacity(0.95),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.85),
                        width: 1,
                      ),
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
