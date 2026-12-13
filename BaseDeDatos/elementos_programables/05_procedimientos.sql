-- 05_procedimientos.sql — Sistema de Gestión de Ayudantías de Cátedra
-- 10 procedimientos almacenados (se prueban con CALL).
-- Ejecutar después de 04_vistas.sql.

-- ---------------------------------------------------------------------
-- S01. Registrar la asignación de un ayudante a un docente
-- Valida que el docente esté activo, tenga el rol Docente y pertenezca a
-- la misma carrera que la convocatoria.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_asignacion(p_id_postulacion INT, p_id_docente INT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_carrera_convocatoria INT;
BEGIN
    SELECT a.id_carrera INTO v_carrera_convocatoria
      FROM postulacion p
      JOIN convocatoria c ON c.id_convocatoria = p.id_convocatoria
      JOIN asignatura a   ON a.id_asignatura   = c.id_asignatura
     WHERE p.id_postulacion = p_id_postulacion;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La postulación % no existe.', p_id_postulacion;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM usuario
                    WHERE id_usuario = p_id_docente
                      AND id_rol = 3
                      AND activo = TRUE
                      AND id_carrera = v_carrera_convocatoria) THEN
        RAISE EXCEPTION 'El docente debe estar activo, tener el rol Docente y pertenecer a la misma carrera.';
    END IF;

    INSERT INTO asignacion (id_postulacion, id_docente)
    VALUES (p_id_postulacion, p_id_docente);
END;
$$;

-- ---------------------------------------------------------------------
-- S02. Registrar horas trabajadas por un ayudante
-- Valida la descripción y el rango de horas (0 < horas <= 8).
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_registrar_horas(p_id_asignacion INT, p_fecha DATE,
                                               p_descripcion TEXT, p_horas NUMERIC)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM asignacion WHERE id_asignacion = p_id_asignacion) THEN
        RAISE EXCEPTION 'La asignación % no existe.', p_id_asignacion;
    END IF;
    IF NULLIF(btrim(coalesce(p_descripcion, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Describa la actividad realizada.';
    END IF;
    IF p_horas IS NULL OR p_horas <= 0 OR p_horas > 8 THEN
        RAISE EXCEPTION 'Las horas diarias deben ser mayores a 0 y no superar 8.';
    END IF;

    INSERT INTO registro_horas (id_asignacion, fecha, descripcion, horas)
    VALUES (p_id_asignacion, p_fecha, btrim(p_descripcion), p_horas);
END;
$$;

-- ---------------------------------------------------------------------
-- S03. Validar o rechazar un registro de horas
-- Solo acepta registros pendientes.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_validar_registro_horas(p_id_registro INT, p_estado TEXT, p_observacion TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_actual VARCHAR(25);
BEGIN
    IF p_estado NOT IN ('Validado', 'Rechazado') THEN
        RAISE EXCEPTION 'El nuevo estado debe ser Validado o Rechazado.';
    END IF;

    SELECT estado INTO v_actual
      FROM registro_horas
     WHERE id_registro = p_id_registro;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El registro de horas % no existe.', p_id_registro;
    END IF;
    IF v_actual <> 'Pendiente de validación' THEN
        RAISE EXCEPTION 'Solo se pueden validar registros pendientes (estado actual: %).', v_actual;
    END IF;

    UPDATE registro_horas
       SET estado = p_estado,
           observacion = NULLIF(btrim(coalesce(p_observacion, '')), '')
     WHERE id_registro = p_id_registro;
END;
$$;

-- ---------------------------------------------------------------------
-- S04. Cambiar el período académico activo
-- Solo un período puede estar activo a la vez.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_cambiar_periodo_activo(p_id_periodo INT)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM periodo_academico WHERE id_periodo = p_id_periodo) THEN
        RAISE EXCEPTION 'El período % no existe.', p_id_periodo;
    END IF;

    UPDATE periodo_academico
       SET activo = (id_periodo = p_id_periodo);
END;
$$;

-- ---------------------------------------------------------------------
-- S05. Ajustar los cupos de una convocatoria
-- No se puede dejar menos cupos que los estudiantes ya seleccionados.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_ajustar_cupos(p_id_convocatoria INT, p_nuevos_cupos INT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_seleccionados INT;
BEGIN
    IF p_nuevos_cupos IS NULL OR p_nuevos_cupos NOT BETWEEN 1 AND 50 THEN
        RAISE EXCEPTION 'Los cupos deben estar entre 1 y 50.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM convocatoria WHERE id_convocatoria = p_id_convocatoria) THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    SELECT COUNT(*) INTO v_seleccionados
      FROM postulacion
     WHERE id_convocatoria = p_id_convocatoria
       AND estado = 'Seleccionado';

    IF p_nuevos_cupos < v_seleccionados THEN
        RAISE EXCEPTION 'No puede bajar a % cupos: ya hay % estudiantes seleccionados.',
            p_nuevos_cupos, v_seleccionados;
    END IF;

    UPDATE convocatoria
       SET cupos = p_nuevos_cupos
     WHERE id_convocatoria = p_id_convocatoria;
END;
$$;

-- ---------------------------------------------------------------------
-- S06. Depurar la bitácora antigua
-- Elimina los registros más antiguos que p_dias días.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_depurar_bitacora(p_dias INT, INOUT p_eliminados INT)
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_dias IS NULL OR p_dias < 30 THEN
        RAISE EXCEPTION 'Debe conservar al menos 30 días de bitácora.';
    END IF;

    DELETE FROM bitacora
     WHERE fecha < now() - make_interval(days => p_dias);

    GET DIAGNOSTICS p_eliminados = ROW_COUNT;
END;
$$;

-- ---------------------------------------------------------------------
-- S07. Copiar una convocatoria a otro período
-- Reutiliza los datos de la convocatoria original (asignatura,
-- coordinador, cupos, horas y requisitos) y las fechas nuevas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_copiar_convocatoria(p_id_convocatoria INT, p_id_periodo_destino INT,
                                                   p_desde DATE, p_hasta DATE,
                                                   INOUT p_id_nueva INT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_asignatura  INT;
    v_coordinador INT;
    v_cupos       INT;
    v_horas       INT;
    v_requisitos  TEXT;
BEGIN
    SELECT id_asignatura, id_coordinador, cupos, horas_requeridas, requisitos
      INTO v_asignatura, v_coordinador, v_cupos, v_horas, v_requisitos
      FROM convocatoria
     WHERE id_convocatoria = p_id_convocatoria;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    CALL sp_validar_convocatoria(NULL, v_asignatura, p_id_periodo_destino, v_coordinador,
                                 v_cupos, v_horas, v_requisitos, p_desde, p_hasta);

    INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos,
                              horas_requeridas, requisitos, fecha_desde, fecha_hasta)
    VALUES (v_asignatura, p_id_periodo_destino, v_coordinador, v_cupos,
            v_horas, v_requisitos, p_desde, p_hasta)
    RETURNING id_convocatoria INTO p_id_nueva;
END;
$$;

-- ---------------------------------------------------------------------
-- S08. Cerrar anticipadamente una convocatoria abierta
-- Solo se puede cerrar si la fecha actual está dentro de su plazo.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_cerrar_convocatoria_anticipada(p_id_convocatoria INT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_desde DATE;
    v_hasta DATE;
BEGIN
    SELECT fecha_desde, fecha_hasta INTO v_desde, v_hasta
      FROM convocatoria
     WHERE id_convocatoria = p_id_convocatoria;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    IF current_date NOT BETWEEN v_desde AND v_hasta THEN
        RAISE EXCEPTION 'Solo se puede cerrar una convocatoria que está abierta (plazo % al %).', v_desde, v_hasta;
    END IF;

    UPDATE convocatoria
       SET fecha_hasta = current_date
     WHERE id_convocatoria = p_id_convocatoria;

    INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
    VALUES ('convocatoria', 'UPDATE', p_id_convocatoria,
            'Cierre anticipado. Plazo original hasta ' || v_hasta);
END;
$$;

-- ---------------------------------------------------------------------
-- S09. Asignar un coordinador a una carrera
-- Verifica que el usuario tenga el rol Coordinador y que la carrera esté
-- activa.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_asignar_coordinador_carrera(p_id_usuario INT, p_id_carrera INT)
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM usuario WHERE id_usuario = p_id_usuario AND id_rol = 2) THEN
        RAISE EXCEPTION 'El usuario % no existe o no tiene el rol Coordinador.', p_id_usuario;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM carrera WHERE id_carrera = p_id_carrera AND activo = TRUE) THEN
        RAISE EXCEPTION 'La carrera % no existe o está desactivada.', p_id_carrera;
    END IF;

    UPDATE usuario
       SET id_carrera = p_id_carrera
     WHERE id_usuario = p_id_usuario;
END;
$$;

-- ---------------------------------------------------------------------
-- S10. Actualizar las horas requeridas de una convocatoria
-- El nuevo valor no puede ser menor que las horas ya validadas de algún
-- ayudante de esa convocatoria.
-- ---------------------------------------------------------------------
CREATE OR REPLACE PROCEDURE sp_actualizar_horas_requeridas(p_id_convocatoria INT, p_horas INT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_maximo_validadas NUMERIC(6,2);
BEGIN
    IF p_horas IS NULL OR p_horas NOT BETWEEN 1 AND 400 THEN
        RAISE EXCEPTION 'Las horas requeridas deben estar entre 1 y 400.';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM convocatoria WHERE id_convocatoria = p_id_convocatoria) THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    SELECT COALESCE(MAX(fn_horas_validadas(a.id_asignacion)), 0) INTO v_maximo_validadas
      FROM asignacion a
      JOIN postulacion p ON p.id_postulacion = a.id_postulacion
     WHERE p.id_convocatoria = p_id_convocatoria;

    IF p_horas < v_maximo_validadas THEN
        RAISE EXCEPTION 'El nuevo valor (%) es menor que horas ya validadas (%).', p_horas, v_maximo_validadas;
    END IF;

    UPDATE convocatoria
       SET horas_requeridas = p_horas
     WHERE id_convocatoria = p_id_convocatoria;
END;
$$;
