import 'package:flutter/material.dart';
import '../models/connection_mode.dart';
import '../services/connection_service.dart';
import '../theme/ava_colors.dart';
import '../theme/ava_theme.dart';

class ConnectionBadge extends StatelessWidget {
  final VoidCallback? onTap;

  const ConnectionBadge({super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    final conn = ConnectionService();

    return ValueListenableBuilder<ConnectionMode>(
      valueListenable: conn.modeNotifier,
      builder: (context, mode, _) {
        return Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap ?? () => conn.checkConnection(),
            borderRadius: BorderRadius.circular(999),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: AvaColors.surface.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: mode.color.withValues(alpha: 0.35),
                  width: 1,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: mode.color,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: mode.color.withValues(alpha: 0.65),
                          blurRadius: 6,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    mode.persianLabel,
                    style: TextStyle(
                      fontFamily: AvaTheme.fontFamily,
                      color: mode.color,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
