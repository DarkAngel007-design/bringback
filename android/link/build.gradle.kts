plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

kotlin {
    explicitApi()
    compilerOptions {
        allWarningsAsErrors = true
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

dependencies {
    api(libs.okhttp)
    api(libs.coroutines.core)
    implementation(libs.serialization.json)
    testImplementation(kotlin("test"))
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.tls)
}

tasks.test {
    useJUnitPlatform()
    // The messages that every language must agree on.
    val examples = rootDir.resolve("../protocol/examples")
    inputs.dir(examples).withPathSensitivity(PathSensitivity.RELATIVE)
    systemProperty("examples", examples.path)
    // The real Mac code, as a program. Without it, the tests that need it are skipped.
    val mac = providers.environmentVariable("BRINGBACK_LINK_CHECK").orNull
    inputs.property("mac", mac).optional(true)
    mac?.let { systemProperty("mac", it) }
}
