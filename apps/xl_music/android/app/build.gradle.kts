plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val localKey = providers.environmentVariable("XL_ANDROID_KEYSTORE").orNull
val localPassword = providers.environmentVariable("XL_ANDROID_PASSWORD_FILE").orNull
val siteAssets = layout.buildDirectory.dir("generated/accountSite")
val workerDir = layout.buildDirectory.dir("generated/xlWorker")
val isProbe = providers.gradleProperty("target").orNull.orEmpty()
    .replace('\\', '/').endsWith("tool/android_probe.dart")
val workspace = rootProject.projectDir.resolve("../../..").canonicalFile
val targetPlatforms = providers.gradleProperty("target-platform")
    .orElse("android-arm,android-arm64,android-x64")

android {
    namespace = "com.xinglanzhenke.xl_music"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.xinglanzhenke.xl_music"
        // Keep the acceptance harness and all its fixtures out of real installs.
        if (isProbe) {
            applicationIdSuffix = ".probe"
        }
        manifestPlaceholders["xlAppLabel"] = if (isProbe) "XLMusic Tests" else "XLMusic"
        manifestPlaceholders["xlActivity"] = if (isProbe) ".ProbeActivity" else ".MainActivity"
        manifestPlaceholders["xlVersionBuild"] = flutter.versionCode.toString()
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    if (localKey != null && localPassword != null) {
        val signing = signingConfigs.create("localRelease") {
            storeFile = file(localKey)
            storePassword = file(localPassword).readText().trim()
            keyAlias = "xlmusic"
            keyPassword = storePassword
        }
        buildTypes.getByName("release").signingConfig = signing
    }

    // An approved plugin runs in a one-shot worker. Install the executable
    // with the signed native libraries, never into a writable data directory.
    sourceSets.getByName("main").assets.srcDir(siteAssets.get().asFile)
    if (isProbe) sourceSets.getByName("main").java.srcDir("src/probe/kotlin")
    sourceSets.getByName("main").jniLibs.srcDir(workerDir.get().asFile)
    packaging.jniLibs.useLegacyPackaging = true
}

val buildPluginWorker by tasks.registering(Exec::class) {
    val ndk = androidComponents.sdkComponents.sdkDirectory.get().asFile
        .resolve("ndk/${flutter.ndkVersion}")
    val script = workspace.resolve("scripts/build-android-worker.py")
    inputs.files(script, workspace.resolve("Cargo.toml"), workspace.resolve("Cargo.lock"))
    inputs.files(workspace.resolve("crates/plugin-runtime").walk().filter { it.isFile }.toList())
    inputs.files(workspace.resolve("crates/source-worker").walk().filter { it.isFile }.toList())
    inputs.property("targets", targetPlatforms)
    inputs.property("ndkVersion", flutter.ndkVersion)
    outputs.dir(workerDir)
    commandLine("python3", script, ndk, workerDir.get().asFile, targetPlatforms.get())
}
val compileSiteAssets by tasks.registering(Exec::class) {
    val script = workspace.resolve("scripts/android-web-assets.py")
    inputs.files(script, file("../../macos/Runner/AccountSiteReader.swift"),
        file("../../macos/Runner/NeteaseVerification.swift"),
        file("../../windows/runner/qq_site.js"),
        file("../../windows/runner/netease_verification.js"))
    outputs.dir(siteAssets)
    commandLine("python3", script, siteAssets.get().asFile)
}
tasks.named("preBuild").configure { dependsOn(buildPluginWorker, compileSiteAssets) }

dependencies {
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.webkit:webkit:1.14.0")
    if (isProbe) implementation("com.google.zxing:core:3.5.3")
    // Compile the transport callback fixture against audio_service's media API.
    androidTestImplementation("androidx.media:media:1.7.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
