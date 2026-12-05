import { query, one, pool } from '../db.js';
import { exigirAdmin } from '../auth.js';
import { calcularClassificacao, COLUNAS_AJUSTE, mesclarAjuste, rotuloColunaAjuste } from '../classificacao.js';

function semDetalheDeAjuste(tabela) {
  return tabela.map(({ calculado, ajustes, ...resto }) => resto);
}

/** Tabela da fase de liga com os 7 critérios de desempate e os ajustes manuais aplicados. */
export async function tabelaClassificacao({ incluirAjustes = false } = {}) {
  const [times, partidas, cartoes, ajustes] = await Promise.all([
    query('SELECT id, nome, slug, cor, escudo_url, desempate_manual FROM times'),
    query(
      `SELECT p.id, p.time_casa_id, p.time_fora_id, p.gols_casa, p.gols_fora, p.status
       FROM partidas p JOIN rodadas r ON r.id = p.rodada_id
       WHERE r.fase = 'LIGA' AND p.status = 'ENCERRADA'`
    ),
    query(
      `SELECT c.time_id, c.tipo
       FROM cartoes_partida c
       JOIN partidas p ON p.id = c.partida_id
       JOIN rodadas r ON r.id = p.rodada_id
       WHERE r.fase = 'LIGA'`
    ),
    query(`SELECT time_id, ${COLUNAS_AJUSTE.join(', ')} FROM classificacao_ajustes`),
  ]);
  const tabela = calcularClassificacao({ times, partidas, cartoes, ajustes });
  return incluirAjustes ? tabela : semDetalheDeAjuste(tabela);
}

async function gravarAjustes(planos) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    for (const plano of planos) {
      const { rows } = await client.query('SELECT * FROM classificacao_ajustes WHERE time_id = $1', [plano.timeId]);
      const mescla = mesclarAjuste(rows[0] ?? null, plano.campos);
      if (!mescla.ok) throw Object.assign(new Error(`Valor inválido para ${rotuloColunaAjuste(mescla.coluna)}.`), { statusCode: 400 });
      if (!mescla.ajuste) {
        await client.query('DELETE FROM classificacao_ajustes WHERE time_id = $1', [plano.timeId]);
        continue;
      }
      const valores = COLUNAS_AJUSTE.map((c) => mescla.ajuste[c]);
      await client.query(
        `INSERT INTO classificacao_ajustes (time_id, ${COLUNAS_AJUSTE.join(', ')})
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
         ON CONFLICT (time_id) DO UPDATE SET
           pontos = EXCLUDED.pontos,
           jogos = EXCLUDED.jogos,
           vitorias = EXCLUDED.vitorias,
           empates = EXCLUDED.empates,
           derrotas = EXCLUDED.derrotas,
           gols_pro = EXCLUDED.gols_pro,
           gols_contra = EXCLUDED.gols_contra,
           saldo = EXCLUDED.saldo`,
        [plano.timeId, ...valores]
      );
    }
    await client.query('COMMIT');
  } catch (erro) {
    await client.query('ROLLBACK');
    throw erro;
  } finally {
    client.release();
  }
}

export default async function rotasClassificacao(app) {
  app.get('/', async () => tabelaClassificacao());

  /** Detalhe dos ajustes manuais. Só o admin vê o que é calculado e o que foi digitado. */
  app.get('/ajustes', { preHandler: exigirAdmin }, async () => tabelaClassificacao({ incluirAjustes: true }));

  /**
   * Fixa ou limpa colunas da classificação, uma a uma.
   * Corpo: { ajustes: [{ time_id, pontos?, jogos?, vitorias?, empates?, derrotas?, gols_pro?, gols_contra?, saldo? }] }
   * Número grava só aquela coluna. null ou "" volta ao cálculo dos jogos. Coluna omitida não muda.
   */
  app.put('/ajustes', { preHandler: exigirAdmin }, async (request, reply) => {
    const { ajustes } = request.body ?? {};
    if (!Array.isArray(ajustes) || ajustes.length === 0) {
      return reply.code(400).send({ erro: 'Informe o ajuste de ao menos um time.' });
    }

    const planos = [];
    for (const item of ajustes) {
      const timeId = Number(item?.time_id);
      if (!Number.isInteger(timeId)) return reply.code(400).send({ erro: 'Informe o time de cada ajuste.' });
      const campos = {};
      for (const col of COLUNAS_AJUSTE) {
        if (item && Object.prototype.hasOwnProperty.call(item, col)) campos[col] = item[col];
      }
      if (Object.keys(campos).length === 0) {
        return reply.code(400).send({ erro: 'Informe a coluna que deseja ajustar.' });
      }
      const previa = mesclarAjuste(null, campos);
      if (!previa.ok) {
        return reply.code(400).send({
          erro: `Valor inválido para ${rotuloColunaAjuste(previa.coluna)}. Use um inteiro entre -9999 e 9999, ou vazio para voltar ao automático.`,
        });
      }
      planos.push({ timeId, campos });
    }

    for (const plano of planos) {
      const time = await one('SELECT id FROM times WHERE id = $1', [plano.timeId]);
      if (!time) return reply.code(404).send({ erro: 'Time não encontrado.' });
    }

    await gravarAjustes(planos);
    return tabelaClassificacao({ incluirAjustes: true });
  });

  /**
   * Define a posição de desempate da Comissão (sorteio) para empate total.
   * Corpo: { posicoes: [{ time_id, desempate_manual }] } — número menor = melhor; null limpa.
   */
  app.put('/desempate', { preHandler: exigirAdmin }, async (request, reply) => {
    const { posicoes } = request.body ?? {};
    if (!Array.isArray(posicoes)) return reply.code(400).send({ erro: 'Informe a lista de posições.' });

    for (const p of posicoes) {
      const valor = p.desempate_manual;
      if (valor !== null && !(Number.isInteger(valor) && valor > 0)) {
        return reply.code(400).send({ erro: 'A posição de desempate precisa ser um número inteiro positivo.' });
      }
    }
    for (const p of posicoes) {
      await query('UPDATE times SET desempate_manual = $2 WHERE id = $1', [p.time_id, p.desempate_manual]);
    }
    return tabelaClassificacao();
  });
}
