-- Versión para Supabase: pgcrypto vive en el esquema "extensions",
-- por eso se agrega ese esquema a la ruta de búsqueda.
SET search_path TO public, extensions;

-- =====================================================================
--  SISTEMA DE GESTIÓN DE AYUDANTÍAS DE CÁTEDRA
--  Script completo de la base de datos (PostgreSQL 14 o superior)
--
--  CÓMO EJECUTARLO (pgAdmin):
--    1. Clic derecho en "Databases" → Create → Database...
--       Nombre: ayudantias_catedra  → Save
--    2. Seleccione la base ayudantias_catedra → Tools → Query Tool
--    3. Abra este archivo y presione F5 (Execute script)
--
--  CÓMO EJECUTARLO (consola):
--    psql -U postgres -c "CREATE DATABASE ayudantias_catedra"
--    psql -U postgres -d ayudantias_catedra -f ayudantias_catedra.sql
--
--  CONTENIDO:
--    PARTE 1. Tablas, restricciones, índices y descripciones
--    PARTE 2. Procedimientos almacenados (insertar, editar, eliminar)
--             y funciones (consultas) que usa el programa
--    PARTE 3. Datos iniciales y de ejemplo
--             (contraseña de todos los usuarios de ejemplo: Ayudantia2026)
--    PARTE 4. Usuario "app_ayudantias" con el que se conecta el programa
--             → CAMBIE su contraseña en la PARTE 4 antes de ejecutar
-- =====================================================================


-- #####################################################################
--  PARTE 1. TABLAS
-- #####################################################################

BEGIN;

-- Cifrado de contraseñas (crypt + gen_salt). Viene incluida en PostgreSQL.
CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- ---------------------------------------------------------------------
-- Catálogos
-- ---------------------------------------------------------------------
CREATE TABLE rol (
    id_rol  INTEGER     PRIMARY KEY,
    nombre  VARCHAR(30) NOT NULL UNIQUE
);

CREATE TABLE facultad (
    id_facultad  INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre       VARCHAR(150) NOT NULL UNIQUE,
    activo       BOOLEAN      NOT NULL DEFAULT TRUE,
    CONSTRAINT ck_facultad_nombre CHECK (btrim(nombre) <> '')
);

CREATE TABLE carrera (
    id_carrera   INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_facultad  INTEGER      NOT NULL REFERENCES facultad (id_facultad),
    nombre       VARCHAR(150) NOT NULL,
    activo       BOOLEAN      NOT NULL DEFAULT TRUE,
    CONSTRAINT ck_carrera_nombre CHECK (btrim(nombre) <> ''),
    CONSTRAINT uq_carrera UNIQUE (id_facultad, nombre)
);

CREATE TABLE periodo_academico (
    id_periodo    INTEGER     GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre        VARCHAR(60) NOT NULL UNIQUE,
    fecha_inicio  DATE        NOT NULL,
    fecha_fin     DATE        NOT NULL,
    activo        BOOLEAN     NOT NULL DEFAULT TRUE,
    CONSTRAINT ck_periodo_fechas CHECK (fecha_fin > fecha_inicio)
);

CREATE TABLE asignatura (
    id_asignatura  INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_carrera     INTEGER      NOT NULL REFERENCES carrera (id_carrera),
    codigo         VARCHAR(20)  NOT NULL,
    nombre         VARCHAR(150) NOT NULL,
    nivel          INTEGER      NOT NULL,
    activo         BOOLEAN      NOT NULL DEFAULT TRUE,
    CONSTRAINT ck_asignatura_nivel CHECK (nivel BETWEEN 1 AND 12),
    CONSTRAINT uq_asignatura UNIQUE (id_carrera, codigo)
);

-- ---------------------------------------------------------------------
-- Usuarios (RF-01, RF-02). La contraseña se guarda cifrada con bcrypt.
-- ---------------------------------------------------------------------
CREATE TABLE usuario (
    id_usuario       INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    cedula           VARCHAR(10)  NOT NULL UNIQUE,
    nombres          VARCHAR(80)  NOT NULL,
    apellidos        VARCHAR(80)  NOT NULL,
    correo           VARCHAR(120) NOT NULL,
    contrasena_hash  TEXT         NOT NULL,
    id_rol           INTEGER      NOT NULL REFERENCES rol (id_rol),
    id_carrera       INTEGER      NULL REFERENCES carrera (id_carrera),
    activo           BOOLEAN      NOT NULL DEFAULT TRUE,
    fecha_registro   TIMESTAMP    NOT NULL DEFAULT now(),
    CONSTRAINT ck_usuario_cedula  CHECK (cedula ~ '^[0-9]{10}$'),
    CONSTRAINT ck_usuario_correo  CHECK (correo ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    CONSTRAINT ck_usuario_hash    CHECK (contrasena_hash LIKE '$2%'),
    -- Coordinadores (2) y estudiantes (4) siempre pertenecen a una carrera
    CONSTRAINT ck_usuario_carrera CHECK (id_rol NOT IN (2, 4) OR id_carrera IS NOT NULL)
);

CREATE UNIQUE INDEX ux_usuario_correo ON usuario (lower(correo));

-- ---------------------------------------------------------------------
-- Convocatorias y postulaciones (RF-04, RF-05, RF-06)
-- ---------------------------------------------------------------------
CREATE TABLE convocatoria (
    id_convocatoria  INTEGER   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_asignatura    INTEGER   NOT NULL REFERENCES asignatura (id_asignatura),
    id_periodo       INTEGER   NOT NULL REFERENCES periodo_academico (id_periodo),
    id_coordinador   INTEGER   NOT NULL REFERENCES usuario (id_usuario),
    cupos            INTEGER   NOT NULL,
    horas_requeridas INTEGER   NOT NULL,
    requisitos       TEXT      NOT NULL,
    fecha_desde      DATE      NOT NULL,
    fecha_hasta      DATE      NOT NULL,
    fecha_creacion   TIMESTAMP NOT NULL DEFAULT now(),
    CONSTRAINT ck_convocatoria_cupos  CHECK (cupos BETWEEN 1 AND 50),
    CONSTRAINT ck_convocatoria_horas  CHECK (horas_requeridas BETWEEN 1 AND 400),
    CONSTRAINT ck_convocatoria_fechas CHECK (fecha_hasta >= fecha_desde),
    CONSTRAINT uq_convocatoria UNIQUE (id_asignatura, id_periodo)
);

CREATE TABLE postulacion (
    id_postulacion    INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_convocatoria   INTEGER      NOT NULL REFERENCES convocatoria (id_convocatoria),
    id_estudiante     INTEGER      NOT NULL REFERENCES usuario (id_usuario),
    fecha_postulacion TIMESTAMP    NOT NULL DEFAULT now(),
    estado            VARCHAR(20)  NOT NULL DEFAULT 'Pendiente',
    puntaje           NUMERIC(5,2) NULL,
    observacion       VARCHAR(300) NULL,
    documento_nombre  VARCHAR(200) NOT NULL,
    documento         BYTEA        NOT NULL,
    CONSTRAINT ck_postulacion_estado
        CHECK (estado IN ('Pendiente', 'Seleccionado', 'No seleccionado', 'En espera')),
    CONSTRAINT ck_postulacion_puntaje CHECK (puntaje BETWEEN 0 AND 100),
    CONSTRAINT ck_postulacion_evaluada CHECK (estado = 'Pendiente' OR puntaje IS NOT NULL),
    CONSTRAINT ck_postulacion_documento CHECK (octet_length(documento) BETWEEN 1 AND 5242880),
    CONSTRAINT uq_postulacion UNIQUE (id_convocatoria, id_estudiante)
);

-- ---------------------------------------------------------------------
-- Siguiente versión (RF-07 a RF-10): asignación y control de horas.
-- Las tablas quedan creadas para continuar el desarrollo.
-- ---------------------------------------------------------------------
CREATE TABLE asignacion (
    id_asignacion    INTEGER   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_postulacion   INTEGER   NOT NULL UNIQUE REFERENCES postulacion (id_postulacion),
    id_docente       INTEGER   NOT NULL REFERENCES usuario (id_usuario),
    fecha_asignacion TIMESTAMP NOT NULL DEFAULT now()
);

CREATE TABLE registro_horas (
    id_registro      INTEGER      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    id_asignacion    INTEGER      NOT NULL REFERENCES asignacion (id_asignacion),
    fecha            DATE         NOT NULL,
    descripcion      VARCHAR(500) NOT NULL,
    horas            NUMERIC(4,2) NOT NULL,
    estado           VARCHAR(25)  NOT NULL DEFAULT 'Pendiente de validación',
    observacion      VARCHAR(300) NULL,
    fecha_validacion TIMESTAMP    NULL,
    CONSTRAINT ck_registro_horas  CHECK (horas > 0 AND horas <= 8),
    CONSTRAINT ck_registro_estado CHECK (estado IN ('Pendiente de validación', 'Validado', 'Rechazado'))
);

-- ---------------------------------------------------------------------
-- Índices para las consultas más frecuentes
-- ---------------------------------------------------------------------
CREATE INDEX ix_carrera_facultad       ON carrera (id_facultad);
CREATE INDEX ix_asignatura_carrera     ON asignatura (id_carrera);
CREATE INDEX ix_usuario_carrera        ON usuario (id_carrera);
CREATE INDEX ix_convocatoria_periodo   ON convocatoria (id_periodo);
CREATE INDEX ix_postulacion_estudiante ON postulacion (id_estudiante);
CREATE INDEX ix_asignacion_docente     ON asignacion (id_docente);
CREATE INDEX ix_registro_asignacion    ON registro_horas (id_asignacion);

-- ---------------------------------------------------------------------
-- Diccionario de datos (se ve en pgAdmin → Properties → Comment)
-- ---------------------------------------------------------------------
COMMENT ON TABLE rol IS 'Roles: Administrador, Coordinador, Docente y Estudiante.';
COMMENT ON TABLE facultad IS 'Facultades de la institución.';
COMMENT ON TABLE carrera IS 'Carreras de cada facultad.';
COMMENT ON TABLE periodo_academico IS 'Períodos académicos en los que se convocan ayudantías.';
COMMENT ON TABLE asignatura IS 'Asignaturas de cada carrera.';
COMMENT ON TABLE usuario IS 'Usuarios del sistema con su rol.';
COMMENT ON TABLE convocatoria IS 'Convocatorias de ayudantía publicadas por el coordinador.';
COMMENT ON TABLE postulacion IS 'Postulaciones de estudiantes y su evaluación.';
COMMENT ON TABLE asignacion IS 'Ayudantes asignados a un docente (siguiente versión).';
COMMENT ON TABLE registro_horas IS 'Horas registradas por el ayudante (siguiente versión).';

COMMENT ON COLUMN usuario.cedula IS 'Cédula ecuatoriana de 10 dígitos, única.';
COMMENT ON COLUMN usuario.correo IS 'Correo institucional, único sin distinguir mayúsculas.';
COMMENT ON COLUMN usuario.contrasena_hash IS 'Contraseña cifrada con bcrypt (pgcrypto). Nunca en texto plano.';
COMMENT ON COLUMN usuario.id_carrera IS 'Obligatoria para coordinadores y estudiantes.';
COMMENT ON COLUMN usuario.activo IS 'Un usuario desactivado no puede iniciar sesión.';
COMMENT ON COLUMN convocatoria.cupos IS 'Número máximo de ayudantes (1 a 50).';
COMMENT ON COLUMN convocatoria.horas_requeridas IS 'Horas que debe cumplir cada ayudante.';
COMMENT ON COLUMN convocatoria.fecha_desde IS 'Primer día para postularse.';
COMMENT ON COLUMN convocatoria.fecha_hasta IS 'Último día para postularse.';
COMMENT ON COLUMN postulacion.estado IS 'Pendiente, Seleccionado, No seleccionado o En espera.';
COMMENT ON COLUMN postulacion.puntaje IS 'Puntaje de 0 a 100; obligatorio al evaluar.';
COMMENT ON COLUMN postulacion.documento IS 'Documento PDF adjunto (máximo 5 MB).';

COMMIT;


-- #####################################################################
--  PARTE 2. PROCEDIMIENTOS ALMACENADOS Y FUNCIONES
--  · Funciones fn_...       → consultas      SELECT * FROM fn_...(...)
--  · Procedimientos sp_...  → guardar        CALL sp_...(...)
--  Las reglas del proceso se validan aquí. Si un dato no es válido se
--  lanza RAISE EXCEPTION con un mensaje que el programa muestra tal cual.
-- #####################################################################

BEGIN;

-- =====================================================================
-- 1. INICIO DE SESIÓN (RF-02)
-- =====================================================================
CREATE FUNCTION fn_iniciar_sesion(p_correo TEXT, p_contrasena TEXT)
RETURNS TABLE (id_usuario INT, nombres TEXT, apellidos TEXT, id_rol INT, rol TEXT, id_carrera INT, carrera TEXT)
LANGUAGE plpgsql AS $$
DECLARE
    v usuario%ROWTYPE;
BEGIN
    SELECT * INTO v FROM usuario u WHERE lower(u.correo) = lower(btrim(p_correo));

    -- crypt() compara la contraseña escrita con la cifrada
    IF NOT FOUND OR v.contrasena_hash <> crypt(p_contrasena, v.contrasena_hash) THEN
        RAISE EXCEPTION 'Correo o contraseña incorrectos.';
    END IF;

    IF NOT v.activo THEN
        RAISE EXCEPTION 'Su cuenta está desactivada. Comuníquese con el administrador.';
    END IF;

    RETURN QUERY
    SELECT v.id_usuario, v.nombres::TEXT, v.apellidos::TEXT, v.id_rol, r.nombre::TEXT, v.id_carrera, c.nombre::TEXT
      FROM rol r
      LEFT JOIN carrera c ON c.id_carrera = v.id_carrera
     WHERE r.id_rol = v.id_rol;
END;
$$;

-- =====================================================================
-- 2. FACULTADES (RF-03)
-- =====================================================================
CREATE FUNCTION fn_listar_facultades()
RETURNS TABLE (id_facultad INT, "Facultad" TEXT, "Activa" BOOLEAN)
LANGUAGE sql AS $$
    SELECT f.id_facultad, f.nombre::TEXT, f.activo FROM facultad f ORDER BY f.nombre;
$$;

CREATE PROCEDURE sp_insertar_facultad(p_nombre TEXT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'El nombre de la facultad es obligatorio.';
    END IF;
    IF EXISTS (SELECT 1 FROM facultad WHERE lower(nombre) = lower(btrim(p_nombre))) THEN
        RAISE EXCEPTION 'Ya existe una facultad con ese nombre.';
    END IF;

    INSERT INTO facultad (nombre, activo) VALUES (btrim(p_nombre), p_activo);
END;
$$;

CREATE PROCEDURE sp_actualizar_facultad(p_id INT, p_nombre TEXT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'El nombre de la facultad es obligatorio.';
    END IF;
    IF EXISTS (SELECT 1 FROM facultad WHERE lower(nombre) = lower(btrim(p_nombre)) AND id_facultad <> p_id) THEN
        RAISE EXCEPTION 'Ya existe una facultad con ese nombre.';
    END IF;

    UPDATE facultad SET nombre = btrim(p_nombre), activo = p_activo WHERE id_facultad = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_facultad(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM carrera WHERE id_facultad = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: la facultad tiene carreras registradas. Desactívela en su lugar.';
    END IF;

    DELETE FROM facultad WHERE id_facultad = p_id;
END;
$$;

-- =====================================================================
-- 3. CARRERAS (RF-03)
-- =====================================================================
CREATE FUNCTION fn_listar_carreras(p_id_facultad INT DEFAULT NULL)
RETURNS TABLE (id_carrera INT, id_facultad INT, "Carrera" TEXT, "Facultad" TEXT, "Activa" BOOLEAN)
LANGUAGE sql AS $$
    SELECT c.id_carrera, c.id_facultad, c.nombre::TEXT, f.nombre::TEXT, c.activo
      FROM carrera c
      JOIN facultad f ON f.id_facultad = c.id_facultad
     WHERE p_id_facultad IS NULL OR c.id_facultad = p_id_facultad
     ORDER BY f.nombre, c.nombre;
$$;

CREATE PROCEDURE sp_insertar_carrera(p_id_facultad INT, p_nombre TEXT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_id_facultad IS NULL THEN
        RAISE EXCEPTION 'Seleccione la facultad.';
    END IF;
    IF btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'El nombre de la carrera es obligatorio.';
    END IF;
    IF EXISTS (SELECT 1 FROM carrera WHERE id_facultad = p_id_facultad AND lower(nombre) = lower(btrim(p_nombre))) THEN
        RAISE EXCEPTION 'Ya existe una carrera con ese nombre en la facultad.';
    END IF;

    INSERT INTO carrera (id_facultad, nombre, activo) VALUES (p_id_facultad, btrim(p_nombre), p_activo);
END;
$$;

CREATE PROCEDURE sp_actualizar_carrera(p_id INT, p_id_facultad INT, p_nombre TEXT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_id_facultad IS NULL OR btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'Complete la facultad y el nombre de la carrera.';
    END IF;
    IF EXISTS (SELECT 1 FROM carrera WHERE id_facultad = p_id_facultad AND lower(nombre) = lower(btrim(p_nombre))
                                       AND id_carrera <> p_id) THEN
        RAISE EXCEPTION 'Ya existe una carrera con ese nombre en la facultad.';
    END IF;

    UPDATE carrera SET id_facultad = p_id_facultad, nombre = btrim(p_nombre), activo = p_activo WHERE id_carrera = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_carrera(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM asignatura WHERE id_carrera = p_id) OR EXISTS (SELECT 1 FROM usuario WHERE id_carrera = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: la carrera tiene asignaturas o usuarios. Desactívela en su lugar.';
    END IF;

    DELETE FROM carrera WHERE id_carrera = p_id;
END;
$$;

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

CREATE PROCEDURE sp_insertar_periodo(p_nombre TEXT, p_inicio DATE, p_fin DATE, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'El nombre del período es obligatorio.';
    END IF;
    IF p_fin <= p_inicio THEN
        RAISE EXCEPTION 'La fecha de fin debe ser posterior a la fecha de inicio.';
    END IF;
    IF EXISTS (SELECT 1 FROM periodo_academico WHERE lower(nombre) = lower(btrim(p_nombre))) THEN
        RAISE EXCEPTION 'Ya existe un período con ese nombre.';
    END IF;

    INSERT INTO periodo_academico (nombre, fecha_inicio, fecha_fin, activo) VALUES (btrim(p_nombre), p_inicio, p_fin, p_activo);
END;
$$;

CREATE PROCEDURE sp_actualizar_periodo(p_id INT, p_nombre TEXT, p_inicio DATE, p_fin DATE, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'El nombre del período es obligatorio.';
    END IF;
    IF p_fin <= p_inicio THEN
        RAISE EXCEPTION 'La fecha de fin debe ser posterior a la fecha de inicio.';
    END IF;
    IF EXISTS (SELECT 1 FROM periodo_academico WHERE lower(nombre) = lower(btrim(p_nombre)) AND id_periodo <> p_id) THEN
        RAISE EXCEPTION 'Ya existe un período con ese nombre.';
    END IF;

    UPDATE periodo_academico
       SET nombre = btrim(p_nombre), fecha_inicio = p_inicio, fecha_fin = p_fin, activo = p_activo
     WHERE id_periodo = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_periodo(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM convocatoria WHERE id_periodo = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: el período tiene convocatorias. Desactívelo en su lugar.';
    END IF;

    DELETE FROM periodo_academico WHERE id_periodo = p_id;
END;
$$;

-- =====================================================================
-- 5. ASIGNATURAS (RF-03)
-- =====================================================================
CREATE FUNCTION fn_listar_asignaturas(p_id_carrera INT DEFAULT NULL)
RETURNS TABLE (id_asignatura INT, id_carrera INT, "Código" TEXT, "Asignatura" TEXT, "Nivel" INT, "Carrera" TEXT, "Activa" BOOLEAN)
LANGUAGE sql AS $$
    SELECT a.id_asignatura, a.id_carrera, a.codigo::TEXT, a.nombre::TEXT, a.nivel, c.nombre::TEXT, a.activo
      FROM asignatura a
      JOIN carrera c ON c.id_carrera = a.id_carrera
     WHERE p_id_carrera IS NULL OR a.id_carrera = p_id_carrera
     ORDER BY c.nombre, a.nivel, a.nombre;
$$;

CREATE PROCEDURE sp_insertar_asignatura(p_id_carrera INT, p_codigo TEXT, p_nombre TEXT, p_nivel INT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_id_carrera IS NULL OR btrim(coalesce(p_codigo, '')) = '' OR btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'Complete la carrera, el código y el nombre de la asignatura.';
    END IF;
    IF EXISTS (SELECT 1 FROM asignatura WHERE id_carrera = p_id_carrera AND upper(codigo) = upper(btrim(p_codigo))) THEN
        RAISE EXCEPTION 'Ya existe una asignatura con ese código en la carrera.';
    END IF;

    INSERT INTO asignatura (id_carrera, codigo, nombre, nivel, activo)
    VALUES (p_id_carrera, upper(btrim(p_codigo)), btrim(p_nombre), p_nivel, p_activo);
END;
$$;

CREATE PROCEDURE sp_actualizar_asignatura(p_id INT, p_id_carrera INT, p_codigo TEXT, p_nombre TEXT, p_nivel INT, p_activo BOOLEAN)
LANGUAGE plpgsql AS $$
BEGIN
    IF p_id_carrera IS NULL OR btrim(coalesce(p_codigo, '')) = '' OR btrim(coalesce(p_nombre, '')) = '' THEN
        RAISE EXCEPTION 'Complete la carrera, el código y el nombre de la asignatura.';
    END IF;
    IF EXISTS (SELECT 1 FROM asignatura WHERE id_carrera = p_id_carrera AND upper(codigo) = upper(btrim(p_codigo))
                                          AND id_asignatura <> p_id) THEN
        RAISE EXCEPTION 'Ya existe una asignatura con ese código en la carrera.';
    END IF;

    UPDATE asignatura
       SET id_carrera = p_id_carrera, codigo = upper(btrim(p_codigo)), nombre = btrim(p_nombre),
           nivel = p_nivel, activo = p_activo
     WHERE id_asignatura = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_asignatura(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM convocatoria WHERE id_asignatura = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: la asignatura tiene convocatorias. Desactívela en su lugar.';
    END IF;

    DELETE FROM asignatura WHERE id_asignatura = p_id;
END;
$$;

-- =====================================================================
-- 6. USUARIOS (RF-01)
-- =====================================================================
CREATE FUNCTION fn_listar_roles()
RETURNS TABLE (id_rol INT, nombre TEXT)
LANGUAGE sql AS $$
    SELECT r.id_rol, r.nombre::TEXT FROM rol r ORDER BY r.id_rol;
$$;

CREATE FUNCTION fn_listar_usuarios()
RETURNS TABLE (id_usuario INT, id_rol INT, id_carrera INT, "Cédula" TEXT, "Apellidos" TEXT, "Nombres" TEXT,
               "Correo" TEXT, "Rol" TEXT, "Carrera" TEXT, "Activo" BOOLEAN)
LANGUAGE sql AS $$
    SELECT u.id_usuario, u.id_rol, u.id_carrera, u.cedula::TEXT, u.apellidos::TEXT, u.nombres::TEXT,
           u.correo::TEXT, r.nombre::TEXT, coalesce(c.nombre, '')::TEXT, u.activo
      FROM usuario u
      JOIN rol r ON r.id_rol = u.id_rol
      LEFT JOIN carrera c ON c.id_carrera = u.id_carrera
     ORDER BY u.apellidos, u.nombres;
$$;

-- Validaciones comunes de insertar y actualizar usuario
CREATE PROCEDURE sp_validar_usuario(p_id INT, p_cedula TEXT, p_nombres TEXT, p_apellidos TEXT, p_correo TEXT,
                                    p_id_rol INT, p_id_carrera INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF coalesce(p_cedula, '') !~ '^[0-9]{10}$' THEN
        RAISE EXCEPTION 'La cédula debe tener 10 dígitos.';
    END IF;
    IF btrim(coalesce(p_nombres, '')) = '' OR btrim(coalesce(p_apellidos, '')) = '' THEN
        RAISE EXCEPTION 'Los nombres y apellidos son obligatorios.';
    END IF;
    IF coalesce(p_correo, '') !~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
        RAISE EXCEPTION 'El correo no tiene un formato válido.';
    END IF;
    IF p_id_rol IN (2, 4) AND p_id_carrera IS NULL THEN
        RAISE EXCEPTION 'Los coordinadores y estudiantes deben tener una carrera.';
    END IF;
    IF EXISTS (SELECT 1 FROM usuario WHERE cedula = p_cedula AND id_usuario <> coalesce(p_id, 0)) THEN
        RAISE EXCEPTION 'La cédula ya está registrada en otro usuario.';
    END IF;
    IF EXISTS (SELECT 1 FROM usuario WHERE lower(correo) = lower(btrim(p_correo)) AND id_usuario <> coalesce(p_id, 0)) THEN
        RAISE EXCEPTION 'El correo ya está registrado en otro usuario.';
    END IF;
END;
$$;

CREATE PROCEDURE sp_insertar_usuario(p_cedula TEXT, p_nombres TEXT, p_apellidos TEXT, p_correo TEXT,
                                     p_contrasena TEXT, p_id_rol INT, p_id_carrera INT)
LANGUAGE plpgsql AS $$
BEGIN
    CALL sp_validar_usuario(NULL, p_cedula, p_nombres, p_apellidos, p_correo, p_id_rol, p_id_carrera);

    IF length(coalesce(p_contrasena, '')) < 8 THEN
        RAISE EXCEPTION 'La contraseña debe tener al menos 8 caracteres.';
    END IF;

    INSERT INTO usuario (cedula, nombres, apellidos, correo, contrasena_hash, id_rol, id_carrera)
    VALUES (p_cedula, btrim(p_nombres), btrim(p_apellidos), lower(btrim(p_correo)),
            crypt(p_contrasena, gen_salt('bf')), p_id_rol, CASE WHEN p_id_rol = 1 THEN NULL ELSE p_id_carrera END);
END;
$$;

CREATE PROCEDURE sp_actualizar_usuario(p_id INT, p_cedula TEXT, p_nombres TEXT, p_apellidos TEXT, p_correo TEXT,
                                       p_id_rol INT, p_id_carrera INT)
LANGUAGE plpgsql AS $$
BEGIN
    CALL sp_validar_usuario(p_id, p_cedula, p_nombres, p_apellidos, p_correo, p_id_rol, p_id_carrera);

    UPDATE usuario
       SET cedula = p_cedula, nombres = btrim(p_nombres), apellidos = btrim(p_apellidos),
           correo = lower(btrim(p_correo)), id_rol = p_id_rol,
           id_carrera = CASE WHEN p_id_rol = 1 THEN NULL ELSE p_id_carrera END
     WHERE id_usuario = p_id;
END;
$$;

CREATE PROCEDURE sp_cambiar_estado_usuario(p_id INT, p_activo BOOLEAN)
LANGUAGE sql AS $$
    UPDATE usuario SET activo = p_activo WHERE id_usuario = p_id;
$$;

-- Cada usuario cambia su propia contraseña: debe escribir la actual
CREATE PROCEDURE sp_cambiar_contrasena(p_id INT, p_actual TEXT, p_nueva TEXT)
LANGUAGE plpgsql AS $$
DECLARE
    v_hash TEXT;
BEGIN
    SELECT contrasena_hash INTO v_hash FROM usuario WHERE id_usuario = p_id;

    IF v_hash IS NULL OR v_hash <> crypt(p_actual, v_hash) THEN
        RAISE EXCEPTION 'La contraseña actual no es correcta.';
    END IF;
    IF length(coalesce(p_nueva, '')) < 8 THEN
        RAISE EXCEPTION 'La nueva contraseña debe tener al menos 8 caracteres.';
    END IF;
    IF p_nueva = p_actual THEN
        RAISE EXCEPTION 'La nueva contraseña debe ser diferente de la actual.';
    END IF;

    UPDATE usuario SET contrasena_hash = crypt(p_nueva, gen_salt('bf')) WHERE id_usuario = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_usuario(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM convocatoria WHERE id_coordinador = p_id)
       OR EXISTS (SELECT 1 FROM postulacion WHERE id_estudiante = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: el usuario tiene convocatorias o postulaciones. Desactívelo en su lugar.';
    END IF;

    DELETE FROM usuario WHERE id_usuario = p_id;
END;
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

-- Validaciones comunes de insertar y actualizar convocatoria
CREATE PROCEDURE sp_validar_convocatoria(p_id INT, p_id_asignatura INT, p_id_periodo INT, p_id_coordinador INT,
                                         p_cupos INT, p_horas INT, p_requisitos TEXT, p_desde DATE, p_hasta DATE)
LANGUAGE plpgsql AS $$
DECLARE
    v_inicio DATE;
    v_fin    DATE;
    v_activo BOOLEAN;
BEGIN
    IF p_id_asignatura IS NULL OR p_id_periodo IS NULL THEN
        RAISE EXCEPTION 'Seleccione la asignatura y el período.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM asignatura a JOIN usuario u ON u.id_carrera = a.id_carrera
                    WHERE a.id_asignatura = p_id_asignatura AND u.id_usuario = p_id_coordinador) THEN
        RAISE EXCEPTION 'Solo puede crear convocatorias para asignaturas de su carrera.';
    END IF;
    IF p_cupos NOT BETWEEN 1 AND 50 THEN
        RAISE EXCEPTION 'Los cupos deben estar entre 1 y 50.';
    END IF;
    IF p_horas NOT BETWEEN 1 AND 400 THEN
        RAISE EXCEPTION 'Las horas requeridas deben estar entre 1 y 400.';
    END IF;
    IF btrim(coalesce(p_requisitos, '')) = '' THEN
        RAISE EXCEPTION 'Escriba los requisitos de la convocatoria.';
    END IF;
    IF p_hasta < p_desde THEN
        RAISE EXCEPTION 'La fecha "hasta" no puede ser anterior a la fecha "desde".';
    END IF;

    SELECT fecha_inicio, fecha_fin, activo INTO v_inicio, v_fin, v_activo
      FROM periodo_academico WHERE id_periodo = p_id_periodo;

    IF NOT v_activo THEN
        RAISE EXCEPTION 'El período seleccionado está inactivo.';
    END IF;
    IF p_desde < v_inicio OR p_hasta > v_fin THEN
        RAISE EXCEPTION 'Las fechas de postulación deben estar dentro del período (% al %).', v_inicio, v_fin;
    END IF;
    IF EXISTS (SELECT 1 FROM convocatoria WHERE id_asignatura = p_id_asignatura AND id_periodo = p_id_periodo
                                            AND id_convocatoria <> coalesce(p_id, 0)) THEN
        RAISE EXCEPTION 'Ya existe una convocatoria para esa asignatura en el período.';
    END IF;
END;
$$;

CREATE PROCEDURE sp_insertar_convocatoria(p_id_asignatura INT, p_id_periodo INT, p_id_coordinador INT, p_cupos INT,
                                          p_horas INT, p_requisitos TEXT, p_desde DATE, p_hasta DATE)
LANGUAGE plpgsql AS $$
BEGIN
    CALL sp_validar_convocatoria(NULL, p_id_asignatura, p_id_periodo, p_id_coordinador, p_cupos, p_horas,
                                 p_requisitos, p_desde, p_hasta);

    INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos,
                              fecha_desde, fecha_hasta)
    VALUES (p_id_asignatura, p_id_periodo, p_id_coordinador, p_cupos, p_horas, btrim(p_requisitos), p_desde, p_hasta);
END;
$$;

CREATE PROCEDURE sp_actualizar_convocatoria(p_id INT, p_id_asignatura INT, p_id_periodo INT, p_id_coordinador INT,
                                            p_cupos INT, p_horas INT, p_requisitos TEXT, p_desde DATE, p_hasta DATE)
LANGUAGE plpgsql AS $$
BEGIN
    CALL sp_validar_convocatoria(p_id, p_id_asignatura, p_id_periodo, p_id_coordinador, p_cupos, p_horas,
                                 p_requisitos, p_desde, p_hasta);

    UPDATE convocatoria
       SET id_asignatura = p_id_asignatura, id_periodo = p_id_periodo, cupos = p_cupos, horas_requeridas = p_horas,
           requisitos = btrim(p_requisitos), fecha_desde = p_desde, fecha_hasta = p_hasta
     WHERE id_convocatoria = p_id;
END;
$$;

CREATE PROCEDURE sp_eliminar_convocatoria(p_id INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM postulacion WHERE id_convocatoria = p_id) THEN
        RAISE EXCEPTION 'No se puede eliminar: la convocatoria ya tiene postulaciones.';
    END IF;

    DELETE FROM convocatoria WHERE id_convocatoria = p_id;
END;
$$;

-- =====================================================================
-- 8. POSTULACIÓN DEL ESTUDIANTE (RF-05)
-- =====================================================================
CREATE FUNCTION fn_convocatorias_abiertas(p_id_estudiante INT)
RETURNS TABLE (id_convocatoria INT, "Asignatura" TEXT, "Período" TEXT, "Cupos" INT, "Hasta" DATE,
               "Requisitos" TEXT, "Postulado" TEXT)
LANGUAGE sql AS $$
    SELECT cv.id_convocatoria, (a.codigo || ' - ' || a.nombre)::TEXT, p.nombre::TEXT, cv.cupos, cv.fecha_hasta,
           cv.requisitos,
           CASE WHEN EXISTS (SELECT 1 FROM postulacion po
                              WHERE po.id_convocatoria = cv.id_convocatoria AND po.id_estudiante = p_id_estudiante)
                THEN 'Sí' ELSE 'No' END
      FROM convocatoria cv
      JOIN asignatura a        ON a.id_asignatura = cv.id_asignatura
      JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
      JOIN usuario u           ON u.id_usuario = p_id_estudiante AND u.id_carrera = a.id_carrera
     WHERE current_date BETWEEN cv.fecha_desde AND cv.fecha_hasta
     ORDER BY cv.fecha_hasta;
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

CREATE PROCEDURE sp_postular(p_id_convocatoria INT, p_id_estudiante INT, p_documento_nombre TEXT, p_documento BYTEA)
LANGUAGE plpgsql AS $$
DECLARE
    v_desde DATE;
    v_hasta DATE;
BEGIN
    IF p_id_convocatoria IS NULL THEN
        RAISE EXCEPTION 'Seleccione una convocatoria.';
    END IF;
    IF p_documento IS NULL OR lower(coalesce(p_documento_nombre, '')) NOT LIKE '%.pdf' THEN
        RAISE EXCEPTION 'Adjunte su documento en formato PDF.';
    END IF;
    IF octet_length(p_documento) > 5242880 THEN
        RAISE EXCEPTION 'El documento no puede superar 5 MB.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM usuario u
                     JOIN asignatura a ON a.id_carrera = u.id_carrera
                     JOIN convocatoria cv ON cv.id_asignatura = a.id_asignatura
                    WHERE u.id_usuario = p_id_estudiante AND u.id_rol = 4 AND u.activo
                      AND cv.id_convocatoria = p_id_convocatoria) THEN
        RAISE EXCEPTION 'Solo puede postular a convocatorias de su carrera.';
    END IF;

    SELECT fecha_desde, fecha_hasta INTO v_desde, v_hasta FROM convocatoria WHERE id_convocatoria = p_id_convocatoria;
    IF current_date NOT BETWEEN v_desde AND v_hasta THEN
        RAISE EXCEPTION 'La convocatoria está fuera del plazo de postulación (% al %).', v_desde, v_hasta;
    END IF;
    IF EXISTS (SELECT 1 FROM postulacion WHERE id_convocatoria = p_id_convocatoria AND id_estudiante = p_id_estudiante) THEN
        RAISE EXCEPTION 'Ya se postuló a esta convocatoria.';
    END IF;

    INSERT INTO postulacion (id_convocatoria, id_estudiante, documento_nombre, documento)
    VALUES (p_id_convocatoria, p_id_estudiante, p_documento_nombre, p_documento);
END;
$$;

CREATE PROCEDURE sp_retirar_postulacion(p_id_postulacion INT, p_id_estudiante INT)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM postulacion WHERE id_postulacion = p_id_postulacion
                      AND id_estudiante = p_id_estudiante AND estado = 'Pendiente') THEN
        RAISE EXCEPTION 'Solo puede retirar sus postulaciones que aún no han sido evaluadas.';
    END IF;

    DELETE FROM postulacion WHERE id_postulacion = p_id_postulacion;
END;
$$;

CREATE FUNCTION fn_documento_postulacion(p_id_postulacion INT)
RETURNS TABLE (nombre TEXT, contenido BYTEA)
LANGUAGE sql AS $$
    SELECT po.documento_nombre::TEXT, po.documento FROM postulacion po WHERE po.id_postulacion = p_id_postulacion;
$$;

-- =====================================================================
-- 9. EVALUACIÓN DE POSTULANTES (RF-06)
-- =====================================================================
CREATE FUNCTION fn_postulantes(p_id_convocatoria INT)
RETURNS TABLE (id_postulacion INT, "Cédula" TEXT, "Estudiante" TEXT, "Fecha" DATE, "Estado" TEXT,
               "Puntaje" NUMERIC, "Observación" TEXT, "Documento" TEXT)
LANGUAGE sql AS $$
    SELECT po.id_postulacion, u.cedula::TEXT, (u.apellidos || ' ' || u.nombres)::TEXT, po.fecha_postulacion::DATE,
           po.estado::TEXT, po.puntaje, coalesce(po.observacion, '')::TEXT, po.documento_nombre::TEXT
      FROM postulacion po
      JOIN usuario u ON u.id_usuario = po.id_estudiante
     WHERE po.id_convocatoria = p_id_convocatoria
     ORDER BY po.puntaje DESC NULLS LAST, u.apellidos;
$$;

CREATE PROCEDURE sp_evaluar_postulacion(p_id_postulacion INT, p_puntaje NUMERIC, p_estado TEXT, p_observacion TEXT)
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
-- 10. INICIO Y REPORTES (RF-11)
--     Cada rol ve solo lo suyo: el administrador todo, coordinador y
--     docente su carrera, el estudiante sus propias postulaciones.
-- =====================================================================
CREATE FUNCTION fn_puede_ver(p_id_usuario INT, p_id_carrera INT, p_id_estudiante INT)
RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT CASE u.id_rol
               WHEN 1 THEN TRUE
               WHEN 4 THEN p_id_estudiante = u.id_usuario
               ELSE u.id_carrera IS NULL OR u.id_carrera = p_id_carrera
           END
      FROM usuario u WHERE u.id_usuario = p_id_usuario;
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

CREATE FUNCTION fn_reporte_postulaciones(p_id_usuario INT, p_id_periodo INT, p_id_carrera INT,
                                         p_id_asignatura INT, p_cedula TEXT)
RETURNS TABLE ("Período" TEXT, "Carrera" TEXT, "Asignatura" TEXT, "Cédula" TEXT, "Estudiante" TEXT,
               "Fecha" DATE, "Estado" TEXT, "Puntaje" NUMERIC)
LANGUAGE sql AS $$
    SELECT p.nombre::TEXT, c.nombre::TEXT, (a.codigo || ' - ' || a.nombre)::TEXT, u.cedula::TEXT,
           (u.apellidos || ' ' || u.nombres)::TEXT, po.fecha_postulacion::DATE, po.estado::TEXT, po.puntaje
      FROM postulacion po
      JOIN usuario u           ON u.id_usuario = po.id_estudiante
      JOIN convocatoria cv     ON cv.id_convocatoria = po.id_convocatoria
      JOIN asignatura a        ON a.id_asignatura = cv.id_asignatura
      JOIN carrera c           ON c.id_carrera = a.id_carrera
      JOIN periodo_academico p ON p.id_periodo = cv.id_periodo
     WHERE fn_puede_ver(p_id_usuario, a.id_carrera, po.id_estudiante)
       AND (p_id_periodo IS NULL OR cv.id_periodo = p_id_periodo)
       AND (p_id_carrera IS NULL OR a.id_carrera = p_id_carrera)
       AND (p_id_asignatura IS NULL OR a.id_asignatura = p_id_asignatura)
       AND (coalesce(btrim(p_cedula), '') = '' OR u.cedula = btrim(p_cedula))
     ORDER BY p.nombre, c.nombre, a.nombre, u.apellidos;
$$;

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

COMMIT;


-- #####################################################################
--  PARTE 3. DATOS INICIALES Y DE EJEMPLO
--  Nombres ficticios. Contraseña de todos: Ayudantia2026
--  Las fechas se calculan desde hoy para que siempre haya convocatorias
--  abiertas al ejecutar el script.
-- #####################################################################

BEGIN;

INSERT INTO rol (id_rol, nombre) VALUES
    (1, 'Administrador'), (2, 'Coordinador'), (3, 'Docente'), (4, 'Estudiante');

-- Administrador inicial (cambie la contraseña después de instalar)
CALL sp_insertar_usuario('0900000001', 'Administrador', 'General', 'admin@uteq.edu.ec', 'Ayudantia2026', 1, NULL);

-- Facultades y carreras -------------------------------------------------
CALL sp_insertar_facultad('Facultad de Ciencias de la Computación y Diseño Digital', TRUE);
CALL sp_insertar_facultad('Facultad de Ciencias Empresariales', TRUE);
CALL sp_insertar_facultad('Facultad de Ciencias Agrarias', TRUE);

CALL sp_insertar_carrera(1, 'Ingeniería de Software', TRUE);
CALL sp_insertar_carrera(1, 'Telemática', TRUE);
CALL sp_insertar_carrera(2, 'Contabilidad y Auditoría', TRUE);
CALL sp_insertar_carrera(3, 'Agronomía', TRUE);

-- Período actual -------------------------------------------------------
INSERT INTO periodo_academico (nombre, fecha_inicio, fecha_fin)
VALUES ('PAO ' || CASE WHEN extract(MONTH FROM current_date - 60) <= 6 THEN 1 ELSE 2 END
               || ' - ' || extract(YEAR FROM current_date - 60),
        current_date - 60, current_date + 120);

-- Asignaturas ----------------------------------------------------------
CALL sp_insertar_asignatura(1, 'ISW-501', 'Administración de Base de Datos', 5, TRUE);
CALL sp_insertar_asignatura(1, 'ISW-301', 'Programación Orientada a Objetos', 3, TRUE);
CALL sp_insertar_asignatura(1, 'ISW-401', 'Ingeniería de Requerimientos', 4, TRUE);
CALL sp_insertar_asignatura(2, 'TEL-201', 'Redes I', 2, TRUE);
CALL sp_insertar_asignatura(3, 'CYA-201', 'Contabilidad General', 2, TRUE);
CALL sp_insertar_asignatura(1, 'ISW-302', 'Base de Datos I', 3, TRUE);
CALL sp_insertar_asignatura(4, 'AGR-101', 'Botánica General', 1, TRUE);

-- Usuarios de ejemplo (nombres ficticios) ------------------------------
CALL sp_insertar_usuario('1200000002', 'María José', 'Alvarado Ruiz', 'coordinador@uteq.edu.ec', 'Ayudantia2026', 2, 1);
CALL sp_insertar_usuario('1200000003', 'Luis', 'Zambrano Peña', 'coordinador.cya@uteq.edu.ec', 'Ayudantia2026', 2, 3);
CALL sp_insertar_usuario('1200000004', 'Carlos', 'Mendoza Ríos', 'docente@uteq.edu.ec', 'Ayudantia2026', 3, 1);
CALL sp_insertar_usuario('1200000005', 'Laura', 'Paredes Vélez', 'estudiante@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000006', 'Ana', 'Torres León', 'ana.torres@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000007', 'Pedro', 'Vera Castro', 'pedro.vera@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000008', 'Lucía', 'Mora Andrade', 'lucia.mora@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000009', 'Diego', 'Cedeño Bravo', 'diego.cedeno@uteq.edu.ec', 'Ayudantia2026', 4, 3);
CALL sp_insertar_usuario('1200000010', 'Valeria', 'Macías Solórzano', 'valeria.macias@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000011', 'Jorge', 'Intriago Loor', 'jorge.intriago@uteq.edu.ec', 'Ayudantia2026', 4, 1);
CALL sp_insertar_usuario('1200000012', 'Gabriela', 'Quiñónez Arias', 'gabriela.quinonez@uteq.edu.ec', 'Ayudantia2026', 3, 1);

-- Convocatorias (coordinador id 2 = Software, id 3 = Contabilidad) ------
CALL sp_insertar_convocatoria(1, 1, 2, 2, 64, 'Promedio mínimo de 8.5 en la asignatura y disponibilidad de 4 horas semanales.',
                              current_date - 10, current_date + 15);
CALL sp_insertar_convocatoria(2, 1, 2, 1, 48, 'Haber aprobado la asignatura con nota mínima de 8.',
                              current_date - 5, current_date + 20);
CALL sp_insertar_convocatoria(3, 1, 2, 1, 40, 'Haber aprobado Ingeniería de Requerimientos.',
                              current_date + 10, current_date + 40);
CALL sp_insertar_convocatoria(5, 1, 3, 2, 48, 'Promedio general mínimo de 8.',
                              current_date - 8, current_date + 12);

-- Postulaciones de ejemplo (PDF mínimo de muestra) ---------------------
CALL sp_postular(1, 5, 'hoja_de_vida_laura.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(1, 6, 'hoja_de_vida_ana.pdf',   convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(1, 7, 'hoja_de_vida_pedro.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(2, 8, 'hoja_de_vida_lucia.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(4, 9, 'hoja_de_vida_diego.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(1, 10, 'hoja_de_vida_valeria.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));
CALL sp_postular(2, 11, 'hoja_de_vida_jorge.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8'));

CALL sp_evaluar_postulacion(1, 92, 'Seleccionado', 'Excelente rendimiento en la entrevista.');
CALL sp_evaluar_postulacion(2, 78, 'En espera', 'Buen perfil, queda en lista de espera.');
CALL sp_evaluar_postulacion(4, 65, 'No seleccionado', 'No cumple el promedio mínimo.');

-- ---------------------------------------------------------------------
-- HISTORIAL: tres períodos anteriores (ya finalizados) con convocatorias
-- cerradas y postulaciones evaluadas. Se pueden consultar eligiendo el
-- período en la parte superior del programa, igual que en el SGA, y son
-- los datos que usa el módulo de Predicciones.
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
    ('PAO ' || CASE WHEN extract(MONTH FROM current_date - 610) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM current_date - 610),
     current_date - 610, current_date - 430, FALSE),
    ('PAO ' || CASE WHEN extract(MONTH FROM current_date - 425) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM current_date - 425),
     current_date - 425, current_date - 245, FALSE),
    ('PAO ' || CASE WHEN extract(MONTH FROM current_date - 240) <= 6 THEN 1 ELSE 2 END || ' - ' || extract(YEAR FROM current_date - 240),
     current_date - 240, current_date - 65, FALSE);

-- ISW-501: postulantes por período = 3, 4, 5
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 89, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000007', 83, 'En espera', 'Queda en lista de espera.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 87, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000008', 81, 'En espera', 'Queda en lista de espera.', 3), ('1200000010', 75, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Promedio mínimo de 8.5 en la asignatura.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-501' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 85, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000008', 79, 'En espera', 'Queda en lista de espera.', 3), ('1200000010', 73, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4), ('1200000011', 67, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 5)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-501')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

-- ISW-301: postulantes por período = 2, 3, 3
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000007', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000008', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000010', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000011', 87, 'En espera', 'Queda en lista de espera.', 2), ('1200000013', 81, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado la asignatura con nota mínima de 8.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-301' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000011', 85, 'En espera', 'Queda en lista de espera.', 2), ('1200000013', 79, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-301')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

-- ISW-401: postulantes por período = 5, 4, 2
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000006', 89, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000007', 83, 'En espera', 'Queda en lista de espera.', 3), ('1200000008', 77, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4), ('1200000010', 71, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 5)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 87, 'Seleccionado', 'Cumple todos los requisitos.', 2), ('1200000011', 81, 'En espera', 'Queda en lista de espera.', 3), ('1200000013', 75, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 4)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 2, 64, 'Haber aprobado Ingeniería de Requerimientos.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-401' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000008', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000010', 85, 'Seleccionado', 'Cumple todos los requisitos.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-401')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

-- ISW-302: postulantes por período = 2, 2, 2
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000011', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000013', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000005', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000007', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Base de Datos I.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'ISW-302' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000002';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000006', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000013', 85, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'ISW-302')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

-- CYA-201: postulantes por período = 1, 2, 3
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000014', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Promedio general mínimo de 8.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'CYA-201' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000003';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000009', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000014', 85, 'En espera', 'Queda en lista de espera.', 2), ('1200000015', 79, 'No seleccionado', 'Puntaje inferior a los seleccionados.', 3)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'CYA-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

-- TEL-201: postulantes por período = 2, 2, 1
INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', current_date - 600, current_date - 585
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = current_date - 610 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000016', 95, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000017', 89, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 610);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', current_date - 415, current_date - 400
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = current_date - 425 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000016', 93, 'Seleccionado', 'Cumple todos los requisitos.', 1), ('1200000017', 87, 'En espera', 'Queda en lista de espera.', 2)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 425);

INSERT INTO convocatoria (id_asignatura, id_periodo, id_coordinador, cupos, horas_requeridas, requisitos, fecha_desde, fecha_hasta)
SELECT a.id_asignatura, p.id_periodo, u.id_usuario, 1, 64, 'Haber aprobado Redes I.', current_date - 230, current_date - 215
  FROM asignatura a, periodo_academico p, usuario u
 WHERE a.codigo = 'TEL-201' AND p.fecha_inicio = current_date - 240 AND u.cedula = '1200000018';
INSERT INTO postulacion (id_convocatoria, id_estudiante, fecha_postulacion, estado, puntaje, observacion, documento_nombre, documento)
SELECT cv.id_convocatoria, u.id_usuario, cv.fecha_desde + d.dia, d.estado, d.puntaje, d.observacion,
       'hoja_de_vida.pdf', convert_to('%PDF-1.4 ejemplo', 'UTF8')
  FROM (VALUES ('1200000017', 91, 'Seleccionado', 'Cumple todos los requisitos.', 1)) AS d (cedula, puntaje, estado, observacion, dia)
  JOIN usuario u ON u.cedula = d.cedula
  JOIN convocatoria cv ON cv.id_asignatura = (SELECT id_asignatura FROM asignatura WHERE codigo = 'TEL-201')
                      AND cv.id_periodo = (SELECT id_periodo FROM periodo_academico WHERE fecha_inicio = current_date - 240);

COMMIT;


-- #####################################################################
--  PARTE 4. USUARIO DE LA APLICACIÓN (MÍNIMO PRIVILEGIO)
-- #####################################################################

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'app_ayudantias') THEN
        -- ▼▼▼ CAMBIE AQUÍ LA CONTRASEÑA y escriba la misma en appsettings.json ▼▼▼
        CREATE ROLE app_ayudantias LOGIN PASSWORD 'Cambie_Esta_Clave_2026';
    END IF;
END;
$$;

DO $$
BEGIN
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO app_ayudantias', current_database());
END;
$$;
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
        EXECUTE format('ALTER %s %s SECURITY DEFINER SET search_path = public, extensions',
                       CASE WHEN r.prokind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END, r.firma);
    END LOOP;
END;
$$;
