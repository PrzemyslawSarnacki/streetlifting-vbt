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
    project.evaluationDependsOn(":app")
}

// ---------------------------------------------------------------------------
// JVM target parity for plugins.
//
// AGP 9 defaults a library module's Java target to 11, while the Kotlin Gradle
// plugin defaults its jvmTarget to the Gradle JDK (21 here). Any plugin that does
// not pin both — `tflite_flutter` does not — then fails the build with
// "Inconsistent JVM Target Compatibility Between Java and Kotlin Tasks".
//
// Pinning every subproject to the same target is the correct fix rather than
// suppressing the check: mixed targets in one module can produce
// NoSuchMethodError at runtime, and the validation exists precisely to stop that.
// 17 matches the app module and is supported by minSdk 24 via D8 desugaring.
// ---------------------------------------------------------------------------
val javaTargetVersion = "17"

subprojects {
    // The app module is evaluated eagerly by `evaluationDependsOn(":app")` above,
    // so `afterEvaluate` can no longer be registered for it. It does not need this
    // anyway: it pins 17/17 in its own build file.
    if (name == "app") {
        return@subprojects
    }

    // Plugin modules disagree about the JVM target, in two different ways:
    //
    //  * `tflite_flutter` sets neither, so it gets AGP 9's Java default (11) and
    //    a Kotlin default that follows the Gradle JDK (21) — inconsistent.
    //  * `google_mlkit_*` pins both to 11 deliberately — consistent, but older
    //    than the app module.
    //
    // Both Java and Kotlin are therefore forced to the app's target. Overriding
    // only Kotlin (the obvious first fix) *creates* a mismatch in plugins that
    // pin Java to 11. `afterEvaluate` is required because the plugins' own
    // `android { compileOptions { ... } }` blocks run during evaluation; AGP
    // finalises the values afterwards.
    afterEvaluate {
        plugins.withId("com.android.library") {
            extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
                compileOptions {
                    sourceCompatibility = JavaVersion.VERSION_17
                    targetCompatibility = JavaVersion.VERSION_17
                }
            }
        }

        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
            }
        }
    }
}
