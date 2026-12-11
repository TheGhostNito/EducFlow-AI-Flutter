import 'package:flutter/material.dart';

import 'app_pressable.dart';

const appChatOwnBubbleDecoration = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6266F3), Color(0xFF5256E8)],
  ),
  borderRadius: BorderRadius.only(
    topLeft: Radius.circular(21),
    topRight: Radius.circular(8),
    bottomLeft: Radius.circular(21),
    bottomRight: Radius.circular(21),
  ),
);

class AppChatComposer extends StatelessWidget {
  const AppChatComposer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.placeholder,
    required this.sendLabel,
    required this.onSend,
    this.onChanged,
    this.attachment,
    this.sendingIndicator,
    this.enabled = true,
    this.allowSend = true,
    this.maxLength,
    this.color = const Color(0xFF5B5FEF),
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String placeholder;
  final String sendLabel;
  final VoidCallback onSend;
  final ValueChanged<String>? onChanged;
  final Widget? attachment;
  final Widget? sendingIndicator;
  final bool enabled;
  final bool allowSend;
  final int? maxLength;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SafeArea(
      top: false,
      child: ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: AnimatedBuilder(
                animation: Listenable.merge([controller, focusNode]),
                builder: (context, _) {
                  final canSend =
                      enabled && allowSend && controller.text.trim().isNotEmpty;
                  return Container(
                    constraints: const BoxConstraints(
                      minHeight: 52,
                      maxHeight: 132,
                    ),
                    padding: EdgeInsets.fromLTRB(
                      attachment == null ? 17 : 5,
                      5,
                      6,
                      5,
                    ),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF1C1C22) : Colors.white,
                      borderRadius: BorderRadius.circular(27),
                      border: Border.all(
                        color: focusNode.hasFocus
                            ? color
                            : dark
                            ? const Color(0xFF393941)
                            : const Color(0xFFDFE3EA),
                        width: focusNode.hasFocus ? 1.15 : 1,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        ?attachment,
                        Expanded(
                          child: TextField(
                            controller: controller,
                            focusNode: focusNode,
                            minLines: 1,
                            maxLines: 5,
                            maxLength: maxLength,
                            enabled: enabled,
                            textCapitalization: TextCapitalization.sentences,
                            keyboardType: TextInputType.multiline,
                            textInputAction: TextInputAction.newline,
                            onChanged: onChanged,
                            decoration: InputDecoration(
                              hintText: placeholder,
                              counterText: '',
                              hintStyle: TextStyle(
                                color: dark
                                    ? const Color(0xFF777E8B)
                                    : const Color(0xFF687083),
                                fontSize: 13.5,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              errorBorder: InputBorder.none,
                              focusedErrorBorder: InputBorder.none,
                              filled: false,
                              isCollapsed: true,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 13,
                              ),
                            ),
                            style: TextStyle(
                              color: dark
                                  ? const Color(0xFFF8FAFC)
                                  : const Color(0xFF1F2937),
                              fontSize: 14,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        AppPressable(
                          scale: .88,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: canSend
                                  ? color
                                  : dark
                                  ? const Color(0xFF2B2B33)
                                  : const Color(0xFFE8EAF5),
                              shape: BoxShape.circle,
                            ),
                            child: IconButton(
                              tooltip: sendLabel,
                              onPressed: canSend ? onSend : null,
                              color: Colors.white,
                              disabledColor: dark
                                  ? const Color(0xFF777887)
                                  : const Color(0xFFA0A3C7),
                              icon:
                                  sendingIndicator ??
                                  const Icon(
                                    Icons.arrow_upward_rounded,
                                    size: 21,
                                  ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
