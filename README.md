# Miau Carro

Garagem, verificações e revisões por data e quilometragem, histórico e avisos locais Android. Funciona offline, sem login obrigatório. Desenvolvido por: Clara Cavalcante.

## Checkout e validação

Flutter 3.50.3 / Dart >=3.14.3. O Android é gerado pelo template fixado do Flutter e pelo overlay versionado (`android-overlay/`); a pasta gerada não é commitada. Identidade Android: `br.com.miau.carro`. Após preflight do Miau SDK em um ambiente preparado:

```sh
bash scripts/prepare_android.sh
flutter pub get
dart format lib test
flutter analyze
flutter test
flutter build apk --debug
```

O debug não é distribuído como oficial. O workflow verifica PRs e, após push na main, publica APK com a assinatura permanente do ambiente protegido. Consulte [distribuição](docs/release.md) e [QA Batch 2](docs/batch-2-qa.md). A versão do pubspec é base de desenvolvimento; a versão efetiva do APK é calculada pela CI.

A configuração foi escrita sem toolchain Flutter local. A primeira execução deve validar o template/SDK, lockfile resolvido, Java, permissões e build. Testes físicos de notificações, layout e atualização ainda necessários.
