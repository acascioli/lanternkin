plugins {
    kotlin("jvm") version "2.4.21" apply false
    kotlin("plugin.serialization") version "2.4.21" apply false
    kotlin("plugin.compose") version "2.4.21" apply false
    id("com.android.application") version "9.5.3" apply false
}

// The app must work on phones without Google services: none of their libraries may come in,
// not even through another library.
subprojects {
    configurations.configureEach {
        incoming.afterResolve {
            val forbidden = resolutionResult.allComponents.mapNotNull { it.moduleVersion?.group }
                .filter { it.startsWith("com.google.android.gms") || it.startsWith("com.google.firebase") }
            check(forbidden.isEmpty()) { "Google services are not allowed: $forbidden" }
        }
    }
}
