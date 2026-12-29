# Personal Assistant — Memória do Projeto

## O que é o Personal Assistant

Aplicação para ajudar Personal Trainers a reduzir o trabalho operacional de
preenchimento de informações. O personal fala (ou digita) o que aconteceu
no treino/avaliação de um aluno; a IA transcreve, interpreta e estrutura os
dados; o personal revisa e confirma. Nunca o contrário — a IA nunca decide
sozinha o que vira dado oficial.

Fluxo central do produto:

```text
Personal → inicia um Registro → adiciona áudios e/ou textos → finaliza
  → sincronização → IA interpreta → dados estruturados
  → personal revisa → confirma → sistema persiste
```

## Conceito de Registro (não usar "Bloco")

**Registro** é a unidade de contexto do produto — um agrupador de quantas
entradas (áudio e/ou texto) o personal quiser capturar, processadas em
conjunto pela IA. "Bloco" foi o nome usado durante o protótipo; está
descontinuado. Nunca reintroduzir esse termo em código, UI ou documentação
novos.

- Fluxo: **iniciar Registro → adicionar entradas → finalizar Registro.**
  Depois de finalizado, o Registro não é mais editável no cliente.
- `registro.id` é **gerado no cliente** (`crypto.randomUUID()`) no momento
  de iniciar — é a chave de idempotência de toda a sincronização.
- Estados **locais** (só no dispositivo, nunca no servidor): `em_andamento`
  (rascunho, ainda sendo editado — ver docs/adr/0012), `local`,
  `aguardando_sincronizacao`, `sincronizando`.
- Estados de **servidor** (`registro.status`): `recebido → transcrevendo →
  interpretando → aguardando_revisao → confirmado` (+ `erro_transcricao` /
  `erro_interpretacao`, retomáveis).
- O personal pode ter **um Registro `em_andamento` por aluno ao mesmo
  tempo** (ex.: atendimento em família) — cada entrada (texto ou áudio) é
  persistida no IndexedDB assim que capturada, não só ao finalizar (ver
  docs/adr/0012-registros-em-andamento-simultaneos.md).

Detalhes e alternativas consideradas: `docs/adr/0002-conceito-de-registro.md`.

## Glossário de tela (nome visível × nome no código)

Regra: o que vai para o aluno tem nome de entrega; o que fica só com o personal
tem nome de ferramenta. "Avaliação" na tela é **só** Avaliação Física. Os nomes
de código (tabelas, rotas, componentes, ADRs) não mudam — o glossário vale para
textos de UI, PDF e mensagens de erro que chegam à tela.

| Na tela | No código | Observação |
|---|---|---|
| **Acompanhamento Mensal** | `avaliacao_mensal` | único item enviado ao aluno (PDF, ADR-0023). Nunca "avaliação mensal", "análise mensal" ou só "mensal" |
| **Análise intermediária de IA** | `analise_sob_demanda` | só o personal vê; forma curta "análise intermediária" em contadores/textos repetidos e "Nova análise de IA" no botão (nome completo no `title`) |
| **Observação do personal** | `avaliacao_personal` | nunca "avaliação do personal"/"sua avaliação" |
| **Comentário do personal** | `revisao_avaliacao_mensal.comentario` | o que o aluno lê no PDF |
| **Avaliação Física** | `avaliacao_fisica*` | o único uso de "avaliação" na UI |
| **Linha do Tempo** (aba do aluno) | aba `acompanhamento`, `AcompanhamentoAluno.vue` | reúne os itens acima mês a mês; não chamar a aba de "Acompanhamento" |

## Funcionamento offline (celular)

O app de captura funciona 100% offline: abrir, selecionar aluno, iniciar
Registro, gravar áudio, adicionar texto, finalizar — tudo sem rede. Dados
ficam em IndexedDB (metadados do Registro + Blob de áudio bruto em stores
separados). **Nenhuma transcrição acontece no dispositivo** — só depois da
sincronização, na nuvem.

Sincronização: fila própria baseada no status local dos Registros (sem
Background Sync do navegador), um Registro por requisição
(`multipart/form-data`, atômico), idempotente pelo `registro.id`. Ver
`docs/adr/0004-armazenamento-offline-cliente.md` e
`docs/adr/0005-estrategia-sincronizacao.md`.

## Processamento de IA

Depois de sincronizado, o pipeline roda **fora** do ciclo da requisição
HTTP (fila em processo, `docs/adr/0009-processamento-assincrono-em-
processo.md`):

```text
Registro (áudios + textos, na ordem de captura)
  → transcrição de cada áudio (Gemini)
  → contexto consolidado (texto + transcrições, ordem original)
  → interpretação (Gemini, saída estruturada)
  → resultado_ia (proposta, NUNCA dado oficial)
```

Provedor: **Google Gemini** (`@google/genai`) para os dois passos —
transcrição e interpretação — decisão registrada em
`docs/adr/0006-provedor-ia-gemini.md` (a API do Claude não aceita áudio como
entrada). O prompt de interpretação sempre instrui a IA a não inventar
informação que não esteja no conteúdo fornecido.

## Validação humana antes da persistência

`resultado_ia` é sempre proposta; `validacao` é sempre o dado oficial — as
duas tabelas nunca se confundem, e só o endpoint
`POST /api/v1/registros/:id/confirmar` cria uma `validacao` (transação
única com o avanço de `registro.status` para `confirmado`). Nenhum job,
worker ou processo automático tem permissão de escrita em `validacao`.
Antes de qualquer alteração que toque nesse fluxo, ler
`docs/adr/0007-separacao-ia-persistencia.md`.

## Arquitetura

```text
personal-assistant/
  CLAUDE.md
  .github/workflows/ci-cd.yml  testes + build/push das imagens (GHCR)
  docs/adr/                 decisões arquiteturais (ver índice abaixo)
  docs/deploy.md             publicação, health checks, backup
  prototype/                protótipo de UX original — referência, não é o app
  scripts/deploy.sh          pull + up -d + migrations (HML e produção; o .env decide)
  scripts/{exportar,importar}-dados.sh  cópia da produção para o HML / virada (ADR-0032)
  scripts/backup-arquivos.sh backup diário de áudios, fotos e imagens (cron da servidor02)
  backend/
    src/
      config/                env.js, database.js
      controllers/            parsing de request/response
      services/               regra de negócio (inclui services/ia/ — Gemini)
      repositories/           acesso a dados (Sequelize)
      models/                 usuario, equipe, membro, aluno, registro,
                               registroEntrada, arquivoAudio, transcricao,
                               resultadoIa, validacao, avaliacaoMensal,
                               analiseSobDemanda, avaliacaoPersonal,
                               metricaAvaliacaoFisica, avaliacaoFisica,
                               avaliacaoFisicaMedida
      routes/
      jobs/                   processador-fila-ia.js (worker em processo),
                               gerador-avaliacao-mensal.js (lote mensal, docs/adr/0015)
      shared/{logger,middlewares,errors,utils}/
      app.js  server.js
    database/{migrations,seeders}/
    scripts/criar-usuario.js  único jeito de provisionar login (sem cadastro público)
    scripts/importar-avaliacoes-bodymove.js  importador one-shot do legado BodyMove (docs/adr/0016)
    storage/audio/           arquivos de áudio (dev; produção usa volume Docker)
    storage/fotos/           foto (avatar) de aluno (mesmo critério do storage/audio)
    Dockerfile  .dockerignore
  frontend/
    src/
      router/                 /login, /captura/*, /admin/*
      views/captura/           mobile-first, offline-first
      views/admin/             dashboard, alunos, revisão, histórico, config.
      components/  stores/ (Pinia)  services/ (HTTP)
      offline/                 IndexedDB, fila de sincronização, gravador
    Dockerfile  nginx.conf  .dockerignore
  docker/
    compose.dev.yml          Postgres + pgAdmin (backend/frontend rodam localmente)
    compose.prod.yml         backend + frontend (HML e produção, Postgres compartilhado)
```

Backend em camadas (controller → service → repository → model), Sequelize +
migrations como fonte da verdade do schema (nunca `sequelize.sync()`), UUID
gerado na aplicação, `snake_case` no banco, `created_at`/`updated_at` em
toda tabela — mesmas convenções do AgroMind (`C:\Source\AgroMind`), usado
como referência de padrão de desenvolvimento (ver
`docs/adr/0001-arquitetura-geral-mvp.md` para o que foi reaproveitado e o
que foi deliberadamente diferente, ex.: sem PrimeVue, ver
`docs/adr/0003-frontend-unico-pwa.md`).

Frontend: **um único app** Vue 3 + Vite + PWA, responsivo, com dois modos de
rota (`/captura` mobile-first offline, `/admin` gestão/validação) — não dois
apps separados. Sem PrimeVue (UX portada diretamente do protótipo). Pinia
desde o início (sessão + fila de sincronização são estado real e
compartilhado). Única dependência de UI de terceiros: **Apache ECharts**
(`echarts` + `vue-echarts`) para os gráficos de avaliação física — mesmo
padrão de uso do AgroMind (`src/components/charts/` + option-builder puro
testável), isolado no chunk `vendor-echarts` (lazy, fora do precache do PWA).

## Modelo de dados (provisório — ver ADR-0008)

Só as entidades necessárias para o fluxo: `usuario`, `equipe`, `membro`,
`aluno`, `registro`, `registro_entrada`, `arquivo_audio`, `transcricao`,
`resultado_ia`, `validacao`, `avaliacao_mensal` + `analise_sob_demanda` +
`avaliacao_personal` (docs/adr/0015 — camada de acompanhamento: interpretação
da IA e a avaliação escrita pelo próprio personal; nada disso é dado oficial)
+ `metrica_avaliacao_fisica` + `avaliacao_fisica` + `avaliacao_fisica_medida`
(docs/adr/0016 — avaliação física estruturada, modelo v3, com o histórico do
BodyMove importado; CRUD direto do personal, fora do pipeline de IA e de
`validacao`, como `avaliacao_personal`).
Dados de domínio dos Registros ficam como JSON semiestruturado
(`label`/`valor`/`obs`/`confidence`) dentro de `resultado_ia`/`validacao`, não
como schema relacional rígido. **Fora avaliação física (docs/adr/0016) e
catálogo de exercícios/ficha (docs/adr/0013), não antecipar o resto do sistema
legado** — nada de sessão de treino, prescrição avançada, financeiro etc. sem
decisão nova.

`equipe` e `membro` implementam a multi-tenancy do produto (ver
docs/adr/0011): `aluno` e `registro` são escopados por `equipe_id`, não
mais por usuário individual; `membro` associa um `usuario` a uma `equipe`
com um `papel`, hoje 1:1 (um usuário por equipe) e sem controle de acesso
por papel — o papel já é gravado, mas nada ainda é bloqueado com base nele.

## Como rodar localmente

```bash
# .env único na raiz (lido pelo Docker Compose e por backend/src/config/env.js)
cp .env.example .env   # ajustar GEMINI_API_KEY e JWT_SECRET

# infraestrutura (Postgres + pgAdmin)
docker compose --project-directory . -f docker/compose.dev.yml up -d

# backend
cd backend
npm install
npm run db:migrate
npm run db:seed        # cria um usuário de desenvolvimento (ver database/seeders)
npm run dev            # http://localhost:3000

# frontend
cd frontend
cp .env.example .env    # variáveis de build do Vite (própria pasta, diferente da raiz)
npm install
npm run dev             # http://localhost:5173, proxy /api e /health para o backend
```

## Como testar

```bash
cd backend && npm test   # node:test, integração usa o banco "test" (NODE_ENV=test)
cd frontend && npm test  # node:test, offline/db via fake-indexeddb, sem chamada HTTP real
```

Cobertura focada nas áreas críticas (não em cobertura artificial):
idempotência de sincronização (repositório e fila local), ordenação de
entradas, isolamento de falha do pipeline de IA, fila offline (sucesso
remove, falha retenta, offline nunca chama o servidor), e — o mais
importante — a garantia de que `validacao` só é criada pelo endpoint de
confirmação.

## Como buildar

```bash
cd backend && npm run build    # se aplicável (JS puro, normalmente não há build)
cd frontend && npm run build   # Vite — gera frontend/dist
```

## CI/CD

`.github/workflows/ci-cd.yml`: testa backend e frontend em todo push/PR. **A
branch decide o destino (docs/adr/0032):** push na `hml` publica no HML, push na
`main` na produção; o caminho é `hml` → teste → merge na `main`. Imagens arm64 no
GHCR e deploy por SSH na servidor02. A produção virou para a
servidor02 em 2026-12-29; na servidor01 o app antigo está parado, como reserva -
**nunca religar** (seriam duas produções). Detalhes: `docs/deploy.md`.

## Como publicar

```bash
cp .env.example .env   # ajustar para o ambiente real
bash scripts/deploy.sh   # pull + up -d + migrations + limpeza de imagens antigas
```

Backend nunca expõe porta no host (`expose`, não `ports`) — quem fica
exposto é o `frontend`, cujo nginx faz proxy interno de `/api` e `/health`
para o backend (mesma origem, sem CORS). Sem cadastro público — o primeiro
usuário de produção é criado via `npm run criar-usuario` dentro do
container do backend (nunca o seeder de desenvolvimento). Health checks,
logs, backup do Postgres e do volume de áudio (`audio_data`), domínio/TLS:
`docs/deploy.md`.

## Variáveis de ambiente

Ver `.env.example` (raiz — único `.env` para Docker Compose e para o
backend, mesmo padrão do AgroMind) e `frontend/.env.example` (variáveis de
build do Vite, próprias da pasta `frontend/`). As sensíveis (nunca commitar
valor real): `GEMINI_API_KEY`, `JWT_SECRET`, `POSTGRES_PASSWORD`.

## Regras importantes para futuras alterações

- **"Registro"**, nunca "Bloco" — em qualquer nomenclatura nova.
- **A IA nunca grava dado oficial diretamente.** Toda alteração que toque em
  `resultado_ia` ou `validacao` deve preservar a separação da ADR-0007.
- **Transcrição só na nuvem**, nunca no dispositivo — não adicionar
  bibliotecas de STT local ao frontend.
- **Não antecipar o sistema legado.** Nenhuma entidade nova de "gestão de
  Personal Trainer" sem decisão explícita — o modelo atual é provisório
  (ADR-0008). Já decididos e implementados: catálogo de exercícios/ficha
  (ADR-0013) e avaliação física + importação do BodyMove (ADR-0016).
- **Ficha de treino por voz (ADR-0028): a IA estrutura, nunca prescreve.**
  Registro `tipo = ficha_treino` → `proposta_ficha_treino` (staging, escrita só
  pelo worker) → revisão → `POST /registros/:id/confirmar-ficha-treino`, que
  cria as fichas pelo `fichaTreino.service` (com `registro_id`) numa transação
  com o avanço do status — todas ou nenhuma; nunca escreve `validacao`, e nenhum
  worker escreve `ficha_treino*`. O catálogo vai ao prompt com referências
  curtas (E1, E2…), nunca UUID. Registro de ficha não é relato: fica fora da
  Linha do Tempo, de Atendimentos, do "último relato"/feed do painel e do
  Acompanhamento Mensal. "IA sugerindo/montando treinos" continua fora de escopo.
- **Avaliação física nunca vira `validacao` e nenhum job/worker escreve em
  `avaliacao_fisica*`** (ADR-0016) — é dado objetivo do personal, CRUD direto
  como `avaliacao_personal`. Métricas derivadas (`imc`, `rcq`, `massa_gorda`,
  `massa_magra`, `densidade_corporal`) são do service, nunca escritas por humano
  nem por IA. A % de gordura do **Pollock 7 dobras** (ADR-0024) também é
  calculada pelo service, a pedido (`calcular: true`), a partir das dobras +
  `aluno.sexo` + idade na data (Jackson & Pollock + constantes de Lohman — mesma
  conta do BodyMove); com o protocolo na avaliação, o formulário exige as 7
  dobras (`*`, vermelho; adendo 2026-10-31) — faltando sexo/nascimento do
  cadastro, salva sem a % e avisa. O backend segue aceitando dado faltando.
  Os demais protocolos continuam digitados.
  Importação do legado é idempotente por `(aluno_id, data, origem)` e mantém
  `origem = legado_bodymove`. A ADR-0018 permite que a IA gere um **rascunho**
  de avaliação (tabela `proposta_avaliacao_fisica`, descartável, nunca oficial,
  escrita só pelo worker) a partir de um Registro `tipo = avaliacao_fisica`; a
  `avaliacao_fisica` em si continua nascendo só do `avaliacao-fisica.service`,
  acionada pelo personal na revisão (`origem = captura_ia`, endpoint
  `POST /api/v1/registros/:id/confirmar-avaliacao-fisica`).
  O Acompanhamento Mensal **lê** a avaliação física do mês (ADR-0025): bloco
  pronto montado pelo código (`avaliacao-mensal/bloco-avaliacao-fisica.js` —
  métricas principais, diferença para a anterior só entre o mesmo método,
  massas herdam o método da %), a IA só interpreta (fato que prevalece sobre
  relato; não recalcula). Avaliação física sozinha não destrava o mínimo de 3
  relatos; a análise intermediária de IA ainda não a usa.
- **`registro.id` sempre nasce no cliente.** Qualquer endpoint que receba um
  Registro precisa ser idempotente por esse id.
- **`registro.data_atendimento` (ADR-0019) é o DIA do atendimento, separado de
  `iniciado_em`/`created_at`/`confirmado_em`** (que nunca ficam editáveis).
  Nasce no cliente (default hoje; até 15 dias atrás na captura — era 7, adendo
  2026-11-12 —, ancorado em `iniciado_em`, chips também ancorados nele, +1 dia
  de folga de fuso no piso do servidor). No desktop, o ajuste faz parte do "Editar" da revisão: a data
  é o "item 0" do formulário e vai no payload de `POST /registros/:id/confirmar`
  (gravada na mesma transação da `validacao` — que continua o único dado
  oficial), com janela `[iniciado_em::date − 60, hoje]`. Histórico, painel e prompts
  da IA usam `data_atendimento` quando o objetivo é "quando o atendimento
  aconteceu" — inclusive a **Linha do Tempo do aluno** (`utils/linhaDoTempo.js`),
  que posiciona o relato no mês do atendimento — e **o Acompanhamento Mensal
  também agrupa os relatos por `data_atendimento`** (adendo 2026-11-02 da
  ADR-0015, que substituiu o bucketing por `confirmado_em`): relato atrasado
  entra no mês do atendimento; mês já `gerada` não é refeito sozinho — a Linha
  do Tempo avisa "N relatos fora do Acompanhamento — regere" (compara com
  `baseada_em_registro_ids`), e o job retenta `dados_insuficientes` quando os
  atrasados completam o mínimo. O feed de atividade segue por `created_at` (ADR-0017). A tela **Atendimentos** (ADR-0020,
  `GET /api/v1/atividades`, `/admin/atendimentos`) agrega a `registro` por
  `data_atendimento` — somente leitura, sem tabela nova, sem tocar
  `resultado_ia`/`validacao`; atendimento e avaliação física em trilhas
  separadas. Adendo (2026-09-01): filtro opcional `membro_id` + bloco
  `por_membro` — recorte por personal (`registro.usuario_id`, "quem
  registrou"), lente de leitura, não controle de acesso.
- **O Radar (ADR-0022) é uma ilha.** A IA publica os itens sem revisão humana
  (exceção deliberada e restrita — item do Radar nunca é conhecimento oficial,
  só um ponteiro para a fonte que o personal confere). O job (`radar-fofoqueira.js`,
  Gemini + Google Search grounding, semanal, `RADAR_JOB_ATIVO`) e a tela
  (`/admin/radar`, feed **global**, não escopado por equipe) não leem nem
  escrevem `resultado_ia`, `validacao`, `avaliacao_fisica*` ou os prompts do
  acompanhamento. Tabelas próprias: `radar_execucao`, `radar_item`.
  Fontes (incl. brasileiras: SciELO, MS, CBCE, CONFEF, SBMEE) e grupos de
  assunto em `backend/src/config/radar.js` (commit, não tela); o ciclo faz
  **uma busca por grupo** (`gruposAssunto`), janela 30 dias, modelo
  `RADAR_MODEL` (default `gemini-pro-latest`, separado do Flash do pipeline).
  A API tem **só** `GET /api/v1/radar` (leitura, qualquer usuário; filtros
  `de`/`ate` por `created_at` e `grupos=<chaves>`; a resposta traz `grupos`
  (chave + nome + assuntos), `fontes` e `janela_dias` de `config/radar.js` — a
  tela tem o painel "Fontes e assuntos priorizados na busca" (janela + fontes +
  grupos/assuntos), a legenda "Como ler os selos" e busca textual client-side
  em título/resumo/assuntos) — como o feed é global,
  rodar a busca e curar são de **operador do sistema**, via script (`npm run
  radar:rodar` / `radar:ocultar` / `radar:execucoes`), não endpoint nem papel
  de equipe. Sem feedback do usuário (tabela `radar_feedback` removida) — a
  qualidade fica no operador via `radar:execucoes`. Dedup: DOI da URL →
  assinatura do título → Jaccard ≥ 0,90 → lista "já no Radar" no prompt.
  `normalizarItem` encaixa os assuntos da IA no vocabulário fixo dos grupos.
  (Adendos 2026-09-02.)
- **A avaliação mensal só chega ao aluno via PDF, depois de uma revisão do
  personal** (ADR-0023). Tabela `revisao_avaliacao_mensal` (1:1 com
  `avaliacao_mensal`): comentário obrigatório + `itens_excluidos` +
  `textos_editados` (adendo 2026-11-02 — o personal reescreve trechos do PDF
  pelo lápis no documento; `avaliacao_json` nunca muda; regerar a avaliação
  descarta os ajustes; ainda não vão ao prompt do mês seguinte). A revisão
  **habilita o compartilhamento e nada mais** — não torna a avaliação oficial
  (só `validacao` é), nenhum job/worker escreve nela, e o fluxo não cria
  `validacao`. O comentário entra no ciclo do mês seguinte como leitura do
  profissional (peso alto, origem `revisao_mensal:<id>`, prevalece em
  contradição). PDF é gerado no cliente ("salvar como PDF" do navegador,
  rota `/compartilhar/avaliacao-mensal/:id/:anoMes`, fora do `AdminShell`) —
  **sem endpoint público** e sem armazenar o arquivo. O PDF nunca mostra
  `alertas`, `pendencias_confirmacao`, `mudancas_vs_mes_anterior` nem o
  contexto consolidado. Regerar a avaliação depois da revisão a marca como
  desatualizada e trava o PDF até revisar de novo.
  Avaliação física no PDF (ADR-0029): só no fechamento do mês, junto do
  Acompanhamento (sem envio avulso; o mínimo de 3 relatos continua). Tabela
  calculada pelo código na geração (`avaliacao_mensal.avaliacao_fisica_resumo_json`,
  recorte sem dobras/IMC/RCQ/PA/FC) + parágrafo da IA escrito para o aluno
  (`avaliacao_json.leitura_avaliacao_fisica`); chaves `avaliacao_fisica:tabela`
  / `avaliacao_fisica:leitura` em `itens_excluidos`. Adendo 2026-11-12: rosca
  da composição corporal da avaliação atual (massa magra × massa gorda, peso e
  % no centro) + variação para a anterior **em texto** (kg, verde/âmbar pela
  direção favorável; só com o mesmo método da %) — nunca duas roscas; com o
  gráfico, massa magra/gorda saem da tabela (`linhasDaTabela`); massa
  óssea/muscular por fórmula ficou fora. A partir de `resumo.composicao` (números crus gravados na
  geração), chave `avaliacao_fisica:grafico`; réguas de referência e perímetros
  **não** vão ao PDF.
- **Identidade da equipe (ADR-0030): o logo aparece só no que chega ao aluno**
  (topo do PDF do Acompanhamento Mensal e cabeçalho do link da ficha; sem logo,
  aparece o nome). `equipe.logo_caminho` no `storage-foto.service` (chave
  `equipe-<id>`), PNG/JPEG/WebP, **nunca SVG** (é servido em rota pública).
  `GET /api/v1/equipe/identidade` e `/logo` qualquer membro lê; `POST/DELETE
  /logo` só o owner. No link público, a equipe sai do token
  (`GET /ficha-publica/:token/logo`, resposta com `equipe: { nome, temLogo }`,
  sem id). Envio por colar/arrastar/arquivo, reduzido a 512 px PNG no navegador
  (`utils/logoEquipe.js`), com preview antes de salvar. Tema/cores por equipe
  continuam fora.
- **Referências de leitura da avaliação física (ADR-0031) são calculadas na
  hora, nunca gravadas** — só frontend (`utils/referenciasAvaliacaoFisica.js`),
  tabelas fixas com a fonte citada (IMC OMS / Lipschitz 60+, % de gordura
  Gallagher 2000, cintura e RCQ OMS, cintura-estatura Ashwell, pressão
  Diretriz SBC 2020, FC de repouso AHA). Linguagem de referência, nunca de
  diagnóstico. Ainda **não** vão ao prompt do Acompanhamento Mensal nem ao PDF
  do aluno — decisão própria (reafirmada no adendo 2026-11-12 da ADR-0029: o
  PDF leva só o gráfico de composição, não as réguas).
- Toda decisão arquitetural relevante e difícil de reverter vira ADR em
  `docs/adr/`, numerada sequencialmente, com Contexto/Decisão/Alternativas
  consideradas/Consequências. Decisões operacionais ou de baixa relevância
  não geram ADR.
- Antes de qualquer implementação relevante: explicar o plano, aguardar
  aprovação quando a mudança alterar arquitetura, banco de dados ou
  comportamento existente.
- Fora de escopo neste MVP (não implementar sem decisão explícita nova):
  WhatsApp/Telegram, app nativo, pagamentos, prescrição avançada,
  dashboards/relatórios complexos (a tela de Atendimentos — ADR-0020 — já é
  decisão tomada e implementada; não abre precedente para relatório financeiro,
  de treino etc.), dashboard/gráficos/comparação entre
  avaliações físicas (modelo, importação e CRUD feitos — ADR-0016; falta a
  camada de visualização evolutiva), cálculo de
  VO₂ e de protocolos de dobras além do Pollock 7 (ADR-0024), sistema
  completo de treinos, réplica do legado, multi-tenant com múltiplas
  equipes por usuário e controle de acesso por papel (ver docs/adr/0011 —
  a multi-tenancy básica de Equipe/Membro já está implementada),
  confirmação automática da IA sem revisão humana.

## Índice de ADRs

| # | Título |
|---|---|
| 0001 | Arquitetura geral do MVP |
| 0002 | Conceito de Registro como unidade de contexto |
| 0003 | Frontend único responsivo com PWA (sem PrimeVue) |
| 0004 | Armazenamento offline no cliente (IndexedDB) |
| 0005 | Estratégia de sincronização |
| 0006 | Provedor de IA — Google Gemini |
| 0007 | Separação entre IA e persistência oficial |
| 0008 | Modelo de dados provisório do MVP |
| 0009 | Processamento assíncrono em processo (fila em memória) |
| 0010 | Armazenamento de arquivos de áudio (disco local em volume Docker) |
| 0011 | Conceito de Equipe e Membro (multi-tenancy simples) |
| 0012 | Múltiplos Registros em andamento simultâneos (persistência incremental de entradas) |
| 0013 | Catálogo de exercícios e Ficha de Treino |
| 0014 | Acesso do aluno à ficha por link temporário |
| 0015 | Acompanhamento Individual Mensal (avaliação da IA por contexto consolidado) |
| 0016 | Avaliação Física (modelo v3) e importação do legado BodyMove |
| 0017 | Endpoint de painel agregado para o dashboard |
| 0018 | Avaliação Física por captura (áudio/texto) + interpretação da IA |
| 0019 | Data do atendimento separada das datas do sistema |
| 0020 | Tela de Atendimentos (relatório de atividade por período) |
| 0021 | Interação de gravação de voz (segurar + travar, estilo WhatsApp) |
| 0022 | Radar — atualização profissional ("fofoqueira científica") |
| 0023 | Compartilhar a avaliação mensal com o aluno (PDF com revisão do personal) |
| 0024 | Cálculo da % de gordura por protocolo de dobras (Pollock 7) |
| 0025 | Avaliação física do mês como contexto do Acompanhamento Mensal |
| 0026 | Exercícios conjugados na Ficha de Treino e várias fichas ativas por aluno |
| 0027 | Apelidos de exercício e catálogo global revisado |
| 0028 | Ficha de Treino por captura (áudio/texto) + interpretação da IA |
| 0029 | Avaliação física no PDF do Acompanhamento Mensal |
| 0030 | Identidade visual da equipe (logo no que chega ao aluno) |
| 0031 | Referências de leitura das medidas da avaliação física |
| 0032 | Homologação e produção na servidor02 |

## Estado atual

MVP completo e verificado de ponta a ponta:

- **Backend**: auth (JWT, com Equipe/Membro — ver docs/adr/0011), Aluno
  (CRUD simples escopado por equipe), catálogo de exercícios + Ficha de
  Treino (docs/adr/0013; grupos conjugados e várias fichas ativas —
  docs/adr/0026) com link público por token (docs/adr/0014),
  sincronização de Registro (idempotente, multipart), pipeline de IA
  (Gemini, fila em processo), revisão/confirmação (`validacao` como único
  dado oficial), Acompanhamento Individual Mensal (docs/adr/0015 — avaliação
  da IA por contexto consolidado, lote mensal + geração manual; + análise sob
  demanda com limite de 1 análise gerada a cada 7 dias — sem relatos/dados
  insuficientes não vira registro nem consome a janela; + avaliação escrita
  pelo próprio personal (sem IA) que entra no prompt dos ciclos junto dos
  relatos; IA atua como personal trainer sênior; nunca dado oficial;
  + compartilhamento com o aluno via PDF (docs/adr/0023 — `revisao_avaliacao_mensal`
  1:1 com a avaliação: comentário obrigatório + `itens_excluidos`, endpoint
  `GET/PUT/DELETE /api/v1/alunos/:id/avaliacoes-mensais/:anoMes/compartilhamento`;
  o comentário realimenta o ciclo seguinte com peso alto; não cria `validacao`),
  Avaliação Física (docs/adr/0016 — modelo v3: catálogo de métricas +
  `avaliacao_fisica` + `avaliacao_fisica_medida` com `principal` e métricas
  derivadas IMC/RCQ; importador one-shot do BodyMove, idempotente, com os
  405 históricos; **CRUD completo** — `GET/POST/PUT/DELETE
  /api/v1/alunos/:id/avaliacoes-fisicas` + catálogo em
  `/api/v1/metricas-avaliacao-fisica` — com validação da v3, esquema fechado
  de anamnese/postural (§5) e recálculo no service das derivadas `imc`, `rcq`,
  `massa_gorda` e `massa_magra` (2 compartimentos, a partir da % de gordura
  acompanhada; `scripts/recalcular-derivadas-avaliacao-fisica.js` fez o backfill
  das importadas); `data_nascimento` e `sexo` no cadastro do aluno
  (obrigatórios só no front — criação e edição; o backend aceita nulo por causa
  dos alunos antigos/importados, que mostram "cadastro incompleto" no detalhe).
  % de gordura Pollock 7 calculada pelo service (docs/adr/0024 —
  `avaliacao-fisica/protocolos-gordura.js`, conferido contra as 319 avaliações
  Pollock 7 do BodyMove; grava também `densidade_corporal`, g/mL, com
  `avaliacao_fisica_medida.valor` em `NUMERIC(10,4)`).
  Tabela comparativa (métricas × avaliações no tempo) e gráficos já existem; a
  IA usa a avaliação do mês no Acompanhamento Mensal (docs/adr/0025 —
  `avaliacao_mensal.avaliacoes_fisicas_consideradas`) e a leva ao PDF do aluno
  (docs/adr/0029 — tabela `avaliacao_fisica_resumo_json` gravada na geração por
  `montarResumoParaAluno` + `leitura_avaliacao_fisica` da IA); a análise de evolução de
  todas as avaliações ainda não. Dashboard do `/admin` servido por um endpoint agregado
  `GET /api/v1/painel` (docs/adr/0017 — ação necessária, KPIs, panorama dos
  alunos, feed de atividade; somente leitura, não toca `resultado_ia`/`validacao`).
  `aluno.dispensa_ficha_treino` e `aluno.dispensa_avaliacao_fisica` (opt-out,
  default false) tiram o aluno dos alertas "sem ficha ativa"/"ficha antiga" e
  "avaliação física vencida" do painel.
  Avaliação Física por captura de voz (docs/adr/0018): `registro.tipo`
  (`atendimento` | `avaliacao_fisica`), interpretador próprio no `gemini.service`
  (catálogo no prompt → `metrica_codigo`; não calcula IMC/protocolo), tabela
  `proposta_avaliacao_fisica` (staging da IA, nunca oficial — escrita só pelo
  worker), `POST /api/v1/registros/:id/confirmar-avaliacao-fisica` (endpoint
  próprio; `/confirmar` continua o único que escreve `validacao`) que cria a
  `avaliacao_fisica` pelo CRUD (`origem = captura_ia`, `registro_id`) + avança
  o status numa transação. `reprocessar` também refaz a interpretação a partir
  de `aguardando_revisao` para esse tipo.
  Data do atendimento (docs/adr/0019): `registro.data_atendimento` (`DATE`,
  obrigatória; backfill de `iniciado_em::date`) separa o dia do atendimento das
  datas de captura/sincronização/confirmação. Captura: default hoje, chips dos
  15 dias anteriores (8 de cara + "Dias anteriores"), editável enquanto `em_andamento`. Desktop: o ajuste é o
  "item 0" do "Editar" da revisão e vai no payload de
  `POST /registros/:id/confirmar` (grava junto com a `validacao`), janela
  `[iniciado_em::date − 60, hoje]`. Prompts (mensal, sob demanda, interpretação de relato) e painel
  ("último relato"/"aluno parado") usam `data_atendimento`; bucketing mensal
  também (adendo 2026-11-02 da ADR-0015), feed em `created_at`.
  Tela de Atendimentos (docs/adr/0020): `GET /api/v1/atividades`
  (`atividades.{controller,service,repository}`) — agregação somente leitura
  sobre `registro` por `data_atendimento`, escopo por `equipe_id` +
  `deletado_em IS NULL`, sem tabela nova. Filtros de período (presets +
  personalizado), aluno, `membro_id` (personal — adendo 2026-09-01), tipo e
  "somente confirmados"; granularidade do gráfico
  (dia/semana/mês) escolhida no servidor pelo tamanho do período; resposta com
  `resumo` (KPIs), `serie_temporal` (buckets preenchidos), `por_aluno`
  (Registros × dias distintos), `por_membro` (por personal, `registro.usuario_id`),
  `personais` (membros da equipe para o seletor — vem daqui, não do endpoint
  owner-only `/membros`), `por_dia_semana` e `por_mes`. Atendimento e
  avaliação física contados em trilhas separadas. Cadência média ficou de fora
  desta 1ª versão (o payload já traz `primeiro`/`ultimo`/`dias_distintos`).
  Na mesma ADR-0020, `GET /api/v1/registros` ganhou filtros opcionais
  `de`/`ate` (janela por `data_atendimento`), `aluno_id` e `tipo`
  (retrocompatível — sem parâmetro, comportamento antigo); o Histórico usa isso,
  abrindo em "Últimos 90 dias" e só com `tipo = atendimento` (avaliação física
  saiu do Histórico). Validação de data em `shared/utils/periodo.js`.
  Adendo 2026-09-02: `status = "abertos"` (→ `status <> 'confirmado'`) — a tela
  **Relatos** (`/admin/registros`) virou a caixa de entrada do pipeline (só não
  confirmados; confirmado vive só no Histórico), sem filtro de tempo e sem a aba
  "Confirmados".
  Ficha de Treino com exercícios conjugados e várias fichas ativas
  (docs/adr/0026): `ficha_treino_grupo` (tipo `simples|biset|triset|circuito`,
  `series` = séries ou voltas, `descanso` em texto) entre a ficha e os itens —
  todo item tem grupo, `series` saiu do item; `ficha_treino.substitui_id`
  (nova versão desativa só a ficha substituída; índice único parcial impede
  substituir duas vezes) no lugar do índice "uma ativa por aluno";
  `GET /alunos/:id/fichas-treino/ativas`, `POST /fichas-treino/:id/arquivar`.
  Link do aluno devolve `fichas: [...]`; painel: "ficha antiga" pela ativa
  mais recente e `catalogo.alunos_com_ficha_ativa`.
  Apelidos de exercício (docs/adr/0027): `exercicio_apelido` (`equipe_id` NULL =
  nome alternativo global do seed; preenchido = apelido da equipe), comparação
  por `apelido_normalizado` (`shared/utils/texto.js`); um nome/apelido aponta
  para um exercício só no que a equipe enxerga (409 no service + índices
  parciais). `POST/DELETE /api/v1/exercicios/:id/apelidos[/:apelidoId]`; a
  listagem traz `apelidos`. Catálogo global revisado (seeder
  `…-seed-exercicios-globais-v2.js`, dados em `database/dados/`): 87 originais
  com o mesmo id e nome de academia + 27 novos = 114 (Paraquedas, Superman, Afundo reverso, Adução de quadril com arco, Abdução de quadril com miniband, Tríceps supinado com halteres, Abdução de quadril com elevação pélvica e Abdução de quadril com miniband em agachamento isométrico entraram depois, 2026-11-02, por seeders próprios), ~290 apelidos; não renomeia
  global que o personal já corrigiu pela tela.
  Ficha de treino por voz (docs/adr/0028): `registro.tipo = ficha_treino`,
  `interpretarFichaTreino` no `gemini.service` (`temperature: 0`; catálogo da
  equipe + apelidos no prompt), tradução/limpeza pura em
  `services/ficha-treino/interpretacao.js` (referência curta → `exercicio_id`;
  inventada → não reconhecido; tipo do grupo pela quantidade), tabela
  `proposta_ficha_treino`, `ficha_treino.registro_id`, endpoint
  `POST /registros/:id/confirmar-ficha-treino` (`fichas[]`, todas ou nenhuma;
  `fichaTreino.service.criarNovaVersao` aceita transação externa). "Refazer
  interpretação" vale também a partir de `aguardando_revisao`.
  Logo da equipe (docs/adr/0030): `equipe.logo_caminho`, endpoints
  `/api/v1/equipe/{identidade,logo}` e `/ficha-publica/:token/logo`.
  Composição corporal numérica no resumo do PDF (adendo 2026-11-12 da
  ADR-0029: `montarResumoParaAluno` grava `composicao`).
  404 testes automatizados (`node --test`, unitários +
  integração contra banco de teste dedicado).
- **Frontend**: app Vue 3 + Vite + PWA único (`/captura` mobile-first
  offline, `/admin` gestão/validação), IndexedDB + fila de sincronização
  própria, gravador de áudio (MediaRecorder), múltiplos Registros
  `em_andamento` simultâneos com persistência incremental (docs/adr/0012).
  Gravação de voz estilo WhatsApp (docs/adr/0021): segurar o microfone grava,
  soltar envia, arrastar ↑ trava (modo mãos-livres com lixeira / pausar-retomar
  / enviar); máquina de estados `idle | segurando | travado` em
  `CapturaView.vue` + helpers puros testados em `utils/gravacaoVoz.js`
  (`criarRelogioGravacao` desconta o tempo pausado; `recorder.js` ganhou
  `pausar`/`retomar` via `MediaRecorder.pause/resume`, Blob final contínuo).
  Aviso não-bloqueante de "gravação longa" aos 3 min (âmbar + vibração); teto
  rígido com auto-salvamento e onda de áudio real ficaram para depois (itens
  2-3 da ADR).
  Tela de Avaliações Físicas por aluno (docs/adr/0016 — listagem com
  data/peso/IMC/% gordura/massa magra/gorda e expansão inline do card,
  formulário de criação/edição com medidas + anamnese + checklist postural,
  exclusão com confirmação, aba "Comparar" com seletor de período + tabela
  (métricas × datas) + gráficos de evolução (composição, indicadores,
  perímetros com seleção) em Apache ECharts — mesmo padrão do AgroMind
  (`components/charts/` + `utils/echarts-option-builder.js`, este com teste);
  avaliações importadas do BodyMove editáveis com `origem` preservada).
  Dashboard reorganizado (docs/adr/0017): seção "Ação necessária" (só aparece
  quando há pendência, com reprocessar inline), KPIs, "Panorama dos alunos"
  (sem ficha ativa / ficha antiga / avaliação vencida / acompanhamento mensal
  sem dados / aniversariantes) e feed de atividade recente unificado —
  consome `GET /api/v1/painel`. Adendo 2026-09-04: `panorama.acompanhamento_
  sem_dados` lista por nome os alunos com ciclo mensal `dados_insuficientes`
  no mês de referência (o job não retenta esse status sozinho, só `falha`) —
  o KPI "Acompanhamento Individual {mês}" antes só mostrava a contagem
  agregada, sem dar pro personal descobrir quem precisava de ação.
  Switches "não usa ficha de treino" / "não faz avaliação física" no topo das
  seções do aluno (tiram do painel; não apagam dados).
  Compartilhar a avaliação mensal com o aluno (docs/adr/0023): na linha da
  avaliação mensal `gerada` do Acompanhamento, botão que leva a
  `views/CompartilharAvaliacaoMensalView.vue` (rota top-level
  `/compartilhar/avaliacao-mensal/:id/:anoMes`, fora do `AdminShell`): painel
  de preparação (status do comentário + checklist de itens a incluir) só em
  tela, documento (o que vira PDF) em tela e no `@media print` — o comentário
  obrigatório e os ajustes de texto (`components/TrechoEditavel.vue`, lápis por
  trecho, selo "ajustado", "Restaurar o da IA"; adendo 2026-11-02) ficam no
  próprio documento; "Gerar PDF"
  salva a revisão e chama `window.print()`. Selo "Compartilhada em DD/MM" /
  "Revisão desatualizada" no card. Util puro `utils/avaliacaoMensalCompartilhada.js`
  (`listarItensExcluiveis`, `filtrarAvaliacaoParaAluno`, `revisaoDesatualizada`,
  `exclusoesPadrao`). Seção "Sua avaliação física" no documento (ADR-0029):
  tabela + parágrafo, cada um desmarcável; com o parágrafo, a dimensão
  "Composição corporal" vem desmarcada na primeira preparação. O detalhe do
  Acompanhamento no `/admin` mostra os dois ("como o aluno vê no PDF").
  Captura de Avaliação Física por voz (docs/adr/0018): seletor de tipo
  (Atendimento / Avaliação física) ao iniciar o Registro (persistido; um
  `em_andamento` por aluno **por tipo**), roteiro de ditado opcional, acento
  teal no composer e chip na lista. Revisão da proposta em
  `components/revisao/RevisaoAvaliacaoFisica.vue` — painel de conferência
  (confiança por medida, trechos, "não reconhecido", ouvir áudio) +
  `AvaliacaoFisicaForm` em `modo="revisao"` (pré-preenchido, "Confirmar
  avaliação física", "Refazer interpretação", "Descartar").
  Data do atendimento (docs/adr/0019): `SeletorDataAtendimento.vue` — painel
  contextual no composer, **só para `tipo = atendimento`** (a avaliação física
  não tem seletor de data na captura; usa `data_ouvida` / o formulário de
  revisão), estilo roteiro de ditado: barra "Atendimento de: Hoje" que expande
  nos chips dos 15 dias (8 recentes + botão "Dias anteriores"), selo
  "retroativo". No `/admin` a revisão mostra
  "Atendimento em" vs "registrado em" no cabeçalho (só leitura) e a data vira o
  "item 0" do formulário de "Editar", num `CampoData.vue` (calendário próprio,
  sem `<input type=date>` nativo).
  Tela de Atendimentos (docs/adr/0020): `views/admin/AtividadesView.vue`
  (`/admin/atendimentos`), consome
  `services/atividades.service.js`. Filtros (período/aluno/personal/tipo/só
  confirmados — o seletor de personal e a seção "por personal" só aparecem em
  equipe com mais de um membro),
  KPIs, gráfico temporal empilhado, ranking por aluno, distribuição por dia da
  semana e tabelas por aluno/mês/personal. Gráficos de barra em
  `components/charts/BarChart.vue` + `utils/echarts-bar-option-builder.js`
  (mesmo padrão testável do `LineChart`), no chunk `vendor-echarts` lazy.
  Seletor de período compartilhado (`components/SeletorPeriodo.vue` +
  `utils/periodos.js`) usado também pelo filtro do Histórico
  (`HistoricoView.vue` — período + aluno, default "Últimos 90 dias").
  Filtro de opção compartilhado `components/FiltroSegmentado.vue`
  (ADR-0020 adendo 2026-09-02): régua de chips `.filter-tab` no desktop, botão
  único + dropdown em `≤ 760px`; prop `multiple` (array, vazio = "todos"). Em
  `RegistrosView` (status), `SeletorPeriodo` (presets), `ExerciciosView`
  (origem) e `RadarView` (assunto, `multiple`).
  % de gordura Pollock 7 no formulário de avaliação física (docs/adr/0024):
  linha "Pollock 7 dobras" calculada (padrão quando não há % nenhuma), preview
  ao vivo pelo espelho `utils/protocolosGordura.js` e aviso do que falta
  (sexo/nascimento no cadastro, dobras em branco); o form recebe o `aluno` ou
  o busca sozinho (revisão da captura).
  Linha do Tempo do aluno (aba `acompanhamento` do detalhe do aluno,
  `AcompanhamentoAluno.vue`): feed único por mês, em ordem cronológica (mais
  recente primeiro), com relatos, avaliações físicas, análises intermediárias
  de IA e observações marcados por tipo (data à esquerda + marcador no trilho
  + etiqueta `.tipo-*` de `tokens.css`); o Acompanhamento Mensal abre o mês
  como "fechamento" (previsto/pendente quando ainda não gerado); "Mostrar"
  liga/desliga tipos; meses antigos recolhidos. Montagem pura em
  `utils/linhaDoTempo.js` (testada); avaliação física capturada por voz e
  confirmada aparece uma vez só (pela avaliação, via `registro_id`).
  Ficha de Treino com grupos e várias fichas ativas (docs/adr/0026):
  `FichaTreinoSecao.vue` lista as ativas (por nome) com "Editar" (nova versão,
  `substituiFichaId`) e "Arquivar", histórico "Substituída"/"Arquivada"; editor
  com "Conjugar com o próximo" / "Separar exercícios", tipo + voltas + descanso
  no grupo; leitura em `components/FichaGruposLeitura.vue` (numeração 2A/2B).
  `FichaPublicaView.vue` (link do aluno) mostra todas as ativas com chips para
  escolher a do dia. Helpers puros em `utils/fichaTreino.js` (testados).
  Apelidos (docs/adr/0027): chips na listagem de Exercícios ("+ apelido" na
  linha, "×" só nos da equipe) e busca por nome/apelido sem acento; no editor
  da ficha o `<select>` virou `components/BuscaExercicio.vue` (util puro
  `utils/buscaExercicio.js`).
  Ficha por voz (docs/adr/0028): terceiro tipo no seletor da captura
  ("Ficha de treino", acento laranja `--color-ficha`, `RoteiroDitado` com
  `tipo`); textos por tipo no mapa `TEXTOS_TIPO` do `CapturaView` (o campo de
  título do Registro saiu da captura — ninguém preenchia). Editor da ficha
  extraído para `components/FichaTreinoEditor.vue` (usado no `FichaTreinoSecao`
  e na revisão), que resolve item não reconhecido: busca no catálogo com
  "salvar como apelido", ou cadastro rápido (nome + grupo). Revisão em
  `components/revisao/RevisaoFichaTreino.vue`: uma seção por ficha, "Nova ficha"
  / "Substituir" sugerido pelo nome, avisos da IA, ouvir áudio.
  Logo da equipe (docs/adr/0030): quadro na tela Equipe (colar/arrastar/
  arquivo + preview), logo no topo do PDF e no cabeçalho da `FichaPublicaView`.
  Referências da avaliação física (docs/adr/0031): `SeloReferencia.vue` (selo
  com "i", ou bolinha no Comparar) ao lado do valor no detalhe, no card fechado
  (IMC e % de gordura — o toque abre o card na medida), no formulário (ao vivo)
  e no Comparar; toque na linha abre `ReferenciaMedida.vue` (o que é, régua de
  faixas, faixas em texto, fonte, aviso, variação para a avaliação anterior do
  mesmo método). Toda métrica tem explicação, mesmo sem faixa. A régua virou
  `ReguaReferencia.vue` (reusada no retrato).
  Retrato da avaliação física: `RetratoAvaliacao.vue` no topo do detalhe da
  avaliação, **desde a 1ª avaliação** (o "Comparar" segue com 2+), em três
  **Cards Resumo** (fundo cinza leve, sem sombra — ficam dentro do card da
  avaliação; cada um abre com uma linha de leitura colorida: "% de gordura ·
  variação", "N de M fora da faixa adequada", "Assimetria em N regiões") —
  composição corporal (`GraficoComposicao.vue`, rosca em SVG puro, o mesmo do
  PDF; variação para a anterior do mesmo método em texto), indicadores com referência aplicável
  na régua (toque abre a medida na lista) e perímetros (tronco/membros com
  escala própria, D/E lado a lado, selo de assimetria ≥ 1 cm, informativo).
  Montagem pura em `utils/retratoAvaliacaoFisica.js` (testada).
  Abaixo do retrato, a lista de medidas (o "laudo": dobras, método,
  calculado, explicações) fica **recolhida** em "Todas as medidas (N)" —
  abre ao tocar num indicador do retrato ou num selo do card fechado, sozinha
  quando não há retrato, e a escolha de deixar aberta fica no `localStorage`.
  173 testes automatizados (`node --test` + `fake-indexeddb`; +
  `echarts-option-builder.test.js`, `echarts-bar-option-builder.test.js`,
  `periodos.test.js`, `avaliacaoFisica.test.js`, `gravacaoVoz.test.js`,
  `avaliacaoMensalCompartilhada.test.js`, `registroStatus.test.js`,
  `protocolosGordura.test.js`, `linhaDoTempo.test.js`, `fichaTreino.test.js`,
  `buscaExercicio.test.js`, `referenciasAvaliacaoFisica.test.js` e
  `retratoAvaliacaoFisica.test.js` puros).
- **Docker**: `compose.dev.yml` (Postgres + pgAdmin) e `compose.prod.yml`
  (backend + frontend, com o Postgres compartilhado da servidor02) validados; Dockerfiles com healthcheck
  em ambos os serviços da aplicação.
- **Verificação end-to-end real**: fluxo completo exercitado contra
  Postgres real (Docker) e os dois servidores de desenvolvimento rodando —
  login → capturar Registro (texto e áudio) no modo `/captura` → sincronizar
  (idempotente, confirmado por reenvio) → pipeline de IA falha isolada sem
  derrubar o servidor (sem `GEMINI_API_KEY` configurada em dev) → revisar e
  confirmar no modo `/admin` → dado oficial persistido em `validacao`, nunca
  sobrescrito por reconfirmação. Navegação pelas telas verificada num
  navegador real (Playwright), sem erros de console.
- **CI/CD**: `.github/workflows/ci-cd.yml` testa backend e frontend em todo
  push/PR e publica as imagens no GHCR a cada push em `main`.
- **Pendências reais**: com `GEMINI_API_KEY` real configurada em dev, o
  interpretador de avaliação física (docs/adr/0018) foi exercitado ponta a
  ponta contra o Gemini (extração e conversão de unidade corretas em um caso
  simples); os demais passos de IA (transcrição de áudio real, interpretação
  de relato, acompanhamento mensal) ainda não foram validados com chamada
  real. Deploy automático num servidor real ainda não existe (falta o servidor
  em si — host/SSH nos secrets do repositório); domínio/TLS de produção não
  configurados — ver `docs/deploy.md`.
  A importação do BodyMove (ADR-0016) foi validada por `--dry-run` e testes
  (transform contra o `.bak` real + persistência no banco de teste), mas a
  carga de verdade num banco alvo ainda não foi executada
  (`npm run importar-bodymove -- --equipe-id=<uuid>`); dashboard/telas de
  avaliação física são a próxima rodada.
