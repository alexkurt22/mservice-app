/// Безопасно парсит денежные суммы из num или String (включая запятую).
double parseOrderAmount(dynamic raw) {
  if (raw == null) return 0.0;
  if (raw is num) return raw.toDouble();
  final cleaned = raw.toString().trim().replaceAll(',', '.').replaceAll(' ', '');
  return double.tryParse(cleaned) ?? 0.0;
}

/// Красиво форматирует сумму (например: 150 или 150.5).
String formatOrderAmount(double value) {
  if (value <= 0) return '0';
  final rounded = (value * 100).round() / 100.0;
  if (rounded == rounded.truncateToDouble()) {
    return rounded.toInt().toString();
  }
  return rounded.toStringAsFixed(
    rounded * 10 == (rounded * 10).truncateToDouble() ? 1 : 2,
  );
}

/// Возвращает актуальный долг по заказу (учитывает и новый has_debt/debt_amount_num, и старый String).
/// Долг может существовать ТОЛЬКО у завершённого заказа (status == 'completed').
double getOrderDebt(Map<String, dynamic> data) {
  if (data['status'] != 'completed') return 0.0;
  if (data['is_just_delayed'] == true) return 0.0;
  if (data['has_debt'] == false) return 0.0;
  final double debt =
      parseOrderAmount(data['debt_amount_num'] ?? data['debt_amount']);
  return debt > 0.009 ? debt : 0.0;
}
