# Batch 2 — cuidados preventivos (incremento inicial)

Código em desenvolvimento, sem APK e sem execução dos testes. Skills do Miau SDK: UX de uso real e auditoria de bugs Flutter/Dart.

## Implementado neste incremento

- Cuidados por veículo, com intervalos em dias, km ou ambos; vencimento ao primeiro limite atingido.
- Cadastro, edição, arquivamento, registro de realização com observação e histórico separado por veículo.
- Sugestões de conferências básicas editáveis, sem inferir intervalos obrigatórios de fabricante.
- Próximo vencimento a partir do dia civil local e último odômetro informado ao registrar; quilometragem ausente exige atualização para concluir uma tarefa por km.
- Migração do payload SQLite de schema 1 para schema 2, preservando a garagem e veículo ativo. Uma única transação atualiza ocorrência e histórico. Revisão esperada rejeita toque ou ação obsoleta.
- Aviso na tela inicial e aba Cuidados; datas recalculadas ao retomar o app.
- Arquivar mantém histórico; excluir veículo remove também seus cuidados, com confirmação explícita.

## Ainda falta

1. Gerar e validar scaffold Android, applicationId, launcher, pin do SDK e lockfile em ambiente aprovado.
2. Alarmes/notificações locais Android com canais estáveis, permissão contextual, reconciliação idempotente após gravação, cancelamento ao arquivar/concluir, reinício do aparelho, mudança de fuso, abertura da ocorrência correta e comportamento em app fechado. Não prometer horário exato sob restrições do Android. Lembretes por km dependem de odômetro manual.
3. Adiar lembrete sem marcar realização, lembretes de atualização de km, escolha de horário e antecedência, alertas separados de revisão e conferência, retorno da notificação e testes físicos.
4. Acessibilidade e UX real: 320 dp, fonte 2x, claro/escuro, teclado, rotação, cancelamento, erro, lista extensa e contraste. Ajustar ícones para identidade Phosphor.
5. Formatação, análise, suíte Flutter e validação SQLite Android real. Testes de memória não provam persistência em processo morto. CI e distribuição seguem os gates do SDK; nenhum release oficial.

## Evidências

Oito testes unitários/controlador e um teste de widget adicionados, não executados. O ambiente de preparação não contém Flutter/Dart; não houve instalação, build ou teste físico. A implementação do Android e as notificações não fazem parte deste commit inicial. A versão 0.2.0+2 é de desenvolvimento.
