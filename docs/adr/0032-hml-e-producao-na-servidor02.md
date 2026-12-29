# ADR-0032: Homologação e produção na servidor02

**Status:** Aceita e implantada (2026-12-29).

## Contexto

A produção rodava na servidor01 (x86, 1 GB de RAM, já em swap), junto com AgroMind
e Portal-WesLab, e cada push na `main` vai direto para ela. Microfone, PWA e modo
offline só se testam de verdade com HTTPS e um celular, e não há onde fazer isso
antes de publicar. A servidor02 (arm64, 12 GB) já hospeda o MineRecycle com HML e
produção, um PostgreSQL compartilhado e backup diário dos bancos.

## Decisão

1. **Dois ambientes na servidor02; a branch decide o destino.** Push na `hml`
   publica no HML, push na `main` na produção. Caminho: `hml` → teste → merge na
   `main`. Correção urgente feita na `main` volta para a `hml`.

   | | HML | Produção |
   |---|---|---|
   | Endereço | `personal-hml.weslab.com.br` | `personal.weslab.com.br` |
   | Pasta | `/opt/apps/personal-assistant-hml/app` | `/opt/apps/personal-assistant/app` |
   | `COMPOSE_PROJECT` | `personal-assistant-hml` | `personal-assistant` |
   | Banco e usuário | `personal_assistant_hml` | `personal_assistant` |
   | Imagem | `:hml` | `:latest` |
   | `FRONTEND_PORT` | `127.0.0.1:8088` | `127.0.0.1:8087` |

   O compose e o `deploy.sh` são os mesmos; só o `.env` muda.
2. **Postgres compartilhado** (`servidor02-infra`), um banco e um usuário por
   ambiente, em vez de um container próprio: entra no backup diário existente.
3. **Imagens só arm64**, em runner ARM nativo do GitHub.
4. **O HML recebe os dados da produção**, inclusive áudios e fotos (decisão do
   responsável pelo produto, 2026-12-29). A cópia é manual, sob demanda, por
   `exportar-dados.sh` (só lê) e `importar-dados.sh` (o HML é substituído; a
   produção só aceita destino vazio). Os usuários entram com a senha da produção.
5. **HML não se confunde com a produção:** tarja "Homologação", cor e nome do PWA
   próprios. É definido no build (`VITE_APP_ENV`), para valer também offline.
6. **Jobs automáticos desligados no HML** (`RADAR_JOB_ATIVO` e
   `ACOMPANHAMENTO_MENSAL_JOB_ATIVO` em `false`), com chave própria do Gemini.
7. **Trava da produção:** a `main` só faz deploy com a variável de repositório
   `DEPLOY_PRODUCAO_SERVIDOR02=true` (ligada na virada; `false` suspende).

## Alternativas consideradas

- **Só migrar, sem HML:** mantém o risco de publicar direto na produção.
- **HML com dados fictícios ou anonimizados:** expõe menos, mas não reproduz os
  casos reais. Descartada pelo responsável pelo produto.
- **Postgres próprio por ambiente:** mais isolado, mas com outro backup a manter.

## Consequências

- O HML guarda dados pessoais e de saúde reais: precisa do mesmo cuidado de acesso
  da produção. Excluir um dado na produção não o exclui do HML até a próxima cópia.
- Links de ficha copiados da produção também abrem no endereço do HML.
- As imagens novas não rodam mais na servidor01 (amd64). Para voltar para lá,
  valem os containers antigos, parados e intactos.
- O backup do `servidor02-infra` cobre os bancos (inclusive o do HML, com dados
  reais); os arquivos da produção têm o próprio (`scripts/backup-arquivos.sh`).
