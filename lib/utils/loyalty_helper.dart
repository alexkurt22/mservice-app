import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// Нормализует туркменский номер телефона к строгому виду `+993XXXXXXXX`.
/// Разрешённые префиксы операторов: 60–65, 70–72 + 6 цифр.
String? normalizeTmPhone(String raw) {
  final digitsOnly = raw.replaceAll(RegExp(r'\D'), '');
  String short = digitsOnly;
  if (short.length == 11 && short.startsWith('993')) {
    short = short.substring(3);
  } else if (short.length == 9 && short.startsWith('8')) {
    short = short.substring(1);
  }
  if (!RegExp(r'^(6[0-5]|7[0-2])\d{6}$').hasMatch(short)) {
    return null;
  }
  return '+993$short';
}

/// Проверяет, что клиент действительно зарегистрирован и одобрен в мобильном приложении
/// (а не является оффлайн-заглушкой из CRM или неодобренной заявкой).
bool isRegisteredAppClient(Map<String, dynamic>? data) {
  if (data == null) return false;
  if (data['is_offline'] == true) return false;
  if (data['is_approved'] != true) return false;
  final pass = (data['password'] ?? '').toString().trim();
  return pass.isNotEmpty;
}

/// Единое безопасное чтение счётчика заправок картриджей (поддержка refills_count и старого cartridge_refills).
int getClientRefills(Map<String, dynamic>? data) {
  if (data == null) return 0;
  final raw = data['refills_count'] ?? data['cartridge_refills'] ?? 0;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString()) ?? 0;
}

/// Единое безопасное чтение баланса бонусов.
int getClientBonuses(Map<String, dynamic>? data) {
  if (data == null) return 0;
  final raw = data['bonus_points'] ?? data['points'] ?? 0;
  if (raw is num) return raw.toInt();
  return int.tryParse(raw.toString()) ?? 0;
}

/// Шаблон СМС-приглашения по умолчанию, если в `settings/loyalty` он ещё не задан.
const String defaultInviteSmsTemplate =
    'Я отправил тебе {amount} бонусов в M-Service! Скачай приложение и забери их.';

/// Подставляет сумму бонусов в шаблон СМС-приглашения.
String formatInviteSmsText(String? template, int amount) {
  final raw = (template ?? '').trim();
  final tpl = raw.isNotEmpty ? raw : defaultInviteSmsTemplate;
  return tpl.replaceAll('{amount}', amount.toString());
}

/// Безопасно собирает `sms:` URI с `%20` вместо `+` (Samsung Messages показывает `+` буквально).
Uri buildSmsUri(String phone, String body) {
  return Uri(
    scheme: 'sms',
    path: phone,
    query: 'body=${Uri.encodeComponent(body)}',
  );
}

/// Читает настройки лояльности из Firestore (`settings/loyalty`) без зашитых значений.
Future<Map<String, dynamic>> loadLoyaltySettings() async {
  bool isWelcomeEnabled = false;
  int welcomePoints = 0;
  int maxDiscountPercent = 100;
  int punchCycle = 5;
  String inviteSmsTemplate = defaultInviteSmsTemplate;

  try {
    final doc = await FirebaseFirestore.instance
        .collection('settings')
        .doc('loyalty')
        .get();
    if (doc.exists && doc.data() != null) {
      final data = doc.data()!;
      isWelcomeEnabled = data['is_welcome_bonus_enabled'] == true;
      welcomePoints = ((data['welcome_points'] ?? 0) as num).toInt();
      maxDiscountPercent =
          ((data['max_discount_percent'] ?? 100) as num).toInt().clamp(0, 100);
      final rawCycle = ((data['punch_cycle'] ?? 5) as num).toInt();
      punchCycle = rawCycle >= 2 ? rawCycle : 5;
      final rawTpl = (data['invite_sms_template'] ?? '').toString().trim();
      if (rawTpl.isNotEmpty) {
        inviteSmsTemplate = rawTpl;
      }
    }
  } catch (e) {
    debugPrint('Ошибка чтения settings/loyalty: $e');
  }

  return {
    'is_welcome_bonus_enabled': isWelcomeEnabled,
    'welcome_points': isWelcomeEnabled ? welcomePoints : 0,
    'max_discount_percent': maxDiscountPercent,
    'punch_cycle': punchCycle,
    'invite_sms_template': inviteSmsTemplate,
  };
}

/// Атомарно зачисляет все замороженные переводы (`bonus_transactions` со `status == 'pending'`)
/// для указанного получателя через `runTransaction` (исключает двойное зачисление).
/// Не требует составного индекса Firestore (один `where` по `recipient_phone`).
Future<int> claimPendingBonusesForPhone(String rawPhone) async {
  final phone = normalizeTmPhone(rawPhone) ?? rawPhone.trim();
  if (phone.isEmpty) return 0;

  final db = FirebaseFirestore.instance;
  int totalClaimed = 0;

  try {
    final snap = await db
        .collection('bonus_transactions')
        .where('recipient_phone', isEqualTo: phone)
        .get();

    final pendingDocs = snap.docs
        .where((d) => (d.data()['status'] ?? '').toString() == 'pending')
        .toList();

    if (pendingDocs.isEmpty) return 0;

    final clientRef = db.collection('clients').doc(phone);

    for (final txDoc in pendingDocs) {
      try {
        final claimedAmount = await db.runTransaction<int>((tx) async {
          final freshTx = await tx.get(txDoc.reference);
          if (!freshTx.exists || freshTx.data() == null) return 0;
          final txData = freshTx.data()!;
          if (txData['status'] != 'pending') return 0;

          final amount = ((txData['amount'] ?? 0) as num).toInt();
          if (amount <= 0) {
            tx.update(txDoc.reference, {
              'status': 'claimed',
              'claimed_at': FieldValue.serverTimestamp(),
            });
            return 0;
          }

          final senderPhone = (txData['sender_phone'] ?? 'Друг').toString();
          final clientSnap = await tx.get(clientRef);
          final currentBalance = getClientBonuses(clientSnap.data());

          tx.update(txDoc.reference, {
            'status': 'claimed',
            'claimed_at': FieldValue.serverTimestamp(),
          });

          tx.set(
            clientRef,
            {'bonus_points': currentBalance + amount},
            SetOptions(merge: true),
          );

          final historyRef = clientRef.collection('bonus_history').doc();
          tx.set(historyRef, {
            'amount': amount,
            'description': 'Подарок от $senderPhone',
            'created_at': FieldValue.serverTimestamp(),
          });

          return amount;
        });

        totalClaimed += claimedAmount;
      } catch (e) {
        debugPrint('Ошибка зачисления pending-бонуса ${txDoc.id}: $e');
      }
    }
  } catch (e) {
    debugPrint('Ошибка поиска pending-бонусов для $phone: $e');
  }

  return totalClaimed;
}

/// Атомарно отменяет `pending`-перевод отправителя и возвращает бонусы на его баланс.
Future<int> cancelPendingBonusTransfer({
  required String transactionId,
  required String senderPhone,
}) async {
  final db = FirebaseFirestore.instance;
  final txRef = db.collection('bonus_transactions').doc(transactionId);
  final senderRef = db.collection('clients').doc(senderPhone);

  return db.runTransaction<int>((tx) async {
    final txSnap = await tx.get(txRef);
    if (!txSnap.exists || txSnap.data() == null) {
      throw Exception('Перевод не найден');
    }

    final txData = txSnap.data()!;
    if (txData['sender_phone']?.toString() != senderPhone) {
      throw Exception('Вы не являетесь отправителем этого перевода');
    }
    if (txData['status'] != 'pending') {
      throw Exception('Этот перевод уже был зачислен другу или отменён');
    }

    final amount = ((txData['amount'] ?? 0) as num).toInt();
    final recipientPhone = (txData['recipient_phone'] ?? '').toString();

    final senderSnap = await tx.get(senderRef);
    final currentBalance = getClientBonuses(senderSnap.data());

    tx.update(txRef, {
      'status': 'canceled',
      'canceled_at': FieldValue.serverTimestamp(),
    });

    if (amount > 0) {
      tx.set(
        senderRef,
        {'bonus_points': currentBalance + amount},
        SetOptions(merge: true),
      );

      final historyRef = senderRef.collection('bonus_history').doc();
      tx.set(historyRef, {
        'amount': amount,
        'description': 'Возврат отменённого перевода ($recipientPhone)',
        'created_at': FieldValue.serverTimestamp(),
      });
    }

    return amount;
  });
}
