-- Execute com o proprietário das tabelas, após criar o login com senha fora deste arquivo.
BEGIN;
GRANT USAGE ON SCHEMA estrela, etl TO universidade_etl;
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA estrela, etl TO universidade_etl;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA estrela TO universidade_etl;
GRANT EXECUTE ON FUNCTION etl.publish(uuid) TO universidade_etl;
COMMIT;
