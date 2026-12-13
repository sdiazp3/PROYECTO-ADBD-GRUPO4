-- =====================================================================
--  SISTEMA DE GESTIÓN DE AYUDANTÍAS DE CÁTEDRA
--  ACTUALIZACIÓN 2: predicciones según el período elegido
--
--  Úselo SOLO si ya ejecutó actualizacion_periodos_predicciones.sql
--  antes de esta corrección. (Si crea la base desde cero con
--  ayudantias_catedra.sql, ya lo incluye y no necesita este archivo).
--
--  Qué cambia:
--    Antes, la predicción era la misma en todos los períodos (siempre
--    usaba todo el historial). Ahora, para el período elegido arriba en el
--    programa, la predicción se calcula SOLO con los períodos anteriores a
--    él, y si ese período ya terminó muestra lo que realmente pasó
--    (columna "Real") para comparar.
--      fn_historial_asignatura   → nuevo parámetro p_id_periodo
--      fn_prediccion_postulantes → nuevo parámetro p_id_periodo y columna "Real"
--
--  CÓMO EJECUTARLO: pgAdmin → base ayudantias_catedra → Tools → Query Tool
--  → abrir este archivo → F5. No borra ni cambia datos.
-- =====================================================================

BEGIN;

DROP FUNCTION IF EXISTS fn_historial_asignatura(INT);
DROP FUNCTION IF EXISTS fn_prediccion_postulantes(INT);
DROP FUNCTION IF EXISTS fn_historial_asignatura(INT, INT);
DROP FUNCTION IF EXISTS fn_prediccion_postulantes(INT, INT);

-- =====================================================================
-- 11. PREDICCIONES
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


-- Permisos del usuario de la aplicación (incluye las funciones nuevas)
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
