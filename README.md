# Miau Carro — Batch 1 (rascunho de implementação)

Base Flutter Android offline para garagem. Cadastro e edição de carro/moto, seleção de veículo ativo, atualização de km, exclusão com confirmação e dados locais SQLite. O pin SDK foi copiado do Miaugic, mas ainda não foi validado no Miau Carro. A identidade de pacote `br.com.miau.carro` é uma proposta; confirmar antes de distribuir o primeiro APK. Sem conta, serviços pagos, notificações, fotos ou release nesta etapa.

## Preparar checkout
Esta entrega contém fontes e não um projeto Android gerado. Em ambiente aprovado com Flutter 3.50.3 / Dart compatível, rode o preflight do SDK antes dos comandos. Em uma pasta vazia separada, execute `flutter create --platforms=android --org br.com.miau --project-name miau_carro .` e copie os arquivos deste pacote por cima (substituindo o teste padrão em `test/`). Confira o applicationId gerado e ajuste de forma consistente para `br.com.miau.carro` apenas se aprovado, configure nome Miau Carro e ícone oficial. Depois:

```sh
flutter pub get
dart format lib test
flutter analyze
flutter test
flutter build apk --debug
```

O APK debug não é oficial. Commitar lockfile, estrutura Android, ícone e CI após validação. Nenhum comando Flutter foi executado nesta entrega (SDK ausente). Não usar dados pessoais em testes. A versão final do welcome, ícones Phosphor, identidade própria e validação visual são pendências.

Desenvolvido por: Clara Cavalcante
