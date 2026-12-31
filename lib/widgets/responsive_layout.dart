import 'package:flutter/material.dart';

/// Пресеты максимальной ширины контента для планшетов и широких экранов.
/// Основаны строго на ширине экрана (MediaQuery/LayoutBuilder), без привязки к платформе.
enum ResponsivePreset {
  /// Формы, профили, бонусы, контакты, лента (maxWidth: 720)
  form,

  /// Узкий контент / формы (maxWidth: 720)
  narrow,

  /// Детальные карточки, заказы (maxWidth: 860)
  details,

  /// Списки и сетки (maxWidth: 960)
  list,

  /// Витрина, широкие сетки (maxWidth: 1180)
  wide,
}

class ResponsiveBreakpoints {
  ResponsiveBreakpoints._();

  static const double mobile = 640.0;

  static bool isMobile(double width) => width < mobile;

  static double maxWidthFor(ResponsivePreset preset) {
    switch (preset) {
      case ResponsivePreset.form:
      case ResponsivePreset.narrow:
        return 720.0;
      case ResponsivePreset.details:
        return 860.0;
      case ResponsivePreset.list:
        return 960.0;
      case ResponsivePreset.wide:
        return 1180.0;
    }
  }
}

/// Универсальная обёртка контента для адаптивной вёрстки:
/// - на мобильных (< 640px) отдаёт 100% ширины без лишних отступов;
/// - на планшетах и широких экранах центрирует контент в комфортной maxWidth.
class ResponsiveBody extends StatelessWidget {
  final Widget child;
  final ResponsivePreset preset;
  final double? maxWidth;
  final EdgeInsetsGeometry? desktopPadding;
  final AlignmentGeometry alignment;

  const ResponsiveBody({
    super.key,
    required this.child,
    this.preset = ResponsivePreset.list,
    this.maxWidth,
    this.desktopPadding,
    this.alignment = Alignment.topCenter,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;

        if (ResponsiveBreakpoints.isMobile(width)) {
          return child;
        }

        final double limit =
            maxWidth ?? ResponsiveBreakpoints.maxWidthFor(preset);
        final Widget constrained = Align(
          alignment: alignment,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: limit),
            child: child,
          ),
        );

        if (desktopPadding != null) {
          return Padding(padding: desktopPadding!, child: constrained);
        }
        return constrained;
      },
    );
  }
}
