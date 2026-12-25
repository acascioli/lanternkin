plugins {
    kotlin("jvm")
    kotlin("plugin.serialization")
}

kotlin {
    jvmToolchain(21)
    compilerOptions { allWarningsAsErrors = true }
}

dependencies {
    api(project(":engine"))
    api(project(":message"))
    implementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
    api("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.11.0")
    testImplementation(kotlin("test"))
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.11.0")
}

tasks.test {
    useJUnitPlatform()
    val vectors = rootProject.file("../protocol/pairing-vectors.json")
    val server = rootProject.file("../server")
    inputs.file(vectors)
    inputs.dir(server)
    systemProperty("pairingVectors", vectors.path)
    systemProperty("server", server.path)
}
