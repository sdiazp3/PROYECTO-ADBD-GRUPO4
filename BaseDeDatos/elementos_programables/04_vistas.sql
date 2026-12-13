-- 04_vistas.sql — Sistema de Gestión de Ayudantías de Cátedra
-- 10 vistas para consultas y reportes.
-- Ejecutar después de 03_cursores.sql.

-- ---------------------------------------------------------------------
-- V01. Detalle completo de cada convocatoria
-- Une convocatoria, asignatura, carrera, facultad, período y
-- coordinador.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_convocatorias_detalle AS
SELECT c.id_convocatoria,
       f.nombre                       AS facultad,
       car.nombre                     AS carrera,
       a.codigo                       AS codigo_asignatura,
       a.nombre                       AS asignatura,
       per.nombre                     AS periodo,
       c.cupos,
       c.horas_requeridas,
       c.fecha_desde,
       c.fecha_hasta,
       fn_estado_convocatoria(c.id_convocatoria) AS estado,
       fn_nombre_completo(c.id_coordinador)      AS coordinador
  FROM convocatoria c
  JOIN asignatura a          ON a.id_asignatura = c.id_asignatura
  JOIN carrera car           ON car.id_carrera  = a.id_carrera
  JOIN facultad f            ON f.id_facultad   = car.id_facultad
  JOIN periodo_academico per ON per.id_periodo  = c.id_periodo;

-- ---------------------------------------------------------------------
-- V02. Postulantes evaluados con su clasificación
-- Solo postulaciones con puntaje.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_postulantes_evaluados AS
SELECT p.id_postulacion,
       c.id_convocatoria,
       a.nombre                         AS asignatura,
       per.nombre                       AS periodo,
       u.cedula,
       fn_nombre_completo(u.id_usuario) AS estudiante,
       p.puntaje,
       fn_clasificar_puntaje(p.puntaje) AS clasificacion,
       p.estado
  FROM postulacion p
  JOIN convocatoria c        ON c.id_convocatoria = p.id_convocatoria
  JOIN asignatura a          ON a.id_asignatura   = c.id_asignatura
  JOIN periodo_academico per ON per.id_periodo    = c.id_periodo
  JOIN usuario u             ON u.id_usuario      = p.id_estudiante
 WHERE p.puntaje IS NOT NULL;

-- ---------------------------------------------------------------------
-- V03. Resumen estadístico de cada convocatoria
-- Cuenta postulaciones por estado y calcula promedio y porcentaje de
-- selección.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_resumen_convocatorias AS
SELECT c.id_convocatoria,
       a.nombre                                                       AS asignatura,
       per.nombre                                                     AS periodo,
       c.cupos,
       COUNT(p.id_postulacion)                                        AS postulaciones,
       COUNT(p.id_postulacion) FILTER (WHERE p.estado = 'Pendiente')  AS pendientes,
       COUNT(p.id_postulacion) FILTER (WHERE p.estado = 'Seleccionado') AS seleccionados,
       COUNT(p.id_postulacion) FILTER (WHERE p.estado = 'En espera')  AS en_espera,
       ROUND(AVG(p.puntaje), 2)                                       AS promedio_puntaje,
       fn_porcentaje_seleccion(c.id_convocatoria)                     AS porcentaje_seleccion
  FROM convocatoria c
  JOIN asignatura a          ON a.id_asignatura = c.id_asignatura
  JOIN periodo_academico per ON per.id_periodo  = c.id_periodo
  LEFT JOIN postulacion p    ON p.id_convocatoria = c.id_convocatoria
 GROUP BY c.id_convocatoria, a.nombre, per.nombre, c.cupos;

-- ---------------------------------------------------------------------
-- V04. Cupos disponibles y plazo de cada convocatoria
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_cupos_disponibles AS
SELECT c.id_convocatoria,
       a.nombre                             AS asignatura,
       per.nombre                           AS periodo,
       c.cupos                              AS cupos_ofrecidos,
       fn_cupos_disponibles(c.id_convocatoria) AS cupos_disponibles,
       fn_estado_convocatoria(c.id_convocatoria) AS estado,
       fn_dias_para_cierre(c.id_convocatoria)    AS dias_para_cierre
  FROM convocatoria c
  JOIN asignatura a          ON a.id_asignatura = c.id_asignatura
  JOIN periodo_academico per ON per.id_periodo  = c.id_periodo;

-- ---------------------------------------------------------------------
-- V05. Avance de horas de cada ayudante
-- Muestra horas validadas, horas faltantes y porcentaje cumplido.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_avance_horas_ayudantes AS
SELECT a.id_asignacion,
       fn_nombre_completo(p.id_estudiante)  AS ayudante,
       asig.nombre                          AS asignatura,
       per.nombre                           AS periodo,
       fn_nombre_completo(a.id_docente)     AS docente,
       c.horas_requeridas,
       fn_horas_validadas(a.id_asignacion)  AS horas_validadas,
       fn_horas_pendientes(a.id_asignacion) AS horas_faltantes,
       ROUND(fn_horas_validadas(a.id_asignacion) * 100.0 / c.horas_requeridas, 1) AS porcentaje_cumplido
  FROM asignacion a
  JOIN postulacion p         ON p.id_postulacion  = a.id_postulacion
  JOIN convocatoria c        ON c.id_convocatoria = p.id_convocatoria
  JOIN asignatura asig       ON asig.id_asignatura = c.id_asignatura
  JOIN periodo_academico per ON per.id_periodo    = c.id_periodo;

-- ---------------------------------------------------------------------
-- V06. Asignaturas activas sin convocatoria en el período activo
-- Lista las asignaturas de carreras activas que aún no tienen
-- convocatoria en el período activo.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_asignaturas_sin_convocatoria AS
SELECT a.id_asignatura,
       a.codigo,
       a.nombre        AS asignatura,
       c.nombre        AS carrera,
       f.nombre        AS facultad,
       pa.nombre       AS periodo_activo
  FROM asignatura a
  JOIN carrera c          ON c.id_carrera = a.id_carrera
  JOIN facultad f         ON f.id_facultad = c.id_facultad
  CROSS JOIN periodo_academico pa
 WHERE pa.activo
   AND a.activo
   AND c.activo
   AND NOT EXISTS (
         SELECT 1
           FROM convocatoria cv
          WHERE cv.id_asignatura = a.id_asignatura
            AND cv.id_periodo    = pa.id_periodo);

-- ---------------------------------------------------------------------
-- V07. Demanda por carrera
-- Postulaciones y seleccionados de cada carrera, agrupados por facultad.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_demanda_carreras AS
SELECT f.nombre                                               AS facultad,
       car.nombre                                             AS carrera,
       COUNT(p.id_postulacion)                                AS postulaciones,
       COUNT(p.id_postulacion) FILTER (WHERE p.estado = 'Seleccionado') AS seleccionados
  FROM carrera car
  JOIN facultad f            ON f.id_facultad  = car.id_facultad
  LEFT JOIN asignatura a     ON a.id_carrera   = car.id_carrera
  LEFT JOIN convocatoria c   ON c.id_asignatura = a.id_asignatura
  LEFT JOIN postulacion p    ON p.id_convocatoria = c.id_convocatoria
 GROUP BY f.nombre, car.nombre
 ORDER BY postulaciones DESC, car.nombre;

-- ---------------------------------------------------------------------
-- V08. Coordinadores y la carrera que dirigen
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_coordinadores_carrera AS
SELECT u.id_usuario,
       u.cedula,
       fn_nombre_completo(u.id_usuario) AS coordinador,
       u.correo,
       car.nombre                       AS carrera,
       f.nombre                         AS facultad,
       u.activo
  FROM usuario u
  JOIN rol r            ON r.id_rol = u.id_rol AND r.nombre = 'Coordinador'
  LEFT JOIN carrera car ON car.id_carrera = u.id_carrera
  LEFT JOIN facultad f  ON f.id_facultad  = car.id_facultad;

-- ---------------------------------------------------------------------
-- V09. Postulaciones pendientes de evaluación
-- Lista las postulaciones sin decisión, con los días que faltan para el
-- cierre de su convocatoria.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_postulaciones_pendientes AS
SELECT p.id_postulacion,
       c.id_convocatoria,
       a.nombre                             AS asignatura,
       per.nombre                           AS periodo,
       fn_nombre_completo(p.id_estudiante)  AS estudiante,
       p.fecha_postulacion::DATE            AS fecha_postulacion,
       fn_dias_para_cierre(c.id_convocatoria) AS dias_para_cierre
  FROM postulacion p
  JOIN convocatoria c        ON c.id_convocatoria = p.id_convocatoria
  JOIN asignatura a          ON a.id_asignatura   = c.id_asignatura
  JOIN periodo_academico per ON per.id_periodo    = c.id_periodo
 WHERE p.estado = 'Pendiente';

-- ---------------------------------------------------------------------
-- V10. Carga de trabajo de los docentes
-- Número de ayudantes a cargo y horas requeridas por docente.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_carga_docentes AS
SELECT d.id_usuario,
       fn_nombre_completo(d.id_usuario)        AS docente,
       COUNT(a.id_asignacion)                  AS ayudantes_asignados,
       COALESCE(SUM(c.horas_requeridas), 0)    AS horas_requeridas_totales
  FROM usuario d
  JOIN rol r            ON r.id_rol = d.id_rol AND r.nombre = 'Docente'
  LEFT JOIN asignacion a ON a.id_docente = d.id_usuario
  LEFT JOIN postulacion p ON p.id_postulacion = a.id_postulacion
  LEFT JOIN convocatoria c ON c.id_convocatoria = p.id_convocatoria
 GROUP BY d.id_usuario, d.apellidos, d.nombres;
