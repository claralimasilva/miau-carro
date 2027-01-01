# Batch 3 — gastos e consumo

## Funcionalidades
- Aba Gastos e resumo no início; abastecimento e despesa em fluxos separados, com cadastro, edição, exclusão confirmada, data retroativa, posto e observação.
- Total mensal/anual, média mensal do ano (meses decorridos no ano corrente), evolução mensal, categorias, quantidade e volume de abastecimentos, preço por litro, consumo médio ponderado e custo de combustível por km, histórico por período e categoria.
- Valores monetários em centavos e volume em mililitros; combustível é uma categoria do mesmo livro de gastos, sem dupla contagem. Valores representam registros manuais, não saldo bancário.
- Consumo só entre tanques cheios, somando litros e custo dos abastecimentos posteriores ao tanque inicial até o fechamento. Parcial integra o ciclo. Mudança de combustível, abastecimento faltante marcado ou leitura decrescente reinicia a base. Ciclo pertence ao período de fechamento, mesmo se começou antes. Não estimar autonomia sem capacidade e nível atual do tanque. Custo/km é apenas combustível; não confundir com custo total do carro.
- Ao registrar abastecimento de hoje, opção de atualizar odômetro na mesma transação se km não regredir. Histórico retroativo, edição/exclusão não alteram odômetro atual. Se excluir um abastecimento que realmente aconteceu, marcar o próximo como ciclo incompleto para não calcular consumo incorreto.
- Migração JSON 1/2→3 em SQLite sem apagar garagem/cuidados; leitor nativo de avisos aceita schema 3. IDs/revisões estáveis, preservação do estado anterior em erro, exclusão de veículo inclui gastos com confirmação.
- Mantém pacote Android, assinatura, workflow e version.json anteriores. Versão de desenvolvimento 0.3.0; CI calcula versão real.

## QA
Skills ux-uso-real e auditoria-bugs-flutter consultadas. Dez testes escritos cobrem decimais, ciclos, filtros, migração, persistência, concorrência/revisão e falha de escrita, histórico retroativo, integração de UI e isolamento. CI deve validar análise/testes/build; teste físico pendente. Conferir teclado, 320 dp, fonte 2x, claro/escuro, rotação, filtros, scroll, retorno, duplicação, atualizar km e lembretes Android após migração. Não afirmar testes executados localmente; toolchain ausente.
