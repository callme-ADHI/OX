import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile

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

// Fallback namespace & JVM 17 target alignment for legacy Android plugin modules
// (e.g. on_audio_query_android) under AGP 9 / JDK 21.
subprojects {
    plugins.withId("com.android.library") {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            val getNamespace = androidExt.javaClass.methods.firstOrNull {
                it.name == "getNamespace" && it.parameterCount == 0
            }
            val setNamespace = androidExt.javaClass.methods.firstOrNull {
                it.name == "setNamespace" && it.parameterCount == 1
            }
            val currentNs = getNamespace?.invoke(androidExt) as? String
            if (currentNs.isNullOrBlank() && setNamespace != null) {
                val manifest = file("src/main/AndroidManifest.xml")
                if (manifest.exists()) {
                    val pkgMatch = Regex("""package="([^"]+)"""")
                        .find(manifest.readText())
                    val pkg = pkgMatch?.groupValues?.getOrNull(1)
                    if (!pkg.isNullOrBlank()) {
                        setNamespace.invoke(androidExt, pkg)
                    }
                }
            }

            // Align Java compileOptions to 17 for plugins that omit them (defaulting to 11).
            val getCompileOptions = androidExt.javaClass.methods.firstOrNull {
                it.name == "getCompileOptions" && it.parameterCount == 0
            }
            val compileOptions = getCompileOptions?.invoke(androidExt)
            if (compileOptions != null) {
                compileOptions.javaClass.methods.firstOrNull {
                    it.name == "setSourceCompatibility" &&
                        it.parameterTypes.firstOrNull() == JavaVersion::class.java
                }?.invoke(compileOptions, JavaVersion.VERSION_17)
                compileOptions.javaClass.methods.firstOrNull {
                    it.name == "setTargetCompatibility" &&
                        it.parameterTypes.firstOrNull() == JavaVersion::class.java
                }?.invoke(compileOptions, JavaVersion.VERSION_17)
            }
        }
    }

    if (name != "app") {
        afterEvaluate {
            val androidExt = extensions.findByName("android")
            if (androidExt != null) {
                val getCompileSdk = androidExt.javaClass.methods.firstOrNull {
                    it.name == "getCompileSdk" && it.parameterCount == 0
                }
                val currentSdk = (getCompileSdk?.invoke(androidExt) as? Number)?.toInt()
                if (currentSdk == null || currentSdk < 36) {
                    val setCompileSdk = androidExt.javaClass.methods.firstOrNull {
                        it.name == "setCompileSdk" &&
                            it.parameterCount == 1 &&
                            (it.parameterTypes[0] == Integer::class.java ||
                                it.parameterTypes[0] == Int::class.javaPrimitiveType)
                    }
                    if (setCompileSdk != null) {
                        setCompileSdk.invoke(androidExt, 37)
                    } else {
                        androidExt.javaClass.methods.firstOrNull {
                            it.name == "compileSdkVersion" &&
                                it.parameterCount == 1 &&
                                it.parameterTypes[0] == Int::class.javaPrimitiveType
                        }?.invoke(androidExt, 37)
                    }
                }
            }
        }
    }

    tasks.withType<JavaCompile>().configureEach {
        sourceCompatibility = JavaVersion.VERSION_17.toString()
        targetCompatibility = JavaVersion.VERSION_17.toString()
    }

    tasks.withType<KotlinJvmCompile>().configureEach {
        compilerOptions {
            jvmTarget.set(JvmTarget.JVM_17)
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
