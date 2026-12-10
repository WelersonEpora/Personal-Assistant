import { test } from 'node:test'
import assert from 'node:assert/strict'
import {
  propostaParaRascunho,
  confiancasDaProposta,
  DERIVADAS,
  numeroDigitado,
  pollockPadraoAplica,
  problemasDasMedidas
} from './avaliacaoFisica.js'

// docs/adr/0018 - a proposta da IA vira o rascunho que o formulário de
// avaliação física hidrata na tela de revisão.

test('propostaParaRascunho: sem dataFallback, usa data_ouvida; mapeia observacoes e medidas', () => {
  const r = propostaParaRascunho({
    data_ouvida: '2026-08-28',
    observacoes: 'aluno bem disposto',
    medidas: [
      { metrica_codigo: 'peso', metodo: 'direto', valor: 78.4, principal: true, confianca: 'alta' },
      { metrica_codigo: 'percentual_gordura', metodo: 'pollock_7', valor: 18, principal: true, confianca: 'media' }
    ]
  })
  assert.equal(r.data, '2026-08-28')
  assert.equal(r.observacoes, 'aluno bem disposto')
  assert.deepEqual(r.medidas, [
    { metrica_codigo: 'peso', metodo: 'direto', valor: 78.4, principal: true },
    { metrica_codigo: 'percentual_gordura', metodo: 'pollock_7', valor: 18, principal: true }
  ])
})

test('DERIVADAS espelha as métricas calculadas pelo service (imc, rcq, massa gorda/magra, densidade)', () => {
  assert.deepEqual([...DERIVADAS].sort(), ['densidade_corporal', 'imc', 'massa_gorda', 'massa_magra', 'rcq'])
})

test('propostaParaRascunho: descarta derivadas (incl. massa gorda/magra) e valores não positivos', () => {
  const r = propostaParaRascunho({
    medidas: [
      { metrica_codigo: 'imc', valor: 24.5 },
      { metrica_codigo: 'rcq', valor: 0.86 },
      { metrica_codigo: 'massa_gorda', valor: 14.1 },
      { metrica_codigo: 'massa_magra', valor: 64.3 },
      { metrica_codigo: 'altura', valor: 0 },
      { metrica_codigo: 'peso', valor: 80 }
    ]
  })
  assert.deepEqual(
    r.medidas.map((m) => m.metrica_codigo),
    ['peso']
  )
})

test('propostaParaRascunho: payload vazio devolve rascunho vazio utilizável', () => {
  const r = propostaParaRascunho()
  assert.deepEqual(r, { data: '', observacoes: '', medidas: [] })
})

test('propostaParaRascunho: metodo ausente vira "direto"', () => {
  const r = propostaParaRascunho({ medidas: [{ metrica_codigo: 'perimetro_cintura', valor: 84 }] })
  assert.equal(r.medidas[0].metodo, 'direto')
})

test('propostaParaRascunho: a data do atendimento do Registro sempre ganha de data_ouvida (docs/adr/0019)', () => {
  assert.equal(propostaParaRascunho({}, '2026-08-20').data, '2026-08-20')
  // mesmo com data_ouvida explícita, o dataFallback (data_atendimento) prevalece
  assert.equal(propostaParaRascunho({ data_ouvida: '2026-08-18' }, '2026-08-20').data, '2026-08-20')
  // sem dataFallback, cai para data_ouvida
  assert.equal(propostaParaRascunho({ data_ouvida: '2026-08-18' }).data, '2026-08-18')
})

test('confiancasDaProposta: mapeia confiança/trecho por metrica_codigo', () => {
  const mapa = confiancasDaProposta({
    medidas: [
      { metrica_codigo: 'peso', valor: 78.4, confianca: 'alta', trecho_origem: 'pesa setenta e oito quatro' },
      { metrica_codigo: 'dobra_subescapular', valor: 12, confianca: 'baixa', trecho_origem: 'acho que uns doze' }
    ]
  })
  assert.deepEqual(mapa, {
    peso: { confianca: 'alta', trecho_origem: 'pesa setenta e oito quatro' },
    dobra_subescapular: { confianca: 'baixa', trecho_origem: 'acho que uns doze' }
  })
})

test('confiancasDaProposta: ignora medida sem metrica_codigo/confianca; payload vazio devolve mapa vazio', () => {
  assert.deepEqual(confiancasDaProposta(), {})
  assert.deepEqual(confiancasDaProposta({ medidas: [{ valor: 10 }, { metrica_codigo: 'altura', valor: 178 }] }), {})
})

// Número digitado no celular: vírgula decimal não pode sumir (caso do campo
// <input type=number> do Chrome Android, que devolvia vazio para "15,3").
test('numeroDigitado: aceita vírgula e ponto; vazio é null; texto inválido é NaN', () => {
  assert.equal(numeroDigitado('15,3'), 15.3)
  assert.equal(numeroDigitado('15.3'), 15.3)
  assert.equal(numeroDigitado(' 60,1 '), 60.1)
  assert.equal(numeroDigitado('13'), 13)
  assert.equal(numeroDigitado(',5'), 0.5)
  assert.equal(numeroDigitado(72.5), 72.5)
  assert.equal(numeroDigitado(''), null)
  assert.equal(numeroDigitado(null), null)
  assert.equal(numeroDigitado(undefined), null)
  assert.ok(Number.isNaN(numeroDigitado('abc')))
  assert.ok(Number.isNaN(numeroDigitado('1,2,3')))
  assert.ok(Number.isNaN(numeroDigitado('-5')))
})

test('pollockPadraoAplica: só a partir de 17 anos (idade desconhecida não bloqueia)', () => {
  assert.equal(pollockPadraoAplica(14), false)
  assert.equal(pollockPadraoAplica(16), false)
  assert.equal(pollockPadraoAplica(17), true)
  assert.equal(pollockPadraoAplica(40), true)
  assert.equal(pollockPadraoAplica(null), true)
})

test('problemasDasMedidas: protocolo digitado sem valor não some em silêncio', () => {
  const p = problemasDasMedidas({
    multi: { percentual_gordura: [{ metodo: 'slaughter', valor: '', principal: true }], vo2max: [] }
  })
  assert.equal(p.length, 1)
  assert.match(p[0], /Informe o valor/)
  assert.match(p[0], /Slaughter/)
})

test('problemasDasMedidas: vírgula é válida; texto e zero não', () => {
  assert.deepEqual(
    problemasDasMedidas({
      valores: { peso: '60,1', altura: '' },
      multi: { percentual_gordura: [{ metodo: 'slaughter', valor: '15,3' }] }
    }),
    []
  )
  const p = problemasDasMedidas({ valores: { peso: 'sessenta', altura: '0' }, rotuloMetrica: (c) => c.toUpperCase() })
  assert.equal(p.length, 2)
  assert.match(p[0], /^PESO/)
  assert.match(p[1], /^ALTURA/)
})

test('problemasDasMedidas: Pollock 7 calculado para menor de 17 bloqueia; para adulto, não', () => {
  const multi = { percentual_gordura: [{ metodo: 'pollock_7', valor: '', calcular: true }] }
  const menor = problemasDasMedidas({ multi, idade: 14 })
  assert.equal(menor.length, 1)
  assert.match(menor[0], /17 anos/)
  assert.deepEqual(problemasDasMedidas({ multi, idade: 30 }), [])
  // idade desconhecida (cadastro incompleto) só avisa no formulário - não bloqueia
  assert.deepEqual(problemasDasMedidas({ multi, idade: null }), [])
})
