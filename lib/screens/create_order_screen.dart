import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_service.dart';
import '../theme/app_theme.dart';
import '../widgets/brand_widgets.dart';
import 'support_chat_screen.dart';

class CreateOrderScreen extends StatefulWidget {
  const CreateOrderScreen({super.key});

  @override
  State<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

class _CreateOrderScreenState extends State<CreateOrderScreen> {
  final _problemController = TextEditingController();
  final _addressController = TextEditingController();

  // --- ТИПЫ ТЕХНИКИ ---
  final List<Map<String, dynamic>> _deviceTypes = [
    {'name': 'Компьютеры / ИТ', 'icon': Icons.computer},
    {'name': 'Автосервис', 'icon': Icons.directions_car},
    {'name': 'Мебель / Сварка', 'icon': Icons.handyman},
    {'name': 'Другое', 'icon': Icons.category},
  ];
  String _selectedDeviceType = 'Компьютеры / ИТ';

  // --- СПОСОБ ОПЛАТЫ ---
  String _selectedPaymentMethod = 'Наличные';
  final List<String> _paymentMethods = [
    'Наличные',
    'Банковская карта',
    'Перечисление',
    'Оплата бонусами'
  ];

  bool _isLoading = false;
  String _savedProfileAddress = '';

  // --- МЕДИА ФАЙЛЫ (Google Drive) ---
  File? _attachedImage;
  String? _attachedFileName;
  int? _attachedFileSize;
  final ImagePicker _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _loadSavedAddress();
  }

  Future<void> _loadSavedAddress() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final phone = prefs.getString('phone');
      if (phone == null || phone.isEmpty) return;

      final doc = await FirebaseFirestore.instance
          .collection('clients')
          .doc(phone)
          .get();
      if (doc.exists) {
        final addr = (doc.data()?['address'] ?? '').toString().trim();
        if (addr.isNotEmpty && mounted) {
          setState(() {
            _savedProfileAddress = addr;
            if (_addressController.text.isEmpty) {
              _addressController.text = addr;
            }
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _problemController.dispose();
    _addressController.dispose();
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
      final phone = prefs.getString('phone') ?? 'Неизвестный номер';
      final clientName =
          prefs.getString('client_name') ?? 'Неизвестный пользователь';
      final address = _addressController.text.trim();
      final problemText = _problemController.text.trim().isNotEmpty
          ? _problemController.text.trim()
          : 'Фото поломки ($_selectedDeviceType)';

      final Map<String, dynamic> orderData = {
        'client_name': clientName,
        'phone': phone,
        if (address.isNotEmpty) 'address': address,
        'category': 'Вызов мастера',
        'device_type': _selectedDeviceType,
        'problem': problemText,
        'payment_method': _selectedPaymentMethod,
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

      final orderRef =
          await FirebaseFirestore.instance.collection('orders').add(orderData);

      // Если клиент указал новый адрес — сохраняем его в профиль клиента
      if (address.isNotEmpty &&
          address != _savedProfileAddress &&
          phone.startsWith('+993')) {
        await FirebaseFirestore.instance
            .collection('clients')
            .doc(phone)
            .set({'address': address}, SetOptions(merge: true));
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
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка отправки: $e'),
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
    if (method.contains('бонус')) return Icons.stars_rounded;
    return Icons.payments;
  }

  void _onPaymentMethodSelected(String method) {
    if (method == 'Перечисление') {
      final c = context.appColors;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Icon(Icons.info_outline_rounded, color: c.warning, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Оплата перечислением',
                  style: AppTheme.displayStyle(
                    fontSize: 17,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'Для оплаты перечислением вам требуется предварительно связаться с администрацией.\n\nОбратите внимание: цены могут отличаться, и мы работаем по предоплате.',
            style: TextStyle(
              color: c.textSecondary,
              height: 1.5,
              fontSize: 14.5,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                setState(() => _selectedPaymentMethod = 'Наличные');
              },
              child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
            ),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                setState(() => _selectedPaymentMethod = 'Перечисление');
                Navigator.push(
                  context,
                  buildAppPageRoute(const SupportChatScreen()),
                );
              },
              icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
              label: const Text('Связаться в чате'),
            ),
          ],
        ),
      );
    } else {
      setState(() => _selectedPaymentMethod = method);
    }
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16.0, 20.0, 16.0, 28.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // --- БЛОК 1: НАПРАВЛЕНИЯ ---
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
                itemCount: _deviceTypes.length,
                itemBuilder: (context, index) {
                  final device = _deviceTypes[index];
                  final isSelected = _selectedDeviceType == device['name'];

                  return GestureDetector(
                    onTap: () =>
                        setState(() => _selectedDeviceType = device['name']),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 102,
                      margin: const EdgeInsets.only(right: 10),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? c.accent.withOpacity(context.isDarkMode ? 0.2 : 0.1)
                            : c.surface,
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(
                          color: isSelected ? c.accent : c.border,
                          width: isSelected ? 1.5 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            device['icon'],
                            size: 30,
                            color: isSelected ? c.accentText : c.textSecondary,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            device['name'],
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: isSelected ? c.accentText : c.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

            // --- БЛОК 2: ОПИСАНИЕ ПРОБЛЕМЫ И ФОТО ---
            const SizedBox(height: 22),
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
            TextField(
              controller: _addressController,
              style: TextStyle(color: c.textPrimary),
              decoration: const InputDecoration(
                hintText: 'Адрес (необязательно, если нужен выезд)',
                prefixIcon: Icon(Icons.location_on_outlined),
              ),
            ),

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
    );
  }
}
