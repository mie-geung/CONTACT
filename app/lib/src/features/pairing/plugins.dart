// 친구 연결에 쓰는 플러그인(카메라 QR 찍기·앱 링크·공유 창)을 작은 인터페이스 뒤에 둔다(CLAUDE.md).
// 화면 테스트는 가짜를 넣는다. 링크·카드·토큰은 로그에 찍지 않는다.

import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus/share_plus.dart';

import '../photo/photo_picker.dart';

/// 앱 링크로 들어온 주소(원문 문자열). `Uri` 로 바꾸지 않는다 — S2 해석기는 글자 그대로 앞부분을
/// 비교하므로 정규화(대소문자·퍼센트 인코딩)가 끼면 어긋날 수 있다.
abstract interface class AppLinkSource {
  /// 앱을 연 링크(없으면 null).
  Future<String?> initialLink();

  /// 앱이 켜져 있는 동안 들어오는 링크.
  Stream<String> get links;
}

/// 공유 창.
abstract interface class ShareSheet {
  /// 글자 하나(초대 링크)를 공유한다.
  Future<void> shareText(String text);
}

/// QR 찍기 미리보기.
abstract interface class QrScannerFactory {
  /// 카메라 미리보기 위젯. 읽은 글자는 [onCode], 카메라 권한이 없으면 [onDenied],
  /// 그 밖의 이유로 카메라를 쓸 수 없으면(카메라 없음·사용 중·지원 안 함·초기화 실패) [onUnavailable].
  Widget build({
    required ValueChanged<String> onCode,
    required VoidCallback onDenied,
    required VoidCallback onUnavailable,
  });
}

/// 화면이 쓰는 플러그인 묶음.
class PairingPlugins {
  const PairingPlugins({
    required this.scanner,
    required this.share,
    required this.links,
    this.photos,
  });

  /// 실제 기기용.
  factory PairingPlugins.platform() => PairingPlugins(
    scanner: const MobileQrScanner(),
    share: const SharePlusSheet(),
    links: AppLinksSource(),
    photos: ImagePickerPhotoPicker(),
  );

  final QrScannerFactory scanner;
  final ShareSheet share;
  final AppLinkSource links;

  /// 사진 고르기(S7). 없으면 방 화면이 + 버튼을 숨긴다.
  final PhotoPicker? photos;
}

// ---------------------------------------------------------------- 실제 구현

/// app_links 의 문자열 API.
class AppLinksSource implements AppLinkSource {
  AppLinksSource() : _links = AppLinks();

  final AppLinks _links;

  @override
  Future<String?> initialLink() => _links.getInitialLinkString();

  @override
  Stream<String> get links => _links.stringLinkStream;
}

/// share_plus.
class SharePlusSheet implements ShareSheet {
  const SharePlusSheet();

  @override
  Future<void> shareText(String text) async {
    await SharePlus.instance.share(ShareParams(text: text));
  }
}

/// mobile_scanner. Android 는 Google ML Kit(기기 안 인식), iOS 는 Apple Vision.
/// ML Kit 의 자동 확대(autoZoom)는 찍기 세션 정보를 더 모으므로 끈다(기본값이지만 분명히 적음).
/// ML Kit 사용 통계 전송 막기는 AndroidManifest.xml 참고(제안).
class MobileQrScanner implements QrScannerFactory {
  const MobileQrScanner();

  @override
  Widget build({
    required ValueChanged<String> onCode,
    required VoidCallback onDenied,
    required VoidCallback onUnavailable,
  }) => _ScannerView(
    onCode: onCode,
    onDenied: onDenied,
    onUnavailable: onUnavailable,
  );
}

class _ScannerView extends StatefulWidget {
  const _ScannerView({
    required this.onCode,
    required this.onDenied,
    required this.onUnavailable,
  });

  final ValueChanged<String> onCode;
  final VoidCallback onDenied;
  final VoidCallback onUnavailable;

  @override
  State<_ScannerView> createState() => _ScannerViewState();
}

class _ScannerViewState extends State<_ScannerView> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    autoZoom: false,
  );
  bool _errorSent = false;

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MobileScanner(
      controller: _controller,
      onDetect: (capture) {
        for (final b in capture.barcodes) {
          final raw = b.rawValue;
          if (raw != null) {
            widget.onCode(raw);
            return;
          }
        }
      },
      errorBuilder: (context, error) {
        // 오류는 한 번만 알린다. 권한 거부는 "설정에서 허용" 한 줄, 그 밖(카메라 없음·사용 중·지원 안 함 등)은
        // "카메라를 쓸 수 없어요" 한 줄(S5 넓은 검정 8번).
        if (!_errorSent) {
          _errorSent = true;
          final denied =
              error.errorCode == MobileScannerErrorCode.permissionDenied;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            denied ? widget.onDenied() : widget.onUnavailable();
          });
        }
        return const SizedBox.expand();
      },
    );
  }
}
