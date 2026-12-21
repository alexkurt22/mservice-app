import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/loyalty_helper.dart';
import '../utils/store_helper.dart';
import 'my_orders_screen.dart';

/// Экран корзины и оформления заказа магазина (`orders` с `is_from_store: true`).
class CartScreen extends StatefulWidget {
  const CartScreen({super.key});

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  final TextEditingController _addressCtrl = TextEditingController();
  final TextEditingController _commentCtrl = TextEditingController();

  String _deliveryType = 'pickup'; // 'pickup' | 'delivery'
  bool _useBonuses = false;
  bool _isLoadingUser = true;
  bool _isSubmitting = false;

  String _clientPhone = '';
  String _clientName = 'Клиент';
  int _clientBonuses = 0;
  int _maxDiscountPercent = 30;

  @override
  void initState() {
    super.initState();
    _loadClientAndLoyalty();
  }

  @override
  void dispose() {
    _addressCtrl.dispose();
    _commentCtrl.dispose();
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
      String address = '';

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
          address = (data['address'] ?? '').toString().trim();
        }
      }

      if (mounted) {
        setState(() {
          _clientPhone = phone;
          _clientName = name;
          _clientBonuses = bonuses;
          _maxDiscountPercent = cfg['max_discount_percent'] as int? ?? 30;
          if (address.isNotEmpty && _addressCtrl.text.trim().isEmpty) {
            _addressCtrl.text = address;
          }
          _isLoadingUser = false;
        });
      }
    } catch (e) {
      debugPrint('Ошибка загрузки данных для корзины: $e');
      if (mounted) setState(() => _isLoadingUser = false);
    }
  }

  int _calcMaxUsableBonuses(double subtotal) {
    if (_clientBonuses <= 0 || _maxDiscountPercent <= 0 || subtotal <= 0) {
      return 0;
    }
    final byPercent = ((subtotal * _maxDiscountPercent) / 100.0).floor();
    return math.min(_clientBonuses, math.max(0, byPercent));
  }

  Future<void> _submitOrder() async {
    if (storeCart.isEmpty || _isSubmitting) return;

    String activePhone = _clientPhone;
    String activeName = _clientName;

    // Повторное чтение из SharedPreferences, если состояние ещё не успело подгрузиться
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

    final address = _addressCtrl.text.trim();
    if (_deliveryType == 'delivery' && address.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Укажите адрес доставки или выберите «Самовывоз»'),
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
      final int requestedBonuses =
          _useBonuses ? _calcMaxUsableBonuses(subtotal) : 0;

      final String summaryProblem = cartItems
          .map((i) => '${i.name} (x${i.quantity})')
          .join(', ');
      final String comment = _commentCtrl.text.trim();

      final clientRef = db.collection('clients').doc(activePhone);
      final orderRef = db.collection('orders').doc();

      await db.runTransaction((tx) async {
        // 1. Читаем клиента и все товары ДО любых записей (требование Firestore Transaction)
        final clientSnap = await tx.get(clientRef);
        final clientData = clientSnap.data();
        final int freshBonuses = getClientBonuses(clientData);
        final String dbClientName = (clientData?['name'] ?? '').toString().trim();
        final String orderClientName =
            dbClientName.isNotEmpty ? dbClientName : activeName;

        final int maxByPercent = _maxDiscountPercent > 0
            ? ((subtotal * _maxDiscountPercent) / 100.0).floor()
            : 0;
        final int actualBonusesUsed = requestedBonuses > 0
            ? math.min(requestedBonuses, math.min(freshBonuses, maxByPercent))
            : 0;
        final double finalPrice = math.max(0, subtotal - actualBonusesUsed);

        // Читаем текущие документы товаров для безопасного обновления stock (если in_stock)
        final productSnaps = <String, DocumentSnapshot>{};
        for (final item in cartItems) {
          final pRef = db.collection('products').doc(item.productId);
          productSnaps[item.productId] = await tx.get(pRef);
        }

        // 2. Списываем бонусы + пишем в bonus_history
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

        // 3. Обновляем адрес клиента, если выбрана доставка и адрес введён
        if (_deliveryType == 'delivery' && address.isNotEmpty) {
          tx.set(
            clientRef,
            {'address': address},
            SetOptions(merge: true),
          );
        }

        // 4. Аккуратно уменьшаем stock для товаров "В наличии" только если он реально задан и > 0
        // (не падаем, не уводим в минус и не меняем availability на out_of_stock)
        for (final item in cartItems) {
          final pSnap = productSnaps[item.productId];
          if (pSnap != null && pSnap.exists && pSnap.data() != null) {
            final pData = pSnap.data() as Map<String, dynamic>;
            final avail = ProductAvailability.normalize(pData);
            if (avail == ProductAvailability.inStock) {
              final rawStock = pData['stock'];
              final int curStock = rawStock is num
                  ? rawStock.toInt()
                  : (int.tryParse(rawStock?.toString() ?? '') ?? 0);
              if (curStock > 0) {
                final nextStock = math.max(0, curStock - item.quantity);
                tx.update(pSnap.reference, {'stock': nextStock});
              }
            }
          }
        }

        // 5. Создаём заказ в orders с is_from_store: true
        tx.set(orderRef, {
          'phone': activePhone,
          'client_name': orderClientName,
          'device_type': 'Заказ из магазина',
          'problem': summaryProblem,
          'status': 'new',
          'source': 'store',
          'is_from_store': true,
          'is_offline': false,
          'delivery_type': _deliveryType,
          'address': _deliveryType == 'delivery' ? address : '',
          if (comment.isNotEmpty) 'client_comment': comment,
          'store_items': cartItems.map((i) => i.toOrderItemMap()).toList(),
          'subtotal': subtotal,
          'bonuses_used': actualBonusesUsed,
          'price': finalPrice,
          'has_unread_update': false,
          'created_at': FieldValue.serverTimestamp(),
        });
      });

      storeCart.clear();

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
          content: const Text(
            'Ваш заказ из магазина передан менеджеру. Статус можно отслеживать в разделе «Мои заказы».',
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
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue[700],
                foregroundColor: Colors.white,
              ),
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Не удалось оформить заказ: ${e.toString().replaceFirst('Exception: ', '')}',
            ),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return AnimatedBuilder(
      animation: storeCart,
      builder: (context, _) {
        final items = storeCart.items;
        final double subtotal = storeCart.subtotal;
        final int maxBonuses = _calcMaxUsableBonuses(subtotal);
        final int bonusesToApply = _useBonuses ? maxBonuses : 0;
        final double finalTotal = math.max(0, subtotal - bonusesToApply);

        return Scaffold(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          appBar: AppBar(
            backgroundColor: Theme.of(context).cardColor,
            foregroundColor: isDark ? Colors.white : Colors.black87,
            elevation: 0.5,
            title: Text(
              'Корзина${items.isNotEmpty ? ' (${storeCart.totalCount})' : ''}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            actions: [
              if (items.isNotEmpty)
                TextButton(
                  onPressed: _isSubmitting ? null : () => storeCart.clear(),
                  child: const Text('Очистить',
                      style: TextStyle(color: Colors.redAccent)),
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
                            size: 72, color: Colors.grey[400]),
                        const SizedBox(height: 16),
                        Text(
                          'Корзина пуста',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: isDark ? Colors.white70 : Colors.blueGrey,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Добавьте нужные товары из каталога магазина.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey),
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
                        color: Theme.of(context).cardColor,
                        margin: const EdgeInsets.only(bottom: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: isDark
                                ? Colors.grey[800]!
                                : Colors.grey.shade200,
                          ),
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
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                              color: isDark
                                                  ? Colors.white
                                                  : Colors.black87,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          padding: EdgeInsets.zero,
                                          constraints: const BoxConstraints(
                                            minWidth: 28,
                                            minHeight: 28,
                                          ),
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            color: Colors.redAccent,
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
                                          style: TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 16,
                                            color: isDark
                                                ? Colors.green[400]
                                                : Colors.green[700],
                                          ),
                                        ),
                                        Container(
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.grey[850]
                                                : Colors.grey[100],
                                            borderRadius:
                                                BorderRadius.circular(10),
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
                                                icon: const Icon(Icons.remove,
                                                    size: 18),
                                                onPressed: _isSubmitting
                                                    ? null
                                                    : () => storeCart.decrement(
                                                        item.productId),
                                              ),
                                              Text(
                                                '${item.quantity}',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 14,
                                                ),
                                              ),
                                              IconButton(
                                                padding: EdgeInsets.zero,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 34,
                                                  minHeight: 34,
                                                ),
                                                icon: const Icon(Icons.add,
                                                    size: 18),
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

                    // СПОСОБ ПОЛУЧЕНИЯ: САМОВЫВОЗ / ДОСТАВКА
                    Card(
                      color: Theme.of(context).cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Способ получения',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                                color: isDark ? Colors.white : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: ChoiceChip(
                                    label: const Center(
                                      child: Text(
                                        'Самовывоз',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    selected: _deliveryType == 'pickup',
                                    selectedColor: Colors.blue[700],
                                    labelStyle: TextStyle(
                                      color: _deliveryType == 'pickup'
                                          ? Colors.white
                                          : (isDark
                                              ? Colors.white70
                                              : Colors.black87),
                                    ),
                                    showCheckmark: false,
                                    onSelected: _isSubmitting
                                        ? null
                                        : (_) => setState(
                                            () => _deliveryType = 'pickup'),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ChoiceChip(
                                    label: const Center(
                                      child: Text(
                                        'Доставка',
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    selected: _deliveryType == 'delivery',
                                    selectedColor: Colors.blue[700],
                                    labelStyle: TextStyle(
                                      color: _deliveryType == 'delivery'
                                          ? Colors.white
                                          : (isDark
                                              ? Colors.white70
                                              : Colors.black87),
                                    ),
                                    showCheckmark: false,
                                    onSelected: _isSubmitting
                                        ? null
                                        : (_) => setState(
                                            () => _deliveryType = 'delivery'),
                                  ),
                                ),
                              ],
                            ),
                            if (_deliveryType == 'delivery') ...[
                              const SizedBox(height: 12),
                              TextField(
                                controller: _addressCtrl,
                                style: TextStyle(
                                    color:
                                        isDark ? Colors.white : Colors.black87),
                                decoration: const InputDecoration(
                                  labelText: 'Адрес доставки *',
                                  prefixIcon: Icon(Icons.location_on_outlined),
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            TextField(
                              controller: _commentCtrl,
                              maxLines: 2,
                              style: TextStyle(
                                  color:
                                      isDark ? Colors.white : Colors.black87),
                              decoration: const InputDecoration(
                                labelText: 'Комментарий к заказу (необязательно)',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),

                    // СПИСАНИЕ БОНУСОВ
                    if (!_isLoadingUser)
                      Card(
                        color: Theme.of(context).cardColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: SwitchListTile(
                          secondary: const Icon(Icons.stars_rounded,
                              color: Colors.orange, size: 28),
                          title: Text(
                            'Списать бонусы',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          subtitle: Text(
                            maxBonuses > 0
                                ? 'Доступно к списанию: $maxBonuses бонусов (баланс: $_clientBonuses, до $_maxDiscountPercent% от суммы)'
                                : 'Баланс: $_clientBonuses бонусов (скидка до $_maxDiscountPercent%)',
                            style: const TextStyle(fontSize: 12),
                          ),
                          activeColor: Colors.orange,
                          value: _useBonuses && maxBonuses > 0,
                          onChanged: (maxBonuses > 0 && !_isSubmitting)
                              ? (val) => setState(() => _useBonuses = val)
                              : null,
                        ),
                      ),

                    const SizedBox(height: 12),

                    // ИТОГО
                    Card(
                      color: Theme.of(context).cardColor,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('Товары:',
                                    style: TextStyle(color: Colors.grey)),
                                Text('${formatStorePrice(subtotal)} TMT',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                              ],
                            ),
                            if (bonusesToApply > 0) ...[
                              const SizedBox(height: 6),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Скидка бонусами:',
                                      style: TextStyle(color: Colors.orange)),
                                  Text(
                                    '-$bonusesToApply TMT',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.orange,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                            const Divider(height: 20),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Итого к оплате:',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${formatStorePrice(finalTotal)} TMT',
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    color: isDark
                                        ? Colors.green[400]
                                        : Colors.green[700],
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
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: SizedBox(
                      height: 52,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green[700],
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        onPressed: _isSubmitting ? null : _submitOrder,
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                'ОФОРМИТЬ ЗАКАЗ • ${formatStorePrice(finalTotal)} TMT',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 15,
                                  letterSpacing: 0.5,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
