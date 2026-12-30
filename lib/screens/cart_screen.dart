import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/loyalty_helper.dart';
import '../utils/map_url_helper.dart';
import '../utils/order_number_helper.dart';
import '../utils/store_helper.dart';
import '../utils/warranty_helper.dart';
import '../widgets/brand_widgets.dart';
import 'map_picker_screen.dart';
import 'my_orders_screen.dart';

class _StoreCheckoutException implements Exception {
  final String message;
  const _StoreCheckoutException(this.message);

  @override
  String toString() => message;
}

/// Экран корзины и оформления заказа магазина (`orders` с `is_from_store: true`).
/// Поддерживает выбор произвольной суммы бонусов (0..maxAllowed) и 100% оплату бонусами.
class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final TextEditingController _addressCtrl = TextEditingController();
  final TextEditingController _addressMapUrlCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();
  final TextEditingController _bonusesCtrl = TextEditingController();

  bool _useBonuses = false;
  int _selectedBonuses = 0;
  String? _bonusClampHint;

  bool _isLoadingUser = true;
  bool _isSubmitting = false;

  String _clientPhone = '';
  String _clientName = 'Клиент';
  int _clientBonuses = 0;
  int _maxDiscountPercent = 100;
  List<ClientAddress> _savedAddresses = [];
  String? _selectedAddressId;
  bool _noAddressSelected = false;

  @override
  void initState() {
    super.initState();
    _loadClientAndLoyalty();
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _addressMapUrlCtrl.dispose();
    _commentCtrl.dispose();
    _bonusesCtrl.dispose();
    super.dispose();
  }

  Future<String> _resolvePhoneFromPrefs(SharedPreferences prefs) async {
    final raw = (prefs.getString('phone') ??
            prefs.getString('user_phone') ??
            '')
        .trim();
    if (raw.isEmpty) return '';
    return normalizeTmPhone(raw) ?? raw;
  }

  String _resolveNameFromPrefs(SharedPreferences prefs) {
    final raw = (prefs.getString('client_name') ??
            prefs.getString('user_name') ??
            '')
        .trim();
    return raw.isNotEmpty ? raw : 'Клиент';
  }

  Future<void> _loadClientAndLoyalty() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final phone = await _resolvePhoneFromPrefs(prefs);
      String name = _resolveNameFromPrefs(prefs);

      final cfg = await loadLoyaltySettings();
      int bonuses = 0;
      List<ClientAddress> parsedAddresses = const [];

      if (phone.isNotEmpty) {
        final doc = await FirebaseFirestore.instance
            .collection('clients')
            .doc(phone)
            .get();
        if (doc.exists && doc.data() != null) {
          final data = doc.data()!;
          bonuses = getClientBonuses(data);
          final dbName = (data['name'] ?? '').toString().trim();
          if (dbName.isNotEmpty) name = dbName;
          parsedAddresses = parseClientAddresses(data);
        }
      }

      if (mounted) {
        setState(() {
          _clientPhone = phone;
          _clientName = name;
          _clientBonuses = bonuses;
          _maxDiscountPercent = cfg['max_discount_percent'] as int? ?? 100;
          _savedAddresses = parsedAddresses;
          if (parsedAddresses.isNotEmpty) {
            final first = parsedAddresses.first;
            _selectedAddressId = first.id;
            _addressCtrl.text = first.address;
            _addressMapUrlCtrl.text = first.effectiveMapUrl;
          }
          _isLoadingUser = false;
        });
      }
    } catch (e) {
      debugPrint('Ошибка загрузки данных для корзины: $e');
      if (mounted) setState(() => _isLoadingUser = false);
    }
  }

  Future<void> _addAndSelectAddress() async {
    final added = await showClientAddressEditorDialog(
      context: context,
      title: 'Добавить адрес доставки',
    );
    if (added == null || !mounted) return;

    final updated = mergeClientAddressIntoList(
      _savedAddresses,
      address: added.address,
      mapUrl: added.effectiveMapUrl,
      overwriteExistingMapPoint: true,
    );

    final normAdded = normalizeClientAddressText(added.address);
    ClientAddress selected = updated.last;
    if (normAdded.isNotEmpty) {
      final match = updated
          .where((a) => normalizeClientAddressText(a.address) == normAdded)
          .toList();
      if (match.isNotEmpty) selected = match.first;
    } else if (added.hasMapPoint) {
      final match = updated
          .where((a) =>
              a.address.trim().isEmpty &&
              a.effectiveMapUrl == added.effectiveMapUrl)
          .toList();
      if (match.isNotEmpty) selected = match.first;
    }

    setState(() {
      _savedAddresses = updated;
      _selectedAddressId = selected.id;
      _noAddressSelected = false;
      _addressCtrl.text = selected.address;
      _addressMapUrlCtrl.text = selected.effectiveMapUrl;
    });

    if (_clientPhone.isNotEmpty) {
      try {
        await saveClientAddressesList(
          db: FirebaseFirestore.instance,
          phone: _clientPhone,
          addresses: updated,
        );
      } catch (e) {
        debugPrint('Ошибка сохранения адреса в профиль: $e');
      }
    }
  }

  int _calcMaxAllowed(double subtotal) {
    if (_clientBonuses <= 0 || _maxDiscountPercent <= 0 || subtotal <= 0) {
      return 0;
    }
    final byPercent = ((subtotal * _maxDiscountPercent) / 100.0).floor();
    return math.min(_clientBonuses, math.max(0, byPercent));
  }

  void _setSelectedBonuses(int value, int maxAllowed, {String? hint}) {
    final clamped = value.clamp(0, maxAllowed);
    setState(() {
      _selectedBonuses = clamped;
      _bonusClampHint = hint;
      final str = clamped.toString();
      if (_bonusesCtrl.text != str) {
        _bonusesCtrl.text = str;
        _bonusesCtrl.selection = TextSelection.fromPosition(
          TextPosition(offset: _bonusesCtrl.text.length),
        );
      }
    });
  }

  void _onBonusesTextChanged(String raw, int maxAllowed) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      setState(() {
        _selectedBonuses = 0;
        _bonusClampHint = null;
      });
      return;
    }
    final parsed = int.tryParse(digits) ?? 0;
    if (parsed > maxAllowed) {
      _setSelectedBonuses(
        maxAllowed,
        maxAllowed,
        hint: 'Максимум для этого заказа: $maxAllowed бонусов',
      );
    } else {
      setState(() {
        _selectedBonuses = parsed;
        _bonusClampHint = null;
      });
    }
  }

  Future<void> _submitOrder() async {
    if (storeCart.isEmpty || _isSubmitting) return;

    String activePhone = _clientPhone;
    String activeName = _clientName;

    if (activePhone.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      activePhone = await _resolvePhoneFromPrefs(prefs);
      if (activeName.isEmpty || activeName == 'Клиент') {
        activeName = _resolveNameFromPrefs(prefs);
      }
      if (mounted && activePhone.isNotEmpty) {
        setState(() {
          _clientPhone = activePhone;
          _clientName = activeName;
        });
      }
    }

    if (activePhone.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'Не удалось определить ваш аккаунт. Перезайдите в приложение.'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    String address = _addressCtrl.text.trim();
    String addressMapUrl = _addressMapUrlCtrl.text.trim();
    double? resolvedLat;
    double? resolvedLng;
    final bool noAddress = _noAddressSelected;

    if (noAddress) {
      address = '';
      addressMapUrl = '';
      resolvedLat = null;
      resolvedLng = null;
    } else if (_savedAddresses.isNotEmpty) {
      final matched = _savedAddresses
          .where((a) => a.id == _selectedAddressId)
          .toList();
      final sel = matched.isNotEmpty ? matched.first : _savedAddresses.first;
      address = sel.address.trim();
      addressMapUrl = sel.effectiveMapUrl;
      resolvedLat = sel.resolvedLat;
      resolvedLng = sel.resolvedLng;
    } else if (addressMapUrl.isNotEmpty) {
      final parsedCoords = parseMapCoordinates(addressMapUrl);
      resolvedLat = parsedCoords?.lat;
      resolvedLng = parsedCoords?.lng;
    }

    if (!noAddress && address.isEmpty && addressMapUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Укажите адрес доставки, выберите точку на карте или нажмите «Без адреса»'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final db = FirebaseFirestore.instance;
      final cartItems = storeCart.items;
      final double subtotal = storeCart.subtotal;
      final int maxAllowedLocal = _calcMaxAllowed(subtotal);
      final int requestedBonuses = _useBonuses
          ? _selectedBonuses.clamp(0, maxAllowedLocal)
          : 0;

      final String comment = _commentCtrl.text.trim();

      final clientRef = db.collection('clients').doc(activePhone);
      final orderRef = db.collection('orders').doc();
      final counterRef = db.collection('settings').doc('counters');
      final int existingOrdersCount = await countExistingOrders(db);

      double finalSubtotal = subtotal;

      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          await db.runTransaction((tx) async {
        // 1. Все чтения строго ДО любых записей (требование Firestore Transaction)
        final clientSnap = await tx.get(clientRef);
        final counterSnap = await tx.get(counterRef);
        final productSnaps = <String, DocumentSnapshot<Map<String, dynamic>>>{};
        for (final item in cartItems) {
          final pRef = db.collection('products').doc(item.productId);
          productSnaps[item.productId] = await tx.get(pRef);
        }

        // 2. Валидация каждого товара по свежим данным БД (существование, ручной статус availability, цена)
        double freshSubtotal = 0.0;
        final List<Map<String, dynamic>> freshOrderItems = [];
        final List<String> freshProblemParts = [];

        for (final item in cartItems) {
          final pSnap = productSnaps[item.productId];
          if (pSnap == null || !pSnap.exists || pSnap.data() == null) {
            throw _StoreCheckoutException(
              'Товар «${item.name}» больше не существует в каталоге. Удалите его из корзины.',
            );
          }

          final pData = pSnap.data()!;
          final String freshName = (pData['name'] ?? item.name).toString().trim();
          final String displayName =
              freshName.isNotEmpty ? freshName : item.name;

          final String avail = ProductAvailability.normalize(pData);
          if (avail == ProductAvailability.outOfStock) {
            throw _StoreCheckoutException(
              'Товар «$displayName» сейчас недоступен для заказа (нет в наличии). Удалите его из корзины.',
            );
          }

          final double freshPrice = parseStorePrice(pData['price']);
          if (freshPrice <= 0) {
            throw _StoreCheckoutException(
              'У товара «$displayName» не указана актуальная цена. Удалите его из корзины или обратитесь в поддержку.',
            );
          }
          final double freshOldPrice = parseStorePrice(pData['old_price']);

          freshSubtotal += freshPrice * item.quantity;
          freshProblemParts.add('$displayName (x${item.quantity})');

          final driveIds = extractProductDriveIds(pData);
          final String? freshDriveId =
              driveIds.isNotEmpty ? driveIds.first : item.primaryDriveId;
          final String freshBarcode =
              (pData['barcode'] ?? item.barcode).toString().trim();
          final String freshCondition =
              (pData['condition'] ?? item.condition).toString();
          final int freshWarranty = pData.containsKey('warranty_days')
              ? parseWarrantyDays(pData['warranty_days'])
              : item.warrantyDays;

          freshOrderItems.add({
            'product_id': item.productId,
            'name': displayName,
            'quantity': item.quantity,
            'price': freshPrice,
            if (freshOldPrice > freshPrice) 'old_price': freshOldPrice,
            'condition': freshCondition,
            'availability': avail,
            'warranty_days': freshWarranty,
            if (freshBarcode.isNotEmpty) 'barcode': freshBarcode,
            if (freshDriveId != null && freshDriveId.isNotEmpty)
              'drive_file_id': freshDriveId,
          });
        }

        freshSubtotal = (freshSubtotal * 100).round() / 100.0;
        finalSubtotal = freshSubtotal;

        final clientData = clientSnap.data();
        final int nextOrderNumber = computeNextOrderNumber(
          counterSnap.data(),
          existingOrdersCount,
        );
        final String docNumber =
            formatOrderDocNumber(nextOrderNumber, DateTime.now());
        final int freshBonuses = getClientBonuses(clientData);
        final String dbClientName =
            (clientData?['name'] ?? '').toString().trim();
        final String orderClientName =
            dbClientName.isNotEmpty ? dbClientName : activeName;

        // Пересчёт бонусов и денежного остатка строго от актуальной freshSubtotal из БД
        final int maxByPercent = _maxDiscountPercent > 0
            ? ((freshSubtotal * _maxDiscountPercent) / 100.0).floor()
            : 0;
        final int actualBonusesUsed = requestedBonuses > 0
            ? math.min(
                requestedBonuses,
                math.min(freshBonuses, math.max(0, maxByPercent)),
              )
            : 0;
        final double cashDue = math.max(
          0.0,
          ((freshSubtotal - actualBonusesUsed) * 100).round() / 100.0,
        );

        // 3. Списание ровно выбранного количества бонусов + bonus_history
        if (actualBonusesUsed > 0) {
          tx.set(
            clientRef,
            {'bonus_points': freshBonuses - actualBonusesUsed},
            SetOptions(merge: true),
          );
          final histRef = clientRef.collection('bonus_history').doc();
          tx.set(histRef, {
            'amount': -actualBonusesUsed,
            'description': 'Оплата заказа в магазине',
            'created_at': FieldValue.serverTimestamp(),
          });
        }

        // 4. Сохраняем адрес доставки в `addresses` (только если не выбрано «Без адреса»)
        // и сбрасываем статус брошенной корзины в профиле клиента
        final Map<String, dynamic> clientUpdatePayload = {
          'cart_items_count': 0,
          'cart_updated_at': null,
          'cart_reminder_sent': false,
        };
        if (!noAddress && (address.isNotEmpty || addressMapUrl.isNotEmpty)) {
          final mergedAddresses = mergeClientAddressIntoList(
            parseClientAddresses(clientData),
            address: address,
            mapUrl: addressMapUrl,
          );
          clientUpdatePayload
              .addAll(buildClientAddressesFirestorePayload(mergedAddresses));
        }
        tx.set(
          clientRef,
          clientUpdatePayload,
          SetOptions(merge: true),
        );

        // 5. Обновляем сквозной счётчик заказов и создаём заказ по свежим данным БД
        tx.set(
          counterRef,
          {
            'order_seq': nextOrderNumber,
            'updated_at': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );

        tx.set(orderRef, {
          'order_number': nextOrderNumber,
          'doc_number': docNumber,
          'phone': activePhone,
          'client_name': orderClientName,
          'device_type': 'Заказ из магазина',
          'problem': freshProblemParts.join(', '),
          'status': 'new',
          'source': 'store',
          'is_from_store': true,
          'is_offline': false,
          'delivery_type': 'delivery',
          'address': noAddress ? '' : address,
          'address_map_url': noAddress ? '' : addressMapUrl,
          'lat': noAddress ? null : resolvedLat,
          'lng': noAddress ? null : resolvedLng,
          'no_address': noAddress,
          if (comment.isNotEmpty) 'client_comment': comment,
          'store_items': freshOrderItems,
          'subtotal': freshSubtotal,
          'total_price': freshSubtotal,
          'bonuses_used': actualBonusesUsed,
          'bonuses_refunded': false,
          'cash_due': cashDue,
          'price': formatStorePrice(cashDue),
          'price_num': cashDue,
          'has_unread_update': false,
          'created_at': FieldValue.serverTimestamp(),
        });
          }).timeout(const Duration(seconds: 15));
          break;
        } on FirebaseException catch (fe) {
          final isTransient =
              fe.code == 'unavailable' || fe.code == 'deadline-exceeded';
          if (isTransient && attempt == 0) {
            await Future.delayed(const Duration(milliseconds: 1500));
            continue;
          }
          rethrow;
        }
      }

      final bool priceChanged = (finalSubtotal - subtotal).abs() > 0.009;
      storeCart.clear(syncRemote: false);

      if (!mounted) return;
      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: const Row(
            children: [
              Icon(Icons.check_circle, color: Colors.green, size: 28),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Заказ оформлен!',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: Text(
            priceChanged
                ? 'Ваш заказ из магазина передан менеджеру.\nИтоговая сумма пересчитана по актуальным ценам каталога: ${formatStorePrice(finalSubtotal)} TMT.\nСтатус можно отслеживать в разделе «Мои заказы».'
                : 'Ваш заказ из магазина передан менеджеру. Статус можно отслеживать в разделе «Мои заказы».',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.pop(context);
              },
              child: const Text('В магазин'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                Navigator.pushReplacement(
                  context,
                  MaterialPageRoute(builder: (_) => const MyOrdersScreen()),
                );
              },
              child: const Text('Мои заказы'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        final String msg = e is _StoreCheckoutException
            ? e.message
            : (e is FirebaseException &&
                    (e.code == 'unavailable' || e.code == 'deadline-exceeded')
                ? 'Не удалось связаться с сервером Firebase. Проверьте интернет-соединение и повторите попытку.'
                : 'Не удалось оформить заказ: ${e.toString().replaceFirst('Exception: ', '')}');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return AnimatedBuilder(
      animation: storeCart,
      builder: (context, _) {
        final items = storeCart.items;
        final double subtotal = storeCart.subtotal;
        final int maxAllowed = _calcMaxAllowed(subtotal);
        final bool canUseBonuses = _maxDiscountPercent > 0 && maxAllowed > 0;
        final int bonusesToUse = (_useBonuses && canUseBonuses)
            ? _selectedBonuses.clamp(0, maxAllowed)
            : 0;
        final double cashToPay = math.max(0.0, subtotal - bonusesToUse);
        final int remainingBonuses = math.max(0, _clientBonuses - bonusesToUse);
        final bool isFullyPaidByBonuses =
            bonusesToUse > 0 && cashToPay < 0.009;
        final bool usedAllAvailable =
            bonusesToUse > 0 && bonusesToUse == maxAllowed;

        return Scaffold(
          backgroundColor: c.background,
          appBar: AppBar(
            title: Text(
              'Корзина${items.isNotEmpty ? ' (${storeCart.totalCount})' : ''}',
            ),
            actions: [
              if (items.isNotEmpty)
                TextButton(
                  onPressed: _isSubmitting ? null : () => storeCart.clear(),
                  child: Text('Очистить', style: TextStyle(color: c.danger)),
                ),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.shopping_cart_outlined,
                            size: 68, color: c.textSecondary),
                        const SizedBox(height: 16),
                        Text(
                          'Корзина пуста',
                          style: AppTheme.displayStyle(
                            fontSize: 20,
                            color: c.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Добавьте нужные товары из каталога магазина.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: c.textSecondary),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 24),
                  children: [
                    // Список позиций
                    ...items.map((item) {
                      final isUsed = item.condition == 'Б/У';
                      return Card(
                        color: c.surface,
                        elevation: 0,
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          side: BorderSide(color: c.border, width: 1),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: 72,
                                height: 72,
                                child: ProductPhotoCardBox(
                                  driveFileId: item.primaryDriveId,
                                  isUsed: isUsed,
                                  thumbnail: true,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            item.name,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 14,
                                              color: c.textPrimary,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 28,
                                            minHeight: 28,
                                          ),
                                          icon: Icon(
                                            Icons.delete_outline,
                                            color: c.danger,
                                            size: 20,
                                          ),
                                          onPressed: _isSubmitting
                                              ? null
                                              : () => storeCart
                                                  .remove(item.productId),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          '${formatStorePrice(item.lineTotal)} TMT',
                                          style: AppTheme.displayStyle(
                                            fontSize: 16,
                                            color: c.success,
                                          ),
                                        ),
                                        Container(
                                          decoration: BoxDecoration(
                                            color: c.surfaceSubtle,
                                            borderRadius:
                                                BorderRadius.circular(10),
                                            border: Border.all(color: c.border),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 34,
                                                  minHeight: 34,
                                                ),
                                                icon: Icon(Icons.remove,
                                                    size: 18,
                                                    color: c.textPrimary),
                                                onPressed: _isSubmitting
                                                    ? null
                                                    : () => storeCart.decrement(
                                                        item.productId),
                                              ),
                                              Text(
                                                '${item.quantity}',
                                                style: AppTheme.displayStyle(
                                                  fontSize: 14,
                                                  color: c.textPrimary,
                                                ),
                                              ),
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 34,
                                                  minHeight: 34,
                                                ),
                                                icon: Icon(Icons.add,
                                                    size: 18,
                                                    color: c.textPrimary),
                                                onPressed: _isSubmitting
                                                    ? null
                                                    : () => storeCart.increment(
                                                        item.productId),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),

                    const SizedBox(height: 10),

                    // БЛОК ДОСТАВКИ (только доставка + автоподстановка адреса профиля)
                    Card(
                      color: c.surface,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        side: BorderSide(color: c.border, width: 1),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.local_shipping_outlined,
                                    color: c.accentText, size: 20),
                                const SizedBox(width: 8),
                                Text(
                                  'Доставка',
                                  style: AppTheme.displayStyle(
                                    fontSize: 15,
                                    color: c.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            if (_savedAddresses.isNotEmpty) ...[
                              ..._savedAddresses.map((addr) {
                                final bool isSelected = !_noAddressSelected &&
                                    _selectedAddressId == addr.id;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: ClientAddressRow(
                                    item: addr,
                                    selected: isSelected,
                                    leading: Icon(
                                      isSelected
                                          ? Icons.radio_button_checked_rounded
                                          : Icons.radio_button_unchecked_rounded,
                                      size: 20,
                                      color: isSelected
                                          ? c.accent
                                          : c.textSecondary,
                                    ),
                                    onTap: _isSubmitting
                                        ? null
                                        : () {
                                            setState(() {
                                              _selectedAddressId = addr.id;
                                              _noAddressSelected = false;
                                              _addressCtrl.text = addr.address;
                                              _addressMapUrlCtrl.text =
                                                  addr.effectiveMapUrl;
                                            });
                                          },
                                  ),
                                );
                              }),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: c.accentText,
                                      side: BorderSide(
                                        color: c.accent.withOpacity(0.6),
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: _isSubmitting
                                        ? null
                                        : _addAndSelectAddress,
                                    icon: const Icon(
                                      Icons.add_location_alt_outlined,
                                      size: 17,
                                    ),
                                    label: const Text(
                                      '+ Добавить адрес',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  FilterChip(
                                    label: const Text('Без адреса'),
                                    selected: _noAddressSelected,
                                    showCheckmark: false,
                                    selectedColor: c.surfaceSubtle,
                                    backgroundColor: c.surface,
                                    side: BorderSide(
                                      color: _noAddressSelected
                                          ? c.accent
                                          : c.border,
                                    ),
                                    labelStyle: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: _noAddressSelected
                                          ? c.accentText
                                          : c.textSecondary,
                                    ),
                                    onSelected: _isSubmitting
                                        ? null
                                        : (val) {
                                            setState(() {
                                              _noAddressSelected = val;
                                              if (!val &&
                                                  _selectedAddressId == null &&
                                                  _savedAddresses.isNotEmpty) {
                                                _selectedAddressId =
                                                    _savedAddresses.first.id;
                                              }
                                            });
                                          },
                                  ),
                                ],
                              ),
                            ] else ...[
                              TextField(
                                controller: _addressCtrl,
                                enabled: !_isSubmitting && !_noAddressSelected,
                                style: TextStyle(color: c.textPrimary),
                                decoration: const InputDecoration(
                                  labelText: 'Адрес доставки',
                                  prefixIcon: Icon(Icons.location_on_outlined),
                                ),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _addressMapUrlCtrl,
                                enabled: !_isSubmitting && !_noAddressSelected,
                                keyboardType: TextInputType.url,
                                style: TextStyle(color: c.textPrimary),
                                decoration: const InputDecoration(
                                  labelText:
                                      'Google Карты / координаты (необязательно)',
                                  hintText:
                                      'https://maps.app.goo.gl/... или 37.95, 58.38',
                                  prefixIcon: Icon(Icons.map_outlined),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: c.accentText,
                                      side: BorderSide(
                                        color: c.accent.withOpacity(0.6),
                                      ),
                                    ),
                                    onPressed: _isSubmitting
                                        ? null
                                        : () async {
                                            final pickedUrl =
                                                await Navigator.push<String>(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) => MapPickerScreen(
                                                  initialMapUrl:
                                                      _addressMapUrlCtrl.text
                                                          .trim(),
                                                ),
                                              ),
                                            );
                                            if (pickedUrl != null &&
                                                pickedUrl.trim().isNotEmpty &&
                                                mounted) {
                                              setState(() {
                                                _noAddressSelected = false;
                                                _addressMapUrlCtrl.text =
                                                    pickedUrl.trim();
                                              });
                                            }
                                          },
                                    icon: const Icon(
                                      Icons.add_location_alt_outlined,
                                      size: 18,
                                    ),
                                    label: const Text(
                                      'Выбрать на карте',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                  FilterChip(
                                    label: const Text('Без адреса'),
                                    selected: _noAddressSelected,
                                    showCheckmark: false,
                                    selectedColor: c.surfaceSubtle,
                                    backgroundColor: c.surface,
                                    side: BorderSide(
                                      color: _noAddressSelected
                                          ? c.accent
                                          : c.border,
                                    ),
                                    labelStyle: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: _noAddressSelected
                                          ? c.accentText
                                          : c.textSecondary,
                                    ),
                                    onSelected: _isSubmitting
                                        ? null
                                        : (val) => setState(
                                            () => _noAddressSelected = val),
                                  ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 12),
                            TextField(
                              controller: _commentCtrl,
                              maxLines: 2,
                              style: TextStyle(color: c.textPrimary),
                              decoration: const InputDecoration(
                                labelText:
                                    'Комментарий к заказу (необязательно)',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // СПИСАНИЕ БОНУСОВ (с произвольной суммой 0..maxAllowed)
                    if (!_isLoadingUser &&
                        _maxDiscountPercent > 0 &&
                        _clientBonuses > 0)
                      Card(
                        color: c.surface,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusCard),
                          side: BorderSide(
                            color: _useBonuses ? c.accent : c.border,
                            width: _useBonuses ? 1.4 : 1,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Column(
                            children: [
                              SwitchListTile(
                                secondary: Icon(Icons.stars_rounded,
                                    color: c.warning, size: 26),
                                title: Text(
                                  'Списать бонусы',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  'Баланс: $_clientBonuses • Можно списать до $maxAllowed (${_maxDiscountPercent == 100 ? 'до 100%' : 'до $_maxDiscountPercent%'})',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: c.textSecondary,
                                  ),
                                ),
                                value: _useBonuses && canUseBonuses,
                                onChanged: (canUseBonuses && !_isSubmitting)
                                    ? (val) {
                                        if (val) {
                                          setState(() => _useBonuses = true);
                                          _setSelectedBonuses(
                                              maxAllowed, maxAllowed);
                                        } else {
                                          setState(() {
                                            _useBonuses = false;
                                            _bonusClampHint = null;
                                          });
                                        }
                                      }
                                    : null,
                              ),
                              if (_useBonuses && canUseBonuses)
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(14, 0, 14, 12),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextField(
                                              controller: _bonusesCtrl,
                                              enabled: !_isSubmitting,
                                              keyboardType:
                                                  TextInputType.number,
                                              inputFormatters: [
                                                FilteringTextInputFormatter
                                                    .digitsOnly,
                                              ],
                                              onChanged: (v) =>
                                                  _onBonusesTextChanged(
                                                      v, maxAllowed),
                                              style: AppTheme.displayStyle(
                                                fontSize: 15,
                                                color: c.textPrimary,
                                              ),
                                              decoration: InputDecoration(
                                                labelText:
                                                    'Сколько бонусов списать',
                                                isDense: true,
                                                suffixText: 'из $maxAllowed',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          ElevatedButton(
                                            onPressed: _isSubmitting
                                                ? null
                                                : () => _setSelectedBonuses(
                                                    maxAllowed, maxAllowed),
                                            child: const Text('Макс'),
                                          ),
                                        ],
                                      ),
                                      if (maxAllowed > 0)
                                        Slider(
                                          value: bonusesToUse.toDouble(),
                                          min: 0,
                                          max: maxAllowed.toDouble(),
                                          activeColor: c.accent,
                                          onChanged: _isSubmitting
                                              ? null
                                              : (val) => _setSelectedBonuses(
                                                    val.round(),
                                                    maxAllowed,
                                                  ),
                                        ),
                                      if (_bonusClampHint != null)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 4),
                                          child: Text(
                                            _bonusClampHint!,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: c.warning,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        'Останется на счету: $remainingBonuses бонусов',
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: c.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                    const SizedBox(height: 12),

                    // ЧЁТКАЯ ФИНАНСОВАЯ РАЗБИВКА (ДЕНЬГИ VS БОНУСЫ)
                    Card(
                      color: c.surface,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        side: BorderSide(color: c.border, width: 1),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text('Товары:',
                                    style: TextStyle(color: c.textSecondary)),
                                Text('${formatStorePrice(subtotal)} TMT',
                                    style: AppTheme.displayStyle(
                                      fontSize: 15,
                                      color: c.textPrimary,
                                    )),
                              ],
                            ),
                            if (bonusesToUse > 0) ...[
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text('Оплата бонусами:',
                                      style: TextStyle(color: c.warning)),
                                  Text(
                                    '−$bonusesToUse',
                                    style: AppTheme.displayStyle(
                                      fontSize: 15,
                                      color: c.warning,
                                    ),
                                  ),
                                ],
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  'Останется на счету: $remainingBonuses бонусов',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: c.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                            const Divider(height: 20),
                            if (isFullyPaidByBonuses)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: c.success.withOpacity(0.14),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                      color: c.success.withOpacity(0.45)),
                                ),
                                child: Text(
                                  'Заказ полностью оплачивается бонусами (к доплате 0 TMT)',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                    color: c.success,
                                  ),
                                ),
                              )
                            else
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      usedAllAvailable
                                          ? 'К доплате деньгами:'
                                          : 'К оплате деньгами:',
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: c.textPrimary,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${formatStorePrice(cashToPay)} TMT',
                                    style: AppTheme.displayStyle(
                                      fontSize: 20,
                                      color: c.success,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
          bottomNavigationBar: items.isEmpty
              ? null
              : Container(
                  decoration: BoxDecoration(
                    color: c.surface,
                    border: Border(top: BorderSide(color: c.border, width: 1)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: double.infinity,
                            height: 52,
                            child: AppButton(
                              label: isFullyPaidByBonuses
                                  ? 'Оформить заказ • Оплачено бонусами'
                                  : 'Оформить заказ • ${formatStorePrice(cashToPay)} TMT',
                              variant: AppButtonVariant.success,
                              isLoading: _isSubmitting,
                              onPressed: _submitOrder,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
