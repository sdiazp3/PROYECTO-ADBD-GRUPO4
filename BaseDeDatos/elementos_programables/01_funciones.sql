-- 01_funciones.sql — Sistema de Gestión de Ayudantías de Cátedra
-- 10 funciones definidas por el usuario (SQL y PL/pgSQL).
-- Ejecutar después de la base del proyecto.

-- ---------------------------------------------------------------------
-- F01. Cupos disponibles de una convocatoria
-- Resta a los cupos publicados los estudiantes ya seleccionados.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_cupos_disponibles(p_id_convocatoria INT)
RETURNS INT
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_cupos     INT;
    v_ocupados  INT;
BEGIN
    SELECT cupos INTO v_cupos
      FROM convocatoria
     WHERE id_convocatoria = p_id_convocatoria;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    SELECT COUNT(*) INTO v_ocupados
      FROM postulacion
     WHERE id_convocatoria = p_id_convocatoria
       AND estado = 'Seleccionado';

    RETURN GREATEST(v_cupos - v_ocupados, 0);
END;
$$;

-- ---------------------------------------------------------------------
-- F02. Días que faltan para el cierre de la convocatoria
-- Resultado negativo: la convocatoria ya cerró.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_dias_para_cierre(p_id_convocatoria INT)
RETURNS INT
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_cierre DATE;
BEGIN
    SELECT fecha_hasta INTO v_cierre
      FROM convocatoria
     WHERE id_convocatoria = p_id_convocatoria;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La convocatoria % no existe.', p_id_convocatoria;
    END IF;

    RETURN v_cierre - current_date;
END;
$$;

-- ---------------------------------------------------------------------
-- F03. Estado de una convocatoria según la fecha actual
-- Devuelve 'Próxima', 'Abierta' o 'Cerrada'.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_estado_convocatoria(p_id_convocatoria INT)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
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

    IF current_date < v_desde THEN
        RETURN 'Próxima';
    ELSIF current_date > v_hasta THEN
        RETURN 'Cerrada';
    ELSE
        RETURN 'Abierta';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- F04. Porcentaje de postulantes seleccionados
-- Seleccionados x 100 / total de postulantes.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_porcentaje_seleccion(p_id_convocatoria INT)
RETURNS NUMERIC(5,2)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_total       INT;
    v_seleccion   INT;
BEGIN
    SELECT COUNT(*),
           COUNT(*) FILTER (WHERE estado = 'Seleccionado')
      INTO v_total, v_seleccion
      FROM postulacion
     WHERE id_convocatoria = p_id_convocatoria;

    IF v_total = 0 THEN
        RETURN 0;
    END IF;

    RETURN ROUND(v_seleccion * 100.0 / v_total, 2);
END;
$$;

-- ---------------------------------------------------------------------
-- F05. Promedio de puntajes de una convocatoria
-- Solo considera postulaciones evaluadas (puntaje no nulo).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_promedio_puntaje_convocatoria(p_id_convocatoria INT)
RETURNS NUMERIC(5,2)
LANGUAGE sql
STABLE
AS $$
    SELECT ROUND(AVG(p.puntaje), 2)
      FROM postulacion p
     WHERE p.id_convocatoria = p_id_convocatoria
       AND p.puntaje IS NOT NULL;
$$;

-- ---------------------------------------------------------------------
-- F06. Nombre completo de un usuario en formato "Apellidos Nombres"
-- Formato usado en las carátulas y los reportes del sistema.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_nombre_completo(p_id_usuario INT)
RETURNS TEXT
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_texto TEXT;
BEGIN
    SELECT u.apellidos || ' ' || u.nombres INTO v_texto
      FROM usuario u
     WHERE u.id_usuario = p_id_usuario;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'El usuario % no existe.', p_id_usuario;
    END IF;

    RETURN v_texto;
END;
$$;

-- ---------------------------------------------------------------------
-- F07. Clasificación cualitativa de un puntaje (escala 0 a 100)
-- >= 90 Sobresaliente; >= 80 Muy bueno; >= 70 Bueno; >= 60 Suficiente <
-- 60 Insuficiente; NULL Sin evaluar
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_clasificar_puntaje(p_puntaje NUMERIC)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF p_puntaje IS NULL THEN
        RETURN 'Sin evaluar';
    ELSIF p_puntaje >= 90 THEN
        RETURN 'Sobresaliente';
    ELSIF p_puntaje >= 80 THEN
        RETURN 'Muy bueno';
    ELSIF p_puntaje >= 70 THEN
        RETURN 'Bueno';
    ELSIF p_puntaje >= 60 THEN
        RETURN 'Suficiente';
    ELSE
        RETURN 'Insuficiente';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- F08. Horas validadas de un ayudante (asignación)
-- Suma únicamente los registros con estado 'Validado'.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_horas_validadas(p_id_asignacion INT)
RETURNS NUMERIC(6,2)
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(SUM(r.horas), 0)::NUMERIC(6,2)
      FROM registro_horas r
     WHERE r.id_asignacion = p_id_asignacion
       AND r.estado = 'Validado';
$$;

-- ---------------------------------------------------------------------
-- F09. Horas que aún faltan para cumplir la convocatoria
-- Horas requeridas de la convocatoria menos las horas validadas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_horas_pendientes(p_id_asignacion INT)
RETURNS NUMERIC(6,2)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
    v_requeridas INT;
BEGIN
    SELECT c.horas_requeridas INTO v_requeridas
      FROM asignacion a
      JOIN postulacion p  ON p.id_postulacion   = a.id_postulacion
      JOIN convocatoria c ON c.id_convocatoria  = p.id_convocatoria
     WHERE a.id_asignacion = p_id_asignacion;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'La asignación % no existe.', p_id_asignacion;
    END IF;

    RETURN GREATEST(v_requeridas - fn_horas_validadas(p_id_asignacion), 0);
END;
$$;

-- ---------------------------------------------------------------------
-- F10. Carga horaria comprometida en un período académico
-- Suma, por convocatoria, cupos x horas requeridas.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_horas_comprometidas_periodo(p_id_periodo INT)
RETURNS NUMERIC(10,2)
LANGUAGE sql
STABLE
AS $$
    SELECT COALESCE(SUM(c.cupos * c.horas_requeridas), 0)::NUMERIC(10,2)
      FROM convocatoria c
     WHERE c.id_periodo = p_id_periodo;
$$;
