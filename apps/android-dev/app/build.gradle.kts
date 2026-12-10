plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.splatkit.devapp"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.splatkit.devapp"
        minSdk = 29
        targetSdk = 36
        versionCode = 1
        versionName = "0.1.0"
        ndk { abiFilters += listOf("arm64-v8a") }
    }

    buildTypes {
        release {
            // Hosts ship minified; the dev app does too so a missing keep rule for a
            // native method or the JNI callback fails here, not in a host.
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }

    // Fails the build on any warning; lint.xml at the repo root lists the checks left out.
    lint {
        warningsAsErrors = true
        lintConfig = rootProject.file("../../lint.xml")
    }
}

dependencies {
    implementation(project(":splatkit"))
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.6.3")
    testImplementation("junit:junit:4.13.2")
}
