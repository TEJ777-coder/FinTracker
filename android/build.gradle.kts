import org.gradle.api.Action
import org.gradle.api.JavaVersion
import org.gradle.api.tasks.compile.JavaCompile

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

subprojects {
    if (project.name == "another_telephony") {
        val setJava8: (Any) -> Unit = { ext ->
            val compileOptions = ext.javaClass.getMethod("getCompileOptions").invoke(ext)
            if (compileOptions != null) {
                compileOptions.javaClass
                    .getMethod("setSourceCompatibility", JavaVersion::class.java)
                    .invoke(compileOptions, JavaVersion.VERSION_1_8)
                compileOptions.javaClass
                    .getMethod("setTargetCompatibility", JavaVersion::class.java)
                    .invoke(compileOptions, JavaVersion.VERSION_1_8)
            }
        }

        plugins.withId("com.android.library") {
            extensions.findByName("androidComponents")?.let { components ->
                val finalizeAction = components.javaClass.methods.firstOrNull {
                    it.name == "finalizeDsl" &&
                        it.parameterCount == 1 &&
                        it.parameterTypes[0] == Action::class.java
                }
                if (finalizeAction != null) {
                    finalizeAction.invoke(components, object : Action<Any> {
                        override fun execute(ext: Any) = setJava8(ext)
                    })
                } else {
                    val finalizeFn = components.javaClass.methods.firstOrNull {
                        it.name == "finalizeDsl" &&
                            it.parameterCount == 1 &&
                            it.parameterTypes[0].name == "kotlin.jvm.functions.Function1"
                    }
                    finalizeFn?.invoke(components, setJava8)
                }
            }
        }
    }
}

gradle.projectsEvaluated {
    subprojects.find { it.name == "another_telephony" }?.let { telephonyProject ->
        telephonyProject.tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = JavaVersion.VERSION_1_8.toString()
            targetCompatibility = JavaVersion.VERSION_1_8.toString()
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}