# Batch 1 — critérios e evidências

Implementação inicial, não compilada. Skills consultadas: ux-uso-real e auditoria-bugs-flutter. A suíte contém seis testes de modelo/controlador e dois de widget preparados, não executados. Storage simulado não prova durabilidade SQLite.

| Área | Critério | Estado |
|---|---|---|
| Cadastro | Marca/modelo obrigatórios, ano e km validados, dados mantidos em erro | código + testes parciais |
| Garagem | IDs estáveis, ativo válido, troca e exclusão persistidas | código + testes simulados |
| Persistência | SQLite transacional; corrupção bloqueia escritas; sem sucesso antecipado | código + testes simulados, teste físico pendente |
| Concorrência | operação única, duplo toque não duplica, descarte seguro | código + teste simulado |
| UX | ações próximas, sem controles fictícios, carregamento/erro/vazio distintos | código; inspeção em dispositivo pendente |
| Acessibilidade | 320 dp, fontes 2x, temas claro/escuro, rotação, teclado e contraste | um teste de largura escrito; restante pendente |
| Identidade | tema SDK, nome, crédito, ícones Phosphor e launcher próprios | tema e crédito no código; ícones finais pendentes |
| Build | dependências resolvidas, formato/análise/testes, APK debug e smoke | bloqueado por ausência do Flutter |
| Dados | reiniciar/matar processo, escrita interrompida, corrigir odômetro, restauração | validação Android pendente |
| Conta, notificações, atualização | implementar nos batches próprios antes da versão oficial | pendente, fora do Batch 1 |

Ajustes necessários antes de release: testar descarte do formulário (incluindo Voltar e rotação), usar welcome SDK validado, conferir pin e Material UI, adicionar ícones e revisar fluxo de edição/seleção em telas estreitas, políticas de dados locais e configuração do Android. Não declarar conclusão com base no código estático.
