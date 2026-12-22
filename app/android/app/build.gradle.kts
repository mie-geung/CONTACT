import java.net.URI
import java.util.Base64
import java.util.Properties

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

// 알림(S10b, docs/stages/S10.md): Firebase 설정 값을 google-services.json·google-services 플러그인 없이 넣는다.
// Firebase 공식 문서("Google services Gradle plugin")에 따르면 그 플러그인은 JSON 을 아래 이름의 문자열 자원으로
// 바꿀 뿐이고, 플러그인을 못 쓰면 같은 이름의 문자열 자원을 직접 두면 된다. 그래서 gradle 속성 → resValue 로 만든다.
// - 값은 gradle 속성(-P 이름=값, ~/.gradle/gradle.properties, 또는 환경 변수 ORG_GRADLE_PROJECT_이름)에서만 읽는다.
//   저장소에는 값을 넣지 않는다.
// - 넷 다 없으면: 자원이 없음 → Firebase 가 시작하지 않음 → 알림 꺼짐(앱은 정상).
// - 일부만 있으면: 빌드 실패(조용히 알림이 꺼지면 원인을 찾기 어렵다). 오류에는 빠진 속성 이름만 적고 값은 적지 않는다.
// 속성 이름 → 만들 문자열 자원 이름(이름은 Firebase 가 정한 것이라 바꾸면 안 됨, res/raw/keep.xml 과 같아야 함).
val firebaseResources: Map<String, String> = linkedMapOf(
    "contactFirebaseAppId" to "google_app_id",
    "contactFirebaseApiKey" to "google_api_key",
    "contactFirebaseProjectId" to "project_id",
    "contactFirebaseSenderId" to "gcm_defaultSenderId",
)

// 속성 값(앞뒤 공백 없앰). 없거나 비면 null.
val firebaseValues: Map<String, String?> =
    firebaseResources.keys.associateWith { name ->
        project.findProperty(name)?.toString()?.trim()?.takeIf { it.isNotEmpty() }
    }

val firebaseEnabled: Boolean = run {
    val missing = firebaseValues.filterValues { it == null }.keys
    if (missing.isNotEmpty() && missing.size != firebaseValues.size) {
        throw GradleException("Firebase 속성이 일부만 있습니다. 빠진 것: " + missing.joinToString(", "))
    }
    // 문자열 자원에 그대로 들어가므로 Firebase 값에 쓰이는 글자만 받는다(따옴표·꺾쇠 등이 자원 XML 을 깨지 않게).
    val bad = firebaseValues.filterValues { it != null && !Regex("^[A-Za-z0-9:_.-]{1,200}$").matches(it) }.keys
    if (bad.isNotEmpty()) {
        throw GradleException("Firebase 속성 모양이 틀립니다: " + bad.joinToString(", "))
    }
    missing.isEmpty()
}

// 업로드 키(S12): app/android/key.properties 의 네 값(storeFile·storePassword·keyAlias·keyPassword).
// 파일이 없으면 null(디버그 키로 서명). 파일은 있는데 값이 빠졌으면 빌드 실패(빠진 이름만 알림, 값은 적지 않음).
val uploadKey: Map<String, String>? = run {
    val f = rootProject.file("key.properties")
    if (!f.exists()) return@run null
    val props = Properties()
    f.inputStream().use { props.load(it) }
    val names = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val missing = names.filter { props.getProperty(it).isNullOrBlank() }
    if (missing.isNotEmpty()) {
        throw GradleException("key.properties 에 값이 없습니다: " + missing.joinToString(", "))
    }
    names.associateWith { props.getProperty(it).trim() }
}

// 릴리스 빌드 값 검사(S12, docs/release.md 2절). iOS 는 app/tool/check_release_defines.sh 가 같은 규칙으로 검사한다.
// 릴리스(assembleRelease·bundleRelease)에 꼭 넣어야 하는 --dart-define 이 없으면 빌드를 실패시킨다:
// - CONTACT_SERVER: https:// 로 시작(없거나 http 면 앱이 "설정 오류" 화면으로 멈춤)
// - CONTACT_SUPPORT_EMAIL: 메일 주소 모양(없으면 신고 기능이 소리 없이 숨음 — 스토어 심사 1.2).
//   앱(lib/src/config.dart 의 supportEmailPattern·254자)과 글자 그대로 같은 규칙(S12 넓은 검정 6번 — 앱이 거절할
//   주소가 빌드를 통과하면 신고가 소리 없이 숨으므로). 바꾸면 세 곳을 함께 바꾼다(test/release_test.dart 가 확인).
// 서버 주소의 정밀한 모양 검사는 앱이 한다("설정 오류" 화면으로 크게 알림). 오류에는 빠진 이름만 적고 값은 적지 않는다.
val missingReleaseDefines: List<String> = buildList {
    val server = dartDefines["CONTACT_SERVER"]?.trim().orEmpty()
    if (!Regex("^https://[^/\\s]+").containsMatchIn(server)) add("CONTACT_SERVER(https://…)")
    val email = dartDefines["CONTACT_SUPPORT_EMAIL"]?.trim().orEmpty()
    val emailPattern = Regex("""^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$""")
    if (email.length > 254 || !emailPattern.matches(email)) add("CONTACT_SUPPORT_EMAIL")
}

val checkContactReleaseDefines = tasks.register("checkContactReleaseDefines") {
    val missing = missingReleaseDefines
    val signingWithDebugKey = uploadKey == null
    doLast {
        if (missing.isNotEmpty()) {
            throw GradleException(
                "릴리스 빌드에 꼭 넣어야 하는 값이 없거나 모양이 틀립니다: " + missing.joinToString(", ") +
                    " (docs/release.md 2절, --dart-define=이름=값)",
            )
        }
        // S12 넓은 검정 7번: 업로드 키를 깜빡하면 빌드는 성공하지만 Play 가 거절한다 — 빌드 출력에 크게 알린다.
        if (signingWithDebugKey) {
            logger.warn(
                "경고: key.properties 가 없어 디버그 키로 서명합니다 — 시험용일 뿐 Play 에 올릴 수 없습니다(docs/release.md 3절).",
            )
        }
    }
}

// 릴리스 변형의 첫 작업(preReleaseBuild)이 이 검사를 기다린다 → 값이 없으면 컴파일 전에 바로 실패.
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(checkContactReleaseDefines)
}

android {
    namespace = "app.mie.contact"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // AGP 9 는 resValue 기능이 기본으로 꺼져 있다(위 Firebase 문자열 자원에 필요).
    buildFeatures {
        resValues = true
    }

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
        // 알림(S10b): Firebase 속성이 넷 다 있을 때만 문자열 자원을 만든다(위 설명).
        if (firebaseEnabled) {
            firebaseResources.forEach { (property, resource) ->
                resValue("string", resource, firebaseValues.getValue(property)!!)
            }
        }
    }

    // 릴리스 서명(S12, docs/release.md 3절): app/android/key.properties 가 있으면 그 업로드 키로 서명한다.
    // key.properties·키 파일(.jks)은 저장소에 넣지 않는다(.gitignore). 없으면 디버그 키로 서명한다 —
    // CI·내 컴퓨터에서 릴리스 빌드를 시험하는 용도일 뿐, 스토어에 올릴 수 없다(Play 가 디버그 서명을 거절).
    signingConfigs {
        val key = uploadKey
        if (key != null) {
            create("upload") {
                storeFile = file(key.getValue("storeFile"))
                storePassword = key.getValue("storePassword")
                keyAlias = key.getValue("keyAlias")
                keyPassword = key.getValue("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (uploadKey != null) signingConfigs.getByName("upload") else signingConfigs.getByName("debug")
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

dependencies {
    // 알림(S10b): Firebase Cloud Messaging 만. 판은 BoM 하나로 고정한다(2026-12-09 출시 35.3.0 →
    // firebase-messaging 26.0.3, minSdk 24). firebase-analytics 등 다른 Firebase 모듈은 넣지 않는다.
    implementation(platform("com.google.firebase:firebase-bom:35.3.0"))
    implementation("com.google.firebase:firebase-messaging")
    // "모두 지우기"에서 Firebase 설치 ID 를 지우려고 직접 부른다(S12). firebase-messaging 이 이미 안에 쓰는 모듈이라 새 통신은 없다.
    implementation("com.google.firebase:firebase-installations")
    // NotificationCompat·NotificationManagerCompat·ActivityCompat(PushService·PushChannel).
    // share_plus 가 이미 쓰는 판과 같게 둔다(1.18 부터는 compileSdk 36.1 이 필요한데 Flutter 기본은 36).
    implementation("androidx.core:core-ktx:1.16.0")
    // 앱 잠금(S11b): res/values/styles.xml 의 Theme.AppCompat 테마 자원(local_auth 안내 — Android 8 이하 지문 창).
    implementation("androidx.appcompat:appcompat:1.7.1")
}
