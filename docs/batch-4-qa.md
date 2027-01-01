# Batch 4 — documentos, diário mecânico e viagens

## Escopo
- Hub Documentos e registros acessível no Início, sem aumentar o número de destinos inferiores. CNH pessoal acessível mesmo sem veículo. IPVA, licenciamento, seguro e outros documentos por veículo; vencimento explicitamente escolhido, antecedência e horário, regularizado encerra avisos. Sem consulta fiscal nem data legal inferida.
- Canal Android de documentos, destino validado por ID e revisão, mantém canais anteriores, recebe reinício e mudança de fuso no agendador existente.
- Diário de problemas com data, sintomas, odômetro opcional e estado pendente/em avaliação/resolvido. Reparos com oficina, peças, serviços, valor de referência e comprovantes. Valor de reparo não entra automaticamente em Gastos; lançar a despesa apenas uma vez.
- Checklist por viagem com data, itens iniciais conforme carro/moto, itens personalizados, estados pendente/conferido/problema/não aplicável, histórico persistente ao salvar. Não atesta segurança do veículo.
- Anexos locais de PDF/JPG/PNG/WebP, até cinco por registro e 10 MiB cada. SAF Android sem acesso amplo a armazenamento, cópia privada, validação de tamanho e cabeçalho, abertura explícita em visualizador escolhido (que recebe acesso de leitura). Não há cloud nem backup nesta etapa. Metadados em SQLite, bytes em arquivos privados. Arquivos sem referência são limpos após sete dias em reconciliação válida; remover registro não apaga imediatamente bytes. Desinstalação pode apagar todos os dados.
- Payload schema 1/2/3→4, migração não destrutiva, operações com revisão esperada. Exclusão de veículo inclui seus registros, mantém CNH pessoal. Leitor nativo atualizado. Identidade Android, assinatura e automação de APK/feed inalteradas.

## QA
Skills UX e bugs consultadas. Nove testes novos escritos; sem execução Flutter/Android local. CI deve verificar análise, testes e build. Teste físico: importar de Downloads e provedor de documentos, cancelar, exceder tamanho, arquivo inválido, abrir, editar, excluir e reabrir; verificar persistência, espaços privados e limpeza. Testar vencimento, regularização, notificação CNH sem veículo, reboot e abertura de registro, coexistência com revisões. Validar checklist em 320 dp, tema escuro e fonte ampliada, rotação, teclado, navegação e falha de escrita. Confirmar upgrade assinado de 0.3.x preservando os dados.
