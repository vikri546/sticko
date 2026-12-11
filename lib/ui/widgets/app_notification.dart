import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Interactive notification icon button styled to match Stitch inverse pill toasts.
/// Preserves collapsed (icon-only) -> expanded (message) tap behavior.
class NotificationIconButton extends StatefulWidget {
  final String message;
  final bool isSuccess;
  final VoidCallback? onClose;
  final bool initialExpanded;

  const NotificationIconButton({
    super.key,
    required this.message,
    required this.isSuccess,
    this.onClose,
    this.initialExpanded = false,
  });

  @override
  State<NotificationIconButton> createState() => _NotificationIconButtonState();
}

class _NotificationIconButtonState extends State<NotificationIconButton> {
  late bool _isExpanded;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.initialExpanded;
  }

  void _toggle() {
    setState(() => _isExpanded = !_isExpanded);
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final accentColor = widget.isSuccess ? c.secondaryFixed : c.error;
    final iconData = widget.isSuccess ? Icons.check_rounded : Icons.close_rounded;

    return Semantics(
      button: true,
      label: _isExpanded
          ? widget.message
          : (widget.isSuccess
              ? 'Notifikasi berhasil. Ketuk untuk melihat pesan.'
              : 'Notifikasi gagal. Ketuk untuk melihat pesan.'),
      child: Tooltip(
        message:
            _isExpanded ? 'Ketuk untuk sembunyikan' : 'Ketuk untuk lihat informasi',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: _toggle,
            borderRadius: BorderRadius.circular(999),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.symmetric(
                horizontal: _isExpanded ? 14 : 9,
                vertical: 8,
              ),
              constraints: BoxConstraints(
                minHeight: 42,
                maxWidth: MediaQuery.of(context).size.width * 0.88,
              ),
              decoration: BoxDecoration(
                color: c.inverseSurface,
                borderRadius: BorderRadius.circular(999),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(45),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accentColor.withAlpha(40),
                    ),
                    child: Icon(
                      iconData,
                      color: accentColor,
                      size: 16,
                    ),
                  ),
                  if (_isExpanded) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        widget.message,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: c.inverseOnSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      Icons.unfold_less_rounded,
                      size: 16,
                      color: c.inverseOnSurface.withAlpha(160),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Global controller to display Stitch pill notifications floating at top of viewport.
class AppNotification {
  static OverlayEntry? _activeEntry;
  static Timer? _activeTimer;

  static void show(
    BuildContext context, {
    required String message,
    required bool isSuccess,
    Duration autoDismissDuration = const Duration(seconds: 4),
    bool startExpanded = true,
  }) {
    dismiss();

    final overlay =
        Overlay.maybeOf(context, rootOverlay: true) ?? Overlay.maybeOf(context);
    if (overlay == null) return;

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _FloatingNotificationHost(
        message: message,
        isSuccess: isSuccess,
        startExpanded: startExpanded,
        onDismiss: () {
          if (_activeEntry == entry) {
            dismiss();
          }
        },
      ),
    );

    _activeEntry = entry;
    overlay.insert(entry);

    _activeTimer = Timer(autoDismissDuration, () {
      if (_activeEntry == entry) {
        dismiss();
      }
    });
  }

  static void dismiss() {
    _activeTimer?.cancel();
    _activeTimer = null;
    _activeEntry?.remove();
    _activeEntry = null;
  }
}

class _FloatingNotificationHost extends StatefulWidget {
  final String message;
  final bool isSuccess;
  final bool startExpanded;
  final VoidCallback onDismiss;

  const _FloatingNotificationHost({
    required this.message,
    required this.isSuccess,
    required this.startExpanded,
    required this.onDismiss,
  });

  @override
  State<_FloatingNotificationHost> createState() =>
      _FloatingNotificationHostState();
}

class _FloatingNotificationHostState extends State<_FloatingNotificationHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.5),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _animController,
        curve: Curves.easeOutCubic,
      ),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOut,
    );
    _animController.forward();
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPadding = MediaQuery.of(context).padding.top;
    return Positioned(
      top: topPadding + 14,
      left: 20,
      right: 20,
      child: Align(
        alignment: Alignment.topCenter,
        child: SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: Dismissible(
              key: UniqueKey(),
              direction: DismissDirection.up,
              onDismissed: (_) => widget.onDismiss(),
              child: NotificationIconButton(
                message: widget.message,
                isSuccess: widget.isSuccess,
                initialExpanded: widget.startExpanded,
                onClose: widget.onDismiss,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
