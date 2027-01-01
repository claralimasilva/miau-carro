# Batch 7 — auditoria final e aceitação

Base auditada: main da versão 0.6.25 (daac91e). Escopo: leitura de fluxos críticos dos seis batches, não certificação de segurança ou teste físico. Sem alteração de schema, assinatura ou RLS de produção.

| Área | Achado / risco | Alteração | Evidência |
|---|---|---|---|
| B1 Garagem | Formulário de metadados podia sobrescrever km atualizado durante sincronização | Preserva km autoritativo; compara metadados esperados; correção de km obsoleta bloqueada | Testes de concorrência com MemoryGarage |
| B2 Lembretes | Destino consumido do canal nativo podia ser descartado se rota/garagem mudasse durante await | Guarda destino em memória, revalida escopo e revisão, retenta no retorno da rota, preserva avisos recebidos durante navegação | Revisão do fluxo; Android físico pendente |
| B2 Notificação | Toque era única ação explícita | Ação nativa Registrar cuidado / Ver documento / Atualizar km abre formulário, sem marcar realizado silenciosamente | Build e teste físico pendentes |
| B3 Gastos | Exclusão de abastecimento real pode invalidar cálculo se usuário não sinalizar lacuna | Mantida mensagem existente; relatório soma apenas ExpenseEntry. Não inferir consumo inexistente | Testes de relatório e ciclos existentes; risco de preenchimento incorreto permanece |
| B4 Documentos | Restauração não validava assinatura de tipo dos anexos como importação normal | Verificação do cabeçalho PDF/JPG/PNG/WebP e UTF-8 estrito antes da escrita | Build Android e teste real pendentes |
| B5 Backup | Tamanho checado antes de abrir arquivo, mas origem podia crescer durante leitura | Leitura em stream com teto real; medidor original preservado | Teste real de arquivo mutável pendente |
| B5 Backup remoto | Resposta perdida depois do commit gerava novo UUID no próximo envio e duplicava cópias | ID pendente persistido por hash/conta, RPC idempotente; limpar ao trocar conta/desabilitar/restaurar | Código; teste integração real pendente |
| B5 Sync | Gatilhos durante operação ocupada eram descartados; lista ficava obsoleta | Coalescimento de gatilhos, contador de revisão da nuvem, atualização da lista; timeout aborta requisição | CI/QA pendentes |
| B5 Sync | Publicação podia preceder commit local; baseline regravada a cada ciclo | Commit local antes de publicar, CAS remoto, baseline somente após consistência e sem escrita redundante | Testes de merge existentes; testes reais com interrupção pendentes |
| B5 Background | Trabalho interrompido ao perder foco | Janela curta para concluir operação autorizada em andamento, apenas enquanto processo vivo, retoma ao reabrir. Nenhum serviço persistente novo | Android físico pendente; sincronização com processo encerrado ainda não implementada |
| B6 PDF | PDFs grandes, protegidos ou digitalizados não garantem pesquisa; listas podem crescer | Preservados leitor isolado, paginação, limites e cancelamento; melhoria acessível do novo calendário | Testar PDFs reais; não há OCR |
| B7 Relatórios | CSV pode executar fórmula injetada por título | Escape de fórmulas, aspas e quebras; não exporta anexos/notes/documentos; PDF local paginado e limitado | Testes de CSV e total; abrir PDF no aparelho pendente |

## Escopo funcional
Início com próximos 3 cuidados, calendário mensal por veículo (inclui CNH pessoal, vencimentos anteriores e km sem data, abre registro), alternativa em lista para tela estreita/fonte ampliada, relatório de gastos e histórico por ano/total, exportação PDF A4 pelo PdfDocument Android e CSV UTF-8 BOM com delimitador ;, seleção de destino pelo sistema, prévia, ajuda contextual e changelog. Relatórios não criptografados e sem documentos, manuais, anexos ou notas; título de veículo e histórico de manutenção constam no PDF. Limite 2.000 registros por exportação e 16 MiB; PDF máx. 250 páginas. Sem custos novos.

## Pendências reais / riscos
- Testar APK oficial em dois celulares, e-mail/Google retorno por App Links, expiração/revogação, perda de resposta/retry, backup com PDFs, senha incorreta, restauração íntegra, mudança de rede, conflito e acesso revogado. Não declarar aprovado sem evidência. Acesso Google está configurado no Batch 5, mas comportamento no aparelho precisa validar.
- Notificações Android inexactas, podem ser atrasadas pelo sistema/economia de bateria ou força de parada; validar canais desligados e reativados, reboot, mudança de fuso, abertura com formulário em andamento, duplo toque. Um lembrete de km vencido pode repetir diariamente até atualizar leitura, intencional.
- Sem sincronização garantida com processo encerrado; não introduzir engine paralelo sem coordenação transacional do banco. CAS local e remoto não são uma transação distribuída: falha entre os commits pode exigir resolução de conflito mesmo com dados preservados.
- Anexos não referenciados são limpos após 7 dias; formulário aberto por muitos dias precisa reimportar eventual arquivo órfão. Não há exclusão segura física de cópias antigas. Backups MCB1 limitados por tamanho, senha não recuperável; cloud compartilhada TLS/RLS, não E2E. A auditoria não reexecutou teste SQL de produção nem verificou sessão real.
- Medir memória/tempo no hardware real, principalmente backups de 24 MiB, arquivos PDF e históricos grandes. Não afirmar ganho numérico sem benchmark.
- Revisar Central Miau e publicar página com link oficial após verificar repositório/deploy. Testes de UI novos cobrem 320dp/fonte 2x/escuro em calendário e relatórios, não todas as telas.
