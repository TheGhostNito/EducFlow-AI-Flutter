import 'package:flutter/material.dart';

/// Cabecera compacta para rutas sin encabezado grande desplazable.
/// Comparte la apariencia del encabezado desplazable sin desenfoque nativo.
class AppTransparentAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const AppTransparentAppBar({
    super.key,
    required this.title,
    this.actions,
    this.leading,
    this.mostrarRetroceso = true,
    this.subtitle,
    this.avatar,
  });

  final String title;
  final List<Widget>? actions;
  final Widget? leading;
  final bool mostrarRetroceso;
  final String? subtitle;
  final Widget? avatar;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AppBar(
      automaticallyImplyLeading: mostrarRetroceso,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      backgroundColor: dark ? const Color(0xEB18181C) : const Color(0xE8FFFFFF),
      leadingWidth: 58,
      leading:
          leading ??
          (mostrarRetroceso && Navigator.canPop(context)
              ? Center(
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .backButtonTooltip,
                    onPressed: () => Navigator.maybePop(context),
                    style: IconButton.styleFrom(
                      fixedSize: const Size(38, 38),
                      backgroundColor: dark
                          ? const Color(0xFF222833)
                          : const Color(0xFFF4F5F8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: dark
                              ? const Color(0xFF303744)
                              : const Color(0xFFE2E6ED),
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                )
              : null),
      title: Row(
        children: [
          if (avatar case final rostro?) ...[rostro, const SizedBox(width: 8)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -.4,
                  ),
                ),
                if (subtitle case final texto?)
                  Text(
                    texto,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ],
      ),
      actions: actions,
      shape: Border(
        bottom: BorderSide(
          color: dark ? const Color(0xAA303036) : const Color(0xAAE3E6ED),
        ),
      ),
    );
  }
}
