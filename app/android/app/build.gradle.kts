import java.io.File
import java.io.FileInputStream
import java.util.Properties
import org.gradle.api.GradleException

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val releaseStorePath: String? =
    keystoreProperties.getProperty("storeFile")?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv("INFRAASSIST_KEYSTORE_PATH")?.trim()?.takeIf { it.isNotEmpty() }
val releaseStorePassword: String? =
    keystoreProperties.getProperty("storePassword")?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv("INFRAASSIST_KEYSTORE_PASSWORD")?.trim()?.takeIf { it.isNotEmpty() }
val releaseKeyAlias: String? =
    keystoreProperties.getProperty("keyAlias")?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv("INFRAASSIST_KEY_ALIAS")?.trim()?.takeIf { it.isNotEmpty() }
val releaseKeyPassword: String? =
    keystoreProperties.getProperty("keyPassword")?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv("INFRAASSIST_KEY_PASSWORD")?.trim()?.takeIf { it.isNotEmpty() }

val hasReleaseSigning =
    releaseStorePath != null &&
        releaseStorePassword != null &&
        releaseKeyAlias != null &&
        releaseKeyPassword != null

val isReleaseBuildRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}

android {
    namespace = "com.iitp.infraassist.infra_assist"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.iitp.infraassist.infra_assist"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                val resolvedStore = File(releaseStorePath!!)
                storeFile = if (resolvedStore.isAbsolute) resolvedStore else rootProject.file(releaseStorePath)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else if (isReleaseBuildRequested) {
                throw GradleException(
                    "Release signing credentials are missing. Create untracked android/key.properties " +
                        "(see android/key.properties.example) or export INFRAASSIST_KEYSTORE_* env vars."
                )
            }
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

flutter {
    source = "../.."
}
