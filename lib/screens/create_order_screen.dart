import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_service.dart';
import '../theme/app_theme.dart';
import '../utils/client_address_helper.dart';
import '../utils/loyalty_helper.dart';
import '../utils/map_url_helper.dart';
import '../utils/order_number_helper.dart';
import '../widgets/brand_widgets.dart';
import '../widgets/responsive_layout.dart';
import 'map_picker_screen.dart';
import 'support_chat_screen.dart';

class CreateOrderScreen extends StatefulWidget {
  const CreateOrderScreen({super.key});

  @override
  State<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

class _CreateOrderScreenState extends State<CreateOrderScreen> {
  final _problemController = TextEditingController();
  final _addressController = TextEditingController();
  final _addressMapUrlController = TextEditingController();

  static const String _fallbackDefaultCategory = 'Компьютерная техника';

  // --- КАТЕГОРИИ ЗАЯВОК (из settings/categories_v2; по умолчанию выбор скрыт) ---
  bool _showCategories = false;
  String _defaultCategoryName = _fallbackDefaultCategory;
  List<String> _categories = [_fallbackDefaultCategory];
  Map<String, List<String>> _subCategoriesByDir = {};
  String _selectedCategory = _fallbackDefaultCategory;
  String? _selectedSubCategory;

  // --- СПОСОБ ОПЛАТЫ ---
  String _selectedPaymentMethod = 'Наличные';
  final List<String> _paymentMethods = const [
    'Наличные',
    'Банковская карта',
    'Перечисление',
  ];

  // --- СПИСАНИЕ БОНУСОВ В УСЛУГАХ ---
  int _clientBonuses = 0;
  int _maxDiscountPercent = 100;
  bool _useBonusesRequested = false;

  bool _isLoading = false;
  String _clientPhone = '';
  List<ClientAddress> _savedAddresses = [];
  String? _selectedAddressId;
  bool _noAddressSelected = false;

  // --- МЕДИА ФАЙЛЫ (Google Drive) ---
  File? _attachedImage;
  String? _attachedFileName;
  int? _attachedFileSize;
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _loadSavedAddress();
    _loadCategories();
  }

  IconData _iconForCategory(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('комп') ||
        lower.contains('пк') ||
        lower.contains('ит') ||
        lower.contains('ноут') ||
        lower.contains('принт')) {
      return Icons.computer_outlined;
    }
    if (lower.contains('авто') || lower.contains('маш')) {
      return Icons.directions_car_outlined;
    }
    if (lower.contains('свар') || lower.contains('мебел')) {
      return Icons.handyman_outlined;
    }
    if (lower.contains('смарт') || lower.contains('телеф')) {
      return Icons.phone_android_outlined;
    }
    return Icons.category_outlined;
  }

  Future<void> _loadCategories() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('categories_v2')
          .get();
      if (!doc.exists || doc.data() == null || !mounted) return;

      final raw = doc.data()!;
      final bool showCats = raw['show_categories'] == true;
      final String rawDefault =
          (raw['default_category'] ?? '').toString().trim();
      final String resolvedDefault =
          rawDefault.isNotEmpty ? rawDefault : _fallbackDefaultCategory;

      final Map<String, List<String>> parsed = {};
      raw.forEach((key, value) {
        final cleanKey = key.trim();
        if (cleanKey.isNotEmpty &&
            cleanKey != 'show_categories' &&
            cleanKey != 'default_category' &&
            value is List) {
          final subs = value
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList()
            ..sort();
          parsed[cleanKey] = subs;
        }
      });

      final List<String> dirs = parsed.keys.toList()..sort();
      if (dirs.isEmpty) {
        dirs.add(resolvedDefault);
      } else if (dirs.contains(resolvedDefault)) {
        dirs.remove(resolvedDefault);
        dirs.insert(0, resolvedDefault);
      }

      setState(() {
        _showCategories = showCats;
        _defaultCategoryName = resolvedDefault;
        _categories = dirs;
        _subCategoriesByDir = parsed;
        _selectedCategory =
            dirs.contains(resolvedDefault) ? resolvedDefault : dirs.first;
        _selectedSubCategory = null;
      });
    } catch (_) {
      // При ошибке сети выбор категорий остаётся скрытым, используется базовая категория
    }
  }

  Future<void> _loadSavedAddress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawPhone = (prefs.getString('phone') ?? '').trim();
      final loyaltyCfg = await loadLoyaltySettings();
      final int maxPct =
          ((loyaltyCfg['max_discount_percent'] ?? 100) as num)
              .toInt()
              .clamp(0, 100);

      if (rawPhone.isEmpty) {
        if (mounted) {
          setState(() => _maxDiscountPercent = maxPct);
        }
        return;
      }
      final phone = normalizeTmPhone(rawPhone) ?? rawPhone;

      final doc = await FirebaseFirestore.instance
          .collection('clients')
          .doc(phone)
          .get();
      if (mounted) {
        final data = doc.exists ? doc.data() : null;
        final parsed = data != null
            ? parseClientAddresses(data)
            : const <ClientAddress>[];
        final bonuses = getClientBonuses(data);
        setState(() {
          _clientPhone = phone;
          _clientBonuses = bonuses;
          _maxDiscountPercent = maxPct;
          _savedAddresses = parsed;
          if (parsed.isNotEmpty) {
            final first = parsed.first;
            _selectedAddressId = first.id;
            _noAddressSelected = false;
            _addressController.text = first.address;
            _addressMapUrlController.text = first.effectiveMapUrl;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _addAndSelectAddress() async {
    final added = await showClientAddressEditorDialog(
      context: context,
      title: 'Добавить адрес',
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
      _addressController.text = selected.address;
      _addressMapUrlController.text = selected.effectiveMapUrl;
    });

    if (_clientPhone.startsWith('+993')) {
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

  @override
  void dispose() {
    _problemController.dispose();
    _addressController.dispose();
    _addressMapUrlController.dispose();
    super.dispose();
  }

  // --- ЛОГИКА ФОТО (проверка <= 15 МБ и Google Drive) ---
  Future<void> _pickImage(ImageSource source) async {
    try {
      final pickedFile = await _imagePicker.pickImage(
        source: source,
        imageQuality: 75,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (pickedFile == null) return;

      final file = File(pickedFile.path);
      final size = await MediaService.validateFileSize(file);
      final name = MediaService.sanitizeFileName(
        pickedFile.name.isNotEmpty
            ? pickedFile.name
            : MediaService.extractFileName(file.path),
      );

      if (mounted) {
        setState(() {
          _attachedImage = file;
          _attachedFileName = name;
          _attachedFileSize = size;
        });
      }
    } on MediaSizeLimitException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Ошибка фото: $e')));
      }
    }
  }

  void _showImageSourceDialog() {
    final c = context.appColors;
    showModalBottomSheet(
      context: context,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Wrap(
            children: [
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.accent.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.camera_alt_outlined, color: c.accentText),
                ),
                title: Text('Сделать фото',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: c.textPrimary)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickImage(ImageSource.camera);
                },
              ),
              ListTile(
                leading: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.accent.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.photo_library_outlined, color: c.accentText),
                ),
                title: Text('Выбрать из галереи',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: c.textPrimary)),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _pickImage(ImageSource.gallery);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  // --- ОТПРАВКА ---
  Future<void> _submitOrder() async {
    if (_problemController.text.trim().isEmpty && _attachedImage == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Пожалуйста, опишите проблему или прикрепите фото'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawPhone = (prefs.getString('phone') ?? '').trim();
      final phone = rawPhone.isNotEmpty
          ? (normalizeTmPhone(rawPhone) ?? rawPhone)
          : 'Неизвестный номер';
      final clientName =
          prefs.getString('client_name') ?? 'Неизвестный пользователь';
      String address = _addressController.text.trim();
      String addressMapUrl = _addressMapUrlController.text.trim();
      double? resolvedLat;
      double? resolvedLng;
      bool noAddress = false;

      if (_savedAddresses.isNotEmpty) {
        if (_noAddressSelected) {
          noAddress = true;
          address = '';
          addressMapUrl = '';
          resolvedLat = null;
          resolvedLng = null;
        } else {
          final matched = _savedAddresses
              .where((a) => a.id == _selectedAddressId)
              .toList();
          final sel = matched.isNotEmpty ? matched.first : _savedAddresses.first;
          address = sel.address.trim();
          addressMapUrl = sel.effectiveMapUrl;
          resolvedLat = sel.resolvedLat;
          resolvedLng = sel.resolvedLng;
          noAddress = address.isEmpty && addressMapUrl.isEmpty;
        }
      } else {
        if (_noAddressSelected || (address.isEmpty && addressMapUrl.isEmpty)) {
          noAddress = true;
          address = '';
          addressMapUrl = '';
          resolvedLat = null;
          resolvedLng = null;
        } else if (addressMapUrl.isNotEmpty) {
          final parsedCoords = parseMapCoordinates(addressMapUrl);
          resolvedLat = parsedCoords?.lat;
          resolvedLng = parsedCoords?.lng;
        }
      }

      final String fallbackCat = _defaultCategoryName.trim().isNotEmpty
          ? _defaultCategoryName.trim()
          : 'Общая заявка';
      final String effectiveCategory =
          _showCategories ? _selectedCategory : fallbackCat;
      final String effectiveDeviceType = (_showCategories &&
              _selectedSubCategory != null &&
              _selectedSubCategory!.isNotEmpty)
          ? '$effectiveCategory • $_selectedSubCategory'
          : effectiveCategory;
      final problemText = _problemController.text.trim().isNotEmpty
          ? _problemController.text.trim()
          : 'Фото поломки ($effectiveDeviceType)';

      final bool useBonusesRequested = _useBonusesRequested &&
          _clientBonuses > 0 &&
          _maxDiscountPercent > 0;

      final Map<String, dynamic> orderData = {
        'client_name': clientName,
        'phone': phone,
        'address': noAddress ? '' : address,
        'address_map_url': noAddress ? '' : addressMapUrl,
        'lat': noAddress ? null : resolvedLat,
        'lng': noAddress ? null : resolvedLng,
        'no_address': noAddress,
        'category': effectiveCategory,
        'device_type': effectiveDeviceType,
        'problem': problemText,
        'payment_method': _selectedPaymentMethod,
        'use_bonuses_requested': useBonusesRequested,
        if (useBonusesRequested) 'max_bonus_percent': _maxDiscountPercent,
        'status': 'new',
        'source': 'online',
        'is_offline': false,
        'created_at': FieldValue.serverTimestamp(),
        'has_unread_update': true,
        'has_debt': false,
      };

      if (_attachedImage != null) {
        final name = _attachedFileName ??
            MediaService.extractFileName(_attachedImage!.path);
        final mime = MediaService.guessMimeType(name);
        orderData['media_status'] = 'uploading';
        orderData['is_image'] = true;
        orderData['file_name'] = name;
        orderData['mime_type'] =
            mime.startsWith('image/') ? mime : 'image/jpeg';
        if (_attachedFileSize != null) {
          orderData['file_size'] = _attachedFileSize;
        }
      }

      final db = FirebaseFirestore.instance;
      final orderRef = db.collection('orders').doc();
      final counterRef = db.collection('settings').doc('counters');
      final int existingOrdersCount = await countExistingOrders(db);

      // Пробуем создать заказ в транзакции (для сквозного doc_number).
      // При временной недоступности gRPC без VPN (unavailable / deadline-exceeded)
      // делаем 1 повтор и безопасный fallback на обычную запись orderRef.set(),
      // которая работает через офлайн-очередь Firestore и не срывает заявку клиента.
      bool createdViaTransaction = false;
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          await db.runTransaction((tx) async {
            final counterSnap = await tx.get(counterRef);
            final int nextOrderNumber = computeNextOrderNumber(
              counterSnap.data(),
              existingOrdersCount,
            );
            final String docNumber =
                formatOrderDocNumber(nextOrderNumber, DateTime.now());

            tx.set(
              counterRef,
              {
                'order_seq': nextOrderNumber,
                'updated_at': FieldValue.serverTimestamp(),
              },
              SetOptions(merge: true),
            );
            tx.set(orderRef, {
              ...orderData,
              'order_number': nextOrderNumber,
              'doc_number': docNumber,
            });
          }).timeout(const Duration(seconds: 12));
          createdViaTransaction = true;
          break;
        } on FirebaseException catch (fe) {
          final isTransient =
              fe.code == 'unavailable' || fe.code == 'deadline-exceeded';
          if (isTransient && attempt == 0) {
            await Future.delayed(const Duration(milliseconds: 1500));
            continue;
          }
          if (isTransient) {
            debugPrint(
                'CreateOrder transaction fallback (code=${fe.code}): saving order directly');
            await orderRef.set(orderData);
            createdViaTransaction = true;
            break;
          }
          rethrow;
        } catch (e) {
          if (attempt == 0 && e.toString().contains('TimeoutException')) {
            await Future.delayed(const Duration(milliseconds: 1200));
            continue;
          }
          if (e.toString().contains('TimeoutException')) {
            await orderRef.set(orderData);
            createdViaTransaction = true;
            break;
          }
          rethrow;
        }
      }

      if (!createdViaTransaction) {
        await orderRef.set(orderData);
      }

      // Неблокирующее автосохранение нового адреса в профиль клиента (не срывает заявку при сбое сети)
      if (!noAddress &&
          phone.startsWith('+993') &&
          _savedAddresses.isEmpty &&
          (address.isNotEmpty || addressMapUrl.isNotEmpty)) {
        try {
          final updated = mergeClientAddressIntoList(
            _savedAddresses,
            address: address,
            mapUrl: addressMapUrl,
          );
          await saveClientAddressesList(
            db: FirebaseFirestore.instance,
            phone: phone,
            addresses: updated,
          ).timeout(const Duration(seconds: 6));
        } catch (e) {
          debugPrint('Не удалось автосохранить адрес в профиль: $e');
        }
      }

      // Загружаем фото поломки на Google Диск в папку orders
      if (_attachedImage != null) {
        final file = _attachedImage!;
        final fileName = _attachedFileName ?? MediaService.extractFileName(file.path);
        MediaService.uploadFileToDrive(
          file: file,
          folder: 'orders',
          customFileName: fileName,
          targetDocPath: 'orders/${orderRef.id}',
          waitForResult: false,
        ).catchError((Object e) async {
          await orderRef
              .update({
                'media_status': 'error',
                'media_error': e.toString().replaceFirst('Exception: ', ''),
              })
              .catchError((_) {});
          return null;
        });
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Заявка отправлена! Мастер скоро свяжется с вами.'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 4),
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        String errText = 'Ошибка отправки: $e';
        if (e is FirebaseException &&
            (e.code == 'unavailable' || e.code == 'deadline-exceeded')) {
          errText =
              'Не удалось связаться с сервером Firebase. Проверьте интернет-соединение и повторите попытку.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errText),
            backgroundColor: Colors.red,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  IconData _getPaymentIcon(String method) {
    if (method.contains('карта')) return Icons.credit_card;
    if (method.contains('Перечисление')) return Icons.account_balance;
    return Icons.payments;
  }

  void _onPaymentMethodSelected(String method) {
    setState(() => _selectedPaymentMethod = method);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppBar(
        title: const Text('Вызов мастера'),
      ),
      body: SafeArea(
        top: false,
        child: ResponsiveBody(
          preset: ResponsivePreset.form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16.0, 20.0, 16.0, 28.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // --- БЛОК 1: КАТЕГОРИИ (только если включено в settings/categories_v2.show_categories) ---
              if (_showCategories) ...[
                Text(
                  'КАТЕГОРИЯ',
                  style: AppTheme.displayStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.textSecondary,
                    letterSpacing: 1.1,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 102,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: _categories.length,
                    itemBuilder: (context, index) {
                      final catName = _categories[index];
                      final isSelected = _selectedCategory == catName;

                      return GestureDetector(
                        onTap: () => setState(() {
                          if (_selectedCategory != catName) {
                            _selectedCategory = catName;
                            _selectedSubCategory = null;
                          }
                        }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          constraints: const BoxConstraints(minWidth: 112),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          margin: const EdgeInsets.only(right: 10),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? c.accent.withOpacity(
                                    context.isDarkMode ? 0.2 : 0.1)
                                : c.surface,
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusCard),
                            border: Border.all(
                              color: isSelected ? c.accent : c.border,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                _iconForCategory(catName),
                                size: 30,
                                color:
                                    isSelected ? c.accentText : c.textSecondary,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                catName,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: isSelected
                                      ? c.accentText
                                      : c.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if ((_subCategoriesByDir[_selectedCategory] ?? const [])
                    .isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: (_subCategoriesByDir[_selectedCategory] ?? const [])
                        .map((sub) {
                      final isSubSelected = _selectedSubCategory == sub;
                      return ChoiceChip(
                        label: Text(sub),
                        selected: isSubSelected,
                        showCheckmark: false,
                        onSelected: (selected) {
                          setState(() {
                            _selectedSubCategory = selected ? sub : null;
                          });
                        },
                        selectedColor: c.accent,
                        backgroundColor: c.surface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(
                            color: isSubSelected ? c.accent : c.border,
                          ),
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12.5,
                          color: isSubSelected ? Colors.white : c.textPrimary,
                          fontWeight: isSubSelected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 22),
              ],

              // --- БЛОК 2: ОПИСАНИЕ ПРОБЛЕМЫ И ФОТО ---
              Text(
              'ОПИШИТЕ ПРОБЛЕМУ',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            Card(
              elevation: 0,
              color: c.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                side: BorderSide(color: c.border, width: 1),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(6.0),
                    child: TextField(
                      controller: _problemController,
                      maxLines: 4,
                      style: TextStyle(color: c.textPrimary),
                      decoration: InputDecoration(
                        hintText:
                            'Что случилось?\nНапример: Не включается ноутбук, нужна заправка картриджа или ремонт.',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: true,
                        fillColor: c.surface,
                        contentPadding: const EdgeInsets.all(12),
                      ),
                    ),
                  ),
                  if (_attachedImage != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.file(
                            _attachedImage!,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                          ),
                        ),
                        title: Text(
                          _attachedFileName ?? 'Фото прикреплено',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, color: c.textPrimary),
                        ),
                        subtitle: _attachedFileSize != null
                            ? Text(
                                MediaService.formatFileSize(_attachedFileSize!),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: c.textSecondary,
                                ),
                              )
                            : null,
                        trailing: IconButton(
                          icon: Icon(Icons.close, color: c.danger),
                          onPressed: () => setState(() {
                            _attachedImage = null;
                            _attachedFileName = null;
                            _attachedFileSize = null;
                          }),
                        ),
                      ),
                    ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: c.border)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Прикрепить фото (до 15 МБ)',
                          style: TextStyle(
                            color: c.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.add_a_photo_outlined,
                            color: c.accentText,
                          ),
                          onPressed: _showImageSourceDialog,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // --- БЛОК 2.5: АДРЕС (НЕОБЯЗАТЕЛЬНО) ---
            const SizedBox(height: 20),
            Text(
              'АДРЕС (НЕОБЯЗАТЕЛЬНО)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            if (_savedAddresses.isNotEmpty) ...[
              ..._savedAddresses.map((addr) {
                final bool isSelected =
                    !_noAddressSelected && _selectedAddressId == addr.id;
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
                      color: isSelected ? c.accent : c.textSecondary,
                    ),
                    onTap: () {
                      setState(() {
                        _selectedAddressId = addr.id;
                        _noAddressSelected = false;
                        _addressController.text = addr.address;
                        _addressMapUrlController.text = addr.effectiveMapUrl;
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
                      side: BorderSide(color: c.accent.withOpacity(0.6)),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _addAndSelectAddress,
                    icon: const Icon(Icons.add_location_alt_outlined, size: 17),
                    label: const Text(
                      '+ Добавить адрес',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  FilterChip(
                    label: const Text('Без адреса'),
                    selected: _noAddressSelected,
                    showCheckmark: false,
                    selectedColor: c.surfaceSubtle,
                    backgroundColor: c.surface,
                    side: BorderSide(
                      color: _noAddressSelected ? c.accent : c.border,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _noAddressSelected
                          ? c.accentText
                          : c.textSecondary,
                    ),
                    onSelected: (val) {
                      setState(() {
                        _noAddressSelected = val;
                        if (!val && _selectedAddressId == null) {
                          _selectedAddressId = _savedAddresses.first.id;
                        }
                      });
                    },
                  ),
                ],
              ),
            ] else ...[
              TextField(
                controller: _addressController,
                style: TextStyle(color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Адрес (необязательно, если нужен выезд)',
                  prefixIcon: Icon(Icons.location_on_outlined),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _addressMapUrlController,
                keyboardType: TextInputType.url,
                style: TextStyle(color: c.textPrimary),
                decoration: const InputDecoration(
                  hintText: 'Ссылка Google Карт или координаты (необязательно)',
                  prefixIcon: Icon(Icons.map_outlined),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.accentText,
                    side: BorderSide(color: c.accent.withOpacity(0.6)),
                  ),
                  onPressed: () async {
                    final pickedUrl = await Navigator.push<String>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => MapPickerScreen(
                          initialMapUrl: _addressMapUrlController.text.trim(),
                        ),
                      ),
                    );
                    if (pickedUrl != null &&
                        pickedUrl.trim().isNotEmpty &&
                        mounted) {
                      setState(() {
                        _addressMapUrlController.text = pickedUrl.trim();
                      });
                    }
                  },
                  icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                  label: const Text(
                    'Выбрать на карте',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],

            // --- БЛОК 3: СПОСОБ ОПЛАТЫ ---
            const SizedBox(height: 22),
            Text(
              'СПОСОБ ОПЛАТЫ',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: c.textSecondary,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: _paymentMethods.map((method) {
                final isSelected = _selectedPaymentMethod == method;
                return ChoiceChip(
                  label: Text(method),
                  selected: isSelected,
                  showCheckmark: false,
                  onSelected: (selected) {
                    if (selected) _onPaymentMethodSelected(method);
                  },
                  avatar: Icon(
                    _getPaymentIcon(method),
                    color: isSelected ? Colors.white : c.textSecondary,
                    size: 18,
                  ),
                  selectedColor: c.accent,
                  backgroundColor: c.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: isSelected ? c.accent : c.border,
                    ),
                  ),
                  labelStyle: TextStyle(
                    color: isSelected ? Colors.white : c.textPrimary,
                    fontWeight:
                        isSelected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                );
              }).toList(),
            ),

            // Компактная подсказка для «Перечисление»
            if (_selectedPaymentMethod == 'Перечисление') ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: c.accentText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Оплата по счёту (предоплата). Уточните детали с администратором',
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.38,
                              color: c.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.accentText,
                          side: BorderSide(color: c.accent.withOpacity(0.55)),
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () {
                          Navigator.push(
                            context,
                            buildAppPageRoute(const SupportChatScreen()),
                          );
                        },
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 16,
                        ),
                        label: const Text(
                          'Написать в чат',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // --- БЛОК 3.5: ТУМБЛЕР СПИСАНИЯ БОНУСОВ (скрыт при балансе <= 0) ---
            if (_clientBonuses > 0 && _maxDiscountPercent > 0) ...[
              const SizedBox(height: 16),
              Card(
                elevation: 0,
                margin: EdgeInsets.zero,
                color: c.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  side: BorderSide(
                    color: _useBonusesRequested ? c.accent : c.border,
                    width: _useBonusesRequested ? 1.4 : 1,
                  ),
                ),
                child: SwitchListTile(
                  secondary: Icon(
                    Icons.stars_rounded,
                    color: c.warning,
                    size: 26,
                  ),
                  title: Text(
                    'Списать бонусы',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: c.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'У вас $_clientBonuses TMT — можно списать до $_maxDiscountPercent% от итоговой суммы заказа после оценки мастера',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: c.textSecondary,
                    ),
                  ),
                  value: _useBonusesRequested,
                  onChanged: _isLoading
                      ? null
                      : (val) => setState(() => _useBonusesRequested = val),
                ),
              ),
            ],

            const SizedBox(height: 28),

            // --- КНОПКА ОТПРАВКИ ---
            AppButton(
              label: 'Отправить заявку',
              icon: Icons.send_rounded,
              isLoading: _isLoading,
              onPressed: _submitOrder,
            ),
            const SizedBox(height: 12),
          ],
        ),
        ),
        ),
      ),
    );
  }
}
