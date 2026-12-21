import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'home_screen.dart';
import 'main.dart'; // Подключаем для доступа к глобальному themeNotifier
import 'utils/loyalty_helper.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  _LoginScreenState createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isLogin = true;
  bool _isLoading = false;

  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  String? _currentCheckingPhone;
  bool _isFinishingVerification = false;

  Future<int> _capturePendingBonuses(String phone) async {
    final claimed = await claimPendingBonusesForPhone(phone);
    if (mounted && claimed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Вам зачислено $claimed подарочных бонусов от друзей! 🎉'),
        backgroundColor: Colors.green,
        duration: const Duration(seconds: 5),
      ));
    }
    return claimed;
  }

  Future<void> _submit() async {
    setState(() => _isLoading = true);
    FocusScope.of(context).unfocus();

    try {
      final rawPhone = _phoneController.text.trim().replaceAll(' ', '');
      final password = _passwordController.text.trim();

      if (rawPhone.isEmpty || password.isEmpty) {
        _showError('Заполните все обязательные поля');
        setState(() => _isLoading = false);
        return;
      }

      final fullPhone = normalizeTmPhone(rawPhone);
      if (fullPhone == null) {
        _showError('Введите 8 цифр корректного номера (коды: 60–65, 70–72)');
        setState(() => _isLoading = false);
        return;
      }

      if (_isLogin) {
        final doc = await FirebaseFirestore.instance.collection('clients').doc(fullPhone).get();
        if (doc.exists && doc.data() != null) {
          final data = doc.data()!;
          final savedPass = (data['password'] ?? '').toString().trim();
          if (savedPass.isEmpty || data['is_offline'] == true) {
            _showError('Этот номер ещё не зарегистрирован в приложении. Нажмите «Создать аккаунт».');
          } else if (savedPass == password) {
            if (data['is_approved'] == true) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('phone', fullPhone);
              await prefs.setString('client_name', (data['name'] ?? 'Клиент').toString());

              await _capturePendingBonuses(fullPhone);

              if (mounted) {
                Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeScreen()));
              }
            } else {
              setState(() {
                _currentCheckingPhone = fullPhone;
              });
            }
          } else {
            _showError('Неверный пароль');
          }
        } else {
          _showError('Пользователь не найден');
        }
      } else {
        final name = _nameController.text.trim();
        final confirm = _confirmPasswordController.text.trim();

        if (name.isEmpty || confirm.isEmpty) {
          _showError('Заполните все поля');
          setState(() => _isLoading = false);
          return;
        }
        if (password != confirm) {
          _showError('Пароли не совпадают!');
          setState(() => _isLoading = false);
          return;
        }
        if (password.length < 6) {
          _showError('Пароль должен содержать минимум 6 символов');
          setState(() => _isLoading = false);
          return;
        }

        final doc = await FirebaseFirestore.instance.collection('clients').doc(fullPhone).get();
        Map<String, dynamic>? existingData;

        if (doc.exists && doc.data() != null) {
          existingData = doc.data()!;
          final hasAppPassword = (existingData['password'] ?? '').toString().trim().isNotEmpty;
          final isOfflineProfile = existingData['is_offline'] == true || !hasAppPassword;

          // Оффлайн-клиентов и отклонённых пользователей пропускаем к регистрации без потери их данных!
          if (!isOfflineProfile &&
              (existingData['is_approved'] == true || existingData['rejection_reason'] == null)) {
            _showError('Пользователь уже зарегистрирован или ожидает подтверждения');
            setState(() => _isLoading = false);
            return;
          }
        }

        // --- ПРИВЕТСТВЕННЫЙ БОНУС ИЗ settings/loyalty ---
        final loyaltyCfg = await loadLoyaltySettings();
        final bool alreadyGotWelcome = existingData?['welcome_bonus_granted'] == true;
        final int welcomeBonus = alreadyGotWelcome
            ? 0
            : (loyaltyCfg['welcome_points'] as int? ?? 0);

        final String generatedCode = (Random().nextInt(9000) + 1000).toString();

        final db = FirebaseFirestore.instance;
        final batch = db.batch();
        final newClientRef = db.collection('clients').doc(fullPhone);

        // КРИТИЧНО: SetOptions(merge: true) сохраняет накопленные refills_count,
        // cartridge_refills, address и существующие bonus_points оффлайн-клиента!
        final Map<String, dynamic> profilePayload = {
          'name': name,
          'phone': fullPhone,
          'password': password,
          'is_offline': false,
          'is_approved': false,
          'sms_code': generatedCode,
          'rejection_reason': null,
          'registered_at': FieldValue.serverTimestamp(),
        };

        if (existingData == null || existingData['created_at'] == null) {
          profilePayload['created_at'] = FieldValue.serverTimestamp();
        }
        if (welcomeBonus > 0) {
          profilePayload['bonus_points'] = FieldValue.increment(welcomeBonus);
          profilePayload['welcome_bonus_granted'] = true;
          profilePayload['welcome_bonus_amount'] = welcomeBonus;
        } else if (existingData == null || existingData['bonus_points'] == null) {
          profilePayload['bonus_points'] = 0;
        }

        batch.set(newClientRef, profilePayload, SetOptions(merge: true));

        // Записываем историю бонусов при начислении приветственного бонуса
        if (welcomeBonus > 0) {
          final historyRef = newClientRef.collection('bonus_history').doc();
          batch.set(historyRef, {
            'amount': welcomeBonus,
            'description': 'Бонус за регистрацию 🎁',
            'created_at': FieldValue.serverTimestamp(),
          });
        }

        await batch.commit();

        setState(() {
          _currentCheckingPhone = fullPhone;
        });
      }
    } catch (e) {
      _showError('Ошибка: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: Colors.red[800]),
    );
  }

  Future<void> _sendSms(String code) async {
    final Uri smsUri = Uri(
      scheme: 'sms',
      path: '+99363644925',
      queryParameters: <String, String>{
        'body': code,
      },
    );
    if (await canLaunchUrl(smsUri)) {
      await launchUrl(smsUri);
    } else {
      final Uri smsUriFallback = Uri.parse('sms:+99363644925?body=$code');
      if (await canLaunchUrl(smsUriFallback)) {
        await launchUrl(smsUriFallback);
      }
    }
  }

  void _showForgotPasswordDialog() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Восстановление пароля', style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
        content: Text('Свяжитесь с администратором удобным для вас способом:', style: TextStyle(color: isDark ? Colors.white70 : Colors.black87)),
        contentPadding: const EdgeInsets.only(top: 16, left: 24, right: 24),
        actionsPadding: const EdgeInsets.all(16),
        actions: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.phone, color: Colors.green),
                title: Text('Позвонить', style: TextStyle(color: isDark ? Colors.white : Colors.black87)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final url = Uri.parse('tel:+99363644925');
                  if (await canLaunchUrl(url)) await launchUrl(url);
                },
              ),
              ListTile(
                leading: const Icon(Icons.sms, color: Colors.blue),
                title: Text('Написать SMS', style: TextStyle(color: isDark ? Colors.white : Colors.black87)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final url = Uri.parse('sms:+99363644925?body=Здравствуйте, я забыл пароль от аккаунта M-Service. Помогите восстановить.');
                  if (await canLaunchUrl(url)) await launchUrl(url);
                },
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена', style: TextStyle(color: Colors.grey))
              )
            ],
          )
        ],
      ),
    );
  }

  Widget _buildVerificationScreen(bool isDark) {
    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance.collection('clients').doc(_currentCheckingPhone).snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());

        final data = snapshot.data!.data() as Map<String, dynamic>?;
        if (data == null) return const Center(child: Text('Ошибка данных'));

        final bool isApproved = data['is_approved'] ?? false;
        final String? rejectionReason = data['rejection_reason'];
        final String smsCode = data['sms_code'] ?? '';
        final int welcomeGrantedAmount =
            ((data['welcome_bonus_amount'] ?? 0) as num).toInt();

        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isApproved) ...[
                  const Icon(Icons.check_circle, size: 80, color: Colors.green),
                  const SizedBox(height: 24),
                  Text('Спасибо за регистрацию!', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                  const SizedBox(height: 16),
                  const Text('Ваш аккаунт успешно подтвержден.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Colors.grey)),
                  const SizedBox(height: 32),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: Colors.green[700], padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: _isFinishingVerification
                        ? null
                        : () async {
                            setState(() => _isFinishingVerification = true);
                            try {
                              final prefs = await SharedPreferences.getInstance();
                              await prefs.setString('phone', _currentCheckingPhone!);
                              await prefs.setString('client_name', (data['name'] ?? 'Клиент').toString());

                              final claimed = await _capturePendingBonuses(_currentCheckingPhone!);

                              if (mounted) {
                                if (welcomeGrantedAmount > 0 && claimed == 0) {
                                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                    content: Text('Вам начислено $welcomeGrantedAmount приветственных бонусов 🎁'),
                                    backgroundColor: Colors.green[700],
                                    behavior: SnackBarBehavior.floating,
                                    duration: const Duration(seconds: 4),
                                  ));
                                }
                                Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const HomeScreen()));
                              }
                            } finally {
                              if (mounted) setState(() => _isFinishingVerification = false);
                            }
                          },
                    child: _isFinishingVerification
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                        : const Text('ДАЛЕЕ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                ]
                else if (rejectionReason != null && rejectionReason.isNotEmpty) ...[
                  const Icon(Icons.cancel, size: 80, color: Colors.red),
                  const SizedBox(height: 24),
                  const Text('Регистрация отклонена', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.red)),
                  const SizedBox(height: 16),
                  Text('Введены неверные данные.\nПричина: $rejectionReason', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: isDark ? Colors.white70 : Colors.black87)),
                  const SizedBox(height: 32),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: isDark ? Colors.blueGrey[700] : Colors.blueGrey[900], padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: () => setState(() => _currentCheckingPhone = null),
                    child: const Text('ИЗМЕНИТЬ НОМЕР ТЕЛЕФОНА', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ]
                else ...[
                  const Icon(Icons.mark_email_unread, size: 80, color: Colors.orange),
                  const SizedBox(height: 24),
                  Text('Подтверждение номера', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: isDark ? Colors.white : Colors.black87)),
                  const SizedBox(height: 16),
                  RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(
                      style: TextStyle(fontSize: 16, color: isDark ? Colors.white70 : Colors.black87, height: 1.5),
                      children: [
                        const TextSpan(text: 'Для завершения регистрации отправьте SMS с кодом '),
                        TextSpan(text: smsCode, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 20, color: isDark ? Colors.blue[300] : Colors.blueGrey)),
                        const TextSpan(text: ' на номер администратора.'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(backgroundColor: isDark ? Colors.blueGrey[700] : Colors.blueGrey[900], padding: const EdgeInsets.symmetric(vertical: 16)),
                    onPressed: () => _sendSms(smsCode),
                    icon: const Icon(Icons.sms, color: Colors.white),
                    label: const Text('ОТПРАВИТЬ SMS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(height: 32),
                  const CircularProgressIndicator(color: Colors.orange),
                  const SizedBox(height: 16),
                  const Text('Ожидание подтверждения администратором...', textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
                  const SizedBox(height: 32),
                  TextButton(
                    onPressed: () => setState(() => _currentCheckingPhone = null),
                    child: const Text('Вернуться назад', style: TextStyle(color: Colors.grey)),
                  )
                ]
              ],
            ),
          ),
        );
      },
    );
  }

  // --- БЕЗОПАСНАЯ КНОПКА ПЕРЕКЛЮЧЕНИЯ ТЕМЫ ---
  Widget _buildThemeToggleButton(bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            decoration: BoxDecoration(
              color: Theme.of(context).cardColor,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.3 : 0.05),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                )
              ]
            ),
            child: IconButton(
              icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode, color: isDark ? Colors.orange : Colors.blueGrey[900]),
              onPressed: () async {
                themeNotifier.value = isDark ? ThemeMode.light : ThemeMode.dark;
                final prefs = await SharedPreferences.getInstance();
                await prefs.setBool('is_dark_theme', !isDark);
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_currentCheckingPhone != null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SafeArea(
          child: Column(
            children: [
              _buildThemeToggleButton(isDark),
              Expanded(child: _buildVerificationScreen(isDark)),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            _buildThemeToggleButton(isDark),
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 32.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Icon(Icons.business_center, size: 48, color: isDark ? Colors.blueGrey[300] : Colors.blueGrey[900]),
                      const SizedBox(height: 16),
                      Text(
                        'M-SERVICE',
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: isDark ? Colors.white : Colors.blueGrey[900], letterSpacing: 1.5),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _isLogin ? 'ВХОД В СИСТЕМУ' : 'РЕГИСТРАЦИЯ',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.grey[500], letterSpacing: 1.0),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 48),

                      if (!_isLogin) ...[
                        _buildTextField(_nameController, 'Ваше имя', Icons.person, keyboardType: TextInputType.text, isDark: isDark),
                        const SizedBox(height: 16),
                      ],

                      _buildTextField(_phoneController, 'Номер телефона', Icons.phone, keyboardType: TextInputType.phone, prefixText: '+993 ', maxLength: 8, isDark: isDark),
                      const SizedBox(height: 16),

                      _buildTextField(_passwordController, 'Пароль', Icons.lock, obscureText: true, hintText: 'Минимум 6 символов', isDark: isDark),
                      const SizedBox(height: 16),

                      if (!_isLogin) ...[
                        _buildTextField(_confirmPasswordController, 'Повторите пароль', Icons.lock_outline, obscureText: true, isDark: isDark),
                      ],

                      if (_isLogin)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _showForgotPasswordDialog,
                            child: Text('Забыли пароль?', style: TextStyle(color: isDark ? Colors.blue[300] : Colors.blueGrey[700])),
                          ),
                        ),

                      SizedBox(height: _isLogin ? 16 : 32),

                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? Colors.blueGrey[700] : Colors.blueGrey[900],
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          elevation: 0,
                        ),
                        onPressed: _isLoading ? null : _submit,
                        child: _isLoading
                            ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Text(_isLogin ? 'ВОЙТИ' : 'ОТПРАВИТЬ', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, letterSpacing: 1.0)),
                      ),
                      const SizedBox(height: 24),

                      TextButton(
                        onPressed: () {
                          setState(() {
                            _isLogin = !_isLogin;
                            _phoneController.clear();
                            _passwordController.clear();
                            _nameController.clear();
                            _confirmPasswordController.clear();
                          });
                        },
                        child: Text(
                          _isLogin ? 'Нет аккаунта? Создать' : 'Уже есть аккаунт? Войти',
                          style: TextStyle(color: isDark ? Colors.grey[400] : Colors.blueGrey[600], fontSize: 15),
                        ),
                      ),
                      const SizedBox(height: 40),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField(TextEditingController controller, String label, IconData icon, {bool obscureText = false, TextInputType? keyboardType, String? prefixText, String? hintText, int? maxLength, required bool isDark}) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      obscureText: obscureText,
      maxLength: maxLength,
      textCapitalization: (keyboardType == TextInputType.name || keyboardType == TextInputType.text) ? TextCapitalization.words : TextCapitalization.none,
      inputFormatters: keyboardType == TextInputType.phone ? [FilteringTextInputFormatter.digitsOnly] : null,
      style: TextStyle(fontSize: 16, color: isDark ? Colors.white : Colors.black87),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: isDark ? Colors.white54 : Colors.grey[700]),
        hintText: hintText,
        hintStyle: TextStyle(color: isDark ? Colors.white24 : Colors.grey[400]),
        prefixText: prefixText,
        counterText: '',
        prefixStyle: TextStyle(fontSize: 16, color: isDark ? Colors.white : Colors.black87),
        prefixIcon: Icon(icon, color: isDark ? Colors.white54 : Colors.blueGrey[400]),
        filled: true,
        fillColor: isDark ? Colors.grey[800] : Colors.grey[100],
        contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: isDark ? Colors.blueGrey[300]! : Colors.blueGrey)),
      ),
    );
  }
}
