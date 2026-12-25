plugins {
    kotlin("jvm")
}

kotlin {
    jvmToolchain(21)
    compilerOptions { allWarningsAsErrors = true }
}

dependencies {
    implementation("com.ionspin.kotlin:multiplatform-crypto-libsodium-bindings:0.9.6")
    testImplementation(kotlin("test"))
    testImplementation("org.jetbrains.kotlinx:kotlinx-serialization-json:1.13.0")
}

tasks.test {
    useJUnitPlatform()
    val vectors = rootProject.file("../protocol/vectors.json")
    inputs.file(vectors)
    systemProperty("vectors", vectors.path)
}
