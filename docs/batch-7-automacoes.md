# Complemento Batch 7 — automações e retomada

## Busca de manuais e informações
Manual e ferramentas > Buscar manual e informações na internet. Gera a pesquisa pelo fabricante, modelo, ano-modelo e transmissão cadastrados; campo opcional para motorização/versão. Link direto aos portais oficiais de Fiat, VW, Chevrolet, Honda (carro e moto), Ford, Renault e Hyundai, verificados em 01/01/2027. Consultas por assunto: PDF, ficha técnica, manutenção, pneus, óleo, arrefecimento, câmbio, painel. Filtro de domínio oficial opcional; marcas sem portal conhecido usam busca geral. O app abre o navegador por ação explícita e não raspa páginas, não usa API paga, não captura resultados nem baixa/atribui manual sem confirmação. Baixar o PDF no navegador e importar pelo fluxo SAF existente. Não enviar nickname, ID, placa, conta ou histórico na consulta. Não confundir resultado de busca com especificação validada; o portal Fiat informa cobertura dos últimos 5 anos, modelos antigos podem exigir consulta à montadora. Fontes:
- https://servicos.fiat.com.br/manuais.html
- https://www.vw.com.br/pt/servicos-e-acessorios/servicos-e-produtos/manuais-e-garantia/manuais.html
- https://www.chevrolet.com.br/content/chevrolet/sa/br/pt/index/services/owner-manuals.html
- https://www.honda.com.br/pos-venda/automoveis/escolha-veiculo
- https://www.honda.com.br/pos-venda/motos/manual-e-guia
- https://www.ford.com.br/support/owner-manuals/
- https://www.renault.com.br/manuais.html
- https://www.hyundai.com.br/proprietarios.html

## Cuidados sugeridos
Cadastro tem opt-out explícito e cria veículo + sete verificações básicas (carro/moto adaptado) numa única transação. Rotina inicial de 7/14 dias editável, não recomenda intervalo de troca nem registra cuidado realizado. Itens que dependem de equipamento têm orientação condicional. Para veículos existentes, Cuidados > Cuidados sugeridos seleciona e adiciona somente ausentes; IDs estáveis por veículo e aliases conhecidos evitam repetir os presets e não reativam arquivados. Não deduzir equivalência semântica de todo título livre. Guia de serviços exige preencher data/km com base no manual. Dicas gerais de inspeção fundamentadas em https://www.gov.br/dnit/pt-br/assuntos/noticias/manutencao-preventiva-gera-mais-seguranca-no-transito ; os 7/14 dias são escolha de lembrete do app, não recomendação da montadora.

## Retomada
A garagem já carregava SQLite somente na inicialização. Não refazer load em resume; refresh de alarmes coalescido por 2 min, imediato após gravação ou mudança de dia. Não reconstruir tela inteira a cada resume; só quando o dia muda ou há mudanças reais. Última aba persiste em SharedPreferences (sem dados sensíveis), e retorno de notificação tem precedência. Atualização mantém cache do manifesto validado por 6 h inclusive entre processos, invalidado por mudança de versionCode/relógio; botão manual ignora cache; instalação sempre consulta manifesto fresco e verifica pacote/hash/certificado. Sync coalesce mudanças e callbacks OAuth, cooldown 45s nas retomadas rápidas, primeira carga/callback/retry e polling em uso mantidos; não entrar em estado ocupado a cada tick sem automação configurada. Não prometer impedir Android de matar processo. Após reiniciar, só restaura aba, não formulário ainda não salvo nem todas as rotas. Testes físicos de ciclo de vida, navegador, retomada, login e notificações pendentes.

## QA
Cinco testes novos para criação atômica, escopo, aliases/arquivamento, consulta sem nickname/ID, portal por marca e fallback. Verificar manual de veículo antigo, retorno de navegador sem perder tela, 10 reaberturas curtas, force-stop/cold start (SQLite inevitável), troca de aba seguida de processo morto, verificação manual de versão e instalação. Não afirmar melhora de tempo em ms sem medir dispositivo.
