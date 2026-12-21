allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Workaround for AGP 9.3 Lint + JDK 17 crash (List.removeLast NoSuchMethodError)
    // inside third-party plugins such as :google_sign_in_android.
    tasks.configureEach {
        if (name.contains("lintVital", ignoreCase = true)) {
            enabled = false
        }
    }

    afterEvaluate {
        if (project.name != "app" && project.plugins.hasPlugin("com.android.library")) {
            val androidExt = project.extensions.findByName("android")
            if (androidExt != null) {
                val method = androidExt.javaClass.methods.firstOrNull {
                    it.name == "compileSdkVersion" && it.parameterTypes.size == 1 && it.parameterTypes[0] == Int::class.javaPrimitiveType
                }
                val getter = androidExt.javaClass.methods.firstOrNull {
                    it.name == "getCompileSdkVersion" && it.parameterTypes.isEmpty()
                }
                val currentRaw = getter?.invoke(androidExt)?.toString() ?: ""
                val currentApi = Regex("""\d+""").find(currentRaw)?.value?.toIntOrNull() ?: 0
                if (currentApi < 36) {
                    method?.invoke(androidExt, 36)
                }
            }
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
