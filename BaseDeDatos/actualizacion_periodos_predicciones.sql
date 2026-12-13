-- =====================================================================
--  SISTEMA DE GESTIÓN DE AYUDANTÍAS DE CÁTEDRA
--  ACTUALIZACIÓN: períodos académicos (como el SGA) y predicciones
--
--  Úselo SOLO si ya creó la base con la versión anterior del script.
--  (Si crea la base desde cero, use ayudantias_catedra.sql, que ya lo incluye).
--
--  Qué agrega o cambia:
--    1. Funciones que ahora reciben el período elegido en el programa:
--         fn_listar_periodos         → nueva columna "Estado" (Actual, Finalizado, Próximo)
--         fn_listar_convocatorias    → nuevo parámetro p_id_periodo
--         fn_mis_postulaciones       → nuevo parámetro p_id_periodo
--         fn_resumen_inicio          → nuevo parámetro p_id_periodo
--         fn_postulaciones_por_estado→ nuevo parámetro p_id_periodo
--       Como cambian sus parámetros o columnas, primero se eliminan y luego se crean.
--    2. Control: sp_evaluar_postulacion ya no permite evaluar en un período finalizado.
--    3. Predicciones: fn_historial_asignatura y fn_prediccion_postulantes (nuevas).
--    4. El período actual de ejemplo se renombra al formato "PAO 2 - 2026".
--    5. Datos de 3 períodos anteriores (usuarios, convocatorias y postulaciones).
--    6. Permisos del usuario app_ayudantias para las funciones nuevas.
--
--  CÓMO EJECUTARLO: en pgAdmin seleccione la base ayudantias_catedra →
--  Tools → Query Tool → abra este archivo → F5. Se ejecuta UNA sola vez.
--  Si algo falla, no se guarda ningún cambio (todo va en una transacción).
-- =====================================================================

BEGIN;

-- Evita ejecutarlo dos veces
DO $$
BEGIN
    IF to_regprocedure('fn_prediccion_postulantes(integer)') IS NOT NULL
       OR to_regprocedure('fn_prediccion_postulantes(integer,integer)') IS NOT NULL THEN
        RAISE EXCEPTION 'La base de datos ya tiene esta actualización.';
    END IF;
END;
$$;

-- =====================================================================
-- 1. FUNCIONES QUE AHORA FILTRAN POR PERÍODO
-- =====================================================================
DROP FUNCTION IF EXISTS fn_listar_periodos();
DROP FUNCTION IF EXISTS fn_listar_convocatorias(INT);
DROP FUNCTION IF EXISTS fn_mis_postulaciones(INT);
DROP FUNCTION IF EXISTS fn_resumen_inicio(INT);
DROP FUNCTION IF EXISTS fn_postulaciones_por_estado(INT);

-- =====================================================================
-- 4. PERÍODOS ACADÉMICOS (RF-03)
-- =====================================================================
-- Estado: "Actual" (hoy está dentro de sus fechas), "Finalizado" o "Próximo"
CREATE FUNCTION fn_listar_periodos()
RETURNS TABLE (id_periodo INT, "Período" TEXT, "Inicio" DATE, "Fin" DATE, "Activo" BOOLEAN, "Estado" TEXT)
LANGUAGE sql AS $$
    SELECT p.id_periodo, p.nombre::TEXT, p.fecha_inicio, p.fecha_fin, p.activo,
           CASE WHEN current_date > p.fecha_fin THEN 'Finalizado'
                WHEN current_date < p.fecha_inicio THEN 'Próximo'
                ELSE 'Actual' END
      FROM periodo_academico p ORDER BY p.fecha_inicio DESC;
$$;

-- =====================================================================
-- 7. CONVOCATORIAS (RF-04)
-- =====================================================================
CREATE FUNCTION fn_listar_convocatorias(p_id_carrera INT DEFAULT NULL, p_id_periodo INT DEFAULT NULL)
RETURNS TABLE (id_convocatoria INT, id_asignatura INT, id_periodo INT, "Asignatura" TEXT, "Período" TEXT,
               "Carrera" TEXT, "Cupos" INT, "Horas" INT, "Desde" DATE, "Hasta" DATE, "Postulantes" INT,
               "Estado" TEXT, "Requisitos" TEXT)
LANGUAGE sql AS $$
    SELECT cv.id_convocatoria, cv.id_asignatura, cv.id_periodo,
           (a.codigo || ' - ' || a.nombre)::TEXT, p.nombre::TEXT, c.nombre::TEXT,
           cv.cupos, cv.horas_requeridas, cv.fecha_desde, cv.fecha_hasta,
           (SELECT count(*) FROM postulacion po WHERE po.id_convocatoria = cv.id_convocatoria)::INT,
           CASE WHEN current_date < cv.fecha_desde THEN 'Próxima'
                WHEN current_date > cv.fecha_hasta THEN 'Cerrada'
                ELSE 'Abierta' END,
           cv.requisitos
      FROM convocatoria cv
      JOIN asignatura a        ON a.id_asignatura = cv.id_asignatura
      JOIN carrera c           ON c.id_carrera = a.id_carrera
      JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
     WHERE (p_id_carrera IS NULL OR a.id_carrera = p_id_carrera)
       AND (p_id_periodo IS NULL OR cv.id_periodo = p_id_periodo)
     ORDER BY cv.fecha_hasta DESC, a.nombre;
$$;

CREATE FUNCTION fn_mis_postulaciones(p_id_estudiante INT, p_id_periodo INT DEFAULT NULL)
RETURNS TABLE (id_postulacion INT, "Asignatura" TEXT, "Período" TEXT, "Fecha" DATE, "Estado" TEXT,
               "Puntaje" NUMERIC, "Observación" TEXT, "Documento" TEXT)
LANGUAGE sql AS $$
    SELECT po.id_postulacion, (a.codigo || ' - ' || a.nombre)::TEXT, p.nombre::TEXT, po.fecha_postulacion::DATE,
           po.estado::TEXT, po.puntaje, coalesce(po.observacion, '')::TEXT, po.documento_nombre::TEXT
      FROM postulacion po
      JOIN convocatoria cv     ON cv.id_convocatoria = po.id_convocatoria
      JOIN asignatura a        ON a.id_asignatura = cv.id_asignatura
      JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
     WHERE po.id_estudiante = p_id_estudiante
       AND (p_id_periodo IS NULL OR cv.id_periodo = p_id_periodo)
     ORDER BY po.fecha_postulacion DESC;
$$;

-- Totales del inicio para el período elegido (convocatorias del período y sus postulaciones)
CREATE FUNCTION fn_resumen_inicio(p_id_usuario INT, p_id_periodo INT)
RETURNS TABLE (convocatorias INT, postulaciones INT, por_evaluar INT, seleccionados INT)
LANGUAGE sql AS $$
    SELECT
        (SELECT count(*) FROM convocatoria cv JOIN asignatura a ON a.id_asignatura = cv.id_asignatura
          WHERE cv.id_periodo = p_id_periodo
            AND fn_puede_ver(p_id_usuario, a.id_carrera, p_id_usuario))::INT,
        count(*)::INT,
        count(*) FILTER (WHERE x.estado = 'Pendiente')::INT,
        count(*) FILTER (WHERE x.estado = 'Seleccionado')::INT
      FROM (SELECT po.estado
              FROM postulacion po
              JOIN convocatoria cv ON cv.id_convocatoria = po.id_convocatoria
              JOIN asignatura a ON a.id_asignatura = cv.id_asignatura
             WHERE cv.id_periodo = p_id_periodo
               AND fn_puede_ver(p_id_usuario, a.id_carrera, po.id_estudiante)) x;
$$;

CREATE FUNCTION fn_postulaciones_por_estado(p_id_usuario INT, p_id_periodo INT)
RETURNS TABLE (estado TEXT, total INT)
LANGUAGE sql AS $$
    SELECT e.estado, count(po.id_postulacion)::INT
      FROM (VALUES ('Pendiente'), ('Seleccionado'), ('En espera'), ('No seleccionado')) AS e (estado)
      LEFT JOIN (SELECT po.id_postulacion, po.estado
                   FROM postulacion po
                   JOIN convocatoria cv ON cv.id_convocatoria = po.id_convocatoria
                   JOIN asignatura a ON a.id_asignatura = cv.id_asignatura
                  WHERE cv.id_periodo = p_id_periodo
                    AND fn_puede_ver(p_id_usuario, a.id_carrera, po.id_estudiante)) po ON po.estado = e.estado
     GROUP BY e.estado
     ORDER BY array_position(ARRAY['Pendiente', 'Seleccionado', 'En espera', 'No seleccionado'], e.estado);
$$;

-- =====================================================================
-- 2. CONTROL: NO SE EVALÚA EN PERÍODOS FINALIZADOS
-- =====================================================================
CREATE OR REPLACE PROCEDURE sp_evaluar_postulacion(p_id_postulacion INT, p_puntaje NUMERIC, p_estado TEXT, p_observacion TEXT)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_estado NOT IN ('Seleccionado', 'No seleccionado', 'En espera') THEN
        RAISE EXCEPTION 'Seleccione el resultado: Seleccionado, No seleccionado o En espera.';
    END IF;
    IF p_puntaje IS NULL OR p_puntaje NOT BETWEEN 0 AND 100 THEN
        RAISE EXCEPTION 'El puntaje debe estar entre 0 y 100.';
    END IF;
    IF EXISTS (SELECT 1 FROM postulacion po
                 JOIN convocatoria cv ON cv.id_convocatoria = po.id_convocatoria
                 JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
                WHERE po.id_postulacion = p_id_postulacion AND p.fecha_fin < current_date) THEN
        RAISE EXCEPTION 'El período de esta convocatoria ya finalizó: solo se puede consultar.';
    END IF;

    UPDATE postulacion
       SET puntaje = p_puntaje, estado = p_estado, observacion = nullif(btrim(coalesce(p_observacion, '')), '')
     WHERE id_postulacion = p_id_postulacion;
END;
$$;

-- =====================================================================
-- 3. PREDICCIONES
--     Para el período elegido, estima cuántos estudiantes se postularán
--     a cada asignatura usando SOLO los períodos anteriores a él.
--     Así, en un período pasado se puede comparar la predicción con lo
--     que realmente ocurrió (columna "Real").
--     Método: regresión lineal simple (mínimos cuadrados) con las funciones
--     de PostgreSQL regr_slope (pendiente) y regr_intercept (intercepto):
--         postulantes = intercepto + pendiente × número de período
--     Solo se usan convocatorias ya cerradas, para no contar datos incompletos.
--     Cupos sugeridos = predicción × porcentaje histórico de seleccionados.
-- =====================================================================

-- Postulantes y seleccionados de una asignatura en los períodos ANTERIORES al elegido
CREATE FUNCTION fn_historial_asignatura(p_id_asignatura INT, p_id_periodo INT)
RETURNS TABLE ("Período" TEXT, "Postulantes" INT, "Seleccionados" INT)
LANGUAGE sql AS $$
    SELECT p.nombre::TEXT,
           count(po.id_postulacion)::INT,
           count(po.id_postulacion) FILTER (WHERE po.estado = 'Seleccionado')::INT
      FROM convocatoria cv
      JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
      LEFT JOIN postulacion po ON po.id_convocatoria = cv.id_convocatoria
     WHERE cv.id_asignatura = p_id_asignatura
       AND cv.fecha_hasta < current_date
       AND p.fecha_inicio < (SELECT fecha_inicio FROM periodo_academico WHERE id_periodo = p_id_periodo)
     GROUP BY p.nombre, p.fecha_inicio
     ORDER BY p.fecha_inicio;
$$;

CREATE FUNCTION fn_prediccion_postulantes(p_id_usuario INT, p_id_periodo INT)
RETURNS TABLE (id_asignatura INT, "Asignatura" TEXT, "Carrera" TEXT, "Períodos analizados" INT,
               "Promedio" NUMERIC, "Período anterior" INT, "Predicción" INT, "Real" INT,
               "Tendencia" TEXT, "Cupos sugeridos" INT)
LANGUAGE sql AS $$
    WITH periodos AS (        -- número de orden de cada período: 1 = el más antiguo
        SELECT id_periodo, row_number() OVER (ORDER BY fecha_inicio) AS numero
          FROM periodo_academico
    ),
    elegido AS (              -- número del período que se quiere predecir
        SELECT numero FROM periodos WHERE id_periodo = p_id_periodo
    ),
    conteo AS (               -- postulantes por asignatura y período (convocatorias cerradas)
        SELECT cv.id_asignatura, pe.numero,
               count(po.id_postulacion) AS postulantes,
               count(po.id_postulacion) FILTER (WHERE po.estado = 'Seleccionado') AS seleccionados
          FROM convocatoria cv
          JOIN periodos pe ON pe.id_periodo = cv.id_periodo
          LEFT JOIN postulacion po ON po.id_convocatoria = cv.id_convocatoria
         WHERE cv.fecha_hasta < current_date
         GROUP BY cv.id_asignatura, pe.numero
    ),
    calculo AS (              -- recta de mínimos cuadrados con los períodos anteriores al elegido
        SELECT h.id_asignatura,
               count(*) AS periodos,
               avg(h.postulantes) AS promedio,
               max(h.numero) AS ultimo,
               regr_slope(h.postulantes, h.numero) AS pendiente,
               regr_intercept(h.postulantes, h.numero) AS intercepto,
               sum(h.seleccionados)::NUMERIC / nullif(sum(h.postulantes), 0) AS tasa_seleccion
          FROM conteo h
         WHERE h.numero < (SELECT numero FROM elegido)
         GROUP BY h.id_asignatura
    ),
    resultado AS (            -- se proyecta la recta al período elegido
        SELECT k.*,
               greatest(0, round(coalesce(k.intercepto + k.pendiente * (SELECT numero FROM elegido), k.promedio)))::INT
                   AS prediccion
          FROM calculo k
    )
    SELECT a.id_asignatura,
           (a.codigo || ' - ' || a.nombre)::TEXT,
           c.nombre::TEXT,
           r.periodos::INT,
           round(r.promedio, 1),
           (SELECT h.postulantes FROM conteo h WHERE h.id_asignatura = r.id_asignatura AND h.numero = r.ultimo)::INT,
           r.prediccion,
           -- lo que realmente pasó en el período elegido (vacío si aún no se cierra)
           (SELECT h.postulantes FROM conteo h
             WHERE h.id_asignatura = r.id_asignatura AND h.numero = (SELECT numero FROM elegido))::INT,
           CASE WHEN coalesce(r.pendiente, 0) > 0.3 THEN 'Sube'
                WHEN coalesce(r.pendiente, 0) < -0.3 THEN 'Baja'
                ELSE 'Estable' END,
           greatest(1, round(r.prediccion * coalesce(r.tasa_seleccion, 0.5)))::INT
      FROM resultado r
      JOIN asignatura a ON a.id_asignatura = r.id_asignatura
      JOIN carrera c    ON c.id_carrera = a.id_carrera
      JOIN usuario u    ON u.id_usuario = p_id_usuario
     WHERE u.id_rol = 1 OR u.id_carrera = a.id_carrera
     ORDER BY r.prediccion DESC, a.nombre;
$$;

-- =====================================================================
-- 4. NOMBRE DEL PERÍODO ACTUAL DE EJEMPLO (formato PAO)
-- =====================================================================
UPDATE periodo_academico
   SET nombre = 'PAO ' || CASE WHEN extract(MONTH FROM fecha_inicio) <= 6 THEN 1 ELSE 2 END
                || ' - ' || extract(YEAR FROM fecha_inicio)
 WHERE nombre LIKE 'Período % - Actual';

-- =====================================================================
-- 5. DATOS DE PERÍODOS ANTERIORES
-- =====================================================================
-- Fecha de referencia: inicio del período más antiguo que ya existe
CREATE TEMP TABLE base ON COMMIT DROP AS
SELECT min(fecha_inicio) AS inicio FROM periodo_academico;

-- ---------------------------------------------------------------------
-- HISTORIAL: tres períodos anteriores (ya finalizados) con convocatorias
-- cerradas y postulaciones evaluadas. Se ubican ANTES del período más
-- antiguo que ya tiene su base, para no cruzarse con sus datos.
-- Se insertan directamente porque los procedimientos no permiten crear
-- convocatorias en períodos inactivos o con fechas pasadas.
-- ---------------------------------------------------------------------
CALL sp_insertar_usuario('1200000013', 'Kevin', 'Zambrano Mero', 'kevin.zambrano@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000014', 'Andrea', 'Villacís Ponce', 'andrea.villacis@uteq.edu.ec', 'Ayudantia2026', 4, 3);
CALL sp_insertar_usuario('1200000015', 'Mateo', 'Guerrero Alcívar', 'mateo.guerrero@uteq.edu.ec', 'Ayudantia2026', 4, 3);
CALL sp_insertar_usuario('1200000016', 'Daniela', 'Rosado Pinargote', 'daniela.rosado@uteq.edu.ec', 'Ayudantia2026', 4, 2);
CALL sp_insertar_usuario('1200000017', 'Bryan', 'Castillo Vélez', 'bryan.castillo@uteq.edu.ec', 'Ayudantia2026', 4, 2);
CALL sp_insertar_usuario('1200000018', 'Patricia', 'Moreira Cevallos', 'coordinador.tel@uteq.edu.ec', 'Ayudantia2026', 2, 2);

-- Períodos anteriores (inactivos: solo consulta)
INSERT INTO periodo_academico (nombre, fecha_inicio, fecha_fin, activo)
VALUES
    ('PAO ' || CASE WHEN extract(MONTH FROM (SELECT inicio FROM base) - 550) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM (SELECT inicio FROM base) - 550),
     (SELECT inicio FROM base) - 550, (SELECT inicio FROM base) - 370, FALSE),
    ('PAO ' || CASE WHEN extract(MONTH FROM (SELECT inicio FROM base) - 365) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM (SELECT inicio FROM base) - 365),
     (SELECT inicio FROM base) - 365, (SELECT inicio FROM base) - 185, FALSE),
    ('PAO ' || CASE WHEN extract(MONTH FROM (SELECT inicio FROM base) - 180) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM (SELECT inicio FROM base) - 180),
     (SELECT inicio FROM base) - 180, (SELECT inicio FROM base) - 5, FALSE);

-- ISW-501: postulantes por período = 3, 4, 5
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 89, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000007', 83, 'En espera', 'Queda en lista de espera.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 87, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000008', 81, 'En espera', 'Queda en lista de espera.', 3), ('1200000010', 75, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 85, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000008', 79, 'En espera', 'Queda en lista de espera.', 3), ('1200000010', 73, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4), ('1200000011', 67, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 5)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- ISW-301: postulantes por período = 2, 3, 3
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000007', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000008', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000010', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000011', 87, 'En espera', 'Queda en lista de espera.', 2), ('1200000013', 81, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000011', 85, 'En espera', 'Queda en lista de espera.', 2), ('1200000013', 79, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- ISW-401: postulantes por período = 5, 4, 2
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 89, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000007', 83, 'En espera', 'Queda en lista de espera.', 3), ('1200000008', 77, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4), ('1200000010', 71, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 5)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 87, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000011', 81, 'En espera', 'Queda en lista de espera.', 3), ('1200000013', 75, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000008', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000010', 85, 'Seleccionado', 'Cumple todos los requisitos.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- ISW-302: postulantes por período = 2, 2, 2
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000011', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000013', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000013', 85, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- CYA-201: postulantes por período = 1, 2, 3
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000014', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000014', 85, 'En espera', 'Queda en lista de espera.', 2), ('1200000015', 79, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- TEL-201: postulantes por período = 2, 2, 1
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', (SELECT inicio FROM base) - 540, (SELECT inicio FROM base) - 525
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 550 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000016', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000017', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 550);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', (SELECT inicio FROM base) - 355, (SELECT inicio FROM base) - 340
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 365 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000016', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000017', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 365);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', (SELECT inicio FROM base) - 170, (SELECT inicio FROM base) - 155
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = (SELECT inicio FROM base) - 180 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000017', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = (SELECT inicio FROM base) - 180);

-- =====================================================================
-- 6. PERMISOS DEL USUARIO DE LA APLICACIÓN (incluye las funciones nuevas)
-- =====================================================================
GRANT USAGE ON SCHEMA public TO app_ayudantias;

-- Sin acceso directo a las tablas
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM app_ayudantias;

-- Solo puede ejecutar las rutinas del sistema
REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA public FROM PUBLIC;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO app_ayudantias;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA public TO app_ayudantias;

-- Las rutinas se ejecutan con los permisos de su dueño (SECURITY DEFINER)
-- para que el usuario de la aplicación no necesite permisos sobre tablas.
DO $$
DECLARE
    r RECORD;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS firma, p.prokind
          FROM pg_proc p
          JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public' AND (p.proname LIKE 'fn\_%' OR p.proname LIKE 'sp\_%')
    LOOP
        EXECUTE format('ALTER %s %s SECURITY DEFINER SET search_path = public',
                       CASE WHEN r.prokind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.firma);
    END LOOP;
END;
$$;

COMMIT;
