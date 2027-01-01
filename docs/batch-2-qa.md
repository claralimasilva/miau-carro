# Batch 2 — cuidados preventivos e Android

Implementação de código, sem validação Flutter/Android neste ambiente.

## Escopo
- Cadastro, edição, arquivamento, recorrência por data/km, histórico imutável, migração v1→v2, transação única e isolamento por veículo.
- Categorias de verificação e revisão, horário e antecedência por cuidado, adiamento de 1/3/7 dias sem concluir e sem alterar prazo, retorno da notificação validado por revisão/veículo.
- Android: um alarme inexato recalcula da SQLite autoritativa após gravação, retorno, reinício, troca de horário/fuso e atualização. Canais estáveis, permissão contextual e estado dos ajustes; lembrete do odômetro após sete dias da última leitura. Android pode atrasar ou impedir entrega após force-stop/recusa/bateria; não contornar.
- Atualizador e APK automático: veja release.md. Ícone vetorial inicial e notificação monocromática; identidade definitiva e Phosphor ainda requerem revisão visual.

## Critérios de aceite
- CI do PR: dependências, análise, testes, build debug. 19 testes Flutter escritos ao todo; nenhum executado localmente. Formatação apenas diagnóstica até o primeiro runner gerar patch de formato; lockfile e versão resolvida a validar.
- Aparelho real: criar veículo, lembrete data/km e ambos, concluir e reabrir, editar, adiar, arquivar, atualizar odômetro, remover veículo; matar processo, reboot, fuso, bloquear tela, negar/conceder permissão, desligar canal, tocar aviso válido/antigo, repetir sem duplicar e verificar SQLite. Testar 320 dp, fonte ampliada, escuro, teclado, contraste e rotação.
- Atualização: instalar APK permanente, publicar versão de código maior, verificar feed e certificado, aceitar/rejeitar instalação e preservar dados. Testar manifesto inválido, offline, APK alterado, certificado divergente e link quebrado. 
- O app é Android local-first, sem serviços pagos, conta ou compartilhamento nesta fase. Não declarar release, build ou teste físico sem evidência.
