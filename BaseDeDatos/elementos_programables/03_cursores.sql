-- 03_cursores.sql — Sistema de Gestión de Ayudantías de Cátedra
-- 10 procesos con cursores explícitos. Cada uno devuelve su resumen en p_resultado.
-- Ejecutar después de 02_disparadores.sql.

-- ---------------------------------------------------------------------
-- C01. Resumen de convocatorias de un período
-- Justificación: cada convocatoria del período necesita su propio conteo
-- de postulantes y seleccionados, y el resumen se arma numerado, una
-- línea por convocatoria.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_resumen_convocatorias_periodo(p_id_periodo INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_periodo INT) FOR
        SELECT c.id_convocatoria, a.nombre AS materia, c.cupos
          FROM convocatoria c
          JOIN asignatura a ON a.id_asignatura = c.id_asignatura
         WHERE c.id_periodo = c_periodo
         ORDER BY a.nombre;
    r              RECORD;
    v_postulantes  INT;
    v_seleccionados INT;
    v_numero       INT := 0;
BEGIN
    p_resultado := '';

    OPEN cur (p_id_periodo);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        SELECT COUNT(*), COUNT(*) FILTER (WHERE estado = 'Seleccionado')
          INTO v_postulantes, v_seleccionados
          FROM postulacion
         WHERE id_convocatoria = r.id_convocatoria;

        v_numero := v_numero + 1;
        p_resultado := p_resultado || format('%s. %s: postulaciones %s, seleccionados %s de %s cupos',
                                             v_numero, r.materia, v_postulantes, v_seleccionados, r.cupos) || E'\n';
    END LOOP;
    CLOSE cur;

    IF v_numero = 0 THEN
        p_resultado := 'El período no tiene convocatorias registradas.';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C02. Ranking de postulantes evaluados de una convocatoria
-- Justificación: el puesto de cada postulante depende del orden de
-- lectura por puntaje; el cursor numera cada fila a medida que la
-- recorre.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_ranking_postulantes(p_id_convocatoria INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_convocatoria INT) FOR
        SELECT u.apellidos, u.nombres, p.puntaje, p.estado
          FROM postulacion p
          JOIN usuario u ON u.id_usuario = p.id_estudiante
         WHERE p.id_convocatoria = c_convocatoria
           AND p.puntaje IS NOT NULL
         ORDER BY p.puntaje DESC, u.apellidos;
    r       RECORD;
    v_pos   INT := 0;
BEGIN
    p_resultado := '';

    OPEN cur (p_id_convocatoria);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        v_pos := v_pos + 1;
        p_resultado := p_resultado || format('%s. %s %s - puntaje %s (%s) - %s',
                                             v_pos, r.apellidos, r.nombres, r.puntaje,
                                             fn_clasificar_puntaje(r.puntaje), r.estado) || E'\n';
    END LOOP;
    CLOSE cur;

    IF v_pos = 0 THEN
        p_resultado := 'La convocatoria no tiene postulantes evaluados.';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C03. Expiración de horas pendientes de validación
-- Justificación: cada registro vencido se rechaza en su propia fila
-- (WHERE CURRENT OF) con el motivo, y así el disparador de validación
-- actúa sobre cada uno.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_expirar_horas_pendientes(p_dias INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_limite DATE) FOR
        SELECT r.id_registro, r.fecha
          FROM registro_horas r
         WHERE r.estado = 'Pendiente de validación'
           AND r.fecha < c_limite
         ORDER BY r.fecha
           FOR UPDATE;
    r          RECORD;
    v_total    INT := 0;
BEGIN
    IF p_dias IS NULL OR p_dias < 1 THEN
        RAISE EXCEPTION 'El plazo debe ser de al menos 1 día.';
    END IF;

    OPEN cur (current_date - p_dias);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        UPDATE registro_horas
           SET estado = 'Rechazado',
               observacion = 'Plazo de validación vencido (' || p_dias || ' días).'
         WHERE CURRENT OF cur;

        v_total := v_total + 1;
    END LOOP;
    CLOSE cur;

    p_resultado := 'Registros rechazados por plazo vencido: ' || v_total;
END;
$$;

-- ---------------------------------------------------------------------
-- C04. Promoción de la lista de espera
-- Justificación: los postulantes en espera se promueven en orden de
-- puntaje y el recorrido se detiene justo al agotar los cupos libres,
-- control que un UPDATE masivo no permite.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_promover_lista_espera(p_id_convocatoria INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_convocatoria INT) FOR
        SELECT p.id_postulacion, u.apellidos, u.nombres, p.puntaje
          FROM postulacion p
          JOIN usuario u ON u.id_usuario = p.id_estudiante
         WHERE p.id_convocatoria = c_convocatoria
           AND p.estado = 'En espera'
         ORDER BY p.puntaje DESC, u.apellidos
           FOR UPDATE OF p;
    r            RECORD;
    v_libres     INT;
    v_promovidos INT := 0;
    v_lineas     TEXT := '';
BEGIN
    v_libres := fn_cupos_disponibles(p_id_convocatoria);

    IF v_libres = 0 THEN
        p_resultado := 'No hay cupos disponibles; la lista de espera no se modificó.';
        RETURN;
    END IF;

    OPEN cur (p_id_convocatoria);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND OR v_promovidos >= v_libres;

        UPDATE postulacion
           SET estado = 'Seleccionado'
         WHERE CURRENT OF cur;

        v_promovidos := v_promovidos + 1;
        v_lineas := v_lineas || format('Promovido: %s %s (puntaje %s)', r.apellidos, r.nombres, r.puntaje) || E'\n';
    END LOOP;
    CLOSE cur;

    IF v_promovidos = 0 THEN
        p_resultado := 'No había postulantes en espera.';
    ELSE
        p_resultado := v_lineas || 'Total promovidos: ' || v_promovidos;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C05. Aviso de cierre próximo
-- Justificación: para cada convocatoria próxima a cerrar se calculan sus
-- días restantes y se registra un aviso propio en la bitácora.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_aviso_cierre_convocatorias(p_dias INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_hasta DATE) FOR
        SELECT c.id_convocatoria, a.nombre AS materia, c.fecha_hasta
          FROM convocatoria c
          JOIN asignatura a ON a.id_asignatura = c.id_asignatura
         WHERE c.fecha_hasta BETWEEN current_date AND c_hasta
         ORDER BY c.fecha_hasta;
    r        RECORD;
    v_avisos INT := 0;
    v_dias   INT;
BEGIN
    OPEN cur (current_date + p_dias);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        v_dias := fn_dias_para_cierre(r.id_convocatoria);

        INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
        VALUES ('convocatoria', 'AVISO', r.id_convocatoria,
                format('%s cierra el %s (faltan %s día(s))', r.materia, r.fecha_hasta, v_dias));

        v_avisos := v_avisos + 1;
    END LOOP;
    CLOSE cur;

    p_resultado := 'Avisos registrados: ' || v_avisos;
END;
$$;

-- ---------------------------------------------------------------------
-- C06. Situación de horas de cada ayudante de un período
-- Justificación: cada ayudante tiene su propia meta de horas, así que
-- para cada fila se consultan sus horas validadas y pendientes.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_situacion_horas_periodo(p_id_periodo INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_periodo INT) FOR
        SELECT a.id_asignacion, u.apellidos, u.nombres, asig.nombre AS materia
          FROM asignacion a
          JOIN postulacion p   ON p.id_postulacion  = a.id_postulacion
          JOIN convocatoria c  ON c.id_convocatoria = p.id_convocatoria
          JOIN asignatura asig ON asig.id_asignatura = c.id_asignatura
          JOIN usuario u       ON u.id_usuario      = p.id_estudiante
         WHERE c.id_periodo = c_periodo
         ORDER BY asig.nombre, u.apellidos;
    r        RECORD;
    v_numero INT := 0;
BEGIN
    p_resultado := '';

    OPEN cur (p_id_periodo);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        v_numero := v_numero + 1;
        p_resultado := p_resultado || format('%s. %s - %s: validadas %s h, pendientes %s h',
                                             v_numero, r.apellidos || ' ' || r.nombres, r.materia,
                                             fn_horas_validadas(r.id_asignacion),
                                             fn_horas_pendientes(r.id_asignacion)) || E'\n';
    END LOOP;
    CLOSE cur;

    IF v_numero = 0 THEN
        p_resultado := 'El período no tiene ayudantes asignados.';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C07. Promedio de puntajes por asignatura de una carrera
-- Justificación: el promedio se calcula por separado para cada
-- asignatura y se presenta como una línea del reporte.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_promedio_por_asignatura(p_id_carrera INT, INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_carrera INT) FOR
        SELECT id_asignatura, codigo, nombre
          FROM asignatura
         WHERE id_carrera = c_carrera
         ORDER BY codigo;
    r            RECORD;
    v_promedio   NUMERIC(5,2);
    v_evaluadas  INT;
    v_numero     INT := 0;
BEGIN
    p_resultado := '';

    OPEN cur (p_id_carrera);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        SELECT ROUND(AVG(p.puntaje), 2), COUNT(p.puntaje)
          INTO v_promedio, v_evaluadas
          FROM postulacion p
          JOIN convocatoria c ON c.id_convocatoria = p.id_convocatoria
         WHERE c.id_asignatura = r.id_asignatura;

        v_numero := v_numero + 1;
        IF v_evaluadas = 0 THEN
            p_resultado := p_resultado || format('%s %s: sin evaluaciones', r.codigo, r.nombre) || E'\n';
        ELSE
            p_resultado := p_resultado || format('%s %s: promedio %s (%s evaluaciones)',
                                                 r.codigo, r.nombre, v_promedio, v_evaluadas) || E'\n';
        END IF;
    END LOOP;
    CLOSE cur;

    IF v_numero = 0 THEN
        p_resultado := 'La carrera no tiene asignaturas registradas.';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C08. Revisión de demanda en períodos activos
-- Justificación: cada convocatoria se clasifica según sus postulaciones
-- pendientes y sus cupos, condición que se evalúa registro por registro.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_revisar_demanda_activa(INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR FOR
        SELECT c.id_convocatoria, a.nombre AS materia, c.cupos
          FROM convocatoria c
          JOIN asignatura a          ON a.id_asignatura = c.id_asignatura
          JOIN periodo_academico per ON per.id_periodo  = c.id_periodo
         WHERE per.activo = TRUE
         ORDER BY a.nombre;
    r          RECORD;
    v_pendientes INT;
    v_estado   TEXT;
    v_numero   INT := 0;
BEGIN
    p_resultado := '';

    OPEN cur;
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        SELECT COUNT(*) INTO v_pendientes
          FROM postulacion
         WHERE id_convocatoria = r.id_convocatoria
           AND estado = 'Pendiente';

        IF v_pendientes > 2 * r.cupos THEN
            v_estado := 'Alta demanda';
        ELSIF v_pendientes = 0 THEN
            v_estado := 'Sin pendientes';
        ELSE
            v_estado := 'Demanda normal';
        END IF;

        v_numero := v_numero + 1;
        p_resultado := p_resultado || format('%s. %s: pendientes %s, cupos %s - %s',
                                             v_numero, r.materia, v_pendientes, r.cupos, v_estado) || E'\n';
    END LOOP;
    CLOSE cur;

    IF v_numero = 0 THEN
        p_resultado := 'No hay convocatorias en períodos activos.';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C09. Control de integridad de cuentas
-- Justificación: cada cuenta se revisa con reglas distintas según su rol
-- y su carrera, y cada incidencia se anota con el usuario afectado.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_control_integridad_cuentas(INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR FOR
        SELECT u.id_usuario, u.apellidos, u.nombres, u.id_rol, u.id_carrera, c.activo AS carrera_activa
          FROM usuario u
          LEFT JOIN carrera c ON c.id_carrera = u.id_carrera
         ORDER BY u.id_usuario;
    r            RECORD;
    v_incidencias INT := 0;
    v_texto      TEXT := '';
BEGIN
    OPEN cur;
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        IF r.id_rol IN (2, 4) AND r.id_carrera IS NULL THEN
            v_incidencias := v_incidencias + 1;
            v_texto := v_texto || format('Usuario %s: sin carrera asignada' || E'\n', r.id_usuario);
        ELSIF r.id_carrera IS NOT NULL AND r.carrera_activa = FALSE THEN
            v_incidencias := v_incidencias + 1;
            v_texto := v_texto || format('Usuario %s: carrera desactivada' || E'\n', r.id_usuario);
        END IF;
    END LOOP;
    CLOSE cur;

    IF v_incidencias = 0 THEN
        p_resultado := 'Sin incidencias: todas las cuentas cumplen las reglas de carrera.';
    ELSE
        p_resultado := v_texto || 'Incidencias encontradas: ' || v_incidencias;
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- C10. Reasignación masiva de ayudantías entre docentes
-- Justificación: el cambio de docente se aplica fila por fila (FOR
-- UPDATE y WHERE CURRENT OF), bloqueando cada asignación y contando las
-- que se reasignan.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE cu_reasignar_ayudantias(p_id_docente_origen INT,
                                                    p_id_docente_destino INT,
                                                    INOUT p_resultado TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    cur CURSOR (c_origen INT) FOR
        SELECT id_asignacion
          FROM asignacion
         WHERE id_docente = c_origen
           FOR UPDATE;
    r        RECORD;
    v_total  INT := 0;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario
                    WHERE id_usuario = p_id_docente_destino AND id_rol = 3 AND activo = TRUE) THEN
        RAISE EXCEPTION 'El docente de destino no existe, está inactivo o no tiene el rol Docente.';
    END IF;

    IF p_id_docente_origen = p_id_docente_destino THEN
        RAISE EXCEPTION 'El docente de origen y destino deben ser distintos.';
    END IF;

    OPEN cur (p_id_docente_origen);
    LOOP
        FETCH cur INTO r;
        EXIT WHEN NOT FOUND;

        UPDATE asignacion
           SET id_docente = p_id_docente_destino
         WHERE CURRENT OF cur;

        v_total := v_total + 1;
    END LOOP;
    CLOSE cur;

    p_resultado := 'Ayudantías reasignadas: ' || v_total;
END;
$$;
