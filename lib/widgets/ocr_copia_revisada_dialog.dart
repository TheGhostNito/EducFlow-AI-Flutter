import 'package:flutter/material.dart';

Future<bool> confirmarCopiaOcr(
  BuildContext context, {
  required bool spanish,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(
            spanish
                ? 'Confirma la copia revisada'
                : 'Confirm the reviewed copy',
          ),
          content: Text(
            spanish
                ? 'El archivo se enviará a Google. Usa una copia sin datos personales, sensibles o confidenciales, incluso en capas ocultas y metadatos del PDF.'
                : 'The file will be sent to Google. Use a copy without personal, sensitive, or confidential information, including hidden PDF layers and metadata.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: Text(spanish ? 'Volver' : 'Back'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(spanish ? 'Confirmar copia' : 'Confirm copy'),
            ),
          ],
        ),
      ) ??
      false;
}
