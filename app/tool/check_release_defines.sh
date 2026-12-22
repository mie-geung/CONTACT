#!/bin/sh
# 릴리스 빌드 값 검사(S12). iOS 빌드 단계(Xcode "Check release values")가 부른다. Android 는 build.gradle.kts 에 같은 규칙이 있다.
#
# 릴리스(Release) 빌드에 꼭 넣어야 하는 --dart-define 값이 없으면 빌드를 실패시킨다:
#   - CONTACT_SERVER        : https:// 로 시작하는 서버 주소(없거나 http 면 앱이 "설정 오류" 화면으로 멈춤)
#   - CONTACT_SUPPORT_EMAIL : 신고 메일 주소(없으면 신고 기능이 소리 없이 숨어 스토어 심사 1.2 에 걸릴 수 있음)
# 서버 주소의 정밀한 모양 검사는 앱(app/lib/src/config.dart)이 한다("설정 오류" 화면으로 크게 알림).
# 메일은 앱이 조용히 신고를 숨기므로, 앱의 supportEmailPattern·254자와 글자 그대로 같은 규칙으로 본다
# (앞뒤 공백을 지운 뒤 — 앱과 같음. S12 넓은 검정 6번). 바꾸면 세 곳을 함께 바꾼다(test/release_test.dart 가 확인).
# 오류에는 빠진 이름만 적고 값은 적지 않는다.
#
# 입력(환경 변수):
#   CONFIGURATION : Xcode 빌드 구성. Release 가 아니면(Debug·Profile) 아무것도 하지 않는다.
#   DART_DEFINES  : Flutter 가 넘기는 값 목록. "이름=값" 을 Base64 로 바꿔 쉼표로 이은 것.

if [ "${CONFIGURATION:-}" != "Release" ]; then
  exit 0
fi

server=""
email=""
old_ifs=$IFS
IFS=','
for item in ${DART_DEFINES:-}; do
  IFS=$old_ifs
  decoded=$(printf '%s' "$item" | base64 --decode 2>/dev/null) || decoded=""
  case "$decoded" in
    CONTACT_SERVER=*) server=${decoded#CONTACT_SERVER=} ;;
    CONTACT_SUPPORT_EMAIL=*) email=${decoded#CONTACT_SUPPORT_EMAIL=} ;;
  esac
  IFS=','
done
IFS=$old_ifs

missing=""
case "$server" in
  https://?*) ;;
  *) missing="$missing CONTACT_SERVER(https://…)" ;;
esac
# 앞뒤 공백(빈칸·탭·줄바꿈)을 지운다(앱의 trim 과 같게). 가운데 줄바꿈은 그대로 두어 아래에서 거절한다
# (grep 은 줄마다 보므로 줄바꿈이 섞인 값은 먼저 뺀다 — 앱의 규칙도 줄바꿈을 받지 않음).
nl='
'
while :; do
  case "$email" in
    [[:space:]]*) email=${email#?} ;;
    *) break ;;
  esac
done
while :; do
  case "$email" in
    *[[:space:]]) email=${email%?} ;;
    *) break ;;
  esac
done
email_pattern='^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$'
email_ok=0
case "$email" in
  *"$nl"*) ;;
  *)
    if [ -n "$email" ] && [ "${#email}" -le 254 ] &&
      printf '%s\n' "$email" | LC_ALL=C grep -Eq "$email_pattern"; then
      email_ok=1
    fi
    ;;
esac
if [ "$email_ok" -ne 1 ]; then
  missing="$missing CONTACT_SUPPORT_EMAIL"
fi

if [ -n "$missing" ]; then
  echo "error: 릴리스 빌드에 꼭 넣어야 하는 값이 없거나 모양이 틀립니다:$missing (docs/release.md 2절, --dart-define=이름=값)"
  exit 1
fi
exit 0
