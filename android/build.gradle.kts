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

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// Android lint'in release öncesi "lintVital" analizi image_picker_android
// eklentisinin Java kaynaklarında çöküyor (lint aracındaki JavaDocParser
// NoSuchMethodError hatası). Bu adım yalnızca statik analizdir; uygulama
// kodu flutter analyze + flutter test ile CI'da ayrıca denetleniyor.
subprojects {
    tasks.matching { it.name.startsWith("lintVital") }.configureEach { enabled = false }
}
