SELECT * FROM estrela.carga ORDER BY concluida_em DESC LIMIT 1;

SELECT t.sistema, s.ano, s.periodo, count(*) AS turmas, sum(t.matriculados) AS matriculados,
       count(t.media_notas) AS turmas_com_notas, sum(t.aprovados) AS aprovados, sum(t.reprovados) AS reprovados
FROM estrela.fato_turma t
LEFT JOIN estrela.dim_semestre s USING (semestre_id)
GROUP BY t.sistema, s.ano, s.periodo
ORDER BY t.sistema, s.ano, s.periodo;

SELECT t.codigo_turma, d.codigo AS disciplina, d.nome, dep.nome AS departamento, s.ano, s.periodo,
       t.matriculados, t.media_notas, t.aprovados, t.reprovados, t.origens,
       ARRAY(SELECT p.nome FROM estrela.turma_professor tp
             JOIN estrela.dim_professor p USING (professor_id)
             WHERE tp.turma_id = t.turma_id ORDER BY p.nome) AS professores
FROM estrela.fato_turma t
JOIN estrela.dim_disciplina d USING (disciplina_id)
LEFT JOIN estrela.dim_departamento dep ON dep.departamento_id = t.departamento_responsavel_id
LEFT JOIN estrela.dim_semestre s USING (semestre_id)
WHERE t.sistema = 'universidade'
ORDER BY t.codigo_origem::integer
LIMIT 10;
