allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

// audio_service 0.18.19 maps explicit headset PLAY and PAUSE to the
// single-button toggle. A repeated PAUSE can consequently start playback.
// Route those two keys through the plugin's existing transport callbacks.
// Only stage Android sources under build/. Never edit the shared pub cache.
project(":audio_service") {
    val sources = layout.projectDirectory.dir("src/main/java")
    val staged = layout.buildDirectory.dir("generated/xlMediaKeys/java")
    val mediaKeys = tasks.register<Sync>("stageXlMediaKeys") {
        from(sources)
        into(staged)
        doLast {
            val file = staged.get().file("com/ryanheise/audioservice/AudioService.java").asFile
            var source = file.readText()
            for (name in listOf("PLAY", "PAUSE")) {
                val button = "case KeyEvent.KEYCODE_MEDIA_$name:"
                val action = "case KEYCODE_BYPASS_$name:"
                check(source.split(button).size == 2 && source.split(action).size == 2) {
                    "audio_service media key handling changed. Review the Android transport mapping."
                }
                source = source.replace(button, "").replace(action, "$button\n                $action")
            }
            file.writeText(source)
        }
    }
    pluginManager.withPlugin("com.android.library") {
        extensions.configure<com.android.build.api.dsl.LibraryExtension> {
            sourceSets.getByName("main").java.setSrcDirs(listOf(staged))
        }
        tasks.named("preBuild").configure { dependsOn(mediaKeys) }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
