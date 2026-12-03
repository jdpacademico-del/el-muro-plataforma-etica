-- ==============================================================================
-- MIGRACIÓN: Actualizar ciclo de vida de publicaciones de 48 horas a 7 días
-- ==============================================================================
-- Ejecutar en el Editor SQL de Supabase para actualizar el valor por defecto
-- de `expires_at` y la función RPC `crear_publicacion_con_codigo`.

-- 1. Actualizar valor por defecto en la tabla `publicaciones`
ALTER TABLE publicaciones
    ALTER COLUMN expires_at SET DEFAULT (timezone('utc', now()) + INTERVAL '7 days');

COMMENT ON TABLE publicaciones IS 'Publicaciones efímeras del muro con ciclo de vida de 7 días (1 semana) y conteo de reportes.';
COMMENT ON COLUMN publicaciones.expires_at IS 'Fecha y hora UTC exacta de caducidad automática de la publicación (7 días por defecto).';

-- 2. Actualizar la función RPC `crear_publicacion_con_codigo`
CREATE OR REPLACE FUNCTION crear_publicacion_con_codigo(
    p_institucion_id UUID,
    p_codigo_acceso TEXT,
    p_categoria categoria_enum,
    p_titulo VARCHAR(100),
    p_descripcion TEXT DEFAULT NULL,
    p_imagen_url TEXT DEFAULT NULL,
    p_etiquetas TEXT[] DEFAULT '{}'::TEXT[],
    p_visitor_id_hash TEXT DEFAULT 'anonimo'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_valido BOOLEAN;
    v_nueva publicaciones%ROWTYPE;
BEGIN
    -- 1. Validar que la institución existe, está activa y coincide el código
    SELECT EXISTS (
        SELECT 1 
        FROM instituciones 
        WHERE id = p_institucion_id 
          AND activa = true 
          AND UPPER(TRIM(codigo_acceso)) = UPPER(TRIM(p_codigo_acceso))
    ) INTO v_valido;

    IF NOT v_valido THEN
        RAISE EXCEPTION 'Código de acceso institucional inválido o la institución se encuentra inactiva.'
            USING ERRCODE = '28000'; -- Invalid authorization specification
    END IF;

    -- 2. Validar restricción de etiquetas (máximo 3)
    IF p_etiquetas IS NOT NULL AND array_length(p_etiquetas, 1) > 3 THEN
        RAISE EXCEPTION 'Solo se permite un máximo de 3 etiquetas por publicación.'
            USING ERRCODE = '22023'; -- Invalid parameter value
    END IF;

    -- 3. Validar título no vacío
    IF p_titulo IS NULL OR length(trim(p_titulo)) = 0 THEN
        RAISE EXCEPTION 'El título de la publicación es obligatorio.'
            USING ERRCODE = '23502';
    END IF;

    -- 4. Inserción protegida con valores normalizados (ciclo de vida de 7 días)
    INSERT INTO publicaciones (
        institucion_id,
        categoria,
        titulo,
        descripcion,
        imagen_url,
        etiquetas,
        visitor_id_hash,
        estado,
        created_at,
        expires_at
    ) VALUES (
        p_institucion_id,
        p_categoria,
        trim(p_titulo),
        trim(p_descripcion),
        p_imagen_url,
        COALESCE(p_etiquetas, '{}'::TEXT[]),
        COALESCE(p_visitor_id_hash, 'anonimo'),
        'publicada',
        timezone('utc', now()),
        timezone('utc', now()) + INTERVAL '7 days'
    )
    RETURNING * INTO v_nueva;

    RETURN to_jsonb(v_nueva);
END;
$$;

COMMENT ON FUNCTION crear_publicacion_con_codigo IS 'Endpoint RPC para insertar publicaciones anónimas validando el código secreto de la institución (expiración a 7 días).';
