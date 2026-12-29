"use strict";

const { test, mock } = require("node:test");
const assert = require("node:assert/strict");

const env = require("../config/env");
const avaliacaoMensalRepository = require("../repositories/avaliacaoMensal.repository");
const { iniciarAgendador } = require("./gerador-avaliacao-mensal");

// docs/adr/0032: o HML tem os dados da produção - com o job ligado, geraria os
// Acompanhamentos de todos os alunos outra vez, gastando Gemini.
test("ACOMPANHAMENTO_MENSAL_JOB_ATIVO=false não roda o ciclo no boot; ligado, roda", (t) => {
  const listar = mock.method(avaliacaoMensalRepository, "listarAlunosAtivos", async () => []);
  const original = env.acompanhamentoMensal.jobAtivo;
  t.after(() => {
    env.acompanhamentoMensal.jobAtivo = original;
    mock.restoreAll();
  });

  env.acompanhamentoMensal.jobAtivo = false;
  iniciarAgendador();
  assert.equal(listar.mock.callCount(), 0);

  env.acompanhamentoMensal.jobAtivo = true;
  iniciarAgendador();
  assert.equal(listar.mock.callCount(), 1);
});
