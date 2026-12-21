import java.net.URI
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// 앱 링크(S5)를 받을 웹 주소의 호스트. flutter build 의 --dart-define 값에서 꺼낸다:
// CONTACT_WEB_BASE 가 있으면 그 호스트, 없으면 CONTACT_SERVER 의 호스트(서버가 웹 페이지도 내보내는 기본 방식).
// 둘 다 없으면 어디에도 닿지 않는 example.invalid(링크로 앱이 열리지 않을 뿐 빌드는 된다).
// Flutter 는 dart-define 을 "이름=값" 의 Base64 를 쉼표로 이어 "dart-defines" 속성으로 넘긴다.
val dartDefines: Map<String, String> =
    (project.findProperty("dart-defines") as String?)
        ?.split(",")
        ?.mapNotNull { runCatching { String(Base64.getDecoder().decode(it)) }.getOrNull() }
        ?.mapNotNull {
            val i = it.indexOf('=')
            if (i <= 0) null else it.substring(0, i) to it.substring(i + 1)
        }
        ?.toMap()
        ?: emptyMap()

// 호스트는 소문자로 바꾼다: 앱(parseServerOrigin·parseWebBase)이 소문자 호스트로 링크를 만들고,
// Android 의 intent-filter 호스트 비교는 대소문자를 가리기 때문이다(S5 넓은 검정 4번).
fun hostOf(url: String?): String? =
    url?.let { runCatching { URI(it).host }.getOrNull() }?.lowercase()?.takeIf { it.isNotEmpty() }

val contactLinkHost: String =
    hostOf(dartDefines["CONTACT_WEB_BASE"]) ?: hostOf(dartDefines["CONTACT_SERVER"]) ?: "example.invalid"

android {
    namespace = "app.mie.contact"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 스토어에 올라가는 앱 ID (iOS 번들 ID와 같음).
        applicationId = "app.mie.contact"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Android 7.0(API 24) 이상.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // AndroidManifest.xml 의 ${contactLinkHost} 자리에 들어간다.
        manifestPlaceholders["contactLinkHost"] = contactLinkHost
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
