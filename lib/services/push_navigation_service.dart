import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/bonus_history_screen.dart';
import '../screens/cart_screen.dart';
import '../screens/client_order_details_screen.dart';
import '../screens/my_orders_screen.dart';
import '../screens/notifications_screen.dart';
import '../screens/reviews_screen.dart';
import '../screens/support_chat_screen.dart';
import '../theme/app_theme.dart';
import '../utils/loyalty_helper.dart';
import '../widgets/brand_widgets.dart';

final GlobalKey<NavigatorState> clientNavigatorKey = GlobalKey<NavigatorState>();

/// Единый сервис FCM-токенов, foreground-баннеров и Deep Links для клиентского приложения `mservice-app`.
/// Обрабатывает все 3 состояния приложения:
/// 1) Terminated (`getInitialMessage`);
/// 2) Background (`onMessageOpenedApp`);
/// 3) Foreground (`onMessage` -> кликабельный верхний in-app баннер без сторонних Gradle-зависимостей).
class ClientPushNavigationService {
  ClientPushNavigationService._();
  static final ClientPushNavigationService instance =
      ClientPushNavigationService._();

  bool _routingInitialized = false;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSub;
  StreamSubscription<String>? _tokenRefreshSub;

  String? _activeClientPhone;
  final Set<String> _handledMessageIds = <String>{};
  RemoteMessage? _pendingInitialMessage;
  bool _homeReady = false;
  bool _isConsumingInitial = false;

  OverlayEntry? _activeBannerEntry;
  Timer? _bannerDismissTimer;

  /// Запрашивает права, берёт свежий `fcm_token`, сохраняет в `clients/{normalized_phone}`
  /// и подписывается на `onTokenRefresh` + топик `all_users`.
  Future<void> syncClientFcmToken(String rawPhone) async {
    final cleaned = rawPhone.trim();
    if (cleaned.isEmpty) return;
    final normalized = normalizeTmPhone(cleaned) ?? cleaned;
    _activeClientPhone = normalized;

    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );

      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await FirebaseFirestore.instance
            .collection('clients')
            .doc(normalized)
            .set({
          'fcm_token': token,
          'fcm_token_updated_at': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }

      await messaging.subscribeToTopic('all_users');

      await _tokenRefreshSub?.cancel();
      _tokenRefreshSub = messaging.onTokenRefresh.listen((newToken) async {
        final phone = _activeClientPhone;
        if (phone == null || phone.isEmpty || newToken.isEmpty) return;
        try {
          await FirebaseFirestore.instance
              .collection('clients')
              .doc(phone)
              .set({
            'fcm_token': newToken,
            'fcm_token_updated_at': FieldValue.serverTimestamp(),
          }, SetOptions(merge: true));
        } catch (e) {
          debugPrint('Ошибка обновления fcm_token клиента: $e');
        }
      });
    } catch (e) {
      debugPrint('Ошибка настройки Push для клиента: $e');
    }
  }

  /// Останавливает отслеживание обновления токена при выходе из аккаунта.
  Future<void> clearSession() async {
    _activeClientPhone = null;
    _homeReady = false;
    _pendingInitialMessage = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _dismissActiveBanner();
  }

  /// Сообщает сервису, что `HomeScreen` загружен и готов принимать переход по Deep Link
  /// при холодном старте (`getInitialMessage()`).
  void markHomeReady() {
    _homeReady = true;
    if (_pendingInitialMessage != null) {
      unawaited(_consumePendingInitialMessage());
    }
  }

  /// Ожидает готовности `clientNavigatorKey.currentState` и стартового `HomeScreen`
  /// перед выполнением перехода по Deep Link.
  Future<NavigatorState?> _waitForNavigatorReady({
    bool waitForHome = false,
  }) async {
    const step = Duration(milliseconds: 100);
    const maxAttempts = 60; // до 6 секунд
    for (int i = 0; i < maxAttempts; i++) {
      final nav = clientNavigatorKey.currentState;
      if (nav != null && nav.mounted) {
        // Если ждём загрузку HomeScreen, даём ему до 2.5 сек; дальше не блокируем
        if (!waitForHome || _homeReady || i >= 25) {
          return nav;
        }
      }
      await Future.delayed(step);
    }
    final nav = clientNavigatorKey.currentState;
    return (nav != null && nav.mounted) ? nav : null;
  }

  Future<void> _consumePendingInitialMessage() async {
    if (_isConsumingInitial || _pendingInitialMessage == null) return;
    _isConsumingInitial = true;
    try {
      final nav = await _waitForNavigatorReady(waitForHome: true);
      final msg = _pendingInitialMessage;
      if (nav == null || msg == null) return;
      _pendingInitialMessage = null;
      await _handleRemoteMessageTap(msg, waitForHome: false);
    } finally {
      _isConsumingInitial = false;
    }
  }

  /// Инициализирует обработку Deep Links во всех 3 состояниях приложения.
  Future<void> initRouting() async {
    if (_routingInitialized) return;
    _routingInitialized = true;

    try {
      // 1. Terminated (приложение было полностью закрыто)
      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        _pendingInitialMessage = initialMessage;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_consumePendingInitialMessage());
        });
      }

      // 2. Background (приложение было свёрнуто)
      await _onMessageOpenedAppSub?.cancel();
      _onMessageOpenedAppSub = FirebaseMessaging.onMessageOpenedApp.listen(
        (msg) => unawaited(_handleRemoteMessageTap(msg)),
      );

      // 3. Foreground (приложение открыто) -> кликабельный верхний баннер
      await _onMessageSub?.cancel();
      _onMessageSub = FirebaseMessaging.onMessage.listen((RemoteMessage msg) {
        HapticFeedback.heavyImpact();
        _showForegroundBanner(msg);
      });
    } catch (e) {
      _routingInitialized = false;
      debugPrint('Ошибка инициализации Push-роутинга клиента: $e');
    }
  }

  void _dismissActiveBanner() {
    _bannerDismissTimer?.cancel();
    _bannerDismissTimer = null;
    try {
      _activeBannerEntry?.remove();
    } catch (_) {}
    _activeBannerEntry = null;
  }

  void _showForegroundBanner(RemoteMessage message) {
    final overlay = clientNavigatorKey.currentState?.overlay;
    if (overlay == null) return;

    final String title =
        (message.notification?.title ?? message.data['title'] ?? 'Новое уведомление')
            .toString()
            .trim();
    final String body =
        (message.notification?.body ?? message.data['body'] ?? '')
            .toString()
            .trim();
    if (title.isEmpty && body.isEmpty) return;

    final String type = (message.data['type'] ?? '').toString().trim().toLowerCase();
    IconData bannerIcon = Icons.notifications_active_outlined;
    if (type == 'chat') {
      bannerIcon = Icons.chat_bubble_outline_rounded;
    } else if (type == 'cart' || type == 'abandoned_cart') {
      bannerIcon = Icons.shopping_cart_outlined;
    } else if (type == 'order' ||
        type == 'order_status' ||
        type == 'order_completed' ||
        type == 'order_canceled' ||
        type == 'negotiation') {
      bannerIcon = Icons.receipt_long_outlined;
    } else if (type == 'review') {
      bannerIcon = Icons.star_outline_rounded;
    }

    _dismissActiveBanner();

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) {
        final c = ctx.appColors;
        return Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Material(
                color: Colors.transparent,
                child: Dismissible(
                  key: ValueKey(
                    message.messageId ??
                        'fg_${DateTime.now().millisecondsSinceEpoch}',
                  ),
                  direction: DismissDirection.up,
                  onDismissed: (_) => _dismissActiveBanner(),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                    onTap: () {
                      _dismissActiveBanner();
                      handlePushData(message.data);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                        border: Border.all(
                          color: c.accent.withOpacity(0.55),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.18),
                            blurRadius: 14,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: c.accent.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              bannerIcon,
                              color: c.accentText,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTheme.displayStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: c.textPrimary,
                                  ),
                                ),
                                if (body.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    body,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: c.textSecondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: c.accentText,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    _activeBannerEntry = entry;
    overlay.insert(entry);
    _bannerDismissTimer = Timer(const Duration(seconds: 5), () {
      _dismissActiveBanner();
    });
  }

  Future<void> _handleRemoteMessageTap(
    RemoteMessage message, {
    bool waitForHome = false,
  }) async {
    final nav = await _waitForNavigatorReady(waitForHome: waitForHome);
    if (nav == null) return;

    final msgId = message.messageId;
    if (msgId != null && msgId.isNotEmpty) {
      if (_handledMessageIds.contains(msgId)) return;
      _handledMessageIds.add(msgId);
      if (_handledMessageIds.length > 50) {
        _handledMessageIds.remove(_handledMessageIds.first);
      }
    }
    await handlePushData(message.data);
  }

  /// Выполняет переход по Deep Link из блока `data`.
  Future<void> handlePushData(Map<String, dynamic> data) async {
    final nav = await _waitForNavigatorReady();
    if (nav == null) return;

    final prefs = await SharedPreferences.getInstance();
    final rawPhone =
        (prefs.getString('phone') ?? prefs.getString('user_phone') ?? '').trim();
    if (rawPhone.isEmpty) return;
    final myPhone = normalizeTmPhone(rawPhone) ?? rawPhone;

    final String type = (data['type'] ?? '').toString().trim().toLowerCase();
    final String subtype =
        (data['subtype'] ?? '').toString().trim().toLowerCase();
    final String orderId = (data['order_id'] ?? '').toString().trim();

    if (type == 'chat') {
      nav.push(buildAppPageRoute(const SupportChatScreen()));
      return;
    }

    if (type == 'cart' || type == 'abandoned_cart') {
      nav.push(buildAppPageRoute(const CartScreen()));
      return;
    }

    if (type == 'order' ||
        type == 'order_status' ||
        type == 'order_completed' ||
        type == 'order_canceled' ||
        type == 'negotiation' ||
        type == 'new_order') {
      if (orderId.isNotEmpty) {
        try {
          final orderDoc = await FirebaseFirestore.instance
              .collection('orders')
              .doc(orderId)
              .get();
          if (orderDoc.exists && orderDoc.data() != null) {
            final orderData = orderDoc.data()!;
            final orderPhoneRaw = (orderData['phone'] ?? '').toString().trim();
            final orderPhone =
                normalizeTmPhone(orderPhoneRaw) ?? orderPhoneRaw;
            if (orderPhone.isEmpty || orderPhone == myPhone) {
              clientNavigatorKey.currentState?.push(
                buildAppPageRoute(
                  ClientOrderDetailsScreen(
                    order: orderDoc,
                    data: orderData,
                  ),
                ),
              );
              return;
            }
          }
        } catch (e) {
          debugPrint('Ошибка открытия заказа по Deep Link ($orderId): $e');
        }
      }
      clientNavigatorKey.currentState?.push(
        buildAppPageRoute(const MyOrdersScreen()),
      );
      return;
    }

    if (type == 'review') {
      if (orderId.isNotEmpty) {
        try {
          final orderDoc = await FirebaseFirestore.instance
              .collection('orders')
              .doc(orderId)
              .get();
          if (orderDoc.exists && orderDoc.data() != null) {
            final orderData = orderDoc.data()!;
            final orderPhoneRaw = (orderData['phone'] ?? '').toString().trim();
            final orderPhone =
                normalizeTmPhone(orderPhoneRaw) ?? orderPhoneRaw;
            if (orderPhone.isEmpty || orderPhone == myPhone) {
              clientNavigatorKey.currentState?.push(
                buildAppPageRoute(
                  ClientOrderDetailsScreen(
                    order: orderDoc,
                    data: orderData,
                  ),
                ),
              );
              return;
            }
          }
        } catch (_) {}
      }
      clientNavigatorKey.currentState?.push(
        buildAppPageRoute(const ReviewsScreen()),
      );
      return;
    }

    if (type == 'bonus' ||
        type == 'bonus_refund' ||
        subtype == 'bonus' ||
        subtype == 'bonus_refund') {
      nav.push(buildAppPageRoute(BonusHistoryScreen(phone: myPhone)));
      return;
    }

    // bulk / marketing / punch_card / fallback
    nav.push(buildAppPageRoute(const NotificationsScreen()));
  }
}
