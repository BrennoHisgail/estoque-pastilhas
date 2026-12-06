-- Consultas para mostrar, direto no banco, o que foi gravado pela API.
-- Usadas na demonstracao e nos prints do relatorio.
--
-- Dentro do EC2 do banco:
--     sudo -u postgres psql -d estoque -f consultas-evidencia.sql
-- Ou uma consulta so:
--     sudo -u postgres psql -d estoque -c "SELECT ... ;"

\echo '== Tabelas criadas pelo Flyway (versao de cada migration)'
SELECT version, description, installed_on, success
  FROM flyway_schema_history
 ORDER BY installed_rank;

\echo '== Ultimas pastilhas cadastradas'
SELECT id, codigo, descricao, categoria, saldo_atual, nivel_minimo, ativo, criado_em
  FROM pastilha
 ORDER BY id DESC
 LIMIT 5;

\echo '== Ultimas movimentacoes, com a pastilha e quem lancou'
SELECT m.id, p.codigo, m.tipo, m.quantidade, m.saldo_apos, u.email AS responsavel, m.data_hora
  FROM movimentacao m
  JOIN pastilha p ON p.id = m.pastilha_id
  LEFT JOIN usuario u ON u.id = m.usuario_id
 ORDER BY m.id DESC
 LIMIT 5;

\echo '== Totais'
SELECT (SELECT count(*) FROM pastilha)     AS pastilhas,
       (SELECT count(*) FROM movimentacao) AS movimentacoes,
       (SELECT count(*) FROM usuario)      AS usuarios;

\echo '== Conexoes abertas pela aplicacao (IP de cada instancia do Beanstalk)'
SELECT client_addr, usename, datname, state, count(*)
  FROM pg_stat_activity
 WHERE datname = 'estoque' AND client_addr IS NOT NULL
 GROUP BY client_addr, usename, datname, state;
