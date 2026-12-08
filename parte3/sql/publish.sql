CREATE OR REPLACE FUNCTION etl.normalized(value text)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
RETURN NULLIF(btrim(regexp_replace(
    translate(upper(value),
        'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑáàâãäéèêëíìîïóòôõöúùûüçñ',
        'AAAAAEEEEIIIIOOOOOUUUUCNAAAAAEEEEIIIIOOOOOUUUUCN'),
    '\s+', ' ', 'g'
)), '');

CREATE OR REPLACE FUNCTION etl.publish(load_id uuid)
RETURNS bigint
LANGUAGE plpgsql
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
    token text := load_id::text;
    facts bigint;
BEGIN
    PERFORM pg_advisory_xact_lock(783739413);
    IF EXISTS (SELECT 1 FROM estrela.carga c WHERE c.run_id = load_id) THEN
        RAISE EXCEPTION 'A carga % já foi publicada', load_id;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM etl.universidade u WHERE u.run_id = token AND u.fonte = 'postgres')
       OR NOT EXISTS (SELECT 1 FROM etl.universidade u WHERE u.run_id = token AND u.fonte = 'mongodb')
       OR NOT EXISTS (SELECT 1 FROM etl.unidade u WHERE u.run_id = token)
       OR NOT EXISTS (SELECT 1 FROM etl.docente d WHERE d.run_id = token)
       OR NOT EXISTS (SELECT 1 FROM etl.componente c WHERE c.run_id = token)
       OR (SELECT count(DISTINCT t.ano) FROM etl.turma t
           WHERE t.run_id = token AND t.ano BETWEEN '2020' AND '2026') <> 7 THEN
        RAISE EXCEPTION 'Carga incompleta nas fontes ou nos sete anos de turmas da UFS';
    END IF;

    CREATE TEMP TABLE university_snapshot ON COMMIT DROP AS
    SELECT fonte, parsed->>'entity' AS entidade, parsed->'record' AS doc
    FROM etl.universidade u CROSS JOIN LATERAL (SELECT u.payload::jsonb AS parsed) v
    WHERE u.run_id = token;

    -- O dump e a cópia Mongo compartilham chaves. O PostgreSQL tem precedência por registro.
    CREATE TEMP TABLE university_records ON COMMIT DROP AS
    WITH keys AS (
        SELECT fonte, entidade, doc,
            CASE entidade
                WHEN 'usuario' THEN doc->>'cpf'
                WHEN 'departamento' THEN coalesce(doc->>'cod_depto', doc->>'codDepto')
                WHEN 'disciplina' THEN coalesce(doc->>'cod_disc', doc->>'codDisc')
                WHEN 'professor' THEN coalesce(doc->>'mat_professor', doc->>'matProfessor')
                WHEN 'turma' THEN coalesce(doc->>'id_turma', doc->>'idTurma')
                WHEN 'semestre' THEN jsonb_build_array(doc->'ano', doc->'semestre')::text
                WHEN 'leciona' THEN jsonb_build_array(coalesce(doc->'id_turma', doc->'idTurma'),
                                                        coalesce(doc->'mat_professor', doc->'matProfessor'))::text
                WHEN 'cursa' THEN jsonb_build_array(coalesce(doc->'id_turma', doc->'idTurma'),
                                                      coalesce(doc->'mat_estudante', doc->'matEstudante'))::text
            END AS chave
        FROM university_snapshot
    )
    SELECT DISTINCT ON (entidade, chave) entidade, chave, doc,
           array_agg(fonte) OVER (PARTITION BY entidade, chave ORDER BY fonte
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND UNBOUNDED FOLLOWING) AS origens
    FROM keys WHERE chave IS NOT NULL
    ORDER BY entidade, chave, fonte DESC;

    CREATE TEMP TABLE ufs_units ON COMMIT DROP AS
    SELECT etl.normalized(sigla) AS codigo, etl.normalized(sigla_academica) AS alternativo, btrim(nome) AS nome
    FROM etl.unidade WHERE run_id = token AND etl.normalized(sigla) IS NOT NULL;

    CREATE TEMP TABLE ufs_components ON COMMIT DROP AS
    SELECT id_componente, nivel, codigo, nome, etl.normalized(nome) AS nome_comparavel,
           etl.normalized(departamento) AS departamento_origem, NULLIF(cr_total, '')::integer AS cr_total
    FROM etl.componente WHERE run_id = token;
    CREATE INDEX ON ufs_components (codigo);
    ANALYZE ufs_components;

    CREATE TEMP TABLE ufs_departments ON COMMIT DROP AS
    SELECT c.id_componente, coalesce(u.codigo, c.departamento_origem) AS codigo
    FROM ufs_components c
    LEFT JOIN LATERAL (
        SELECT codigo FROM ufs_units
        WHERE codigo = c.departamento_origem OR alternativo = c.departamento_origem
        ORDER BY (codigo = c.departamento_origem) DESC, codigo LIMIT 1
    ) u ON true
    WHERE c.nivel = 'G';

    CREATE TEMP TABLE ufs_teachers ON COMMIT DROP AS
    SELECT DISTINCT ON (etl.normalized(d.nome))
        etl.normalized(d.nome) AS codigo, btrim(d.nome) AS nome, d.jornada, d.formacao,
        coalesce(u.codigo, 'LOTACAO:' || etl.normalized(d.lotacao)) AS lotacao,
        NULLIF(btrim(d.lotacao), '') AS nome_lotacao
    FROM etl.docente d
    LEFT JOIN LATERAL (
        SELECT min(codigo) AS codigo FROM ufs_units
        WHERE etl.normalized(nome) = etl.normalized(d.lotacao)
        HAVING count(DISTINCT codigo) = 1
    ) u ON true
    WHERE d.run_id = token AND etl.normalized(d.nome) IS NOT NULL
    ORDER BY etl.normalized(d.nome), d.nome, d.lotacao, d.jornada, d.formacao;

    CREATE TEMP TABLE ufs_classes ON COMMIT DROP AS
    WITH matched AS (
        SELECT t.*, c.id_componente, c.niveis,
               md5(jsonb_build_array(t.codigo_componente, t.codigo_turma, t.campus, t.local_turma,
                   t.ano, t.periodo, t.data_inicio, t.data_fim, t.horario, t.tipo, t.modalidade)::text) AS identity_key
        FROM etl.turma t
        LEFT JOIN LATERAL (
            WITH candidates AS (
                SELECT a.*, coalesce(a.nome_comparavel = etl.normalized(t.componente), false) AS same_name
                FROM ufs_components a WHERE a.codigo = t.codigo_componente
            ), preferred AS (
                SELECT * FROM candidates
                WHERE same_name OR NOT EXISTS (SELECT 1 FROM candidates WHERE same_name)
            )
            SELECT min(id_componente) FILTER (WHERE nivel = 'G') AS id_componente,
                   count(DISTINCT nivel) AS niveis
            FROM preferred
        ) c ON true
        WHERE t.run_id = token AND t.ano BETWEEN '2020' AND '2026'
    )
    SELECT *, identity_key || ':' || row_number() OVER (
        PARTITION BY identity_key ORDER BY docentes, matriculados, situacao, id_componente
    ) AS chave
    FROM matched;

    CREATE TEMP TABLE ufs_class_teachers ON COMMIT DROP AS
    SELECT DISTINCT t.chave, etl.normalized(p.nome) AS codigo, btrim(p.nome) AS nome
    FROM ufs_classes t CROSS JOIN LATERAL regexp_split_to_table(t.docentes, ',') p(nome)
    WHERE t.niveis = 1 AND t.id_componente IS NOT NULL AND etl.normalized(p.nome) IS NOT NULL;

    INSERT INTO estrela.dim_departamento (sistema, codigo, nome)
    SELECT sistema, codigo, nome FROM (
        SELECT 'universidade' AS sistema, chave AS codigo, doc->>'nome' AS nome
        FROM university_records WHERE entidade = 'departamento'
        UNION ALL
        (SELECT DISTINCT ON (codigo) 'ufs', codigo, nome FROM (
            SELECT codigo, nome, 1 AS prioridade FROM ufs_units
            UNION ALL SELECT codigo, NULL, 2 FROM ufs_departments
            UNION ALL SELECT lotacao, nome_lotacao, 3 FROM ufs_teachers
        ) u WHERE codigo IS NOT NULL ORDER BY codigo, prioridade, nome)
    ) candidates
    ON CONFLICT (sistema, codigo) DO UPDATE SET nome = EXCLUDED.nome;

    INSERT INTO estrela.dim_disciplina (sistema, codigo_origem, codigo, nome, departamento_responsavel_codigo, cr_total)
    SELECT 'universidade', chave, chave, doc->>'nome',
           coalesce(doc->>'depto_responsavel', doc->>'deptoResponsavel'), (doc->>'creditos')::integer
    FROM university_records WHERE entidade = 'disciplina'
    UNION ALL SELECT 'ufs', c.id_componente, c.codigo, c.nome, d.codigo, c.cr_total
    FROM ufs_components c JOIN ufs_departments d USING (id_componente) WHERE c.nivel = 'G'
    ON CONFLICT (sistema, codigo_origem) DO UPDATE
      SET codigo = EXCLUDED.codigo, nome = EXCLUDED.nome,
          departamento_responsavel_codigo = EXCLUDED.departamento_responsavel_codigo, cr_total = EXCLUDED.cr_total;

    INSERT INTO estrela.dim_professor (sistema, codigo_origem, nome, jornada, formacao, departamento_lotacao_id)
    SELECT origem.sistema, origem.codigo, origem.nome, origem.jornada, origem.formacao, d.departamento_id
    FROM (
        SELECT 'universidade' AS sistema, p.chave AS codigo, u.doc->>'nome' AS nome,
               coalesce(p.doc->>'tipo_jornada_trabalho', p.doc->>'tipoJornadaTrabalho') AS jornada,
               p.doc->>'formacao' AS formacao, p.doc->>'departamento' AS lotacao
        FROM university_records p LEFT JOIN university_records u
          ON u.entidade = 'usuario' AND u.chave = p.doc->>'cpf'
        WHERE p.entidade = 'professor'
        UNION ALL
        SELECT 'ufs', codigo, nome, jornada, formacao, lotacao FROM ufs_teachers
        UNION ALL
        SELECT 'ufs', p.codigo, min(p.nome), NULL, NULL, NULL FROM ufs_class_teachers p
        WHERE NOT EXISTS (SELECT 1 FROM ufs_teachers d WHERE d.codigo = p.codigo)
        GROUP BY p.codigo
    ) origem
    LEFT JOIN estrela.dim_departamento d ON (d.sistema, d.codigo) = (origem.sistema, origem.lotacao)
    ON CONFLICT (sistema, codigo_origem) DO UPDATE
      SET nome = EXCLUDED.nome, jornada = EXCLUDED.jornada, formacao = EXCLUDED.formacao,
          departamento_lotacao_id = EXCLUDED.departamento_lotacao_id;

    INSERT INTO estrela.dim_semestre (ano, periodo)
    SELECT (doc->>'ano')::integer, (doc->>'semestre')::integer
    FROM university_records WHERE entidade = 'semestre'
    UNION
    SELECT ano::integer, periodo::integer FROM ufs_classes WHERE niveis = 1 AND id_componente IS NOT NULL
    ON CONFLICT (ano, periodo) DO NOTHING;

    CREATE TEMP TABLE new_facts ON COMMIT DROP AS
    WITH grades AS (
        SELECT coalesce(doc->>'id_turma', doc->>'idTurma') AS turma, (doc->>'nota')::numeric AS nota
        FROM university_records WHERE entidade = 'cursa'
    ), metrics AS (
        SELECT turma, count(*)::integer AS matriculados, avg(nota) AS media_notas,
               CASE WHEN count(nota) > 0 THEN count(*) FILTER (WHERE nota >= 5)::integer END AS aprovados,
               CASE WHEN count(nota) > 0 THEN count(*) FILTER (WHERE nota < 5)::integer END AS reprovados
        FROM grades GROUP BY turma
    )
    SELECT 'universidade'::text AS sistema, t.chave AS codigo_origem, t.origens, t.doc->>'numero' AS codigo_turma,
           NULL::text AS campus, di.disciplina_id, de.departamento_id AS departamento_responsavel_id,
           s.semestre_id, coalesce(m.matriculados, 0) AS matriculados, m.media_notas, m.aprovados, m.reprovados
    FROM university_records t
    JOIN university_records d ON d.entidade = 'disciplina' AND d.chave = coalesce(t.doc->>'cod_disc', t.doc->>'codDisc')
    JOIN estrela.dim_disciplina di ON di.sistema = 'universidade' AND di.codigo_origem = d.chave
    LEFT JOIN estrela.dim_departamento de ON de.sistema = 'universidade'
      AND de.codigo = coalesce(d.doc->>'depto_responsavel', d.doc->>'deptoResponsavel')
    LEFT JOIN estrela.dim_semestre s ON (s.ano, s.periodo) = ((t.doc->>'ano')::integer, (t.doc->>'semestre')::integer)
    LEFT JOIN metrics m ON m.turma = t.chave
    WHERE t.entidade = 'turma'
    UNION ALL
    SELECT 'ufs', t.chave, ARRAY['csv_ufs']::text[], t.codigo_turma, t.campus, di.disciplina_id, de.departamento_id,
           s.semestre_id, NULLIF(t.matriculados, '')::integer, NULL, NULL, NULL
    FROM ufs_classes t
    JOIN estrela.dim_disciplina di ON di.sistema = 'ufs' AND di.codigo_origem = t.id_componente
    JOIN estrela.dim_semestre s ON (s.ano, s.periodo) = (t.ano::integer, t.periodo::integer)
    LEFT JOIN ufs_departments ud ON ud.id_componente = t.id_componente
    LEFT JOIN estrela.dim_departamento de ON de.sistema = 'ufs' AND de.codigo = ud.codigo
    WHERE t.niveis = 1 AND t.id_componente IS NOT NULL;

    CREATE UNIQUE INDEX ON new_facts (sistema, codigo_origem);
    DELETE FROM estrela.turma_professor;
    DELETE FROM estrela.fato_turma f WHERE NOT EXISTS (
        SELECT 1 FROM new_facts n WHERE (n.sistema, n.codigo_origem) = (f.sistema, f.codigo_origem)
    );

    INSERT INTO estrela.fato_turma (sistema, codigo_origem, origens, codigo_turma, campus, disciplina_id,
        departamento_responsavel_id, semestre_id, matriculados, media_notas, aprovados, reprovados)
    SELECT sistema, codigo_origem, origens, codigo_turma, campus, disciplina_id,
        departamento_responsavel_id, semestre_id, matriculados, media_notas, aprovados, reprovados
    FROM new_facts
    ON CONFLICT (sistema, codigo_origem) DO UPDATE
      SET origens = EXCLUDED.origens, codigo_turma = EXCLUDED.codigo_turma, campus = EXCLUDED.campus,
          disciplina_id = EXCLUDED.disciplina_id, departamento_responsavel_id = EXCLUDED.departamento_responsavel_id,
          semestre_id = EXCLUDED.semestre_id, matriculados = EXCLUDED.matriculados, media_notas = EXCLUDED.media_notas,
          aprovados = EXCLUDED.aprovados, reprovados = EXCLUDED.reprovados;
    GET DIAGNOSTICS facts = ROW_COUNT;

    INSERT INTO estrela.turma_professor (turma_id, professor_id)
    SELECT f.turma_id, p.professor_id
    FROM (
        SELECT 'universidade' AS sistema, coalesce(doc->>'id_turma', doc->>'idTurma') AS turma,
               coalesce(doc->>'mat_professor', doc->>'matProfessor') AS professor
        FROM university_records WHERE entidade = 'leciona'
        UNION ALL SELECT 'ufs', chave, codigo FROM ufs_class_teachers
    ) link
    JOIN estrela.fato_turma f ON (f.sistema, f.codigo_origem) = (link.sistema, link.turma)
    JOIN estrela.dim_professor p ON (p.sistema, p.codigo_origem) = (link.sistema, link.professor)
    ON CONFLICT DO NOTHING;

    INSERT INTO estrela.carga (run_id, linhas_postgres, linhas_mongodb, turmas_ufs_lidas,
        turmas_ufs_sem_nivel, turmas_ufs_outros_niveis, fatos_publicados)
    SELECT load_id, (SELECT count(*) FROM university_snapshot WHERE fonte = 'postgres'),
           (SELECT count(*) FROM university_snapshot WHERE fonte = 'mongodb'),
           count(*), count(*) FILTER (WHERE niveis <> 1),
           count(*) FILTER (WHERE niveis = 1 AND id_componente IS NULL), facts
    FROM ufs_classes;

    DELETE FROM etl.universidade WHERE run_id = token;
    DELETE FROM etl.unidade WHERE run_id = token;
    DELETE FROM etl.docente WHERE run_id = token;
    DELETE FROM etl.componente WHERE run_id = token;
    DELETE FROM etl.turma WHERE run_id = token;
    RETURN facts;
END;
$$;

REVOKE EXECUTE ON FUNCTION etl.publish(uuid) FROM PUBLIC;
