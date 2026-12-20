import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_service.dart';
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
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Colors.blue),
              title: const Text('Сделать фото'),
              onTap: () {
                Navigator.pop(context);
                _pickImage(ImageSource.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.orange),
              title: const Text('Выбрать из галереи'),
              onTap: () {
                Navigator.pop(context);
                _pickImage(ImageSource.gallery);
              },
            ),
          ],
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
      final isDark = Theme.of(context).brightness == Brightness.dark;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Theme.of(context).cardColor,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Icon(Icons.info_outline, color: Colors.orange, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Оплата перечислением',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            'Для оплаты перечислением вам требуется предварительно связаться с администрацией.\n\nОбратите внимание: цены могут отличаться, и мы работаем по предоплате.',
            style: TextStyle(
              color: isDark ? Colors.white70 : Colors.black87,
              height: 1.5,
              fontSize: 15,
            ),
          ),
          actionsPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                setState(() => _selectedPaymentMethod = 'Наличные');
              },
              child: const Text('Отмена', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue[600],
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                setState(() => _selectedPaymentMethod = 'Перечисление');
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SupportChatScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.chat, color: Colors.white, size: 20),
              label: const Text(
                'Связаться в чате',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        title: const Text(
          'Вызов мастера',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        backgroundColor: Theme.of(context).cardColor,
        foregroundColor: isDark ? Colors.white : Colors.black87,
        elevation: 1,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // --- БЛОК 1: НАПРАВЛЕНИЯ БИЗНЕСА ---
            Text(
              'КАТЕГОРИЯ',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.blueGrey,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 105,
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
                      duration: const Duration(milliseconds: 200),
                      width: 100,
                      margin: const EdgeInsets.only(right: 12),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? (isDark ? Colors.blue[900] : Colors.blue[50])
                            : Theme.of(context).cardColor,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? Colors.blue
                              : (isDark
                                  ? Colors.grey[800]!
                                  : Colors.grey.shade300),
                          width: isSelected ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            device['icon'],
                            size: 32,
                            color: isSelected
                                ? Colors.blue
                                : (isDark ? Colors.white54 : Colors.blueGrey),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            device['name'],
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: isSelected
                                  ? (isDark ? Colors.white : Colors.blue[900])
                                  : (isDark ? Colors.white70 : Colors.black87),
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
            const SizedBox(height: 28),
            Text(
              'ОПИШИТЕ ПРОБЛЕМУ',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.blueGrey,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            Card(
              elevation: 0,
              color: Theme.of(context).cardColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: isDark ? Colors.grey[800]! : Colors.grey.shade300,
                ),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(4.0),
                    child: TextField(
                      controller: _problemController,
                      maxLines: 4,
                      style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                      decoration: InputDecoration(
                        hintText:
                            'Что случилось?\nНапример: Не включается ноутбук, нужна заправка картриджа или ремонт.',
                        hintStyle: TextStyle(
                          color: isDark ? Colors.white24 : Colors.grey[400],
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        filled: true,
                        fillColor: Theme.of(context).cardColor,
                        contentPadding: const EdgeInsets.all(16),
                      ),
                    ),
                  ),
                  if (_attachedImage != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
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
                          style: const TextStyle(fontSize: 14),
                        ),
                        subtitle: _attachedFileSize != null
                            ? Text(
                                MediaService.formatFileSize(_attachedFileSize!),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey,
                                ),
                              )
                            : null,
                        trailing: IconButton(
                          icon: const Icon(Icons.close, color: Colors.red),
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
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color:
                              isDark ? Colors.grey[800]! : Colors.grey.shade200,
                        ),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Прикрепить фото (до 15 МБ)',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.grey[600],
                            fontSize: 13,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.add_a_photo_outlined,
                            color: isDark
                                ? Colors.blueGrey[300]
                                : Colors.blueGrey,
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
            const SizedBox(height: 24),
            Text(
              'АДРЕС (НЕОБЯЗАТЕЛЬНО)',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.blueGrey,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _addressController,
              style: TextStyle(color: isDark ? Colors.white : Colors.black87),
              decoration: InputDecoration(
                hintText: 'Адрес (необязательно, если нужен выезд)',
                hintStyle: TextStyle(
                  color: isDark ? Colors.white30 : Colors.grey[400],
                ),
                prefixIcon: Icon(
                  Icons.location_on_outlined,
                  color: isDark ? Colors.white54 : Colors.blueGrey,
                ),
                filled: true,
                fillColor: Theme.of(context).cardColor,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: isDark ? Colors.grey[800]! : Colors.grey.shade300,
                  ),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(
                    color: isDark ? Colors.grey[800]! : Colors.grey.shade300,
                  ),
                ),
              ),
            ),

            // --- БЛОК 3: СПОСОБ ОПЛАТЫ ---
            const SizedBox(height: 28),
            Text(
              'СПОСОБ ОПЛАТЫ',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white70 : Colors.blueGrey,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8.0,
              runSpacing: 8.0,
              children: _paymentMethods.map((method) {
                final isSelected = _selectedPaymentMethod == method;
                return ChoiceChip(
                  label: Text(method),
                  selected: isSelected,
                  onSelected: (selected) {
                    if (selected) _onPaymentMethodSelected(method);
                  },
                  avatar: Icon(
                    _getPaymentIcon(method),
                    color: isSelected
                        ? Colors.white
                        : (isDark ? Colors.white54 : Colors.blueGrey),
                    size: 18,
                  ),
                  selectedColor:
                      isDark ? Colors.blueGrey[700] : Colors.blueGrey[900],
                  backgroundColor: Theme.of(context).cardColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: isSelected
                          ? (isDark
                              ? Colors.blueGrey[700]!
                              : Colors.blueGrey[900]!)
                          : (isDark ? Colors.grey[800]! : Colors.grey.shade300),
                    ),
                  ),
                  labelStyle: TextStyle(
                    color: isSelected
                        ? Colors.white
                        : (isDark ? Colors.white70 : Colors.black87),
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                );
              }).toList(),
            ),

            const SizedBox(height: 36),

            // --- КНОПКА ОТПРАВКИ ---
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.orange[600],
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 4,
              ),
              onPressed: _isLoading ? null : _submitOrder,
              child: _isLoading
                  ? const SizedBox(
                      height: 24,
                      width: 24,
                      child: CircularProgressIndicator(
                        color: Colors.white,
                        strokeWidth: 3,
                      ),
                    )
                  : const Text(
                      'ОТПРАВИТЬ ЗАЯВКУ',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
