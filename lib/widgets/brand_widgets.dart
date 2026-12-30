import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import '../theme/brand_config.dart';

/// Строгая плоская 2D-монограмма M | S (для AppBar, компактных шапок и анимаций).
/// Без градиентов, свечения и теней — чётко адаптируется под Light и Dark темы.
class BrandMonogram extends StatelessWidget {
  final double height;
  final bool showWordmark;
  final Color? letterColor;
  final Color? dividerColor;

  const BrandMonogram({
    super.key,
    this.height = 24,
    this.showWordmark = false,
    this.letterColor,
    this.dividerColor,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final fg = letterColor ?? c.textPrimary;
    final bar = dividerColor ?? c.accent;

    final monogram = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          'M',
          style: AppTheme.displayStyle(
            fontSize: height,
            fontWeight: FontWeight.w700,
            color: fg,
            height: 1.0,
          ),
        ),
        Container(
          width: (height * 0.13).clamp(2.4, 5.5),
          height: height * 1.12,
          margin: EdgeInsets.symmetric(horizontal: (height * 0.20).clamp(4.0, 9.0)),
          decoration: BoxDecoration(
            color: bar,
            borderRadius: BorderRadius.circular(1.5),
          ),
        ),
        Text(
          'S',
          style: AppTheme.displayStyle(
            fontSize: height,
            fontWeight: FontWeight.w700,
            color: fg,
            height: 1.0,
          ),
        ),
      ],
    );

    if (!showWordmark) return monogram;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        monogram,
        SizedBox(width: (height * 0.38).clamp(8.0, 14.0)),
        Text(
          BrandConfig.name,
          style: AppTheme.displayStyle(
            fontSize: height * 0.85,
            fontWeight: FontWeight.w700,
            color: fg,
            letterSpacing: 0.3,
          ),
        ),
      ],
    );
  }
}

/// Анимированная монограмма M | S (1 раз при открытии экрана входа ~0.8 сек):
/// 1) Из центра по вертикали прорисовывается синяя линия |
/// 2) Из-за неё мягко выезжают буквы M и S (ClipRect + SlideTransition)
class AnimatedBrandMonogram extends StatefulWidget {
  final double height;
  final VoidCallback? onCompleted;

  const AnimatedBrandMonogram({
    super.key,
    this.height = 46,
    this.onCompleted,
  });

  @override
  State<AnimatedBrandMonogram> createState() => _AnimatedBrandMonogramState();
}

class _AnimatedBrandMonogramState extends State<AnimatedBrandMonogram>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _lineScaleY;
  late final Animation<Offset> _mSlide;
  late final Animation<Offset> _sSlide;
  late final Animation<double> _lettersFade;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 820),
    );

    _lineScaleY = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.42, curve: Curves.easeOutCubic),
    );

    _mSlide = Tween<Offset>(
      begin: const Offset(0.55, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.32, 0.92, curve: Curves.easeOutCubic),
    ));

    _sSlide = Tween<Offset>(
      begin: const Offset(-0.55, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.32, 0.92, curve: Curves.easeOutCubic),
    ));

    _lettersFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.32, 0.82, curve: Curves.easeOut),
    );

    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onCompleted?.call();
      }
    });

    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final h = widget.height;
    final barW = (h * 0.13).clamp(4.0, 7.0);
    final gap = (h * 0.22).clamp(8.0, 12.0);

    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        ClipRect(
          child: FadeTransition(
            opacity: _lettersFade,
            child: SlideTransition(
              position: _mSlide,
              child: Text(
                'M',
                style: AppTheme.displayStyle(
                  fontSize: h,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
        SizedBox(width: gap),
        AnimatedBuilder(
          animation: _lineScaleY,
          builder: (_, __) => Transform.scale(
            scaleY: _lineScaleY.value.clamp(0.01, 1.0),
            child: Container(
              width: barW,
              height: h * 1.15,
              decoration: BoxDecoration(
                color: c.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
        SizedBox(width: gap),
        ClipRect(
          child: FadeTransition(
            opacity: _lettersFade,
            child: SlideTransition(
              position: _sSlide,
              child: Text(
                'S',
                style: AppTheme.displayStyle(
                  fontSize: h,
                  fontWeight: FontWeight.w700,
                  color: c.textPrimary,
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Полный логотип MService: показывает реальный logo_mservice.jpg без искажений.
/// На тёмном фоне — внутри аккуратной белой скруглённой плашки #FFFFFF.
class BrandLogo extends StatelessWidget {
  final double height;
  final bool showTaglineFallback;

  const BrandLogo({
    super.key,
    this.height = 110,
    this.showTaglineFallback = true,
  });

  @override
  Widget build(BuildContext context) {
    final bool isDark = context.isDarkMode;
    final c = context.appColors;

    final image = ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.asset(
        BrandConfig.logoColorAsset,
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandMonogram(height: height * 0.38),
            const SizedBox(height: 8),
            Text(
              BrandConfig.name,
              style: AppTheme.displayStyle(
                fontSize: height * 0.22,
                color: isDark ? AppColors.light.textPrimary : c.textPrimary,
              ),
            ),
            if (showTaglineFallback) ...[
              const SizedBox(height: 2),
              Text(
                BrandConfig.taglineUpper,
                style: TextStyle(
                  fontFamily: BrandConfig.fontBody,
                  fontSize: (height * 0.095).clamp(9.0, 12.0),
                  letterSpacing: 1.6,
                  color: isDark ? AppColors.light.textSecondary : c.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (!isDark) {
      return image;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: image,
      ),
    );
  }
}

enum AppButtonVariant { primary, outlined, danger, success }

/// Единая кнопка MService с лёгким scale ~0.97 при нажатии, спиннером и опциональной галочкой успеха.
class AppButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool isLoading;
  final bool isSuccess;
  final AppButtonVariant variant;
  final double? minHeight;
  final bool expand;

  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isLoading = false,
    this.isSuccess = false,
    this.variant = AppButtonVariant.primary,
    this.minHeight = 50,
    this.expand = true,
  });

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final bool enabled =
        widget.onPressed != null && !widget.isLoading && !widget.isSuccess;

    Color bg;
    Color fg;
    BorderSide side = BorderSide.none;

    if (widget.isSuccess) {
      bg = c.success;
      fg = Colors.white;
    } else {
      switch (widget.variant) {
        case AppButtonVariant.primary:
          bg = c.accent;
          fg = Colors.white;
          break;
        case AppButtonVariant.outlined:
          bg = c.surface;
          fg = c.accentText;
          side = BorderSide(color: c.border, width: 1);
          break;
        case AppButtonVariant.danger:
          bg = c.danger;
          fg = Colors.white;
          break;
        case AppButtonVariant.success:
          bg = c.success;
          fg = Colors.white;
          break;
      }
    }

    Widget content;
    if (widget.isSuccess) {
      content = const Icon(Icons.check_rounded, color: Colors.white, size: 22);
    } else if (widget.isLoading) {
      content = SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          color: widget.variant == AppButtonVariant.outlined
              ? c.accent
              : Colors.white,
        ),
      );
    } else {
      content = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.icon != null) ...[
            Icon(widget.icon, size: 19, color: fg),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              widget.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: BrandConfig.fontBody,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      );
    }

    final btn = Listener(
      onPointerDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onPointerUp: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      onPointerCancel: (_) {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          constraints: BoxConstraints(
            minHeight: widget.minHeight ?? 48,
            minWidth: widget.expand ? double.infinity : 0,
          ),
          decoration: BoxDecoration(
            color: enabled || widget.isLoading || widget.isSuccess
                ? bg
                : c.border,
            borderRadius: BorderRadius.circular(AppTheme.radiusControl),
            border: side == BorderSide.none ? null : Border.fromBorderSide(side),
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusControl),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppTheme.radiusControl),
              onTap: enabled ? widget.onPressed : null,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                child: Center(
                  heightFactor: 1.0,
                  widthFactor: widget.expand ? null : 1.0,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    child: KeyedSubtree(
                      key: ValueKey(
                        widget.isSuccess
                            ? 'ok'
                            : (widget.isLoading ? 'load' : widget.label),
                      ),
                      child: content,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    return btn;
  }
}

enum StatusBadgeTone { success, inProgress, warning, danger, neutral }

/// Единый статус-бейдж (строго по токенам AppColors).
class StatusBadge extends StatelessWidget {
  final String label;
  final StatusBadgeTone tone;
  final IconData? icon;
  final bool compact;

  const StatusBadge({
    super.key,
    required this.label,
    required this.tone,
    this.icon,
    this.compact = false,
  });

  factory StatusBadge.fromOrderStatus(
    String status, {
    bool isFromStore = false,
    bool compact = false,
  }) {
    switch (status) {
      case 'new':
        return StatusBadge(
          label: isFromStore ? 'Заказ принят' : 'Новая заявка',
          tone: StatusBadgeTone.inProgress,
          icon: isFromStore
              ? Icons.shopping_bag_outlined
              : Icons.schedule_rounded,
          compact: compact,
        );
      case 'awaiting_approval':
        return StatusBadge(
          label: 'Ждёт ответа',
          tone: StatusBadgeTone.warning,
          icon: Icons.notification_important_outlined,
          compact: compact,
        );
      case 'in_progress':
      case 'В доставке':
      case 'Выполняется':
        return StatusBadge(
          label: isFromStore ? 'Выполняется' : 'В работе',
          tone: StatusBadgeTone.inProgress,
          icon: isFromStore
              ? Icons.inventory_2_outlined
              : Icons.build_outlined,
          compact: compact,
        );
      case 'completed':
        return StatusBadge(
          label: isFromStore ? 'Доставлен' : 'Готово',
          tone: StatusBadgeTone.success,
          icon: Icons.check_circle_outline_rounded,
          compact: compact,
        );
      case 'canceled':
      case 'cancelled':
        return StatusBadge(
          label: 'Отменён',
          tone: StatusBadgeTone.danger,
          icon: Icons.cancel_outlined,
          compact: compact,
        );
      default:
        return StatusBadge(
          label: status,
          tone: StatusBadgeTone.neutral,
          compact: compact,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final bool isDark = context.isDarkMode;

    Color fg;
    switch (tone) {
      case StatusBadgeTone.success:
        fg = c.success;
        break;
      case StatusBadgeTone.inProgress:
        fg = c.inProgress;
        break;
      case StatusBadgeTone.warning:
        fg = c.warning;
        break;
      case StatusBadgeTone.danger:
        fg = c.danger;
        break;
      case StatusBadgeTone.neutral:
        fg = c.textSecondary;
        break;
    }

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 8 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: fg.withOpacity(isDark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: fg.withOpacity(isDark ? 0.35 : 0.25),
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: compact ? 13 : 14, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontFamily: BrandConfig.fontBody,
              fontSize: compact ? 11 : 12,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// Лёгкий shimmer-скелетон (без сторонних пакетов, адаптируется под Light/Dark).
class AppShimmerBox extends StatefulWidget {
  final double width;
  final double height;
  final double borderRadius;

  const AppShimmerBox({
    super.key,
    this.width = double.infinity,
    required this.height,
    this.borderRadius = 10,
  });

  @override
  State<AppShimmerBox> createState() => _AppShimmerBoxState();
}

class _AppShimmerBoxState extends State<AppShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, __) {
        final color = Color.lerp(c.surfaceSubtle, c.border, _controller.value)!;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(widget.borderRadius),
          ),
        );
      },
    );
  }
}

/// Плавный переход между экранами (fade + лёгкий slide, 220мс).
Route<T> buildAppPageRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, __, ___) => page,
    transitionsBuilder: (_, animation, __, child) {
      final curved =
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.03, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}
