-- 02_disparadores.sql — Sistema de Gestión de Ayudantías de Cátedra
-- 10 disparadores con sus funciones asociadas y la tabla bitacora.
-- Ejecutar después de 01_funciones.sql.
CREATE TABLE IF NOT EXISTS bitacora (
    id_bitacora  INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tabla        VARCHAR(40)  NOT NULL,
    operacion    VARCHAR(10)  NOT NULL,
    id_registro  INTEGER      NULL,
    detalle      TEXT         NOT NULL,
    usuario_bd   TEXT         NOT NULL DEFAULT current_user,
    fecha        TIMESTAMP    NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS ix_bitacora_tabla_fecha ON bitacora (tabla, fecha);

COMMENT ON TABLE bitacora IS 'Registro automático de cambios en tablas clave (generado por disparadores).';

-- ---------------------------------------------------------------------
-- D01. Bitácora de cambios en usuarios
-- Tabla: usuario; Evento: INSERT, UPDATE, DELETE; Momento: AFTER
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_bitacora_usuario()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_cambios TEXT := '';
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
        VALUES ('usuario', 'INSERT', NEW.id_usuario,
                'Usuario creado: ' || NEW.apellidos || ' ' || NEW.nombres || ' (rol ' || NEW.id_rol || ')');
        RETURN NEW;

    ELSIF TG_OP = 'DELETE' THEN
        INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
        VALUES ('usuario', 'DELETE', OLD.id_usuario,
                'Usuario eliminado: ' || OLD.apellidos || ' ' || OLD.nombres);
        RETURN OLD;

    ELSE
        IF NEW.nombres IS DISTINCT FROM OLD.nombres OR NEW.apellidos IS DISTINCT FROM OLD.apellidos THEN
            v_cambios := v_cambios || 'nombre; ';
        END IF;
        IF NEW.cedula IS DISTINCT FROM OLD.cedula THEN
            v_cambios := v_cambios || 'cédula; ';
        END IF;
        IF NEW.correo IS DISTINCT FROM OLD.correo THEN
            v_cambios := v_cambios || 'correo; ';
        END IF;
        IF NEW.id_rol IS DISTINCT FROM OLD.id_rol THEN
            v_cambios := v_cambios || 'rol; ';
        END IF;
        IF NEW.id_carrera IS DISTINCT FROM OLD.id_carrera THEN
            v_cambios := v_cambios || 'carrera; ';
        END IF;
        IF NEW.activo IS DISTINCT FROM OLD.activo THEN
            v_cambios := v_cambios || 'estado de la cuenta; ';
        END IF;
        IF NEW.contrasena_hash IS DISTINCT FROM OLD.contrasena_hash THEN
            v_cambios := v_cambios || 'contraseña; ';
        END IF;

        IF v_cambios = '' THEN
            v_cambios := 'sin cambios en campos registrados';
        END IF;

        INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
        VALUES ('usuario', 'UPDATE', NEW.id_usuario, 'Campos modificados: ' || v_cambios);
        RETURN NEW;
    END IF;
END;
$$;

DROP TRIGGER IF EXISTS tg_bitacora_usuario ON usuario;
CREATE TRIGGER tg_bitacora_usuario
    AFTER INSERT OR UPDATE OR DELETE ON usuario
    FOR EACH ROW
    EXECUTE FUNCTION ft_bitacora_usuario();

-- ---------------------------------------------------------------------
-- D02. Decisión final de una postulación
-- Tabla: postulacion; Evento: UPDATE; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_postulacion_decision_final()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.estado IN ('Seleccionado', 'No seleccionado') THEN
        IF NEW.estado IS DISTINCT FROM OLD.estado THEN
            RAISE EXCEPTION 'La postulación ya tiene una decisión final (%). No puede cambiar a "%".',
                OLD.estado, NEW.estado;
        END IF;
        IF NEW.puntaje IS DISTINCT FROM OLD.puntaje THEN
            RAISE EXCEPTION 'No se puede modificar el puntaje de una postulación con decisión final.';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_postulacion_decision_final ON postulacion;
CREATE TRIGGER tg_postulacion_decision_final
    BEFORE UPDATE ON postulacion
    FOR EACH ROW
    EXECUTE FUNCTION ft_postulacion_decision_final();

-- ---------------------------------------------------------------------
-- D03. Bitácora de evaluaciones
-- Tabla: postulacion; Evento: UPDATE de estado o puntaje; Momento: AFTER
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_bitacora_evaluacion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
    VALUES ('postulacion', 'UPDATE', NEW.id_postulacion,
            'Estado: ' || OLD.estado || ' -> ' || NEW.estado
            || '; puntaje: ' || COALESCE(OLD.puntaje::TEXT, '-')
            || ' -> ' || COALESCE(NEW.puntaje::TEXT, '-'));
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_bitacora_evaluacion ON postulacion;
CREATE TRIGGER tg_bitacora_evaluacion
    AFTER UPDATE OF estado, puntaje ON postulacion
    FOR EACH ROW
    WHEN (OLD.estado IS DISTINCT FROM NEW.estado OR OLD.puntaje IS DISTINCT FROM NEW.puntaje)
    EXECUTE FUNCTION ft_bitacora_evaluacion();

-- ---------------------------------------------------------------------
-- D04. Control de cupos al asignar ayudantes
-- Tabla: asignacion; Evento: INSERT; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_asignacion_control_cupos()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_convocatoria INT;
    v_cupos        INT;
    v_asignados    INT;
BEGIN
    SELECT p.id_convocatoria INTO v_convocatoria
      FROM postulacion p
     WHERE p.id_postulacion = NEW.id_postulacion;

    SELECT c.cupos INTO v_cupos
      FROM convocatoria c
     WHERE c.id_convocatoria = v_convocatoria;

    SELECT COUNT(*) INTO v_asignados
      FROM asignacion a
      JOIN postulacion p ON p.id_postulacion = a.id_postulacion
     WHERE p.id_convocatoria = v_convocatoria;

    IF v_asignados >= v_cupos THEN
        RAISE EXCEPTION 'Se alcanzó el límite de % cupos de esta convocatoria.', v_cupos;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_asignacion_control_cupos ON asignacion;
CREATE TRIGGER tg_asignacion_control_cupos
    BEFORE INSERT ON asignacion
    FOR EACH ROW
    EXECUTE FUNCTION ft_asignacion_control_cupos();

-- ---------------------------------------------------------------------
-- D05. Solo se asignan postulaciones seleccionadas
-- Tabla: asignacion; Evento: INSERT; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_asignacion_solo_seleccionados()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_estado VARCHAR(20);
BEGIN
    SELECT p.estado INTO v_estado
      FROM postulacion p
     WHERE p.id_postulacion = NEW.id_postulacion;

    IF v_estado IS DISTINCT FROM 'Seleccionado' THEN
        RAISE EXCEPTION 'Solo se puede asignar una postulación seleccionada (estado actual: %).', v_estado;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_asignacion_solo_seleccionados ON asignacion;
CREATE TRIGGER tg_asignacion_solo_seleccionados
    BEFORE INSERT ON asignacion
    FOR EACH ROW
    EXECUTE FUNCTION ft_asignacion_solo_seleccionados();

-- ---------------------------------------------------------------------
-- D06. Límite de horas por ayudantía
-- Tabla: registro_horas; Evento: INSERT; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_registro_horas_limite()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_requeridas INT;
    v_acumuladas NUMERIC(6,2);
BEGIN
    IF NEW.fecha > current_date THEN
        RAISE EXCEPTION 'No se pueden registrar horas con fecha futura (%).', NEW.fecha;
    END IF;

    SELECT c.horas_requeridas INTO v_requeridas
      FROM asignacion a
      JOIN postulacion p  ON p.id_postulacion  = a.id_postulacion
      JOIN convocatoria c ON c.id_convocatoria = p.id_convocatoria
     WHERE a.id_asignacion = NEW.id_asignacion;

    SELECT COALESCE(SUM(r.horas), 0) INTO v_acumuladas
      FROM registro_horas r
     WHERE r.id_asignacion = NEW.id_asignacion
       AND r.estado <> 'Rechazado';

    IF v_acumuladas + NEW.horas > v_requeridas THEN
        RAISE EXCEPTION 'Supera las horas requeridas (%). Acumuladas: %; intenta registrar: %.',
            v_requeridas, v_acumuladas, NEW.horas;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_registro_horas_limite ON registro_horas;
CREATE TRIGGER tg_registro_horas_limite
    BEFORE INSERT ON registro_horas
    FOR EACH ROW
    EXECUTE FUNCTION ft_registro_horas_limite();

-- ---------------------------------------------------------------------
-- D07. Fecha de validación automática
-- Tabla: registro_horas; Evento: UPDATE de estado u observación; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_registro_horas_validacion()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.estado = 'Validado' AND NEW.estado IS DISTINCT FROM 'Validado' THEN
        RAISE EXCEPTION 'Las horas ya validadas no pueden cambiar de estado.';
    END IF;

    IF NEW.estado = 'Rechazado' AND NULLIF(btrim(COALESCE(NEW.observacion, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Debe indicar el motivo del rechazo de las horas.';
    END IF;

    IF OLD.estado = 'Pendiente de validación' AND NEW.estado IN ('Validado', 'Rechazado') THEN
        NEW.fecha_validacion := now();
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_registro_horas_validacion ON registro_horas;
CREATE TRIGGER tg_registro_horas_validacion
    BEFORE UPDATE OF estado, observacion ON registro_horas
    FOR EACH ROW
    EXECUTE FUNCTION ft_registro_horas_validacion();

-- ---------------------------------------------------------------------
-- D08. Protección de horas validadas
-- Tabla: registro_horas; Evento: DELETE; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_registro_horas_proteger()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.estado = 'Validado' THEN
        RAISE EXCEPTION 'No se puede eliminar un registro de horas validado (id %).', OLD.id_registro;
    END IF;
    RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS tg_registro_horas_proteger ON registro_horas;
CREATE TRIGGER tg_registro_horas_proteger
    BEFORE DELETE ON registro_horas
    FOR EACH ROW
    EXECUTE FUNCTION ft_registro_horas_proteger();

-- ---------------------------------------------------------------------
-- D09. Períodos sin traslape
-- Tabla: periodo_academico; Evento: INSERT y UPDATE; Momento: BEFORE
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_periodo_sin_traslape()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_otro VARCHAR(60);
BEGIN
    SELECT o.nombre INTO v_otro
      FROM periodo_academico o
     WHERE o.id_periodo <> COALESCE(NEW.id_periodo, -1)
       AND NEW.fecha_inicio <= o.fecha_fin
       AND NEW.fecha_fin    >= o.fecha_inicio
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'Las fechas del período se cruzan con "%".', v_otro;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_periodo_sin_traslape ON periodo_academico;
CREATE TRIGGER tg_periodo_sin_traslape
    BEFORE INSERT OR UPDATE ON periodo_academico
    FOR EACH ROW
    EXECUTE FUNCTION ft_periodo_sin_traslape();

-- ---------------------------------------------------------------------
-- D10. Desactivación en cascada de asignaturas
-- Tabla: carrera; Evento: UPDATE de activo; Momento: AFTER
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION ft_carrera_desactivar_asignaturas()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_filas INT;
BEGIN
    UPDATE asignatura
       SET activo = FALSE
     WHERE id_carrera = NEW.id_carrera
       AND activo = TRUE;

    GET DIAGNOSTICS v_filas = ROW_COUNT;

    IF v_filas > 0 THEN
        INSERT INTO bitacora (tabla, operacion, id_registro, detalle)
        VALUES ('carrera', 'UPDATE', NEW.id_carrera,
                'Carrera desactivada; asignaturas desactivadas automáticamente: ' || v_filas);
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS tg_carrera_desactivar_asignaturas ON carrera;
CREATE TRIGGER tg_carrera_desactivar_asignaturas
    AFTER UPDATE OF activo ON carrera
    FOR EACH ROW
    WHEN (OLD.activo IS DISTINCT FROM NEW.activo AND NEW.activo = FALSE)
    EXECUTE FUNCTION ft_carrera_desactivar_asignaturas();
