# Manual PDF direto

O catálogo inicial contém URLs públicas dos fabricantes, consultadas em 01/01/2027,
identificadas pela edição publicada: Fiat Grand Siena 2014/2015/2016,
Volkswagen Gol 2020, Honda CG 160 Fan/Titan 2019. São links para os arquivos
oficiais, não cópias redistribuídas nem resultados de busca. A lista não cobre
todos os fabricantes/modelos. Não foi localizado um PDF oficial Grand Siena
2012/2013; a Fiat orienta contato para modelos antigos
(https://servicos.fiat.com.br/manuais.html). Não equiparar Siena a Grand Siena.
A edição de outro ano é oferecida somente para o mesmo modelo e exige escolha
explícita; não garante compatibilidade de motorização, câmbio ou especificações.

Fontes: cada URL integral está em lib/manual_catalog.dart. Acesso físico ao PDF
ainda deve ser testado; uma fonte que deixar de responder não é substituída
por site de pesquisa ou documento de outro modelo.
Download nativo HTTPS somente dos diretórios oficiais permitidos, sem
redirecionamento, conexão/leitura/duração limitadas, validação de assinatura
PDF e limite real de 10 MiB. Não envia placa, conta ou histórico. O arquivo
fica privado; o registro estável por veículo/URL evita baixar novamente ao
abrir. Ação principal abre o arquivo local pelo visualizador Android; a busca
local está no menu de cada manual. A importação SAF continua disponível.
Sem novos serviços, credenciais, permissões, alterações de schema ou
mudança do pipeline de release. Sem geração de especificações.

Testes: catálogo de edição/modelo/tipo, download/salvamento/abertura com
MethodChannel simulado, reabertura sem download e cancelamento de edição
alternativa. CI e download/visualizador reais no Android pendentes.
