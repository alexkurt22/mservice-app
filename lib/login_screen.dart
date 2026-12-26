import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'home_screen.dart';
import 'main.dart';
import 'services/push_navigation_service.dart';
import 'theme/app_theme.dart';
import 'theme/brand_config.dart';
import 'utils/loyalty_helper.dart';
import 'widgets/brand_widgets.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isLogin = true;
  bool _isLoading = false;
  bool _isSuccess = false;

  final _phoneController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirm = true;

  // Счётчики для упругого встряхивания (shake) конкретного поля при ошибке
  int _nameShakeTick = 0;
  int _phoneShakeTick = 0;
  int _passShakeTick = 0;
  int _confirmShakeTick = 0;
  String? _errorField;

  String? _currentCheckingPhone;
  bool _isFinishingVerification = false;

  @override
  void dispose() {
    _phoneController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _triggerFieldError(String field, String message) {
    HapticFeedback.lightImpact();
    setState(() {
      _errorField = field;
      switch (field) {
        case 'name':
          _nameShakeTick++;
          break;
        case 'phone':
          _phoneShakeTick++;
          break;
        case 'password':
          _passShakeTick++;
          break;
        case 'confirm':
          _confirmShakeTick++;
          break;
      }
    });
    _showError(message);
  }

  Future<int> _capturePendingBonuses(String phone) async {
    final claimed = await claimPendingBonusesForPhone(phone);
    if (mounted && claimed > 0) {
      final c = context.appColors;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:
            Text('Вам зачислено $claimed подарочных бонусов от друзей! 🎉'),
        backgroundColor: c.success,
        duration: const Duration(seconds: 5),
      ));
    }
    return claimed;
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _errorField = null;
    });

    final rawPhone = _phoneController.text.trim().replaceAll(' ', '');
    final password = _passwordController.text.trim();

    if (!_isLogin && _nameController.text.trim().isEmpty) {
      _triggerFieldError('name', 'Введите ваше имя');
      return;
    }

    if (rawPhone.isEmpty) {
      _triggerFieldError('phone', 'Введите номер телефона');
      return;
    }

    final fullPhone = normalizeTmPhone(rawPhone);
    if (fullPhone == null) {
      _triggerFieldError(
        'phone',
        'Введите 8 цифр корректного номера (коды: 60–65, 70–72)',
      );
      return;
    }

    if (password.isEmpty) {
      _triggerFieldError('password', 'Введите пароль');
      return;
    }

    if (!_isLogin) {
      final confirm = _confirmPasswordController.text.trim();
      if (password.length < 6) {
        _triggerFieldError('password', 'Пароль должен содержать минимум 6 символов');
        return;
      }
      if (confirm.isEmpty) {
        _triggerFieldError('confirm', 'Повторите пароль');
        return;
      }
      if (password != confirm) {
        _triggerFieldError('confirm', 'Пароли не совпадают!');
        return;
      }
    }

    setState(() => _isLoading = true);

    try {
      if (_isLogin) {
        final doc = await FirebaseFirestore.instance
            .collection('clients')
            .doc(fullPhone)
            .get();
        if (doc.exists && doc.data() != null) {
          final data = doc.data()!;
          final savedPass = (data['password'] ?? '').toString().trim();
          if (savedPass.isEmpty || data['is_offline'] == true) {
            _triggerFieldError(
              'phone',
              'Этот номер ещё не зарегистрирован в приложении. Нажмите «Создать аккаунт».',
            );
          } else if (savedPass == password) {
            if (data['is_approved'] == true) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('phone', fullPhone);
              await prefs.setString(
                  'client_name', (data['name'] ?? 'Клиент').toString());
              unawaited(
                ClientPushNavigationService.instance.syncClientFcmToken(fullPhone),
              );

              await _capturePendingBonuses(fullPhone);

              if (mounted) {
                HapticFeedback.lightImpact();
                setState(() {
                  _isLoading = false;
                  _isSuccess = true;
                });
                await Future.delayed(const Duration(milliseconds: 420));
                if (mounted) {
                  Navigator.pushReplacement(
                    context,
                    buildAppPageRoute(const HomeScreen()),
                  );
                }
                return;
              }
            } else {
              setState(() {
                _currentCheckingPhone = fullPhone;
              });
            }
          } else {
            _triggerFieldError('password', 'Неверный пароль');
          }
        } else {
          _triggerFieldError('phone', 'Пользователь не найден');
        }
      } else {
        final name = _nameController.text.trim();

        final doc = await FirebaseFirestore.instance
            .collection('clients')
            .doc(fullPhone)
            .get();
        Map<String, dynamic>? existingData;

        if (doc.exists && doc.data() != null) {
          existingData = doc.data()!;
          final hasAppPassword =
              (existingData['password'] ?? '').toString().trim().isNotEmpty;
          final isOfflineProfile =
              existingData['is_offline'] == true || !hasAppPassword;

          // Оффлайн-клиентов и отклонённых пользователей пропускаем к регистрации без потери их данных!
          if (!isOfflineProfile &&
              (existingData['is_approved'] == true ||
                  existingData['rejection_reason'] == null)) {
            _triggerFieldError(
              'phone',
              'Пользователь уже зарегистрирован или ожидает подтверждения',
            );
            setState(() => _isLoading = false);
            return;
          }
        }

        // --- ПРИВЕТСТВЕННЫЙ БОНУС ИЗ settings/loyalty ---
        final loyaltyCfg = await loadLoyaltySettings();
        final bool alreadyGotWelcome =
            existingData?['welcome_bonus_granted'] == true;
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
        } else if (existingData == null ||
            existingData['bonus_points'] == null) {
          profilePayload['bonus_points'] = 0;
        }

        batch.set(newClientRef, profilePayload, SetOptions(merge: true));

        if (welcomeBonus > 0) {
          final historyRef = newClientRef.collection('bonus_history').doc();
          batch.set(historyRef, {
            'amount': welcomeBonus,
            'description': 'Бонус за регистрацию 🎁',
            'created_at': FieldValue.serverTimestamp(),
          });
        }

        await batch.commit();

        if (mounted) {
          HapticFeedback.lightImpact();
          setState(() {
            _currentCheckingPhone = fullPhone;
          });
        }
      }
    } catch (e) {
      _showError('Ошибка: $e');
    } finally {
      if (mounted && !_isSuccess) setState(() => _isLoading = false);
    }
  }

  void _showError(String msg) {
    final c = context.appColors;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: c.danger),
    );
  }

  Future<void> _sendSms(String code) async {
    final Uri smsUri = buildSmsUri(BrandConfig.primaryPhoneRaw, code);
    if (await canLaunchUrl(smsUri)) {
      await launchUrl(smsUri);
    }
  }

  /// «Забыли пароль?» — строго два варианта: Позвонить и Написать SMS на +993 63 64-49-25.
  void _showForgotPasswordDialog() {
    final c = context.appColors;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Восстановление пароля'),
        content: Text(
          'Свяжитесь с администратором ${BrandConfig.name} (${BrandConfig.primaryPhone}) удобным для вас способом:',
          style: TextStyle(color: c.textSecondary, height: 1.4),
        ),
        contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        actions: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: c.border),
                ),
                tileColor: c.surfaceSubtle,
                leading: Icon(Icons.phone_outlined, color: c.success),
                title: Text(
                  'Позвонить',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                subtitle: Text(
                  BrandConfig.primaryPhone,
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final url = Uri.parse('tel:${BrandConfig.primaryPhoneRaw}');
                  if (await canLaunchUrl(url)) await launchUrl(url);
                },
              ),
              const SizedBox(height: 10),
              ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: c.border),
                ),
                tileColor: c.surfaceSubtle,
                leading: Icon(Icons.sms_outlined, color: c.accentText),
                title: Text(
                  'Написать SMS',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                subtitle: Text(
                  BrandConfig.primaryPhone,
                  style: TextStyle(fontSize: 12, color: c.textSecondary),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  final url = buildSmsUri(
                    BrandConfig.primaryPhoneRaw,
                    'Здравствуйте, я забыл пароль от аккаунта MService. Помогите восстановить.',
                  );
                  if (await canLaunchUrl(url)) await launchUrl(url);
                },
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Отмена', style: TextStyle(color: c.textSecondary)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVerificationScreen() {
    final c = context.appColors;
    return StreamBuilder<DocumentSnapshot>(
      stream: FirebaseFirestore.instance
          .collection('clients')
          .doc(_currentCheckingPhone)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return Center(child: CircularProgressIndicator(color: c.accent));
        }

        final data = snapshot.data!.data() as Map<String, dynamic>?;
        if (data == null) {
          return Center(
            child: Text('Ошибка данных', style: TextStyle(color: c.textSecondary)),
          );
        }

        final bool isApproved = data['is_approved'] ?? false;
        final String? rejectionReason = data['rejection_reason'];
        final String smsCode = (data['sms_code'] ?? '').toString();
        final int welcomeGrantedAmount =
            ((data['welcome_bonus_amount'] ?? 0) as num).toInt();

        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border, width: 1),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isApproved) ...[
                      Icon(Icons.check_circle_rounded, size: 72, color: c.success)
                          .animate()
                          .scale(
                            begin: const Offset(0.7, 0.7),
                            end: const Offset(1, 1),
                            duration: 360.ms,
                            curve: Curves.easeOutBack,
                          )
                          .fadeIn(duration: 240.ms),
                      const SizedBox(height: 18),
                      Text(
                        'Спасибо за регистрацию!',
                        textAlign: TextAlign.center,
                        style: AppTheme.displayStyle(
                          fontSize: 22,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Ваш аккаунт успешно подтверждён.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 15, color: c.textSecondary),
                      ),
                      const SizedBox(height: 26),
                      AppButton(
                        label: 'Перейти в приложение',
                        variant: AppButtonVariant.success,
                        isLoading: _isFinishingVerification,
                        onPressed: () async {
                          setState(() => _isFinishingVerification = true);
                          try {
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('phone', _currentCheckingPhone!);
                            await prefs.setString(
                                'client_name', (data['name'] ?? 'Клиент').toString());
                            unawaited(
                              ClientPushNavigationService.instance
                                  .syncClientFcmToken(_currentCheckingPhone!),
                            );

                            final claimed = await _capturePendingBonuses(
                                _currentCheckingPhone!);

                            if (mounted) {
                              if (welcomeGrantedAmount > 0 && claimed == 0) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(
                                      'Вам начислено $welcomeGrantedAmount приветственных бонусов 🎁'),
                                  backgroundColor: c.success,
                                  duration: const Duration(seconds: 4),
                                ));
                              }
                              Navigator.pushReplacement(
                                context,
                                buildAppPageRoute(const HomeScreen()),
                              );
                            }
                          } finally {
                            if (mounted) {
                              setState(() => _isFinishingVerification = false);
                            }
                          }
                        },
                      ),
                    ] else if (rejectionReason != null &&
                        rejectionReason.isNotEmpty) ...[
                      Icon(Icons.cancel_rounded, size: 72, color: c.danger),
                      const SizedBox(height: 18),
                      Text(
                        'Регистрация отклонена',
                        textAlign: TextAlign.center,
                        style: AppTheme.displayStyle(
                          fontSize: 22,
                          color: c.danger,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Введены неверные данные.\nПричина: $rejectionReason',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 15, color: c.textSecondary, height: 1.4),
                      ),
                      const SizedBox(height: 24),
                      AppButton(
                        label: 'Изменить номер телефона',
                        onPressed: () =>
                            setState(() => _currentCheckingPhone = null),
                      ),
                    ] else ...[
                      Center(
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: c.warning.withOpacity(0.14),
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Icon(Icons.mark_email_unread_outlined,
                              size: 36, color: c.warning),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Подтверждение номера',
                        textAlign: TextAlign.center,
                        style: AppTheme.displayStyle(
                          fontSize: 21,
                          color: c.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Для завершения регистрации отправьте SMS с кодом на номер администратора:',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            fontSize: 14, color: c.textSecondary, height: 1.45),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: c.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: c.border),
                        ),
                        child: Text(
                          smsCode,
                          textAlign: TextAlign.center,
                          style: AppTheme.displayStyle(
                            fontSize: 28,
                            color: c.accentText,
                            letterSpacing: 6,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      AppButton(
                        label: 'Отправить SMS',
                        icon: Icons.sms_outlined,
                        onPressed: () => _sendSms(smsCode),
                      ),
                      const SizedBox(height: 22),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: c.warning,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              'Ожидание подтверждения администратором...',
                              style: TextStyle(
                                  fontSize: 13, color: c.textSecondary),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      TextButton(
                        onPressed: () =>
                            setState(() => _currentCheckingPhone = null),
                        child: Text(
                          'Вернуться назад',
                          style: TextStyle(color: c.textSecondary),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildThemeToggleButton() {
    final c = context.appColors;
    final isDark = context.isDarkMode;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: c.border, width: 1),
            ),
            child: IconButton(
              tooltip: isDark ? 'Светлая тема' : 'Тёмная тема',
              icon: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) =>
                    RotationTransition(
                      turns: Tween(begin: 0.75, end: 1.0).animate(anim),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                child: Icon(
                  isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  key: ValueKey(isDark),
                  color: isDark ? c.warning : c.textPrimary,
                  size: 21,
                ),
              ),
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

  Widget _buildAuthForm() {
    final c = context.appColors;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Фирменная анимация монограммы M | S (~0.82с, 1 раз при открытии)
              const Center(child: AnimatedBrandMonogram(height: 46)),
              const SizedBox(height: 12),

              // 2. Подпись MService + Computers & Printers
              Text(
                BrandConfig.name,
                textAlign: TextAlign.center,
                style: AppTheme.displayStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  letterSpacing: 0.4,
                ),
              )
                  .animate()
                  .fadeIn(delay: 300.ms, duration: 320.ms)
                  .slideY(begin: 0.18, end: 0, curve: Curves.easeOutCubic),
              const SizedBox(height: 3),
              Text(
                BrandConfig.taglineUpper,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: BrandConfig.fontBody,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 2.0,
                  color: c.textSecondary,
                ),
              )
                  .animate()
                  .fadeIn(delay: 380.ms, duration: 300.ms),

              const SizedBox(height: 26),

              // 3. Карточка формы с плавным переключением Вход <-> Регистрация
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  border: Border.all(color: c.border, width: 1),
                ),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Text(
                          _isLogin ? 'Вход в аккаунт' : 'Создание аккаунта',
                          key: ValueKey(_isLogin),
                          style: AppTheme.displayStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            color: c.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        child: Text(
                          _isLogin
                              ? 'Введите номер телефона и пароль'
                              : 'Заполните данные для регистрации в ${BrandConfig.name}',
                          key: ValueKey('sub_$_isLogin'),
                          style: TextStyle(
                            fontSize: 13,
                            color: c.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),

                      if (!_isLogin) ...[
                        _ShakeWrapper(
                          shakeTick: _nameShakeTick,
                          child: _AnimatedInputField(
                            controller: _nameController,
                            label: 'Ваше имя',
                            icon: Icons.person_outline_rounded,
                            keyboardType: TextInputType.name,
                            hasError: _errorField == 'name',
                            onChanged: (_) {
                              if (_errorField == 'name') {
                                setState(() => _errorField = null);
                              }
                            },
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      _ShakeWrapper(
                        shakeTick: _phoneShakeTick,
                        child: _AnimatedInputField(
                          controller: _phoneController,
                          label: 'Номер телефона',
                          icon: Icons.phone_outlined,
                          keyboardType: TextInputType.phone,
                          prefixText: '+993 ',
                          maxLength: 8,
                          hasError: _errorField == 'phone',
                          onChanged: (_) {
                            if (_errorField == 'phone') {
                              setState(() => _errorField = null);
                            }
                          },
                        ),
                      )
                          .animate()
                          .fadeIn(delay: 440.ms, duration: 280.ms)
                          .slideY(begin: 0.12, end: 0),

                      const SizedBox(height: 14),

                      _ShakeWrapper(
                        shakeTick: _passShakeTick,
                        child: _AnimatedInputField(
                          controller: _passwordController,
                          label: 'Пароль',
                          icon: Icons.lock_outline_rounded,
                          hintText: 'Минимум 6 символов',
                          obscureText: _obscurePassword,
                          hasError: _errorField == 'password',
                          onToggleObscure: () => setState(
                              () => _obscurePassword = !_obscurePassword),
                          onChanged: (_) {
                            if (_errorField == 'password') {
                              setState(() => _errorField = null);
                            }
                          },
                        ),
                      )
                          .animate()
                          .fadeIn(delay: 500.ms, duration: 280.ms)
                          .slideY(begin: 0.12, end: 0),

                      if (!_isLogin) ...[
                        const SizedBox(height: 14),
                        _ShakeWrapper(
                          shakeTick: _confirmShakeTick,
                          child: _AnimatedInputField(
                            controller: _confirmPasswordController,
                            label: 'Повторите пароль',
                            icon: Icons.lock_reset_rounded,
                            obscureText: _obscureConfirm,
                            hasError: _errorField == 'confirm',
                            onToggleObscure: () => setState(
                                () => _obscureConfirm = !_obscureConfirm),
                            onChanged: (_) {
                              if (_errorField == 'confirm') {
                                setState(() => _errorField = null);
                              }
                            },
                          ),
                        ),
                      ],

                      if (_isLogin)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: _showForgotPasswordDialog,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 6),
                            ),
                            child: Text(
                              'Забыли пароль?',
                              style: TextStyle(
                                color: c.accentText,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        )
                      else
                        const SizedBox(height: 18),

                      const SizedBox(height: 6),

                      AppButton(
                        label: _isLogin ? 'Войти' : 'Зарегистрироваться',
                        isLoading: _isLoading,
                        isSuccess: _isSuccess,
                        onPressed: _submit,
                      )
                          .animate()
                          .fadeIn(delay: 560.ms, duration: 280.ms)
                          .slideY(begin: 0.12, end: 0),
                    ],
                  ),
                ),
              )
                  .animate()
                  .fadeIn(delay: 360.ms, duration: 320.ms)
                  .slideY(begin: 0.06, end: 0, curve: Curves.easeOutCubic),

              const SizedBox(height: 16),

              TextButton(
                onPressed: () {
                  setState(() {
                    _isLogin = !_isLogin;
                    _errorField = null;
                    _phoneController.clear();
                    _passwordController.clear();
                    _nameController.clear();
                    _confirmPasswordController.clear();
                  });
                },
                child: RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: TextStyle(
                      fontFamily: BrandConfig.fontBody,
                      fontSize: 14,
                      color: c.textSecondary,
                    ),
                    children: [
                      TextSpan(
                        text: _isLogin
                            ? 'Нет аккаунта? '
                            : 'Уже есть аккаунт? ',
                      ),
                      TextSpan(
                        text: _isLogin ? 'Создать аккаунт' : 'Войти',
                        style: TextStyle(
                          color: c.accentText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ).animate().fadeIn(delay: 620.ms, duration: 260.ms),

              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    return Scaffold(
      backgroundColor: c.background,
      body: SafeArea(
        child: Column(
          children: [
            _buildThemeToggleButton(),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.04),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: _currentCheckingPhone != null
                    ? KeyedSubtree(
                        key: const ValueKey('verification'),
                        child: _buildVerificationScreen(),
                      )
                    : KeyedSubtree(
                        key: const ValueKey('auth_form'),
                        child: _buildAuthForm(),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// «Живое» поле ввода с плавной подсветкой 1px-рамки и иконки при фокусе
/// и анимированной кнопкой показа/скрытия пароля.
class _AnimatedInputField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final IconData icon;
  final bool obscureText;
  final VoidCallback? onToggleObscure;
  final TextInputType? keyboardType;
  final String? prefixText;
  final String? hintText;
  final int? maxLength;
  final bool hasError;
  final ValueChanged<String>? onChanged;

  const _AnimatedInputField({
    required this.controller,
    required this.label,
    required this.icon,
    this.obscureText = false,
    this.onToggleObscure,
    this.keyboardType,
    this.prefixText,
    this.hintText,
    this.maxLength,
    this.hasError = false,
    this.onChanged,
  });

  @override
  State<_AnimatedInputField> createState() => _AnimatedInputFieldState();
}

class _AnimatedInputFieldState extends State<_AnimatedInputField> {
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted && _focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final Color iconColor = widget.hasError
        ? c.danger
        : (_focused ? c.accentText : c.textSecondary);
    final Color borderColor = widget.hasError
        ? c.danger
        : (_focused ? c.accent : c.border);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: c.surfaceSubtle,
        borderRadius: BorderRadius.circular(AppTheme.radiusControl),
        border: Border.all(
          color: borderColor,
          width: _focused || widget.hasError ? 1.4 : 1.0,
        ),
      ),
      child: TextField(
        focusNode: _focusNode,
        controller: widget.controller,
        keyboardType: widget.keyboardType,
        obscureText: widget.obscureText,
        maxLength: widget.maxLength,
        onChanged: widget.onChanged,
        textCapitalization: (widget.keyboardType == TextInputType.name ||
                widget.keyboardType == TextInputType.text)
            ? TextCapitalization.words
            : TextCapitalization.none,
        inputFormatters: widget.keyboardType == TextInputType.phone
            ? [FilteringTextInputFormatter.digitsOnly]
            : null,
        style: TextStyle(
          fontFamily: BrandConfig.fontBody,
          fontSize: 15,
          color: c.textPrimary,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          labelText: widget.label,
          labelStyle: TextStyle(
            color: widget.hasError
                ? c.danger
                : (_focused ? c.accentText : c.textSecondary),
            fontSize: 14,
          ),
          floatingLabelStyle: TextStyle(
            color: widget.hasError ? c.danger : c.accentText,
            fontWeight: FontWeight.w600,
          ),
          hintText: widget.hintText,
          hintStyle: TextStyle(
            color: c.textSecondary.withOpacity(0.65),
            fontSize: 13,
          ),
          prefixText: widget.prefixText,
          counterText: '',
          prefixStyle: TextStyle(
            fontFamily: BrandConfig.fontBody,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: c.textPrimary,
          ),
          prefixIcon: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: Icon(
              widget.icon,
              key: ValueKey(iconColor.value),
              color: iconColor,
              size: 20,
            ),
          ),
          suffixIcon: widget.onToggleObscure != null
              ? IconButton(
                  onPressed: widget.onToggleObscure,
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: Icon(
                      widget.obscureText
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      key: ValueKey(widget.obscureText),
                      color: c.textSecondary,
                      size: 20,
                    ),
                  ),
                )
              : null,
          filled: false,
          contentPadding:
              const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
        ),
      ),
    );
  }
}

/// Упругое короткое встряхивание поля при ошибке валидации.
class _ShakeWrapper extends StatefulWidget {
  final int shakeTick;
  final Widget child;

  const _ShakeWrapper({
    required this.shakeTick,
    required this.child,
  });

  @override
  State<_ShakeWrapper> createState() => _ShakeWrapperState();
}

class _ShakeWrapperState extends State<_ShakeWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
  }

  @override
  void didUpdateWidget(covariant _ShakeWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.shakeTick != oldWidget.shakeTick && widget.shakeTick > 0) {
      _ctrl.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) {
        final double dx =
            sin(_ctrl.value * pi * 4) * 7.0 * (1.0 - _ctrl.value);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}
