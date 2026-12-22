import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val googleServicesFile = file("google-services.json")
if (googleServicesFile.exists()) {
    apply(plugin = "com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

android {
    namespace = "com.uzair.fame"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    androidResources {
        localeFilters += listOf("en", "ur", "hi", "ar", "pa")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.uzair.fame"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

val verifyReleaseConfiguration = tasks.register("verifyReleaseConfiguration") {
    group = "verification"
    description = "Ensures release builds have Firebase Android config and a private release signing key."
    doLast {
        if (!googleServicesFile.exists()) {
            throw GradleException("Release blocked: add android/app/google-services.json for Firebase project matching Worker FIREBASE_PROJECT_ID.")
        }
        if (!keystorePropertiesFile.exists()) {
            throw GradleException("Release blocked: provide android/key.properties and the matching private upload keystore outside source control.")
        }
        val storePath = keystoreProperties.getProperty("storeFile")
        if (storePath.isNullOrBlank() || !file(storePath).exists()) {
            throw GradleException("Release blocked: key.properties storeFile is missing or does not exist.")
        }
        listOf("keyAlias", "keyPassword", "storePassword").forEach { key ->
            if (keystoreProperties.getProperty(key).isNullOrBlank()) {
                throw GradleException("Release blocked: key.properties is missing $key.")
            }
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verifyReleaseConfiguration)
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_17)
    }
}

flutter {
    source = "../.."
}
