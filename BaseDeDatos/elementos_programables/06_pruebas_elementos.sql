-- 06_pruebas_elementos.sql — Pruebas de los 50 elementos programables.
-- Ejecutar en orden, después de la base y de los scripts 01 a 05.
-- Los errores que aparecen son esperados: demuestran que las reglas funcionan.

\pset pager off
\pset null '(null)'

-- FUNCIONES (F01 a F10)
\echo @@F01
SELECT fn_cupos_disponibles(1) AS cupos_disp_conv1, fn_cupos_disponibles(2) AS cupos_disp_conv2;

\echo @@F02
SELECT fn_dias_para_cierre(1) AS dias_conv1, fn_dias_para_cierre(5) AS dias_conv5;

\echo @@F03
SELECT id_convocatoria, fn_estado_convocatoria(id_convocatoria) AS estado
  FROM convocatoria WHERE id_convocatoria IN (1, 2, 4, 5) ORDER BY id_convocatoria;

\echo @@F04
SELECT fn_porcentaje_seleccion(1) AS pct_conv1, fn_porcentaje_seleccion(2) AS pct_conv2;

\echo @@F05
SELECT fn_promedio_puntaje_convocatoria(1) AS promedio_conv1, fn_promedio_puntaje_convocatoria(4) AS promedio_conv4;

\echo @@F06
SELECT fn_nombre_completo(5) AS estudiante, fn_nombre_completo(4) AS docente;

\echo @@F07
SELECT v.puntaje, fn_clasificar_puntaje(v.puntaje) AS clasificacion
  FROM (VALUES (95::NUMERIC), (85), (75), (65), (40), (NULL::NUMERIC)) AS v(puntaje);

\echo @@F10
SELECT fn_horas_comprometidas_periodo(1) AS horas_periodo1, fn_horas_comprometidas_periodo(3) AS horas_periodo3;

-- BITÁCORA Y DISPARADORES D01 a D03
\echo @@D01
CALL sp_insertar_usuario('1200000099', 'Prueba', 'Disparador', 'prueba.disparador@uteq.edu.ec', 'Prueba2026', 4, 1);
UPDATE usuario SET nombres = 'Prueba Editada' WHERE cedula = '1200000099';
DELETE FROM usuario WHERE cedula = '1200000099';
SELECT operacion, id_registro, detalle FROM bitacora WHERE tabla = 'usuario' ORDER BY id_bitacora;

\echo @@D02
UPDATE postulacion SET estado = 'Pendiente' WHERE id_postulacion = 1;

\echo @@D03
UPDATE postulacion SET estado = 'En espera', puntaje = 80 WHERE id_postulacion = 3;
SELECT tabla, operacion, id_registro, detalle FROM bitacora WHERE tabla = 'postulacion' ORDER BY id_bitacora;

-- ASIGNACIÓN DE AYUDANTES: S01, D05 y D04
\echo @@S01
CALL sp_registrar_asignacion(1, 9);
CALL sp_registrar_asignacion(1, 4);
SELECT id_asignacion, id_postulacion, id_docente FROM asignacion;

\echo @@D05
CALL sp_registrar_asignacion(6, 4);

-- Promoción de lista de espera (C04) para completar el segundo cupo
\echo @@C04
CALL cu_promover_lista_espera(1, NULL);
CALL sp_registrar_asignacion(3, 4);

\echo @@D04
UPDATE postulacion SET estado = 'Seleccionado' WHERE id_postulacion = 2;
CALL sp_registrar_asignacion(2, 4);

-- REGISTRO Y VALIDACIÓN DE HORAS: S02, S03, D06, D07, D08
\echo @@F08
SELECT fn_horas_validadas(1) AS validadas_asignacion1;

\echo @@F09
SELECT fn_horas_pendientes(1) AS pendientes_asignacion1;

\echo @@S02
DO $$
DECLARE i INT;
BEGIN
    FOR i IN 1..8 LOOP
        CALL sp_registrar_horas(1, current_date - i, 'Apoyo a docente en prácticas de laboratorio ' || i, 8);
    END LOOP;
END;
$$;
SELECT COUNT(*) AS registros, SUM(horas) AS total_horas FROM registro_horas WHERE id_asignacion = 1;

\echo @@D06
CALL sp_registrar_horas(1, current_date + 1, 'Actividad con fecha futura', 2);
CALL sp_registrar_horas(1, current_date, 'Exceso de horas', 1);

\echo @@S03
CALL sp_validar_registro_horas(1, 'Validado', 'Horas verificadas por el docente');
SELECT id_registro, estado, observacion, (fecha_validacion IS NOT NULL) AS fecha_asignada
  FROM registro_horas WHERE id_registro = 1;

\echo @@D07
CALL sp_validar_registro_horas(2, 'Rechazado', NULL);
CALL sp_validar_registro_horas(2, 'Rechazado', 'La actividad no corresponde a la ayudantía');
SELECT id_registro, estado, observacion, (fecha_validacion IS NOT NULL) AS fecha_asignada
  FROM registro_horas WHERE id_registro = 2;
UPDATE registro_horas SET estado = 'Rechazado', observacion = 'Intento de cambio' WHERE id_registro = 1;

\echo @@D08
DELETE FROM registro_horas WHERE id_registro = 1;
DELETE FROM registro_horas WHERE id_registro = 3;
SELECT COUNT(*) AS registros_restantes FROM registro_horas WHERE id_asignacion = 1;

\echo @@C03
CALL cu_expirar_horas_pendientes(5, NULL);
SELECT id_registro, fecha, estado, observacion FROM registro_horas ORDER BY id_registro;

\echo @@F09b
SELECT fn_horas_validadas(1) AS validadas_despues, fn_horas_pendientes(1) AS pendientes_despues;

-- CURSORES DE CONSULTA Y REPORTE: C01, C02, C05, C06, C07, C08, C09
\echo @@C01
CALL cu_resumen_convocatorias_periodo(1, NULL);

\echo @@C02
CALL cu_ranking_postulantes(1, NULL);

\echo @@C05
CALL cu_aviso_cierre_convocatorias(20, NULL);
SELECT id_bitacora, tabla, operacion, detalle FROM bitacora WHERE operacion = 'AVISO' ORDER BY id_bitacora;

\echo @@C06
CALL cu_situacion_horas_periodo(1, NULL);

\echo @@C07
CALL cu_promedio_por_asignatura(1, NULL);

\echo @@C08
CALL cu_revisar_demanda_activa(NULL);

\echo @@C09
CALL cu_control_integridad_cuentas(NULL);

-- DESACTIVACIÓN EN CASCADA: D10
\echo @@D10
UPDATE carrera SET activo = FALSE WHERE id_carrera = 4;
SELECT codigo, nombre, activo FROM asignatura WHERE id_carrera = 4;
SELECT detalle FROM bitacora WHERE tabla = 'carrera' ORDER BY id_bitacora;
UPDATE carrera SET activo = TRUE WHERE id_carrera = 4;
UPDATE asignatura SET activo = TRUE WHERE id_carrera = 4;

-- PERÍODOS SIN TRASLAPE: D09
\echo @@D09
INSERT INTO periodo_academico (nombre, fecha_inicio, fecha_fin, activo)
VALUES ('PAO prueba traslape', '2026-11-01', '2026-11-30', FALSE);

-- COORDINACIÓN, CUPOS Y CONVOCATORIAS: S05, S10, C10, S09, S08
\echo @@S05
CALL sp_ajustar_cupos(1, 2);
CALL sp_ajustar_cupos(1, 3);
SELECT id_convocatoria, cupos FROM convocatoria WHERE id_convocatoria = 1;

\echo @@S10
CALL sp_actualizar_horas_requeridas(1, 5);
CALL sp_actualizar_horas_requeridas(1, 64);
SELECT id_convocatoria, horas_requeridas FROM convocatoria WHERE id_convocatoria = 1;

\echo @@C10
CALL cu_reasignar_ayudantias(4, 9, NULL);
CALL cu_reasignar_ayudantias(4, 12, NULL);
SELECT id_asignacion, id_docente FROM asignacion ORDER BY id_asignacion;

\echo @@S09
CALL sp_asignar_coordinador_carrera(12, 1);
CALL sp_asignar_coordinador_carrera(18, 2);

\echo @@S08
CALL sp_cerrar_convocatoria_anticipada(4);
SELECT id_convocatoria, fecha_hasta FROM convocatoria WHERE id_convocatoria = 4;
CALL sp_cerrar_convocatoria_anticipada(5);

-- PERÍODO ACTIVO, COPIA DE CONVOCATORIA Y BITÁCORA: S04, S07, S06
\echo @@S04
CALL sp_insertar_periodo('PAO 1 - 2027', '2027-04-13', '2027-10-09', TRUE);
SELECT id_periodo, nombre FROM periodo_academico ORDER BY id_periodo;
DO $$
DECLARE v_id INT;
BEGIN
    SELECT id_periodo INTO v_id FROM periodo_academico WHERE nombre = 'PAO 1 - 2027';
    CALL sp_cambiar_periodo_activo(v_id);
END;
$$;
SELECT id_periodo, nombre, activo FROM periodo_academico ORDER BY id_periodo;

\echo @@S07
DO $$
DECLARE v_periodo INT;
        v_nueva   INT;
BEGIN
    SELECT id_periodo INTO v_periodo FROM periodo_academico WHERE nombre = 'PAO 1 - 2027';
    CALL sp_copiar_convocatoria(1, v_periodo, DATE '2027-05-01', DATE '2027-05-20', v_nueva);
    RAISE NOTICE 'Convocatoria copiada con id %', v_nueva;
END;
$$;
DO $$
DECLARE v_periodo INT;
        v_nueva   INT;
BEGIN
    SELECT id_periodo INTO v_periodo FROM periodo_academico WHERE nombre = 'PAO 1 - 2027';
    CALL sp_copiar_convocatoria(1, v_periodo, DATE '2027-05-20', DATE '2027-05-01', v_nueva);
END;
$$;
SELECT id_convocatoria, id_periodo, cupos, horas_requeridas, fecha_desde, fecha_hasta
  FROM convocatoria
 WHERE id_periodo = (SELECT id_periodo FROM periodo_academico WHERE nombre = 'PAO 1 - 2027');

\echo @@S06
INSERT INTO bitacora (tabla, operacion, id_registro, detalle, fecha)
VALUES ('prueba', 'INSERT', 0, 'Registro antiguo de prueba', now() - INTERVAL '45 days');
CALL sp_depurar_bitacora(10, NULL);
CALL sp_depurar_bitacora(30, NULL);

-- VISTAS (V01 a V10)
\echo @@V01
SELECT id_convocatoria, carrera, asignatura, periodo, cupos, estado, coordinador
  FROM vw_convocatorias_detalle ORDER BY id_convocatoria LIMIT 5;

\echo @@V02
SELECT id_postulacion, asignatura, estudiante, puntaje, clasificacion, estado
  FROM vw_postulantes_evaluados ORDER BY id_postulacion LIMIT 5;

\echo @@V03
SELECT id_convocatoria, asignatura, postulaciones, pendientes, seleccionados, en_espera, promedio_puntaje, porcentaje_seleccion
  FROM vw_resumen_convocatorias ORDER BY id_convocatoria LIMIT 5;

\echo @@V04
SELECT id_convocatoria, asignatura, cupos_ofrecidos, cupos_disponibles, estado, dias_para_cierre
  FROM vw_cupos_disponibles ORDER BY id_convocatoria LIMIT 5;

\echo @@V05
SELECT id_asignacion, ayudante, asignatura, docente, horas_requeridas, horas_validadas, horas_faltantes, porcentaje_cumplido
  FROM vw_avance_horas_ayudantes;

\echo @@V06
SELECT carrera, asignatura, periodo_activo
  FROM vw_asignaturas_sin_convocatoria ORDER BY carrera, asignatura;

\echo @@V07
SELECT facultad, carrera, postulaciones, seleccionados FROM vw_demanda_carreras LIMIT 5;

\echo @@V08
SELECT coordinador, correo, carrera, facultad, activo FROM vw_coordinadores_carrera ORDER BY id_usuario;

\echo @@V09
SELECT id_postulacion, asignatura, periodo, estudiante, dias_para_cierre
  FROM vw_postulaciones_pendientes ORDER BY id_postulacion LIMIT 5;

\echo @@V10
SELECT docente, ayudantes_asignados, horas_requeridas_totales FROM vw_carga_docentes ORDER BY docente;
