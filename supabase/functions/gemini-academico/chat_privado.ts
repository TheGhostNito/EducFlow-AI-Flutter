export const LIMITE_CHAT_BYTES = 3600;

const instrucciones =
  "Eres el asistente académico de EducFlow AI. Explica con claridad y responde en el idioma de la consulta. " +
  "Puedes ayudar con conceptos, ejercicios y técnicas de estudio. No inventes datos del estudiante ni afirmes " +
  "tener acceso a su cuenta. Para consultar sus datos académicos remite a las consultas locales de la aplicación.";

// Estas comprobaciones complementan la revisión del texto por el participante.
const identificadores = [
  /[\p{L}\p{N}._%+-]+\s*@\s*[\p{L}\p{N}.-]+\.[\p{L}]{2,}/iu,
  /\b\d{1,2}(?:\.\d{3}){2}\s*-\s*[\dK]\b/iu,
  /\b\d{7,8}\s*-\s*[\dK]\b/iu,
  /(?:\+56\s*)?\b9[\s.-]*\d{4}[\s.-]*\d{4}\b/u,
  /(?:https?:\/\/|www\.)\S+/iu,
];

export function construirChatPrivado(body: unknown) {
  if (!body || typeof body !== "object" || !("chat" in body)) return null;
  const { chat } = body;
  if (
    !Array.isArray(chat) || chat.length < 1 || chat.length > 7 ||
    chat.length % 2 !== 1 || Object.keys(body).length !== 1
  ) return null;

  let total = 0;
  const contents = [];
  for (const [indice, turno] of chat.entries()) {
    const role = indice % 2 === 0 ? "user" : "model";
    if (
      !turno || typeof turno !== "object" || Object.keys(turno).length !== 2 ||
      turno.role !== role || typeof turno.texto !== "string" ||
      turno.texto.trim().length === 0 ||
      identificadores.some((patron) => patron.test(turno.texto))
    ) return null;

    total += new TextEncoder().encode(turno.texto).byteLength;
    if (total > LIMITE_CHAT_BYTES) return null;
    contents.push({ role, parts: [{ text: turno.texto }] });
  }

  return {
    tokens: 6000,
    body: {
      systemInstruction: { parts: [{ text: instrucciones }] },
      contents,
      generationConfig: { maxOutputTokens: 2048 },
    },
  };
}
