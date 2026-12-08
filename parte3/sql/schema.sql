BEGIN;

CREATE SCHEMA IF NOT EXISTS estrela;
CREATE SCHEMA IF NOT EXISTS etl;

CREATE TABLE IF NOT EXISTS estrela.dim_departamento (
    departamento_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sistema text NOT NULL,
    codigo text NOT NULL,
    nome text,
    UNIQUE (sistema, codigo)
);

CREATE TABLE IF NOT EXISTS estrela.dim_professor (
    professor_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sistema text NOT NULL,
    codigo_origem text NOT NULL,
    nome text,
    jornada text,
    formacao text,
    departamento_lotacao_id bigint REFERENCES estrela.dim_departamento,
    UNIQUE (sistema, codigo_origem)
);

CREATE TABLE IF NOT EXISTS estrela.dim_disciplina (
    disciplina_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sistema text NOT NULL,
    codigo_origem text NOT NULL,
    codigo text NOT NULL,
    nome text,
    departamento_responsavel_codigo text,
    cr_total integer CHECK (cr_total >= 0),
    UNIQUE (sistema, codigo_origem)
);

CREATE TABLE IF NOT EXISTS estrela.dim_semestre (
    semestre_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    ano integer NOT NULL,
    periodo integer NOT NULL,
    UNIQUE (ano, periodo)
);

CREATE TABLE IF NOT EXISTS estrela.fato_turma (
    turma_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    sistema text NOT NULL,
    codigo_origem text NOT NULL,
    origens text[] NOT NULL,
    codigo_turma text,
    campus text,
    disciplina_id bigint NOT NULL REFERENCES estrela.dim_disciplina,
    departamento_responsavel_id bigint REFERENCES estrela.dim_departamento,
    semestre_id bigint REFERENCES estrela.dim_semestre,
    matriculados integer CHECK (matriculados >= 0),
    media_notas numeric,
    aprovados integer CHECK (aprovados >= 0),
    reprovados integer CHECK (reprovados >= 0),
    UNIQUE (sistema, codigo_origem),
    CHECK (aprovados + reprovados <= matriculados)
);

CREATE TABLE IF NOT EXISTS estrela.turma_professor (
    turma_id bigint REFERENCES estrela.fato_turma ON DELETE CASCADE,
    professor_id bigint REFERENCES estrela.dim_professor,
    PRIMARY KEY (turma_id, professor_id)
);

CREATE INDEX IF NOT EXISTS fato_turma_semestre ON estrela.fato_turma (semestre_id);
CREATE INDEX IF NOT EXISTS fato_turma_disciplina ON estrela.fato_turma (disciplina_id);
CREATE INDEX IF NOT EXISTS turma_professor_professor ON estrela.turma_professor (professor_id);

CREATE TABLE IF NOT EXISTS estrela.carga (
    run_id uuid PRIMARY KEY,
    concluida_em timestamptz NOT NULL DEFAULT clock_timestamp(),
    linhas_postgres bigint NOT NULL,
    linhas_mongodb bigint NOT NULL,
    turmas_ufs_lidas bigint NOT NULL,
    turmas_ufs_sem_nivel bigint NOT NULL,
    turmas_ufs_outros_niveis bigint NOT NULL,
    fatos_publicados bigint NOT NULL
);

CREATE TABLE IF NOT EXISTS etl.universidade (
    run_id text NOT NULL,
    fonte text NOT NULL,
    payload text NOT NULL
);
CREATE TABLE IF NOT EXISTS etl.unidade (
    run_id text NOT NULL,
    sigla text, sigla_academica text, nome text
);
CREATE TABLE IF NOT EXISTS etl.docente (
    run_id text NOT NULL,
    nome text, jornada text, formacao text, lotacao text
);
CREATE TABLE IF NOT EXISTS etl.componente (
    run_id text NOT NULL,
    id_componente text, nivel text, codigo text, nome text, departamento text, cr_total text
);
CREATE TABLE IF NOT EXISTS etl.turma (
    run_id text NOT NULL,
    componente text, codigo_componente text, codigo_turma text, campus text, local_turma text,
    ano text, periodo text, data_inicio text, data_fim text, docentes text, horario text,
    matriculados text, tipo text, situacao text, modalidade text
);

CREATE INDEX IF NOT EXISTS universidade_run ON etl.universidade (run_id);
CREATE INDEX IF NOT EXISTS unidade_run ON etl.unidade (run_id);
CREATE INDEX IF NOT EXISTS docente_run ON etl.docente (run_id);
CREATE INDEX IF NOT EXISTS componente_run ON etl.componente (run_id);
CREATE INDEX IF NOT EXISTS turma_run ON etl.turma (run_id);

COMMIT;
