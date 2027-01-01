# Batch 5 — capacidade do backup e teste em dois aparelhos

## Capacidade antes da exportação

A tela local e a tela de nuvem mostram tamanho estimado do MCB1 completo, quantidade e bytes dos anexos, limite e excesso. O cálculo é feito a partir do snapshot e dos tamanhos validados no cadastro: JSON UTF-8, cabeçalhos dos arquivos e os 48 bytes de autenticação/criptografia. Não lê anexos grandes nem solicita senha para uma cópia que não cabe. O limite se aplica ao arquivo criptografado inteiro: 24 MiB local, 6 MiB nuvem; o limite interno de JSON é 4 MiB. A camada de codec e o empacotador Android também verificam o tamanho; arquivos legados continuam restauráveis até o limite anterior. Anexo faltante, alterado ou inválido ainda pode fazer uma exportação falhar; não omitimos nem excluímos anexos automaticamente. Quando o backup automático ultrapassa o limite, mantém dados locais e sinaliza a pausa, voltando a tentar quando a capacidade for suficiente. Restaurar permanece disponível.

## Candidato para teste sem interferir no app oficial

O job de PR publica o APK de debug como artefato GitHub Actions `miau-carro-qa`, com package `br.com.miau.carro.qa`, nome Miau Carro QA, dados/credenciais isolados do aplicativo oficial e sem atualização automática. O callback OAuth do debug usa host reservado inválido; Google não é parte deste teste. Não substitui a versão oficial e não usa a chave permanente. Baixar a mesma compilação nos dois aparelhos. Em nuvem, usar exclusivamente duas contas de teste e dados fictícios: as tabelas são as de produção, e usar uma conta real poderia afetar suas cópias remotas e compartilhamentos. Não desinstalar o app oficial.

## Aceite físico (pendente)

Registrar versão, aparelho/Android, resultado e evidência de cada cenário. Preferir anexos e nomes fictícios; nunca anexar CNH real em evidências públicas.

| Cenário | Resultado esperado |
|---|---|
| A: cadastrar veículo, cuidado, despesa, documento fictício, reparo, fotos/PDF e checklist | Persistência após fechar/reabrir |
| A: três anexos de 9 MiB | Aviso antes da senha, exportar desabilitado; nenhuma perda ou omissão de arquivos |
| A: remover somente um anexo de teste após arquivá-lo, total <24 MiB | Medidor atualiza; exportar habilitado |
| A: total local <24 MiB e remoto >6 MiB | Exportar local funciona; enviar e ativar automático na nuvem bloqueados |
| A: criar backup local <6 MiB com anexos | Arquivo .mcb salvo, abrir/transferir o arquivo cifrado sem expor senha |
| B: senha errada, cópia corrompida, cancelar prévia | Garagem anterior intacta |
| B: restaurar .mcb com senha certa e confirmar | Conferir todos os registros, abrir cada anexo, km e lembretes; reiniciar e verificar persistência |
| A/B: entrar na mesma conta fictícia em aparelhos distintos, backup remoto manual e restaurar em B | Cópia íntegra, nenhuma conta obrigatória; restauração pausa automação |
| A: ativar backup automático, alterar dado, reabrir | Primeira cópia, depois envio no máximo a cada 24 h quando houver mudanças |
| A/B: sair da conta, usar duas contas fictícias distintas; compartilhar veículo pelo ID, B receber e ambos ativar sync | Somente escopo permitido, documentos/anexos privados permanecem locais |
| A/B: redes distintas, modo avião e alterações independentes em cada aparelho | Ao voltar à conexão com app aberto, ambos recebem alterações sem duplicações |
| A/B: editar o mesmo gasto offline de formas diferentes, reconectar | Conflito sinalizado, sem sobrescrita silenciosa; escolha explícita preserva alterações independentes |
| A: revogar compartilhamento; B atualizar | Acesso remoto de B encerrado; cópia local já recebida preservada |
| Ambos: alternar temas, fonte ampliada, 320dp, reabrir | Medidor legível e ações acessíveis; modo automático segue sistema |
| Ambos: exportar/restaurar no limite, arquivo faltante, pouco espaço, interrupção | Falha clara e sem substituir dados não confirmados |

Não marcar teste físico como aprovado sem executar nos dois celulares. A automação atual requer processo em uso/reabertura. Google e atualização oficial assinada exigem validação própria. A versão oficial e seu manifesto só devem avançar após o aceite definido.
