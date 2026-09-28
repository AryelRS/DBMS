plugins {
    id("com.android.application")
    // Flutter se aplica después de Android y Kotlin.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseStore = System.getenv("DBMS_ANDROID_KEYSTORE")
val releaseStorePassword = System.getenv("DBMS_ANDROID_STORE_PASSWORD")
val releaseAlias = System.getenv("DBMS_ANDROID_KEY_ALIAS")
val releaseKeyPassword = System.getenv("DBMS_ANDROID_KEY_PASSWORD")
val hasReleaseSigning = listOf(releaseStore, releaseStorePassword, releaseAlias, releaseKeyPassword)
    .all { !it.isNullOrBlank() }

// La versión sale de pubspec.yaml (scripts/version.py). Las compilaciones de
// depuración añaden el commit, y «.cambios» si hay cambios sin confirmar, para
// identificar el APK instalado: 0.2.0-dev+1a2b3c4d.
fun git(vararg args: String): String = runCatching {
    providers.exec {
        commandLine("git", *args)
        isIgnoreExitValue = true
    }.standardOutput.asText.get().trim()
}.getOrDefault("")
val gitCommit = git("rev-parse", "--short=8", "HEAD")
val gitDirty = git("status", "--porcelain", "--untracked-files=no").isNotEmpty()

android {
    namespace = "dev.aryel.dbms"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.aryel.dbms"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStore!!)
                storePassword = releaseStorePassword
                keyAlias = releaseAlias
                keyPassword = releaseKeyPassword
            }
        }
    }
    buildTypes {
        debug {
            if (gitCommit.isNotEmpty()) {
                versionNameSuffix = "-dev+$gitCommit" + if (gitDirty) ".cambios" else ""
            }
        }
        release {
            // Sin variables de firma se genera un artefacto sin firmar.
            if (hasReleaseSigning) signingConfig = signingConfigs.getByName("release")
            // Los controladores cargan clases por nombre; conservarlos evita roturas por R8.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

apply(from = "../db-drivers.gradle")
apply(from = "../notifications.gradle")
