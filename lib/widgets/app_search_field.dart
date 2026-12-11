import 'package:flutter/material.dart';

InputDecoration appFilledFieldDecoration(BuildContext context) =>
    InputDecoration(
      filled: true,
      fillColor: Theme.of(context).colorScheme.surfaceContainer,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(17),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
    );

class AppSearchField extends StatelessWidget {
  const AppSearchField({
    super.key,
    required this.controller,
    required this.label,
    required this.clearLabel,
    this.onChanged,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final String clearLabel;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, valor, _) => TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      decoration: appFilledFieldDecoration(context).copyWith(
        hintText: label,
        prefixIcon: const Icon(Icons.search_rounded),
        suffixIcon: valor.text.isEmpty
            ? null
            : IconButton(
                tooltip: clearLabel,
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  controller.clear();
                  if (onChanged case final cambiar?) {
                    cambiar('');
                  } else {
                    onSubmitted?.call('');
                  }
                },
              ),
      ),
    ),
  );
}
