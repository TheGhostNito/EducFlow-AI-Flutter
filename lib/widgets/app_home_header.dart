import 'package:flutter/material.dart';

class AppHomeHeader extends StatelessWidget {
  const AppHomeHeader({
    super.key,
    required this.saludo,
    required this.subtitulo,
    required this.acciones,
  });

  final String saludo;
  final String subtitulo;
  final Widget acciones;

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'EDUCFLOW AI',
                style: TextStyle(
                  color: Color(0xFF5B5FEF),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),

              const SizedBox(height: 5),

              Text(
                saludo,
                style: TextStyle(
                  color: oscuro
                      ? const Color(0xFFF8FAFC)
                      : const Color(0xFF111827),
                  fontSize: 31,
                  height: 1.08,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              ),

              const SizedBox(height: 8),

              Text(
                subtitulo,
                style: TextStyle(
                  color: oscuro
                      ? const Color(0xFFA9B1BF)
                      : const Color(0xFF6B7280),
                  fontSize: 14,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(width: 12),

        acciones,
      ],
    );
  }
}

class AppHomeAvatar extends StatelessWidget {
  const AppHomeAvatar({super.key, required this.iniciales});

  final String iniciales;

  @override
  Widget build(BuildContext context) {
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF5B5FEF),
        borderRadius: BorderRadius.circular(15),
        boxShadow: oscuro
            ? const []
            : const [
                BoxShadow(
                  color: Color(0x385B5FEF),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ],
      ),
      child: iniciales.isEmpty
          ? const Icon(Icons.person_outline, color: Colors.white)
          : Text(
              iniciales,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w800,
              ),
            ),
    );
  }
}
