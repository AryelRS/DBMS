// AppGallery procesa la configuración local; no se aplica el plugin de Google.
buildscript {
    repositories {
        maven { url = uri("https://developer.huawei.com/repo/") }
        mavenCentral()
        google()
    }
    dependencies {
        classpath("com.huawei.agconnect:agcp:1.9.1.304") {
            // El plugin APMS transitivo arrastra AGP 4 y rompe el DSL moderno.
            exclude(group = "com.android.tools.build", module = "gradle")
        }
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://developer.huawei.com/repo/") }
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
