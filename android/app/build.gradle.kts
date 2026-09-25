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
