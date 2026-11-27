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
    // Glance внутри home_widget собран под Java 11. Сам плагин оставляет Kotlin на 1.8,
    // и компилятор тогда не может встроить этот байткод. Java-цель плагина уже зафиксирована.
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
}

subprojects {
    // home_widget просит glance 1.+, и Gradle берёт альфу, которой нужен compileSdk 37.
    configurations.configureEach {
        resolutionStrategy.force(
            "androidx.glance:glance:1.1.1",
            "androidx.glance:glance-appwidget:1.1.1",
        )
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
