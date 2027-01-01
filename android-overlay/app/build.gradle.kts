plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}
android {
    namespace = "br.com.miau.carro"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    defaultConfig {
        applicationId = "br.com.miau.carro"
        manifestPlaceholders["carroLabel"] = "Miau Carro"
        manifestPlaceholders["carroOAuthHost"] = "miau-conta.vercel.app"
        minSdk = maxOf(flutter.minSdkVersion, 26)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }
    signingConfigs {
        create("permanent") {
            val path = System.getenv("MIAU_CARRO_KEYSTORE")
            if (!path.isNullOrBlank()) {
                storeFile = file(path)
                storePassword = System.getenv("MIAU_CARRO_STORE_PASSWORD")
                keyAlias = System.getenv("MIAU_CARRO_KEY_ALIAS")
                keyPassword = System.getenv("MIAU_CARRO_KEY_PASSWORD")
            }
        }
    }
    buildTypes {
        debug {
            applicationIdSuffix = ".qa"
            versionNameSuffix = "-qa"
            manifestPlaceholders["carroLabel"] = "Miau Carro QA"
            manifestPlaceholders["carroOAuthHost"] = "carro-qa.invalid"
        }
        release {
            signingConfig = signingConfigs.getByName("permanent")
        }
    }
}
dependencies {
    implementation("androidx.core:core:1.15.0")
}
flutter { source = "../.." }
