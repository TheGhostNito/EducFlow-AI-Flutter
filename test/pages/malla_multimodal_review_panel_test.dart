import 'package:eduflow_ai/models/malla_curricular.dart';
import 'package:eduflow_ai/models/malla_import_review.dart';
import 'package:eduflow_ai/pages/ocr/widgets/malla_multimodal_review_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'muestra membresías inciertas dentro del grupo para revisión manual',
    (tester) async {
      final membership = MallaCertificationMembershipProposal(
        courseId: 'course-1',
        basis: 'container',
        evidence: const [
          'course-1 está dentro del contenedor Certificado en Datos',
        ],
        pendingReasons: const ['membership_evidence_uncertain'],
      );
      final review = MallaImportReview(
        malla: MallaCurricular(
          id: '',
          ramos: [
            RamoMalla(
              id: 'course-1',
              nombre: 'Inteligencia de Negocios',
              semestre: 1,
            ),
          ],
        ),
        periodType: 'semester',
        periodCount: 1,
        periodEvidence: const [],
        geminiCourseIds: const {},
        courseChanges: const [],
        prerequisites: [
          MallaPrerequisiteProposal(
            courseId: 'course-1',
            requiresCourseId: 'course-0',
            evidence: const ['Recorrido parcial visible'],
            pendingReasons: const ['relation_path_ambiguous'],
          ),
        ],
        certifications: [
          MallaCertificationProposal(
            id: 'cert-datos',
            name: 'Certificado en Datos',
            evidence: const ['Contenedor titulado visible'],
            memberships: [membership],
          ),
        ],
        academicRequirements: const [],
        globalPending: const [],
        deduplicatedAdditionalCourses: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MallaMultimodalReviewPanel(
                review: review,
                spanish: true,
                onCourseDecision: (_, _) {},
                onPrerequisiteDecision: (_, _) {},
                onConfirmPrerequisiteGroup: (_) {},
                onMembershipDecision: (_, _) {},
                onCertificationDecision: (_, _) {},
                onConfirmCertificationGroup: (_, _) {},
                onRequirementDecision: (_, _) {},
                onEditRequirement: (_) {},
                onResolveGlobal: (_) {},
                onEditCourse: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('malla-attention-problem-prerequisite-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('malla-attention-problem-membership-cert-datos-0'),
        ),
        findsOneWidget,
      );

      final relationships = find.byKey(
        const Key('malla-relationship-proposals'),
      );
      await tester.ensureVisible(relationships);
      await tester.tap(relationships);
      await tester.pumpAndSettle();

      final certification = find.byKey(
        const ValueKey('certification-group-cert-datos'),
      );
      await tester.ensureVisible(certification);
      await tester.tap(certification);
      await tester.pumpAndSettle();

      expect(find.text('1 asignaturas · 0 seleccionadas'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('grouped-membership-cert-datos-course-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(
          const ValueKey('grouped-membership-menu-cert-datos-course-1'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'deshabilita selección y confirmación si la certificación está pendiente',
    (tester) async {
      final certification = MallaCertificationProposal(
        id: 'cert-pending',
        name: 'Certificación pendiente',
        evidence: const ['Título detectado'],
        pendingReasons: const ['certification_uncertain'],
        memberships: [
          MallaCertificationMembershipProposal(
            courseId: 'course-1',
            basis: 'container',
            evidence: const ['Asignatura dentro del contenedor'],
          ),
        ],
      );
      final review = MallaImportReview(
        malla: MallaCurricular(
          id: '',
          ramos: [RamoMalla(id: 'course-1', nombre: 'Datos', semestre: 1)],
        ),
        periodType: 'semester',
        periodCount: 1,
        periodEvidence: const [],
        geminiCourseIds: const {},
        courseChanges: const [],
        prerequisites: const [],
        certifications: [certification],
        academicRequirements: const [],
        globalPending: const [],
        deduplicatedAdditionalCourses: const [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MallaMultimodalReviewPanel(
                review: review,
                spanish: true,
                onCourseDecision: (_, _) {},
                onPrerequisiteDecision: (_, _) {},
                onConfirmPrerequisiteGroup: (_) {},
                onMembershipDecision: (_, _) {},
                onCertificationDecision: (_, _) {},
                onConfirmCertificationGroup: (_, _) {},
                onRequirementDecision: (_, _) {},
                onEditRequirement: (_) {},
                onResolveGlobal: (_) {},
                onEditCourse: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('malla-relationship-proposals')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('certification-group-cert-pending')),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 asignaturas · 0 seleccionadas'), findsOneWidget);
      final checkbox = tester.widget<Checkbox>(
        find.byKey(const ValueKey('select-membership-cert-pending-course-1')),
      );
      final confirm = tester.widget<FilledButton>(
        find.byKey(const ValueKey('confirm-certification-group-cert-pending')),
      );
      expect(checkbox.value, isFalse);
      expect(checkbox.onChanged, isNull);
      expect(confirm.onPressed, isNull);
    },
  );

  testWidgets('descarta identificadores obsoletos al reconstruir el grupo', (
    tester,
  ) async {
    final certification = MallaCertificationProposal(
      id: 'cert-rebuild',
      name: 'Certificación reconstruida',
      evidence: const ['Contenedor visible'],
      memberships: [
        MallaCertificationMembershipProposal(
          courseId: 'course-old',
          basis: 'container',
          evidence: const ['Asignatura original'],
        ),
      ],
    );
    final review = MallaImportReview(
      malla: MallaCurricular(
        id: '',
        ramos: [
          RamoMalla(id: 'course-old', nombre: 'Anterior', semestre: 1),
          RamoMalla(id: 'course-new', nombre: 'Nueva', semestre: 1),
        ],
      ),
      periodType: 'semester',
      periodCount: 1,
      periodEvidence: const [],
      geminiCourseIds: const {},
      courseChanges: const [],
      prerequisites: const [],
      certifications: [certification],
      academicRequirements: const [],
      globalPending: const [],
      deduplicatedAdditionalCourses: const [],
    );
    late StateSetter rebuild;

    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            rebuild = setState;
            return Scaffold(
              body: SingleChildScrollView(
                child: MallaMultimodalReviewPanel(
                  review: review,
                  spanish: true,
                  onCourseDecision: (_, _) {},
                  onPrerequisiteDecision: (_, _) {},
                  onConfirmPrerequisiteGroup: (_) {},
                  onMembershipDecision: (_, _) {},
                  onCertificationDecision: (_, _) {},
                  onConfirmCertificationGroup: (_, _) {},
                  onRequirementDecision: (_, _) {},
                  onEditRequirement: (_) {},
                  onResolveGlobal: (_) {},
                  onEditCourse: (_) {},
                ),
              ),
            );
          },
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('malla-relationship-proposals')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('certification-group-cert-rebuild')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('select-membership-cert-rebuild-course-old')),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 asignaturas · 0 seleccionadas'), findsOneWidget);

    rebuild(() {
      certification.memberships
        ..clear()
        ..add(
          MallaCertificationMembershipProposal(
            courseId: 'course-new',
            basis: 'container',
            evidence: const ['Asignatura actualizada'],
          ),
        );
    });
    await tester.pumpAndSettle();

    expect(find.text('1 asignaturas · 1 seleccionadas'), findsOneWidget);
    final checkbox = tester.widget<Checkbox>(
      find.byKey(const ValueKey('select-membership-cert-rebuild-course-new')),
    );
    expect(checkbox.value, isTrue);
    rebuild(() {
      certification.memberships.add(
        MallaCertificationMembershipProposal(
          courseId: 'course-old',
          basis: 'container',
          evidence: const ['Asignatura reintroducida'],
        ),
      );
    });
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Checkbox>(
            find.byKey(
              const ValueKey('select-membership-cert-rebuild-course-old'),
            ),
          )
          .value,
      isTrue,
    );
  });
}
