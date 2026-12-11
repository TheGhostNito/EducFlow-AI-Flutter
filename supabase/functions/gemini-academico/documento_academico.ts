import { construirCaso } from "./casos_piloto.ts";

export const limiteSolicitudDocumento = 15_000;
export type ImportacionAcademica = "horario" | "malla";

export function identificadorPruebaImportacion(
  operacion: ImportacionAcademica,
) {
  return "educflow-importacion:" + operacion;
}

const instruccionesHorario = `
Organiza un horario a partir de la geometría OCR. Cada fila de la entrada es
[página, x, y, tipo, grupo] y su índice BASE CERO es la referencia para recuperar el
valor original. Las coordenadas se reinician en cada página.
Los grupos positivos identifican siglas idénticas dentro de esta petición.
Tipos fijos: 0 texto opaco, 1 código parecido a una sigla, 2 hora, 3 fecha,
4 día de la semana, 5 año, 6 número, 7 encabezado asignatura, 8 encabezado
sección, 9 encabezado sala, 10 encabezado fecha, 11 encabezado hora,
12 encabezado semestre/período, 13 encabezado profesor, 14 contacto,
15 dato privado excluido, 16 encabezado código, 17 encabezado día.
Devuelve solo JSON {period:{year,semester},subjects:[{name,code,section,
weeklyBlocks:[{day,startTime,endTime,room}],datedSessions:[{date,startTime,
endTime,room}]}]}. name, code, section y room son listas de referencias
contiguas en orden, o listas vacías. Las demás propiedades son referencias
enteras o null. Une filas de la misma asignatura solo con evidencia espacial.
Usa las horas de las cabeceras cuando hay una cuadrícula semanal. Si una fila
tiene fecha explícita, no la dupliques en weeklyBlocks. Usa null o [] cuando
la asociación sea ambigua. Omite los tipos 14 y 15. No devuelvas valores
originales, datos inferidos, explicaciones ni texto libre.`;

const instruccionesMalla = `
Revisa las relaciones de una malla académica reconstruida con índices locales.
Cada fila es [índice del ramo de origen, índice del ramo destino, tipo].
Tipo 1 significa una referencia textual explícita; tipo 2 un trazo compatible
con una flecha; tipo 3 evidencia visual incompleta. Una relación significa
que el ramo de destino requiere el de origen. Devuelve solo JSON
{supported:[índices base cero de filas con evidencia],uncertain:[índices de
filas por revisar]}. No infieras nuevas relaciones por cercanía ni inventes
información. La revisión humana contrastará estas propuestas con el original.`;

export function construirDocumentoAcademico(body: unknown, operacion: string) {
  if (
    !body || typeof body !== "object" || Object.keys(body).length !== 1 ||
    !("documentoAcademico" in body) ||
    !Array.isArray(body.documentoAcademico) ||
    (operacion !== "horario" && operacion !== "malla")
  ) return null;

  const filas = body.documentoAcademico;
  const horario = operacion === "horario";
  const rangos = horario
    ? [[1, 5], [0, 255], [0, 255], [0, 17], [0, 700]]
    : [[0, 249], [0, 249], [1, 3]];
  if (
    filas.length < 1 || filas.length > (horario ? 700 : 250) ||
    !filas.every((fila: unknown) =>
      Array.isArray(fila) && fila.length === rangos.length &&
      (horario || fila[0] !== fila[1]) &&
      (!horario || (fila[3] === 1 ? fila[4] > 0 : fila[4] === 0)) &&
      fila.every((valor, i) =>
        Number.isInteger(valor) && valor >= rangos[i][0] &&
        valor <= rangos[i][1]
      )
    )
  ) return null;

  const caso = construirCaso({ caso: operacion }, operacion)!;
  return {
    ...caso,
    body: {
      ...caso.body,
      contents: [{
        role: "user",
        parts: [
          { text: horario ? instruccionesHorario : instruccionesMalla },
          { text: JSON.stringify(filas) },
        ],
      }],
    },
  };
}
