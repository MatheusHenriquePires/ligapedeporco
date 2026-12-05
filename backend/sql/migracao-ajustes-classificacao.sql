-- Ajustes manuais da classificação, uma coluna por vez.
-- Idempotente: pode rodar quantas vezes quiser, não apaga placares nem times.
-- NULL em uma coluna = usar o valor calculado pelos jogos.

CREATE TABLE IF NOT EXISTS classificacao_ajustes (
  time_id      INTEGER PRIMARY KEY REFERENCES times(id) ON DELETE CASCADE,
  pontos       INTEGER,
  jogos        INTEGER,
  vitorias     INTEGER,
  empates      INTEGER,
  derrotas     INTEGER,
  gols_pro     INTEGER,
  gols_contra  INTEGER,
  saldo        INTEGER
);

-- Coluna preenchida em classificacao_ajustes substitui só aquele número.
CREATE OR REPLACE VIEW classificacao AS
WITH resultados AS (
  SELECT p.time_casa_id AS time_id, p.gols_casa AS pro, p.gols_fora AS contra
  FROM partidas p JOIN rodadas r ON r.id = p.rodada_id
  WHERE p.status = 'ENCERRADA' AND r.fase = 'LIGA'
  UNION ALL
  SELECT p.time_fora_id AS time_id, p.gols_fora AS pro, p.gols_casa AS contra
  FROM partidas p JOIN rodadas r ON r.id = p.rodada_id
  WHERE p.status = 'ENCERRADA' AND r.fase = 'LIGA'
)
SELECT
  t.id            AS time_id,
  t.nome,
  t.slug,
  t.cor,
  t.escudo_url,
  COALESCE(a.jogos, COUNT(r.time_id)::int)                                              AS jogos,
  COALESCE(a.vitorias, COALESCE(SUM(CASE WHEN r.pro > r.contra THEN 1 ELSE 0 END), 0)::int) AS vitorias,
  COALESCE(a.empates, COALESCE(SUM(CASE WHEN r.pro = r.contra THEN 1 ELSE 0 END), 0)::int) AS empates,
  COALESCE(a.derrotas, COALESCE(SUM(CASE WHEN r.pro < r.contra THEN 1 ELSE 0 END), 0)::int) AS derrotas,
  COALESCE(a.gols_pro, COALESCE(SUM(r.pro), 0)::int)                                        AS gols_pro,
  COALESCE(a.gols_contra, COALESCE(SUM(r.contra), 0)::int)                                  AS gols_contra,
  COALESCE(a.saldo, COALESCE(SUM(r.pro) - SUM(r.contra), 0)::int)                           AS saldo,
  COALESCE(a.pontos, COALESCE(SUM(CASE WHEN r.pro > r.contra THEN 3 WHEN r.pro = r.contra THEN 1 ELSE 0 END), 0)::int) AS pontos
FROM times t
LEFT JOIN resultados r ON r.time_id = t.id
LEFT JOIN classificacao_ajustes a ON a.time_id = t.id
GROUP BY t.id, a.jogos, a.vitorias, a.empates, a.derrotas, a.gols_pro, a.gols_contra, a.saldo, a.pontos;
