import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProps = Properties()
val signingCandidates = listOfNotNull(
    System.getenv("RELAY_ANDROID_KEY_PROPS")?.takeIf { it.isNotBlank() }?.let { File(it) },
    rootProject.file("key.properties"),
    File(System.getProperty("user.home"), "Library/Application Support/Relay/Signing/android-key.properties"),
)
val signingFile = signingCandidates.firstOrNull { it.exists() && it.isFile }
if (signingFile != null) {
    FileInputStream(signingFile).use { signingProps.load(it) }
}
val hasReleaseSigning = signingProps.getProperty("storeFile")?.let { File(it).exists() } == true

android {
    namespace = "dev.lyq.relay.relay_app"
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
        applicationId = "dev.lyq.relay"
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = File(signingProps.getProperty("storeFile"))
                storePassword = signingProps.getProperty("storePassword")
                keyAlias = signingProps.getProperty("keyAlias")
                keyPassword = signingProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}
