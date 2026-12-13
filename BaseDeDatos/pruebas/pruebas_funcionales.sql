-- =====================================================================
--  Pruebas funcionales de los procedimientos (se ejecutan sobre los
--  datos de ejemplo del script y al final se deshace todo con ROLLBACK).
--
--  Ejecutar como dueño de la base (postgres), después del script ayudantias_catedra.sql:
--      psql -U postgres -d ayudantias_catedra -f pruebas/pruebas_funcionales.sql
--  Cada prueba imprime  OK  o  FALLA  con el resultado esperado y obtenido.
-- =====================================================================

\set QUIET on
\pset tuples_only on
\pset format unaligned
BEGIN;

-- Ejecuta una sentencia y compara el resultado con lo esperado.
-- p_esperado = 'OK' si debe funcionar, o un texto que debe contener el error.
CREATE FUNCTION pg_temp.probar(p_numero INT, p_caso TEXT, p_sentencia TEXT, p_esperado TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    v_obtenido TEXT := 'OK';
BEGIN
    BEGIN
        EXECUTE p_sentencia;
    EXCEPTION WHEN OTHERS THEN
        v_obtenido := SQLERRM;
    END;

    RAISE NOTICE '% | P% | % | Esperado: % | Obtenido: %',
        CASE WHEN (p_esperado = 'OK' AND v_obtenido = 'OK')
               OR (p_esperado <> 'OK' AND v_obtenido ILIKE '%' || p_esperado || '%')
             THEN 'OK   ' ELSE 'FALLA' END,
        lpad(p_numero::TEXT, 2, '0'), p_caso, p_esperado, v_obtenido;
END;
$$;

-- Comprueba un valor obtenido con una consulta
CREATE FUNCTION pg_temp.verificar(p_numero INT, p_caso TEXT, p_consulta TEXT, p_esperado TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
DECLARE
    v_obtenido TEXT;
BEGIN
    EXECUTE p_consulta INTO v_obtenido;
    RAISE NOTICE '% | P% | % | Esperado: % | Obtenido: %',
        CASE WHEN v_obtenido IS NOT DISTINCT FROM p_esperado THEN 'OK   ' ELSE 'FALLA' END,
        lpad(p_numero::TEXT, 2, '0'), p_caso, p_esperado, v_obtenido;
END;
$$;

-- RF-02 Inicio de sesión ------------------------------------------------
SELECT pg_temp.verificar(1, 'Login correcto devuelve el rol',
    $q$SELECT rol FROM fn_iniciar_sesion('coordinador@uteq.edu.ec', 'Ayudantia2026')$q$, 'Coordinador');
SELECT pg_temp.probar(2, 'Login con contraseña incorrecta',
    $q$SELECT * FROM fn_iniciar_sesion('coordinador@uteq.edu.ec', 'otra')$q$, 'incorrectos');
SELECT pg_temp.verificar(3, 'La contraseña se guarda cifrada (bcrypt)',
    $q$SELECT left(contrasena_hash, 4) FROM usuario WHERE correo = 'admin@uteq.edu.ec'$q$, '$2a$');

-- RF-01 Usuarios --------------------------------------------------------
SELECT pg_temp.probar(4, 'Registrar estudiante válido',
    $q$CALL sp_insertar_usuario('1300000010', 'Prueba', 'Nueva', 'prueba@uteq.edu.ec', 'Clave2026', 4, 1)$q$, 'OK');
SELECT pg_temp.probar(5, 'Cédula repetida',
    $q$CALL sp_insertar_usuario('1300000010', 'Otra', 'Persona', 'otra@uteq.edu.ec', 'Clave2026', 4, 1)$q$, 'cédula ya está registrada');
SELECT pg_temp.probar(6, 'Correo repetido (mayúsculas)',
    $q$CALL sp_insertar_usuario('1300000011', 'Otra', 'Persona', 'PRUEBA@uteq.edu.ec', 'Clave2026', 4, 1)$q$, 'correo ya está registrado');
SELECT pg_temp.probar(7, 'Cédula con letras',
    $q$CALL sp_insertar_usuario('12345abcde', 'Otra', 'Persona', 'x@uteq.edu.ec', 'Clave2026', 4, 1)$q$, '10 dígitos');
SELECT pg_temp.probar(8, 'Estudiante sin carrera',
    $q$CALL sp_insertar_usuario('1300000012', 'Otra', 'Persona', 'y@uteq.edu.ec', 'Clave2026', 4, NULL)$q$, 'deben tener una carrera');
SELECT pg_temp.probar(9, 'Contraseña corta',
    $q$CALL sp_insertar_usuario('1300000013', 'Otra', 'Persona', 'z@uteq.edu.ec', '123', 4, 1)$q$, '8 caracteres');
SELECT pg_temp.probar(10, 'Editar usuario',
    format($q$CALL sp_actualizar_usuario(%s, '1300000010', 'Prueba', 'Editada', 'prueba@uteq.edu.ec', 4, 1)$q$, (SELECT id_usuario FROM usuario WHERE cedula = '1300000010')), 'OK');
SELECT pg_temp.probar(11, 'Desactivar usuario', format($q$CALL sp_cambiar_estado_usuario(%s, FALSE)$q$, (SELECT id_usuario FROM usuario WHERE cedula = '1300000010')), 'OK');
SELECT pg_temp.probar(12, 'Usuario desactivado no inicia sesión',
    $q$SELECT * FROM fn_iniciar_sesion('prueba@uteq.edu.ec', 'Clave2026')$q$, 'desactivada');
SELECT pg_temp.probar(13, 'Eliminar usuario sin movimientos', format($q$CALL sp_eliminar_usuario(%s)$q$, (SELECT id_usuario FROM usuario WHERE cedula = '1300000010')), 'OK');
SELECT pg_temp.probar(14, 'Eliminar estudiante con postulaciones', $q$CALL sp_eliminar_usuario(5)$q$, 'Desactívelo');

-- RF-03 Catálogos -------------------------------------------------------
SELECT pg_temp.probar(15, 'Registrar facultad', $q$CALL sp_insertar_facultad('Facultad de Pruebas', TRUE)$q$, 'OK');
SELECT pg_temp.probar(16, 'Facultad repetida', $q$CALL sp_insertar_facultad('facultad de pruebas', TRUE)$q$, 'Ya existe');
SELECT pg_temp.probar(17, 'Eliminar facultad con carreras', $q$CALL sp_eliminar_facultad(1)$q$, 'tiene carreras');
SELECT pg_temp.probar(18, 'Período con fechas invertidas',
    $q$CALL sp_insertar_periodo('Período X', DATE '2027-06-01', DATE '2027-01-01', TRUE)$q$, 'posterior');
SELECT pg_temp.probar(19, 'Asignatura con código repetido en la carrera',
    $q$CALL sp_insertar_asignatura(1, 'isw-501', 'Otra', 5, TRUE)$q$, 'código');
SELECT pg_temp.probar(20, 'Mismo código en otra carrera es válido',
    $q$CALL sp_insertar_asignatura(2, 'ISW-501', 'Otra materia', 5, TRUE)$q$, 'OK');

-- RF-04 Convocatorias ---------------------------------------------------
SELECT pg_temp.probar(21, 'Convocatoria repetida (asignatura y período)',
    $q$CALL sp_insertar_convocatoria(1, 1, 2, 1, 10, 'Req', current_date, current_date + 5)$q$, 'Ya existe una convocatoria');
SELECT pg_temp.probar(22, 'Coordinador de otra carrera',
    $q$CALL sp_insertar_convocatoria(4, 1, 2, 1, 10, 'Req', current_date, current_date + 5)$q$, 'su carrera');
SELECT pg_temp.probar(23, 'Cupos fuera de rango',
    $q$CALL sp_insertar_convocatoria(3, 1, 2, 0, 10, 'Req', current_date, current_date + 5)$q$, 'cupos');
SELECT pg_temp.probar(24, 'Fechas fuera del período',
    $q$CALL sp_actualizar_convocatoria(1, 1, 1, 2, 2, 64, 'Req', current_date - 400, current_date)$q$, 'dentro del período');
SELECT pg_temp.probar(25, 'Eliminar convocatoria con postulaciones', $q$CALL sp_eliminar_convocatoria(1)$q$, 'postulaciones');

-- RF-05 Postulación -----------------------------------------------------
SELECT pg_temp.probar(26, 'Postular a convocatoria abierta',
    $q$CALL sp_postular(2, 5, 'cv.pdf', convert_to('%PDF', 'UTF8'))$q$, 'OK');
SELECT pg_temp.probar(27, 'Postular dos veces',
    $q$CALL sp_postular(2, 5, 'cv.pdf', convert_to('%PDF', 'UTF8'))$q$, 'Ya se postuló');
SELECT pg_temp.probar(28, 'Postular a convocatoria aún no abierta',
    $q$CALL sp_postular(3, 5, 'cv.pdf', convert_to('%PDF', 'UTF8'))$q$, 'fuera del plazo');
SELECT pg_temp.probar(29, 'Postular a otra carrera',
    $q$CALL sp_postular(4, 5, 'cv.pdf', convert_to('%PDF', 'UTF8'))$q$, 'su carrera');
SELECT pg_temp.probar(30, 'Documento que no es PDF',
    $q$CALL sp_postular(2, 6, 'cv.docx', convert_to('x', 'UTF8'))$q$, 'PDF');
SELECT pg_temp.probar(31, 'Retirar postulación ya evaluada', $q$CALL sp_retirar_postulacion(1, 5)$q$, 'no han sido evaluadas');

-- RF-06 Evaluación ------------------------------------------------------
SELECT pg_temp.probar(32, 'Puntaje mayor a 100', $q$CALL sp_evaluar_postulacion(3, 120, 'Seleccionado', '')$q$, 'entre 0 y 100');
SELECT pg_temp.probar(33, 'Evaluar postulación', $q$CALL sp_evaluar_postulacion(3, 85, 'Seleccionado', 'Buen perfil')$q$, 'OK');
SELECT pg_temp.verificar(34, 'Postulantes ordenados por puntaje',
    $q$SELECT string_agg("Puntaje"::TEXT, ',') FROM fn_postulantes(1)$q$, '92.00,85.00,78.00');

-- RF-11 Reportes y visibilidad por rol ----------------------------------
SELECT pg_temp.verificar(35, 'El estudiante solo ve sus postulaciones (período actual)',
    $q$SELECT count(*)::TEXT FROM fn_reporte_postulaciones(5, 1, NULL, NULL, NULL)$q$, '2');
SELECT pg_temp.verificar(36, 'El coordinador de Contabilidad solo ve su carrera (período actual)',
    $q$SELECT count(*)::TEXT FROM fn_reporte_postulaciones(3, 1, NULL, NULL, NULL)$q$, '1');
SELECT pg_temp.verificar(37, 'Filtro por cédula (período actual)',
    $q$SELECT count(*)::TEXT FROM fn_reporte_postulaciones(1, 1, NULL, NULL, '1200000006')$q$, '1');

-- RF-02 Cambio de contraseña por el propio usuario --------------------
SELECT pg_temp.probar(40, 'Cambiar contraseña con la actual incorrecta',
    $q$CALL sp_cambiar_contrasena(5, 'NoEsLaClave', 'NuevaClave2026')$q$, 'actual no es correcta');
SELECT pg_temp.probar(41, 'Nueva contraseña muy corta',
    $q$CALL sp_cambiar_contrasena(5, 'Ayudantia2026', '123')$q$, '8 caracteres');
SELECT pg_temp.probar(42, 'Cambiar contraseña correctamente',
    $q$CALL sp_cambiar_contrasena(5, 'Ayudantia2026', 'NuevaClave2026')$q$, 'OK');
SELECT pg_temp.verificar(43, 'Inicia sesión con la nueva contraseña',
    $q$SELECT rol FROM fn_iniciar_sesion('estudiante@uteq.edu.ec', 'NuevaClave2026')$q$, 'Estudiante');

-- Períodos anteriores (como el SGA) y predicciones -------------------
SELECT pg_temp.verificar(44, 'Hay tres períodos anteriores finalizados',
    $q$SELECT count(*)::TEXT FROM fn_listar_periodos() WHERE "Estado" = 'Finalizado'$q$, '3');
SELECT pg_temp.verificar(45, 'Postulaciones de la estudiante en todos los períodos',
    $q$SELECT count(*)::TEXT FROM fn_reporte_postulaciones(5, NULL, NULL, NULL, NULL)$q$, '7');
SELECT pg_temp.verificar(46, 'Convocatorias de Software en el período más antiguo',
    $q$SELECT count(*)::TEXT FROM fn_listar_convocatorias(1, (SELECT id_periodo FROM periodo_academico ORDER BY fecha_inicio LIMIT 1))$q$, '4');
SELECT pg_temp.probar(47, 'Evaluar en un período finalizado',
    format($q$CALL sp_evaluar_postulacion(%s, 50, 'Seleccionado', '')$q$,
           (SELECT max(po.id_postulacion) FROM postulacion po JOIN convocatoria cv USING (id_convocatoria)
             JOIN periodo_academico pe USING (id_periodo) WHERE pe.fecha_fin < current_date)), 'ya finalizó');
SELECT pg_temp.probar(48, 'Crear convocatoria en un período inactivo',
    $q$CALL sp_insertar_convocatoria(6, 2, 2, 1, 10, 'Req', current_date, current_date + 5)$q$, 'inactivo');
SELECT pg_temp.verificar(49, 'Predicción ISW-501 para el período actual (3, 4, 5 → 6)',
    $q$SELECT "Predicción"::TEXT FROM fn_prediccion_postulantes(1, 1) WHERE "Asignatura" LIKE 'ISW-501%'$q$, '6');
SELECT pg_temp.verificar(50, 'Tendencia ISW-401 en el período actual (5, 4, 2 → Baja)',
    $q$SELECT "Tendencia" FROM fn_prediccion_postulantes(1, 1) WHERE "Asignatura" LIKE 'ISW-401%'$q$, 'Baja');
SELECT pg_temp.verificar(51, 'El coordinador solo ve predicciones de su carrera',
    $q$SELECT count(*)::TEXT FROM fn_prediccion_postulantes(3, 1)$q$, '1');
SELECT pg_temp.verificar(52, 'Período pasado: predicción ISW-501 (3, 4 → 5) y real 5',
    $q$SELECT "Predicción" || ' / ' || "Real" FROM fn_prediccion_postulantes(1,
        (SELECT id_periodo FROM periodo_academico ORDER BY fecha_inicio OFFSET 2 LIMIT 1)) WHERE "Asignatura" LIKE 'ISW-501%'$q$, '5 / 5');
SELECT pg_temp.verificar(53, 'El primer período no tiene datos anteriores para predecir',
    $q$SELECT count(*)::TEXT FROM fn_prediccion_postulantes(1,
        (SELECT id_periodo FROM periodo_academico ORDER BY fecha_inicio LIMIT 1))$q$, '0');

-- Seguridad: mínimo privilegio del usuario de la aplicación -------------
SELECT pg_temp.verificar(38, 'app_ayudantias no puede leer tablas directamente',
    $q$SELECT has_table_privilege('app_ayudantias', 'usuario', 'SELECT')::TEXT$q$, 'false');
SELECT pg_temp.verificar(39, 'app_ayudantias sí puede ejecutar el login',
    $q$SELECT has_function_privilege('app_ayudantias', 'fn_iniciar_sesion(text,text)', 'EXECUTE')::TEXT$q$, 'true');

ROLLBACK;
