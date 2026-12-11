import documentos from "../_shared/documentos_piloto.json" with {
  type: "json",
};

const instrucciones = {
  consulta:
    "Explica en español cómo practicar las tablas de verdad en un curso ficticio de Lógica. Propón un ejercicio de dos variables con su solución.",
  consulta_en:
    "Explain in English how to practice truth tables for a fictional Logic course. Give one exercise with two variables and its solution.",
  plan:
    "Prepara un plan en español para estudiar tablas de verdad de la asignatura ficticia SYN101. Propón dos sesiones de 45 minutos, los días 1 y 3 a las 18:00.",
  plan_en:
    "Create an English study plan for truth tables in fictional course SYN101. Suggest two 45-minute sessions on days 1 and 3 at 18:00.",
  ajustar_plan:
    "Ajusta el plan ficticio SYN101 de dos sesiones de 45 minutos de los días 1 y 3 a las 18:00. Conserva las dos sesiones a la misma hora y cámbialas a 30 minutos. Responde en español.",
  ajustar_plan_en:
    "Revise the fictional SYN101 plan with two 45-minute sessions on days 1 and 3 at 18:00. Keep both times and shorten the sessions to 30 minutes. Reply in English.",
  horario:
    "Extrae el horario de este documento ficticio. Devuelve JSON con period (year, semester, evidence, pendingReasons), subjects (subjectKey, name, code, sourcePages, weeklyBlocks, datedSessions, evidence, pendingReasons), y pendingReview. Cada weeklyBlock contiene subjectKey, day (lunes a domingo), startTime y endTime (HH:mm), room, page (desde 1), evidence y pendingReasons. Usa solo la evidencia del documento y omite datos ausentes.",
  malla:
    "Revisa visualmente la malla ficticia de dos semestres. Devuelve JSON con periodType ('semester'), periodCount, periodEvidence, courseReviews, additionalCourses, prerequisites, certifications, academicRequirements, visualAudit y pendingReview. Usa los códigos del documento como courseId; cada curso adicional contiene proposalKey, proposedName, proposedCode, proposedCredits, proposedPeriod, evidence y pendingReasons. Para la flecha usa courseId del ramo destino, requiresCourseId del origen, certainty ('confirmed' con evidencia, 'uncertain' si es dudosa), sourceAnchor, targetArrowhead, pathContinuity y ambiguous. Incluye siempre listas incluso si están vacías. Usa como proposalKey el código del documento. Completa visualAudit con certificationContainersInspected, certificationContainerCount, certificationTitles, courseArrowsInspected, coursePrerequisiteConnectionCount y unresolvedVisualSignals. Omite datos sin respaldo visual.",
} as const;

export function construirCaso(body: unknown, operacion: string) {
  if (
    typeof body !== "object" || body === null ||
    Object.keys(body).length !== 1 || !("caso" in body) ||
    typeof body.caso !== "string" || !Object.hasOwn(instrucciones, body.caso)
  ) {
    return null;
  }
  const caso = body.caso as keyof typeof instrucciones;
  const documento = caso === "malla" || caso === "horario" ? caso : null;
  if (operacion !== (documento ?? "chat")) return null;
  const plan = caso.startsWith("plan") || caso.startsWith("ajustar_plan");
  const parts: Array<object> = [{
    text: instrucciones[caso] +
      (plan
        ? " Devuelve solo JSON con titulo, objetivo y sesiones. Cada sesión contiene titulo, actividad, dia (entero relativo a hoy), horaInicio (HH:mm) y duracionMinutos (entero)."
        : ""),
  }];
  if (documento) {
    parts.push({
      inlineData: { mimeType: "image/png", data: documentos[documento].base64 },
    });
  }
  return {
    // Las imágenes autorizadas tienen 800 × 330 px. El margen incluye salida.
    tokens: documento ? 16000 : 6000,
    body: {
      contents: [{ role: "user", parts }],
      generationConfig: {
        maxOutputTokens: documento ? 8192 : 2048,
        thinkingConfig: { thinkingLevel: "MINIMAL" },
        ...(plan || documento ? { responseMimeType: "application/json" } : {}),
      },
    },
  };
}
