-- Liga Pé de Porco :: esquema do banco
DROP TABLE IF EXISTS classificacao_ajustes CASCADE;
DROP TABLE IF EXISTS configuracoes CASCADE;
DROP TABLE IF EXISTS cartoes_partida CASCADE;
DROP TABLE IF EXISTS gols_partida CASCADE;
DROP TABLE IF EXISTS partidas CASCADE;
DROP TABLE IF EXISTS jogadores CASCADE;
DROP TABLE IF EXISTS rodadas CASCADE;
DROP TABLE IF EXISTS times CASCADE;
DROP TABLE IF EXISTS patrocinadores CASCADE;
DROP TABLE IF EXISTS admins CASCADE;

CREATE TABLE admins (
  id            SERIAL PRIMARY KEY,
  nome          TEXT NOT NULL,
  usuario       TEXT NOT NULL UNIQUE,
  senha_hash    TEXT NOT NULL,
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE times (
  id            SERIAL PRIMARY KEY,
  nome          TEXT NOT NULL UNIQUE,
  slug          TEXT NOT NULL UNIQUE,
  apelido       TEXT,
  presidente    TEXT,
  tecnico       TEXT,
  cor           TEXT NOT NULL DEFAULT '#E8B33D',
  escudo_url    TEXT,
  descricao     TEXT,
  desempate_manual INTEGER,                         -- posicao definida pela Comissao em empate total (menor = melhor)
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE jogadores (
  id            SERIAL PRIMARY KEY,
  time_id       INTEGER REFERENCES times(id) ON DELETE SET NULL,
  nome          TEXT NOT NULL,
  apelido       TEXT,
  posicao       TEXT NOT NULL DEFAULT 'LINHA',   -- GOLEIRO | LINHA | ALA | FIXO | PIVO
  numero        INTEGER,
  idade         INTEGER,
  foto_url      TEXT,
  gols          INTEGER NOT NULL DEFAULT 0,
  assistencias  INTEGER NOT NULL DEFAULT 0,
  cartoes       INTEGER NOT NULL DEFAULT 0,
  destaque      BOOLEAN NOT NULL DEFAULT false,
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE rodadas (
  id            SERIAL PRIMARY KEY,
  numero        INTEGER NOT NULL UNIQUE,
  nome          TEXT,
  data          DATE,
  local         TEXT,
  status        TEXT NOT NULL DEFAULT 'AGENDADA', -- AGENDADA | EM_ANDAMENTO | ENCERRADA
  fase          TEXT NOT NULL DEFAULT 'LIGA',      -- LIGA | SEMIFINAL | FINAL
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE partidas (
  id            SERIAL PRIMARY KEY,
  rodada_id     INTEGER NOT NULL REFERENCES rodadas(id) ON DELETE CASCADE,
  time_casa_id  INTEGER NOT NULL REFERENCES times(id) ON DELETE CASCADE,
  time_fora_id  INTEGER NOT NULL REFERENCES times(id) ON DELETE CASCADE,
  gols_casa     INTEGER,
  gols_fora     INTEGER,
  horario       TIMESTAMPTZ,
  ordem         INTEGER,                          -- ordem do jogo dentro da rodada (1, 2, 3...)
  status        TEXT NOT NULL DEFAULT 'AGENDADA', -- AGENDADA | AO_VIVO | ENCERRADA
  vencedor_id   INTEGER REFERENCES times(id) ON DELETE SET NULL, -- só usado em empate de mata-mata
  decisao       TEXT,                              -- PENALTIS | null
  penaltis_casa INTEGER,
  penaltis_fora INTEGER,
  CHECK (time_casa_id <> time_fora_id)
);

CREATE TABLE gols_partida (
  id            SERIAL PRIMARY KEY,
  partida_id    INTEGER NOT NULL REFERENCES partidas(id) ON DELETE CASCADE,
  jogador_id    INTEGER NOT NULL REFERENCES jogadores(id) ON DELETE CASCADE,
  time_id       INTEGER NOT NULL REFERENCES times(id) ON DELETE CASCADE,
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE cartoes_partida (
  id            SERIAL PRIMARY KEY,
  partida_id    INTEGER NOT NULL REFERENCES partidas(id) ON DELETE CASCADE,
  time_id       INTEGER NOT NULL REFERENCES times(id) ON DELETE CASCADE,
  jogador_id    INTEGER REFERENCES jogadores(id) ON DELETE SET NULL,
  tipo          TEXT NOT NULL CHECK (tipo IN ('AMARELO','VERMELHO')),
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_cartoes_partida_partida ON cartoes_partida(partida_id);
CREATE INDEX idx_jogadores_time ON jogadores(time_id);
CREATE INDEX idx_partidas_rodada ON partidas(rodada_id);
CREATE INDEX idx_gols_partida_partida ON gols_partida(partida_id);

-- Ajuste manual da classificação. NULL em uma coluna = usar o valor calculado pelos jogos.
-- Cada coluna é independente: mudar o saldo não recalcula gols nem pontos.
CREATE TABLE classificacao_ajustes (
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

-- Classificação da fase de liga (semifinal e final não entram).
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

CREATE TABLE IF NOT EXISTS patrocinadores (
  id            SERIAL PRIMARY KEY,
  nome          TEXT NOT NULL,
  instagram     TEXT,
  logo_url      TEXT,
  categoria     TEXT NOT NULL DEFAULT 'APOIADOR',   -- MASTER | OURO | APOIADOR
  ordem         INTEGER NOT NULL DEFAULT 0,
  criado_em     TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Configuracoes simples (ex.: data da Grande Final)
CREATE TABLE IF NOT EXISTS configuracoes (
  chave         TEXT PRIMARY KEY,
  valor         TEXT
);
INSERT INTO configuracoes (chave, valor) VALUES ('final_data', '2026-12-14') ON CONFLICT (chave) DO NOTHING;
