import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/tarea.dart';
import '../../../services/study_plan_task_metadata.dart';

enum TaskDetailAction { edit, delete }

Future<TaskDetailAction?> showTaskDetailSheet({
  required BuildContext context,
  required Tarea task,
  required String subjectName,
  required String dueText,
  required String priorityText,
  required bool spanish,
}) {
  // El detalle solo muestra datos. La edición se abre desde la pantalla de origen.
  FocusManager.instance.primaryFocus?.unfocus();
  return showModalBottomSheet<TaskDetailAction>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.78),
    builder: (context) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: _TaskDetailSheet(
        task: task,
        subjectName: subjectName,
        dueText: dueText,
        priorityText: priorityText,
        spanish: spanish,
      ),
    ),
  );
}

class _TaskDetailSheet extends StatelessWidget {
  const _TaskDetailSheet({
    required this.task,
    required this.subjectName,
    required this.dueText,
    required this.priorityText,
    required this.spanish,
  });

  final Tarea task;
  final String subjectName;
  final String dueText;
  final String priorityText;
  final bool spanish;

  static const Color _primaryColor = Color(0xFF5B5FEF);
  static const double _dragHeaderHeight = 42;
  static const double _minimumRegularHeight = 90;

  Color get _priorityColor {
    switch (task.prioridad) {
      case PrioridadTarea.baja:
        return const Color(0xFF059669);

      case PrioridadTarea.media:
        return const Color(0xFFF59E0B);

      case PrioridadTarea.alta:
        return const Color(0xFFEF4444);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;

    final bool studySession = StudyPlanTaskMetadata.isStudySession(task);
    final String description = StudyPlanTaskMetadata.visibleDescription(
      task.descripcion,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final regularHeight = constraints.maxHeight * 0.9;
        final compact = regularHeight < _minimumRegularHeight;
        return _buildPanel(
          context,
          dark,
          studySession,
          description,
          maxHeight: compact ? constraints.maxHeight : regularHeight,
          compact: compact,
          actionWidth: math.min(44, constraints.maxWidth / 6),
        );
      },
    );
  }

  Widget _buildPanel(
    BuildContext context,
    bool dark,
    bool studySession,
    String description, {
    required double maxHeight,
    required bool compact,
    required double actionWidth,
  }) {
    return Container(
      key: const ValueKey('task-detail-sheet-surface'),
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF18181D) : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(
            color: dark ? const Color(0xFF303038) : const Color(0xFFE7EAF0),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                compact
                    ? const SizedBox.shrink()
                    : _buildDragHeader(context, dark),
                Flexible(
                  child: _buildDetails(
                    context,
                    dark,
                    studySession,
                    description,
                    showMenu: !compact,
                  ),
                ),
              ],
            ),
          ),
          // Con el teclado visible, las acciones laterales comparten la altura
          // con el contenido y se pueden usar sin abrir otro menú.
          if (compact) _buildCompactActions(context, actionWidth),
        ],
      ),
    );
  }

  Widget _buildDragHeader(BuildContext context, bool dark) {
    // El tirador queda fuera del scroll para que el gesto llegue a la ruta.
    return SizedBox(
      height: _dragHeaderHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 42,
            height: 4,
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF4B4B53) : const Color(0xFFD5D9E0),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: IconButton(
                tooltip: spanish ? 'Cerrar' : 'Close',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactActions(BuildContext context, double width) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (icon, label, action) in [
          (
            Icons.edit_outlined,
            spanish ? 'Editar tarea' : 'Edit task',
            TaskDetailAction.edit,
          ),
          (
            Icons.delete_outline_rounded,
            spanish ? 'Eliminar tarea' : 'Delete task',
            TaskDetailAction.delete,
          ),
          (Icons.close, spanish ? 'Cerrar' : 'Close', null),
        ])
          IconButton(
            constraints: BoxConstraints.tightFor(width: width, height: 44),
            padding: EdgeInsets.zero,
            tooltip: label,
            onPressed: () => Navigator.of(context).pop(action),
            icon: Icon(icon, size: 20),
          ),
      ],
    );
  }

  Widget _buildDetails(
    BuildContext context,
    bool dark,
    bool studySession,
    String description, {
    required bool showMenu,
  }) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xFF292936)
                      : const Color(0xFFEEF0FF),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Icon(
                  studySession
                      ? Icons.auto_stories_outlined
                      : Icons.task_alt_rounded,
                  color: _primaryColor,
                  size: 24,
                ),
              ),

              const SizedBox(width: 13),

              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      studySession
                          ? (spanish ? 'SESIÓN DE ESTUDIO' : 'STUDY SESSION')
                          : (spanish ? 'TAREA' : 'TASK'),
                      style: const TextStyle(
                        color: _primaryColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),

                    const SizedBox(height: 5),

                    Text(
                      task.titulo,
                      style: TextStyle(
                        color: dark
                            ? const Color(0xFFF8FAFC)
                            : const Color(0xFF111827),
                        fontSize: 21,
                        height: 1.2,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),

              if (showMenu) const SizedBox(width: 8),

              if (showMenu)
                PopupMenuButton<TaskDetailAction>(
                  tooltip: '',
                  color: dark ? const Color(0xFF222229) : Colors.white,
                  surfaceTintColor: Colors.transparent,
                  elevation: 10,
                  position: PopupMenuPosition.under,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(15),
                    side: BorderSide(
                      color: dark
                          ? const Color(0xFF34343C)
                          : const Color(0xFFE7EAF0),
                    ),
                  ),
                  onOpened: () {
                    HapticFeedback.selectionClick();
                  },
                  onSelected: (action) {
                    Navigator.of(context).pop(action);
                  },
                  itemBuilder: (_) {
                    return [
                      PopupMenuItem(
                        value: TaskDetailAction.edit,
                        child: Row(
                          children: [
                            const Icon(
                              Icons.edit_outlined,
                              color: _primaryColor,
                              size: 20,
                            ),
                            const SizedBox(width: 11),
                            Text(spanish ? 'Editar tarea' : 'Edit task'),
                          ],
                        ),
                      ),

                      PopupMenuItem(
                        value: TaskDetailAction.delete,
                        child: Row(
                          children: [
                            const Icon(
                              Icons.delete_outline_rounded,
                              color: Color(0xFFDC2626),
                              size: 20,
                            ),
                            const SizedBox(width: 11),
                            Text(
                              spanish ? 'Eliminar tarea' : 'Delete task',
                              style: const TextStyle(
                                color: Color(0xFFDC2626),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ];
                  },
                  child: Container(
                    width: 42,
                    height: 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: dark
                          ? const Color(0xFF24242A)
                          : const Color(0xFFF3F4F7),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Icon(
                      Icons.more_horiz_rounded,
                      color: _primaryColor,
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(height: 20),

          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: dark ? const Color(0xFF222229) : const Color(0xFFFAFBFC),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: dark ? const Color(0xFF34343C) : const Color(0xFFE7EAF0),
              ),
            ),
            child: Column(
              children: [
                _buildInfoRow(
                  dark: dark,
                  icon: Icons.menu_book_outlined,
                  label: spanish ? 'Asignatura' : 'Subject',
                  value: subjectName,
                ),

                const SizedBox(height: 14),

                _buildInfoRow(
                  dark: dark,
                  icon: Icons.calendar_today_outlined,
                  label: studySession
                      ? (spanish ? 'Sesión' : 'Session')
                      : (spanish ? 'Entrega' : 'Due'),
                  value: dueText,
                ),

                const SizedBox(height: 14),

                _buildInfoRow(
                  dark: dark,
                  icon: Icons.flag_outlined,
                  label: spanish ? 'Prioridad' : 'Priority',
                  value: priorityText,
                  valueColor: _priorityColor,
                ),

                const SizedBox(height: 14),

                _buildInfoRow(
                  dark: dark,
                  icon: task.completada
                      ? Icons.check_circle_outline
                      : Icons.pending_actions_outlined,
                  label: spanish ? 'Estado' : 'Status',
                  value: task.completada
                      ? (studySession
                            ? (spanish
                                  ? 'Sesión completada'
                                  : 'Session completed')
                            : (spanish ? 'Completada' : 'Completed'))
                      : (studySession
                            ? (spanish
                                  ? 'Sesión programada'
                                  : 'Session scheduled')
                            : (spanish ? 'Pendiente' : 'Pending')),
                  valueColor: task.completada
                      ? const Color(0xFF059669)
                      : _primaryColor,
                ),
              ],
            ),
          ),

          if (description.isNotEmpty) ...[
            const SizedBox(height: 16),

            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF222229) : const Color(0xFFFAFBFC),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: dark
                      ? const Color(0xFF34343C)
                      : const Color(0xFFE7EAF0),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    spanish ? 'DESCRIPCIÓN' : 'DESCRIPTION',
                    style: const TextStyle(
                      color: _primaryColor,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),

                  const SizedBox(height: 8),

                  Text(
                    description,
                    style: TextStyle(
                      color: dark
                          ? const Color(0xFFE7EAF0)
                          : const Color(0xFF374151),
                      fontSize: 13.5,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInfoRow({
    required bool dark,
    required IconData icon,
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dark ? const Color(0xFF292936) : const Color(0xFFEEF0FF),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: _primaryColor, size: 19),
        ),

        const SizedBox(width: 11),

        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: dark
                      ? const Color(0xFF8993A2)
                      : const Color(0xFF6B7280),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                ),
              ),

              const SizedBox(height: 3),

              Text(
                value,
                style: TextStyle(
                  color:
                      valueColor ??
                      (dark
                          ? const Color(0xFFF8FAFC)
                          : const Color(0xFF1F2937)),
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
