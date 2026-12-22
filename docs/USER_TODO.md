# 사용자 손이 필요한 일

개발 작업자가 대신할 수 없는 일(계정·기기·결정)을 모은다. 단계가 진행되며 계속 갱신한다. ☐ 아직 · ☑ 끝남.

## 1. 결정·확인
- ☐ 앱 이름 확정(지금은 CONTACT 임시). 정해지면 표시 이름·웹 페이지·스토어 글을 바꿈.
- ☐ 계획 확인에서 새로 정한 것 확인 (PLAN.md 6장):
  - 읽음 표시를 v1에서 뺌
  - 보내기 = 배달 토큰(서명 없음), 봉인 발신자
  - 초대·처리방침·지원 페이지를 GitHub Pages(`mie-geung.github.io/contact`)로
  - 만료 시각 규칙(서버 시각·받은 때 중 이른 것, 시계 되감기 막기)
  - 알림은 네이티브, iOS에 Firebase 없음
  - 백그라운드 청소 없음(앱을 열 때 청소)
  - 사라지는 시간 3가지(1시간/24시간/7일), 기본 24시간
  - 봉투 크기 칸 누출을 받아들임(S2 최종 검정 제안, **S4 전에** 확인 권장 — 출시 뒤 바꾸면 옛 앱과 호환이 깨짐): 패딩 규칙(PROTOCOL 7장, 봉투 안쪽 길이를 256바이트 단위로 맞춤)은 그대로 두고, 서버가 "가장 작은 크기(329바이트) 봉투 = 새 연결이 아님"만은 알 수 있는 것을 받아들임. 막으려면 모든 짧은 글 봉투가 두 배(585바이트 이상)로 커지고 패딩 규칙을 바꿔야 함. 내용·보낸 사람은 어느 쪽이든 드러나지 않음.
- ☐ Figma에 없는 (제안) 화면·문구 확인:
  - 알림(S10b, (제안)): Android 알림 작은 아이콘(`app/android/app/src/main/res/drawable/ic_stat_message.xml` — 흰 단색 말풍선, 장식 없음), 알림 글 "New message"/"새 메시지"(제목 없음), 알림 채널 이름 "Messages"/"메시지". 권한은 첫 친구 연결 직후 앱이 앞에 있을 때 한 번만 물음(시작하자마자 묻지 않음, 거절하면 다시 묻지 않음 — 다시 켜기는 S11 설정 "알림" 행에서 OS 설정으로). 그리고 권한 창 없이 이미 허락된 기기(Android 12 이하, 이미 허락해 둔 iOS)도 첫 친구 연결 전에는 Apple·Google 에 알림 등록을 하지 않음(S10b 넓은 검정 3번, 제안)
  - 빈 대화 목록 문구(S4): "Add a friend with +" / "+ 를 눌러 친구를 연결하세요". S5부터 + 버튼이 보임 — 함께 확인
  - 친구 연결(S5):
    - 화면 4 영어 문구(디자인은 한국어만): "Add a friend", "Your friend scans this code to connect.", "Scan friend's QR", "Send invite link"
    - 친구 QR 찍기 화면(디자인 없음): 뒤로 + 둥근 모서리 카메라 미리보기 + 아래 회색 한 줄 "Point the camera at your friend's QR code." / "친구의 QR 코드를 비춰 주세요". 결과·오류는 같은 자리 한 줄("This code can't be used." / "쓸 수 없는 코드예요", "This is your code." / "내 코드예요", "이 링크는 이미 쓰였거나 만료됐어요")
    - 카메라 거부 한 줄: "Allow camera access in Settings." / "설정에서 카메라를 허용해 주세요"(설정 바로 열기 버튼은 넣지 않음)
    - 카메라를 쓸 수 없을 때 한 줄(권한 거부 말고 카메라 없음·사용 중 등, S5 넓은 검정 8번): "Can't use the camera. Connect with an invite link instead." / "카메라를 쓸 수 없어요. 초대 링크로 연결해 주세요"
    - iOS 카메라 권한 문구(OS 창): "The camera is used only to scan a friend's QR code. Nothing is recorded or saved." / "카메라는 친구의 QR 코드를 찍을 때만 써요. 찍은 화면은 저장하지 않아요."
    - QR·초대 링크 만들기 실패 한 줄: "Couldn't make your code. Try again." / "코드를 만들지 못했어요. 다시 시도해 주세요.", "Couldn't make a link. Try again." / "링크를 만들지 못했어요. 다시 시도해 주세요."
    - 초대 웹 페이지: 카드를 읽지 못할 때 "Someone wants to talk with you" / "친구가 대화하자고 해요", 스토어 주소 전 버튼 "Coming soon" / "곧 나와요"(비활성)(스토어 주소가 생기면 iPhone은 App Store, Android는 Google Play 문구로 바꿈 — 그때 확인)
    - 이미 친구인 사람의 코드를 찍거나 링크를 열면 확인 없이 그 방으로 감
    - 방 화면(I4)의 머리 링은 S5에서는 빈 링(메시지 기능은 S6)
  - 등록 실패 한 줄(S4): 시작하기 버튼 아래 작은 회색 "Couldn't connect. Try again." / "연결하지 못했어요. 다시 시도해 주세요."
  - 등록 실패 한 줄의 종류 구분(S4 넓은 검정 9번): 요청이 너무 많을 때(429, 기다리는 동안 버튼 꺼짐) "Too many tries. Wait a moment, then try again." / "시도가 너무 많아요. 잠시 뒤에 다시 시도해 주세요.", 기기 안 저장 실패 "Couldn't save on this phone. Try again." / "이 기기에 저장하지 못했어요. 다시 시도해 주세요."
  - 오류 한 줄 색(S4 넓은 검정 6번): 등록 실패·지우기 실패 한 줄을 연한 회색 #ADADAD(대비 2.3:1) 대신 디자인의 진한 회색 #757575(대비 4.6:1, 접근성 권장 4.5:1 이상)로 바꿈. 크기는 그대로 11. 디자인 회색 안의 바꿈이지만 확인 부탁
  - 큰 글자·키보드에서 스크롤(S4 넓은 검정 2·4번): 이름 화면은 키보드가 올라오거나 글자를 키우면 전체가 스크롤되고(버튼이 가려지지 않게), 대화 목록 제목 줄은 글자를 키우면 높아짐. 이름 입력 칸은 누르는 높이 48을 맞추려고 위 여백 4를 더함
  - 시작 실패 화면: "다시 시도"와 확인을 거친 "처음부터 다시"(S4, S3 넓은 검정 11번). 문구(제안): "Couldn't open your saved data." / "저장된 데이터를 열지 못했어요.", 확인 대화상자 "Start over?" / "처음부터 다시 시작할까요?" + "이 기기의 모든 대화와 이름이 지워져요. 되돌릴 수 없어요." [취소][지우기]
  - 설정 오류 화면(S4): 서버 주소가 빠진 잘못된 빌드에서만 보임. 버튼 없이 한 줄 "This version of CONTACT can't connect. Please update the app." / "이 CONTACT 판은 연결할 수 없어요. 앱을 업데이트해 주세요."
  - 이름 화면 입력 글자 크기 22·보통 굵기(S4, 스크린샷 비율로 정함)
  - 보내기 실패 표시, "더 보낼 수 없어요" 줄, 모두에게서 지우기 메뉴(S6)
  - 대화 화면(S6b, 자세히는 `docs/stages/S6.md`):
    - 사라진 대화 줄에 시각을 보여 주지 않음(디자인은 "Monday"). 만료 뒤 "언제 이야기했는지"가 남지 않게 마지막 활동 시각을 저장하지 않기 때문. 메시지를 아직 주고받지 않은 새 방도 "Chat cleared"/"사라진 대화"로 보임
    - 목록 아래 설명은 영어·한국어 모두 디자인 문구 그대로("The small ring shows time left until the next message disappears." / "오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요."). 링을 화면 읽기로 읽을 때의 이름표는 이 문구에 맞춰 "Time left until the next message disappears" / "가장 먼저 사라질 메시지까지 남은 시간"(제안)
    - 보내기 실패 한 줄은 다시 해도 안 되는 실패이거나 30초 넘게 못 보냈을 때만. 보내는 중 표시는 없음
    - 시각 구분 줄은 앞 메시지와 5분 넘게 떨어질 때. 보내기 원은 보낼 글이 없어도 디자인처럼 검은 원(눌러도 아무 일 없음)
    - 목록 시각: 오늘은 시각, 어제는 "Yesterday"/"어제", 2~6일 전은 요일, 7일 이상 전은 날짜("Dec 14"/"12월 14일")
    - 사라지기 직전 흐림: 남은 시간이 10% 아래로 내려가면 말풍선 전체가 점점 흐려져 마지막에 35%(디자인의 흐린 말풍선을 잰 값). 마지막에는 글자 대비가 약 2:1 로 낮아짐(디자인 모양 그대로, 큰 글자·화면 읽기에는 영향 없음 — S6b 넓은 검정 11번)
    - 링을 화면 읽기 기능이 "가장 먼저 사라질 메시지까지 남은 시간, 3시간"처럼 읽음(1분 미만·N분·N시간·48시간 넘으면 N일)
    - 기기 안 저장 오류로 보내지 못하면 입력 글을 남기고 "Couldn't send"/"보내지 못했어요" 한 줄
    - 길게 누르기 메뉴 모양: 흰 바탕·가는 회색 테두리·그림자 없음 한 줄. 상대가 서버에서 사라진 방에서는 "Delete from this device"/"이 기기에서 지우기"
    - "Message is too long"/"글이 너무 길어요" 한 줄(4,000자 안이어도 특수 문자가 많아 너무 큰 글)
    - 모두에게서 지우기는 확인 창 없이 바로(내 말풍선 길게 누르기 → 한 줄 메뉴), 상대 화면에 흔적 없음
    - 받은 메시지 시각은 상대 기기 시계가 아니라 서버가 받은 시각으로 보임
    - + 버튼은 사진 기능(S7)이 생길 때까지 숨김
    - 대화 목록 한 줄의 위아래 여백 16(스크린샷 비율로 잼). S6b 넓은 검정 7번에서 디자인을 재어 맞춘 값: 방 머리 링 지름 20(목록 링은 16), 말풍선 화면 가장자리 20·안쪽 좌우 15·한 줄 높이 약 42, 목록 제목 → 첫 줄 약 58, 마지막 줄 → 설명 약 63
    - 위로 올려 보는 중에 새 글이 오거나 아래 글이 사라져도 보던 글은 제자리(맨 아래를 보고 있으면 새 글이 보임). 보내기를 기다리는 동안 더 쓴 글은 입력 칸에 남음
    - "보내지 못했어요. 눌러서 다시" 한 줄은 글자 모양은 그대로, 누르는 영역만 높이 48
    - 받은 말풍선은 길게 눌러도 아무것도 없음(복사·전달·답장 없음), 말풍선 글은 선택할 수 없음
  - 주고받기 엔진(S6a, 화면에는 안 보이는 동작):
    - 실시간 연결이 없을 때만 앞에 있는 동안 10초마다 가져오기(S5는 5초). 실시간 연결이 끊기면 1·2·4…60초에 0~20% 무작위를 더해 다시 연결
    - "모두에게서 지우기"는 상대가 이미 받았는지와 상관없이 늘 지우기 신호를 보냄(아직 못 보낸 글이면 보내지 않고 지우기 신호만 감)
    - 상대가 앱을 지우거나 오래 쓰지 않아 서버에서 사라지면(보내기 404) 그 방은 "더 보낼 수 없음"이 되고, 상대가 다시 연결해 오거나 그 상대에게서 글이 다시 오면 풀림(오래 쓰지 않아 지워졌던 상대가 다시 앱을 열면 같은 토큰으로 다시 등록됨)
    - 두 기기의 화면 순서가 조금 다를 수 있음: 거의 동시에 보낸 글은 각자 자기 글이 먼저 보일 수 있고, 실패해 다시 보낸 글은 보낸 쪽에서는 처음 쓴 자리에, 받는 쪽에서는 뒤에 보임(내용이 바뀌거나 빠지지는 않음 — PROTOCOL 9장)
    - "보내지 못했어요" 한 줄은 보내기를 시작한(또는 다시 보내기를 누른) 때부터 30초가 지나야 보임
    - "모두에게서 지우기"가 기기 안 저장 오류로 지우기 신호를 저장하지 못하면 내 화면에서도 지우지 않음(지운 줄 알았는데 상대에게 남는 일을 막기 위해)
  - 사진(S7, 자세히는 `docs/stages/S7.md`):
    - 받기 전·받을 수 없는 사진은 같은 크기의 회색 상자(받을 수 없음은 서버에서 이미 사라졌거나 변조된 경우 — 만료까지 그대로, 따로 글자 없음)
    - 사진 말풍선 크기: 너비 = 화면의 50%(디자인 비율), 높이는 사진 비율을 너비의 0.75~1.33배로 자름
    - 사진 보기 화면의 두 손가락 확대(최대 4배), 화면 7 영어 문구 "Can't be saved or shared"(디자인은 한국어만), X 버튼 화면 읽기 이름 "Close"/"닫기"
    - 고른 사진을 읽을 수 없을 때(HEIC 를 바꾸지 못함 등) 입력 줄 위 한 줄 "This photo can't be sent."/"이 사진은 보낼 수 없어요"
    - 사진 보내기 화면에서 올리기가 끝날 때까지 기다림(그동안 버튼이 꺼지고 닫을 수 없음). 실패하면 "Couldn't send"/"보내지 못했어요" 한 줄, 상대가 서버에 없으면 "더 보낼 수 없어요"
    - 화면 6 안내 문구는 방 시간에 따라 "Disappears after 1 hour / 24 hours / 7 days. It can't be saved."
    - iOS 사진 권한 문구(OS 창, PHPicker 라 실제로는 거의 안 뜸): "Photos you pick are sent only to your friend and disappear after the chat's time. The app doesn't read your other photos." / "고른 사진만 친구에게 보내고, 대화의 시간이 지나면 사라져요. 다른 사진은 읽지 않아요."
    - 투명한 그림(PNG)은 흰 바탕으로 보냄, 움직이는 그림(GIF)은 첫 장만. 보낼 수 있는 형식은 JPEG·PNG·GIF·WebP·BMP(+ 고르기가 JPEG 로 바꿔 주는 HEIC). TIFF·PSD 같은 드문 형식은 "이 사진은 보낼 수 없어요"
    - 모두에게서 지운 사진을 상대가 아직 받지 않았으면, 상대 앱이 지우기 신호를 받을 때 서버의 암호화된 사진도 지움. 상대 앱이 그때까지 열리지 않으면 서버 만료(보낸 때 + 방 시간)까지 남음(받는 사람만 받을 수 있는 암호문)
    - 보내지 못한 사진을 방 시간을 바꾼 뒤 다시 보내면, 바뀐 시간이 아니라 처음 보낸 때의 시간으로 사라짐(서버의 사진과 같은 때 사라지게 — S7 넓은 검정 8번)
    - 사진 보기 화면(화면 7) 위 이름: 받은 사진은 상대 이름, **내가 보낸 사진은 이름 칸을 비움**(상대 이름이 보이면 상대가 보낸 것처럼 읽혀서. 디자인에는 받은 사진만 있음) — "나"/"You" 로 쓸지 정해 주세요
    - 넓은 색 영역(아이폰 기본 Display P3) 사진은 색 정보(ICC)를 지우고 보내므로 받는 쪽에서 색이 조금 옅어 보일 수 있음(위치·기기 정보를 확실히 지우는 쪽을 택함)
    - 고른 뒤 사진을 다듬는 몇 초 동안 화면에 표시가 없음(디자인에 없는 로딩 표시는 넣지 않음)
    - 받는 쪽은 사진이 정말 작은 JPEG(메타의 가로·세로와 같음, 최대 4,000)인지 확인하고 아니면 회색 상자(받을 수 없음). 보기 화면은 화면 크기 × 2 까지만 풀어서 보여 줌(아주 크게 확대하면 조금 흐릴 수 있음)
  - 시간 바꾸기(S8, 자세히는 `docs/stages/S8.md`):
    - 시트 여는 곳: 방 머리 오른쪽 링(누르는 영역 48). 상대가 서버에서 사라진 방에서는 열리지 않음
    - 시트를 열면 아무 칸도 골라져 있지 않음(지금 시간 칸은 아래 "지금"/"Current", 누를 수 없음) → 칸을 골라야 "변경 요청 보내기" 버튼이 켜짐
    - 요청이 답을 기다리는 동안 버튼 꺼짐 + 그 위 한 줄 "이미 답을 기다리는 변경 요청이 있어요."/"A change is already waiting for an answer.", 저장 실패 한 줄 "보내지 못했어요. 다시 시도해 주세요."/"Couldn't send. Try again."
    - 문구: 디자인 "민지가 수락하면…"·"민지가 1시간으로 바꾸자고 해요" 대신 "민지님이 …"(받침에 따른 이/가 오류를 피함 — 둘째 디자인 "지훈님이 7일로 바꾸자고 해요"와 같은 꼴). 영어 "If Mia accepts, it applies to messages sent after that.", "Mia wants to change it to 1 hour", "You asked to change it to 7 days", Accept/Decline/Cancel
    - 요청 작은 한 줄의 자리: 입력 줄 바로 위(디자인 셋째처럼, 메시지가 많아도 늘 보임). 보이는 알약은 작게, 누르는 영역만 48
    - 거절·취소·만료되면 줄이 그냥 사라짐(알림 줄 없음)
    - 두 사람이 동시에 요청하면 기기 ID가 작은 쪽 요청만 남음(어느 쪽이 될지는 무작위처럼 보임). 진 쪽 앱은 자기 요청에 취소 신호를 자동으로 보냄
    - 내가 요청을 취소했는데 그 전에 상대가 이미 수락했으면 수락이 이김(두 기기를 같은 시간으로 맞추려고)
    - 요청 줄이 사라지는 때: 요청이 서버에 실제로 올라간 때부터 방 시간만큼(지하철 등에서 늦게 올라가도 두 기기에서 같은 때 사라짐 — S8 넓은 검정 1번)
    - 한계: 요청한 사람이 요청 시간보다 오래 앱을 꺼 둔 사이 상대가 막판에 수락하면 두 기기의 방 머리 시간이 달라질 수 있음(각 메시지는 제 시간에 사라지므로 약속은 지켜짐, 다음 요청을 수락하면 다시 맞음). 내가 요청을 취소하고 **곧바로** 새 요청을 보냈는데 그 사이 상대가 앞 요청을 이미 수락했던 경우도 같음(S8 넓은 검정 4번 — 보류)
    - 요청 줄의 [수락]·[거절]·[취소]를 누르는 동안은 버튼이 잠깐 꺼지고, 보내지 못하면(기기 안 저장 오류 등) 입력 줄 위에 "보내지 못했어요. 다시 시도해 주세요."/"Couldn't send. Try again." 한 줄(S8 넓은 검정 6번)
    - 시트를 열어 둔 사이 상대가 수락·요청하면 "지금" 표시와 버튼 막힘이 바로 바뀜. 고른 칸이 새 "지금"이 되면 고른 것이 풀림. 상대가 서버에서 사라지면 시트가 닫힘(S8 넓은 검정 7번)
    - "새 대화 기본 시간" 화면(디자인 없음): 뒤로 + 제목 + 세 줄(고른 줄 오른쪽 작은 체크), 아래 회색 한 줄 "내 QR·초대 링크로 새로 연결하는 대화에 적용돼요."/"Applies to new chats started from your QR or invite link."(친구의 QR 을 내가 찍어 시작한 대화는 친구가 정한 시간이라서 — S8 넓은 검정 8번), 고르면 바로 저장. S11 설정 화면에서 연결됨
    - 시간을 줄이는 요청을 수락하면, 그 수락 신호(글 없음)는 옛 시간 동안 서버에 남음 — 요청한 사람이 새(짧은) 시간보다 오래 앱을 열지 않아도 수락을 받아 두 기기가 같은 시간이 되도록(S8 최종 검정 F1)
    - "모두에게서 지우기" 신호는 지울 메시지와 같은 시간(그 메시지의 사라지는 시간) 동안 서버에 남음 — 방 시간이 줄어든 뒤나 메시지가 늦게 올라간 경우에도 꺼져 있던 상대에게서 지워지도록(S8 넓은 검정 2번)
  - 녹화 중 가림 화면(S9a): 흰 화면 + "Hidden while recording"/"녹화 중에는 가려져요"
  - iPhone 앱 전환 흰 덮개(S9a): 앱 전환 화면뿐 아니라 카메라·알림 권한 창, Face ID, 전화 수신 배너가 뜰 때도 뒤 화면이 흰색이 됨(대화가 앱 전환 미리보기에 찍히지 않게 하는 쪽을 우선함)
  - 캡처 알림 문구(S9b): 디자인 "민지가 화면을 캡처했어요" 대신 "민지님이 화면을 캡처했어요"/"Minji took a screenshot"(이름 받침에 따른 이/가 오류를 피함)
  - 캡처 알림 동작(S9b): 보낸 사람 방에는 줄이 없음(받은 쪽만), 같은 방 10초 안 여러 번은 한 번, 사진 보내기 화면(아직 안 보낸 내 사진)에서 찍은 것은 알리지 않음, 대화 목록 미리보기에 마지막이 캡처 줄이면 같은 글이 보임, 캡처 줄은 흐려지지 않음
  - 캡처 알림 더(S9b 넓은 검정): 시스템 사진 고르기 창이 떠 있는 동안 찍은 것도 알리지 않음(내 사진 보관함 화면이라서), 받는 쪽 방에서 캡처 줄이 다른 메시지 없이 잇달아 있으면 가장 최근 한 줄만 보임(도배 막기)
  - (물음) 캡처 알림 글 색(S9b 넓은 검정 6번): 지금은 시안대로 연한 회색 #ADADAD(흰 바탕 대비 약 2.3:1 — 읽기 어려울 수 있음). "상대가 내 대화를 찍었다"는 꼭 알아야 할 안내라 진한 회색(오류 줄과 같은 쪽, 대비 약 4.6:1)으로 바꿀지 정해 주세요. 정하기 전까지는 시안 그대로 둡니다.
  - 설정·안전(S11a, 자세히는 `docs/stages/S11.md`):
    - 설정 화면: 디자인 행 그대로(Name·Default timer / Blocked "0"(한국어 "0명")·Notifications "Hide content" / How to use CONTACT·Privacy Policy, 맨 아래 "CONTACT 0.1.0 · geung" — 판 글자는 앱 판을 읽음, S12 에서 1.0.0). (제안) 맨 아래 묶음 한 행 "Delete everything"/"모두 지우기"(묶음 제목 없음)
    - 대화 목록 오른쪽 위 톱니(+ 오른쪽)로 설정을 엶
    - (제안) "모두 지우기": 확인 "Delete everything?"/"모두 지울까요?" + "이 기기의 이름·친구·대화가 모두 지워지고 서버에서도 이 기기가 지워져요. 되돌릴 수 없어요." [취소][지우기] → 시작 화면 → 이름 화면. 서버에 닿지 못해도 휴대폰은 지움(그때 서버의 기기는 90일 뒤 자동 삭제, 그동안 친구가 보낸 것은 서버에 쌓였다 만료로 사라지고 내용 없는 "새 메시지" 알림이 올 수 있음). 설명 글은 넓은 검정 9번으로 "…서버에서도 이 기기가 지워져요(서버에 닿지 못하면 서버에서는 90일 뒤 지워져요). 되돌릴 수 없어요."로 고침. 지우는 중 앱이 꺼져도 다음에 켜면 이어서 지움. 휴대폰의 알림 토큰도 버림(iPhone 은 Apple 이 같은 토큰을 다시 줄 수 있음 — 한계)
    - (제안) 이름 바꾸기 화면: 이름 정하기 화면과 같은 모양, 제목 "Change your name"/"이름 바꾸기", 설명 "친구들에게 새 이름으로 보여요. 암호화해서 보내므로 서버는 읽을 수 없어요."(넓은 검정 9번: 이름은 암호화된 채 서버를 거쳐 가므로 "보내지 않아요"는 틀린 말이라 고침), 버튼 "Save"/"저장". 차단한 사람과 서버에서 사라진 상대에게는 새 이름을 보내지 않음, 차단을 풀어도 그동안 바꾼 이름은 다음에 바꿀 때까지 안 감, 이미 만든 QR·초대 링크는 옛 이름. 한계(넓은 검정 12번): 저장 직후(친구별로 보내기 전) 앱이 꺼지면 그 친구들에게는 다음에 이름을 바꿀 때까지 새 이름이 가지 않음
    - **(제안, 결정 필요 — 넓은 검정 6번)** 상대 이름 바뀜 줄: 친구가 이름을 바꾸면 그 대화방 가운데에 작은 회색 한 줄 "Mia changed their name to Mina"/"Mia 님이 이름을 Mina(으)로 바꿨어요"(다른 메시지처럼 방의 사라지는 시간이 지나면 사라짐, 상대가 지울 수 없음), 대화 목록 미리보기 "Name changed"/"이름이 바뀌었어요". 까닭: 이 줄이 없으면 연결된 친구가 이름을 소리 없이 내 다른 친구 이름("엄마")으로 바꿔 흉내 낼 수 있음. 디자인에 없는 줄이라 그대로 둘지, 빼고 "사칭 가능"을 한계로 둘지 정해 주세요
    - (제안) 상대 메뉴: 대화방 위 이름을 누르면 아래 시트 "Safety number"/"안전 번호" · "Block"/"차단" · (S11b) "Report"/"신고"(신고 메일 주소가 빌드에 있을 때만)
    - (제안) 차단: 확인 "Block Mia?"/"Mia님을 차단할까요?" + "이 사람의 메시지가 보이지 않아요. 상대에게는 알리지 않아요."(넓은 검정 9번: 알림은 올 수 있어 "받지 않아요"에서 고침 — 이 문구로 충분한지 확인) → 대화 목록으로, 그 방은 목록에서 숨음. 아직 안 나간 내 글도 보내지 않음("보내지 못했어요"로 남음). 이미 받은 메시지는 제 시간에 사라짐. 차단한 사람의 QR·링크를 다시 찍으면 "차단한 사람이에요. 설정에서 차단을 풀 수 있어요." 한 줄. 한계: 서버는 차단을 모르므로 차단한 사람이 보낸 것에도 내용 없는 "새 메시지" 알림이 올 수 있음
    - (제안) 차단 목록: 이름 + 오른쪽 작은 "Unblock"/"차단 해제"(확인 없이 바로), 비었으면 "차단한 사람이 없어요." 차단 중 버린 메시지는 풀어도 돌아오지 않음
    - (제안) 안전 번호 화면: 제목 + 상대 이름 + 5자리 12묶음(4묶음 × 3줄, 글자가 크거나 화면이 좁으면 3·2·1묶음씩 줄을 늘림) + "Mia님 휴대폰에도 같은 숫자가 보이면 중간에 끼어든 사람이 없어요."
    - (제안) 알림 안내 화면(글만): "알림은 이름·내용 없이 '새 메시지'로만 와요." / "알림을 켜고 끄는 것은 휴대폰 설정에서 해요." + (S11b) 아래 강조 버튼 "Open Settings"/"설정 열기"(휴대폰의 이 앱 알림 설정 화면, 못 열면 "설정을 열지 못했어요." 한 줄)
    - (제안) 사용법 화면: 다섯 문단(친구 연결, 사라지는 시간·수락, 안 읽은 메시지도 사라짐, 계정 없음·분실하면 친구 목록도 사라짐, 다른 기기 카메라는 막을 수 없음) — 문구는 `app/lib/src/l10n/app_ko.arb` 의 `howTo*`
    - 처리방침 열기 실패 한 줄 "페이지를 열지 못했어요."
    - 웹 `web/contact/privacy.html`·`support.html`: (초안) 표시. **문구 최종 확인**, 지원 메일 주소(지금 `support@example.com` 자리표시자)를 바꾸기, Android ML Kit 통계 문단을 둘지(3절 ML Kit 항목과 함께 결정 — 지금은 "(확인 중)" 표시), "신고" 절은 S11b 로 앱에 들어와 "(다음 판에 들어올 기능)" 표시를 뗌(이름·시각은 넣지 않는다는 말을 보탬), "누가 보냈는지 몰라요"는 "저장하지 않아요"로 고침(보내는 순간 IP 는 서버·Cloudflare 가 봄), iPhone 캡처 알림 문장은 S9b 와 함께 실제 동작(대화방·그 방 사진에서 찍으면 상대 방에 작은 한 줄)대로 고침
  - 앱 잠금·신고·알림 설정 열기(S11b, 자세히는 `docs/stages/S11.md` S11b):
    - (제안) 설정 안전 묶음 맨 아래 "App lock"/"앱 잠금" 행: 값 "Off/On"·"끔/켬", 누르면 바뀜(기본 꺼짐). 켤 때 Face ID·지문·기기 암호 한 번(실패·취소면 그대로 꺼짐), 끌 때는 묻지 않음. 화면 잠금이 없는 휴대폰이면 행 아래 회색 한 줄 "휴대폰에 화면 잠금을 먼저 설정해 주세요." 얼굴·지문이 안 될 때 기기 암호로도 풀 수 있음
    - (제안) 잠금 화면: 흰 화면, 글자·로고 없음. 앱이 뒤로 갔다 오면(시간과 상관없이) 인증 창이 자동으로 한 번 뜨고, 실패·취소하면 아래 강조 버튼 "Unlock"/"잠금 풀기"만 보임. 알림 센터·제어 센터·앱 전환 화면을 잠깐 열면(앱이 뒤로 가지 않음) 흰 화면만 잠깐 보이고 돌아오면 묻지 않음. Android 분할 화면에서 다른 앱을 누르는 동안에도 흰 화면이 됨(한계). 잠긴 동안에도 메시지 받기·사라지기는 그대로. 잠금 화면에서 캡처해도 상대에게 "캡처했어요"를 보내지 않음. 앱 잠금 설정은 "모두 지우기"로 함께 지워짐
    - (제안, S11b 넓은 검정 고침) 잠금 화면 보탬: ① 인증이 실패했는데 휴대폰에 화면 잠금이 없으면(앱 잠금을 켠 뒤 화면 잠금을 끈 경우, 또는 기기 DB 를 읽지 못해 잠근 경우) "잠금 풀기" 아래 회색 한 줄 "휴대폰에 화면 잠금을 먼저 설정해 주세요." — 화면 잠금을 켜고 돌아오면 인증 창이 다시 떠서 풀 수 있음. **결정 필요:** 기기 DB 를 읽지 못했고 화면 잠금도 없을 때 지금처럼 잠가 둘지(화면 잠금을 켜야 풀림), 아니면 지킬 수단이 없으니 잠그지 않을지 ② 실패·취소한 뒤 앱을 뒤로 보냈다 오면 인증 창이 다시 한 번 자동으로 뜸 ③ 인증이 성공하는 순간 홈으로 넘기면 풀지 않음 — 2초 안에 돌아오면 그대로 풀리고, 늦으면 다시 물음 ④ 잠긴 동안 Android 뒤로 버튼·뒤로 몸짓은 아무 일도 하지 않음(아래 화면이 닫히지 않음, 앱도 나가지 않음 — 홈 버튼으로 나감) ⑤ "모두 지우기" 하는 동안(시작 화면)에는 잠금 화면이 뜨지 않음
    - **결정 필요(S11b 넓은 검정 9번):** 지금은 Android 에서 창 초점만 잃어도(분할 화면의 다른 앱, 알림 창 내림, 시스템 대화 상자) 흰 화면이 되고 쓰던 입력 칸의 키보드가 닫힘. 또 사진 고르기 화면에 다녀오면 인증을 다시 물음. 바꾸려면: inactive 흰 화면에서는 키보드를 닫지 않기, 앱이 띄운 사진 고르기·공유 동안은 잠그지 않기 — 둘 다 원하는지
    - 인증 창 문구(앱이 넘김): 제목 "Unlock CONTACT"/"CONTACT 잠금 풀기"(Android), 설명 "Use your face, fingerprint or phone passcode."/"얼굴·지문 또는 휴대폰 암호로 풀어요.", (제안, S11b 넓은 검정 2번) Android 부제 "Confirm it's you"/"본인 확인"(넘기지 않으면 늘 영어 "Verify identity"가 떴음). iPhone Face ID 권한 문구 "앱 잠금을 켰을 때 CONTACT를 여는 데만 Face ID를 써요."
    - (제안) 신고 화면(상대 메뉴 "신고"): 제목 "신고" + 회색 한 줄 "고른 메시지만 내가 보내는 메일로 CONTACT 밖에 나가요." + 상대가 보낸 글 목록(오른쪽 동그라미 체크, 사진·내 글은 없음) + 강조 버튼 "Email"/"메일 쓰기"(하나 이상 골라야 켜짐). 메일 제목 "CONTACT 신고", 본문 첫 줄 "CONTACT에서 받은 메시지:" 아래 고른 글만(이름·시각 없음). 메일 앱을 열지 못하면 "Couldn't open an email app."/"메일 앱을 열지 못했어요."(앱이 없는지 다른 까닭인지 알 수 없어 넓은 검정 1번에서 바꿈). 받을 글이 없으면 "신고할 수 있는 받은 메시지가 없어요." 신고와 차단은 따로(신고 뒤 차단은 메뉴에서)
    - (제안, S11b 넓은 검정 고침) 신고 화면 보탬: ① 고른 글이 메일 한 통에 너무 길면(메일 주소 전체 64,000자 넘음 — 한국어 가장 긴 글 4000자 하나는 늘 들어가고 둘은 넘음) 버튼이 꺼지고 버튼 위 회색 한 줄 "Too long for one email. Pick fewer messages."/"메일 한 통에 담기에 너무 길어요. 조금만 골라 주세요." ② 메일 본문에서 고른 글 사이에 `---` 줄 ③ 화면에 있는 글도 시간이 되면 바로 사라짐
    - (초안, S11b 넓은 검정 12번) 처리방침 신고 절에 한 문장 보탬: "신고를 받는 담당자는 보낸 사람의 메일 주소를 봐요. 메일로 보낸 글은 CONTACT에서 시간이 지나도 메일(보낸 편지함)에는 남아요." — 문구 확인
    - 신고 메일 주소: 앱 빌드에 `--dart-define=CONTACT_SUPPORT_EMAIL=주소`(7절). 넣지 않으면 "신고" 줄이 보이지 않음
  - 사라지기 직전 말풍선 흐림 규칙(마지막 10%)
  - 앱 아이콘(S12)
  - 화면을 세로로만 씀(S0 검정 9번: 디자인이 세로뿐이라 iPhone·Android 세로 고정, iPad는 OS 규칙상 회전 가능)
  - 작은 회색 글자 대비(S0 검정 7번: 시작 화면 "Make talk easy" 11pt #ADADAD는 대비 2.24:1로 접근성 권장 4.5:1보다 낮음. 디자인 그대로 두었음 — 진하게 바꿀지 결정)

## 2. 서버 (라즈베리파이)
- ☐ 라즈베리파이 64비트 OS 준비, `server/deploy/README.md` 순서대로 설치.
- ☐ 설치 뒤 `server/deploy/README.md` 4절의 보호 설정 확인: `systemd-analyze security contact-server`가 OK, `journalctl -u contact-server`에 SIGSYS·권한 오류 없음, `/var/lib/contact`가 0700 (S1b 넓은 검정 4번 — 작업 환경에 systemd가 없어 실제로 띄워 보지 못함).
- ☐ 도메인 하나와 Cloudflare 계정, Cloudflare Tunnel 연결(서버 주소 예: `https://contact.<도메인>`).
- ☐ 앱 릴리스 빌드에 서버 주소 넣기(`--dart-define=CONTACT_SERVER=https://…`, 주소 끝에 경로를 붙이지 않음 — origin만). 빠지거나 http면 릴리스 앱이 "설정 오류" 화면으로 멈춤(S4).

## 3. 웹 페이지 (GitHub Pages 또는 서버 직접 제공)
- ☐ 방법 고르기: A. GitHub Pages(아래 순서, 라즈베리파이가 꺼져도 안내가 보임) / B. 라즈베리파이 서버가 `-web-dir`로 `web/`을 직접 제공(공개 저장소 불필요, 웹 주소 = 서버 도메인). **S5부터 B가 기본**: 앱 빌드의 `CONTACT_WEB_BASE`를 비워 두면 `<서버 주소>/contact`. A면 `--dart-define=CONTACT_WEB_BASE=https://mie-geung.github.io/contact`. AASA·assetlinks는 고른 도메인 기준. 아래는 A의 순서.
- ☐ iOS `app/ios/Flutter/ContactLinks.xcconfig`의 `CONTACT_LINK_HOST`를 고른 웹 주소의 호스트로(S5, iOS entitlements는 빌드 값을 읽지 못함). Android는 빌드 값에서 자동.
- ☐ (S5) Android QR 찍기(mobile_scanner)가 쓰는 Google ML Kit의 사용 통계 전송:
  - 사실: ML Kit는 사진·QR 내용은 보내지 않지만 "진단·사용 통계"(기기 정보, 앱 정보, 처리 시간 등)를 Google로 보낸다고 공식 문서에 적혀 있고, 끄는 공식 설정은 없다(https://developers.google.com/ml-kit/android-data-disclosure).
  - (제안) 적용함: `app/android/app/src/main/AndroidManifest.xml`에서 통계를 내보내는 Google datatransport의 전송 통로(cct) 등록 한 줄을 빼서 보낼 곳을 없앴다. **비공식 방법**이라 Google 라이브러리가 바뀌면 효과가 없어질 수 있다. CI가 빌드된 매니페스트에 그 줄이 없는지 검사한다.
  - 할 일: 실제 Android 기기에서 QR을 몇 번 찍은 뒤 `firebaselogging.googleapis.com`·`firebaselogging-pa.googleapis.com` 으로 나가는 연결이 없는지 확인(예: 공유기·Pi-hole 로그, PCAPdroid 앱). 연결이 보이면 Play 데이터 보안 양식에 "앱 상호작용·진단(Google ML Kit)"을 적고 처리방침(S11)에 한 줄 넣기. 안 보여도 안전하게 적어 둘지 결정.
  - 다른 길(채택 안 함): Google 서비스가 없는 zxing 기반 스캐너로 바꾸기 — 인식이 느리고 패키지 유지가 불확실해 보류.
- ☐ 공개 저장소 `mie-geung/mie-geung.github.io`(없으면 만들기)에 `web/contact/`를 `/contact/`로, `web/.well-known/`을 루트 `/.well-known/`으로 복사. (비공개 저장소 CONTACT는 무료 Pages를 못 씀. 공개 저장소 이름을 `contact`로 하면 비공개 `CONTACT`와 이름이 겹쳐 만들 수 없음.)
- ☐ `.nojekyll` 파일을 저장소 루트에 둬야 `.well-known` 폴더가 올라감.
- ☐ AASA에 Apple Team ID, assetlinks에 Play 앱 서명 인증서 SHA-256 넣기(`web/.well-known/apple-app-site-association`의 `TEAMID`, `assetlinks.json`의 0으로 채운 지문). A·B 어느 쪽이든 필요.
- ☐ (B를 고르면) 서버에 `web/` 복사 + config.json `"web_dir"`(`server/deploy/README.md` 4절).
- ☐ App Store·Play 주소가 생기면 초대 페이지 버튼에 넣기.

## 4. Apple
- ☐ 번들 ID `app.mie.contact` 등록, Associated Domains·Push Notifications capability.
- ☐ APNs 인증 키(.p8)·Key ID(10자)·Team ID(10자) 만들기(Certificates, Identifiers & Profiles → Keys → Apple Push Notifications service). 키를 만들 때 환경을 고르게 되어 있으면 **Sandbox & Production 둘 다**를 고른다(서버는 키 하나로 개발용·배포용 앱 모두에 보냄. 운영 전용 키면 Xcode로 직접 깐 개발 빌드에는 알림이 안 감).
- ☐ (S10a) 라즈베리파이에 비밀 파일 넣기: `server/deploy/README.md` "알림 켜기" 절에 따라 `/etc/contact/secrets/`에 0600으로 두고 `systemctl edit contact-server`로 `LoadCredential` 두 줄, config.json 에 `apns_key_path`·`apns_key_id`·`apns_team_id`·`apns_topic`(app.mie.contact)·`fcm_credentials_path`. 다시 시작 후 로그에 "APNs 켬"·"FCM 켬" 확인.
- ☐ (S10b 뒤) Push Notifications capability 가 켜진 유료 Apple Developer 계정이어야 Xcode 서명이 된다(무료 개인 팀은 Push 를 쓸 수 없어 서명 실패).
- ☐ 서명·아카이브·TestFlight·심사 제출(`docs/release.md`).
- ☐ (S9) iPhone 캡처 막기의 보안 입력 칸 방식은 Apple이 지원하지 않는 비공식 방법이다. 심사에서 2.5.1(API 목적 외 사용)로 거절되면 `app/ios/Runner/Info.plist`의 `ContactSecureLayer`를 false로 바꿔 다시 제출할지 결정(그때도 캡처 알림·녹화 가림·앱 전환 가림은 남음). 자동 검사가 "비공개 API 이름 문자열"(`_UITextLayoutCanvasView` 등)을 이유로 거절해도 같은 방법으로 false 로 바꿔 다시 제출.

## 5. Google
- ☐ Firebase 프로젝트, Android 앱(app.mie.contact) 등록 → API 키·앱 ID·프로젝트 ID·발신자 ID를 gradle 속성으로(아래 S10b 줄).
- ☐ FCM 서비스 계정 JSON(Firebase 콘솔 → 프로젝트 설정 → 서비스 계정 → 새 비공개 키) → 위 Apple 절의 LoadCredential 방법으로 서버에. 이 파일은 비밀번호와 같다(저장소·메신저에 올리지 않음).
- ☐ (S10b) Android 값 네 개를 내 컴퓨터 `~/.gradle/gradle.properties`(또는 CI 비밀 `ORG_GRADLE_PROJECT_…`)에: `contactFirebaseAppId`(1:…:android:…), `contactFirebaseApiKey`, `contactFirebaseProjectId`, `contactFirebaseSenderId`. Firebase 콘솔의 Android 앱 설정에서 `google-services.json`을 받아 그 안의 값을 옮겨 적으면 된다(파일 자체는 저장소에 넣지 않음). 없으면 Android 알림만 꺼진 채 앱은 정상.
  - JSON 안의 자리: `contactFirebaseAppId` = `client[0].client_info.mobilesdk_app_id`, `contactFirebaseApiKey` = `client[0].api_key[0].current_key`, `contactFirebaseProjectId` = `project_info.project_id`, `contactFirebaseSenderId` = `project_info.project_number`. 넷 중 일부만 넣으면 빌드가 일부러 실패한다(빠진 이름만 알려 줌).
- ☐ (S10b 뒤, 나중에) FCM 토큰 API(`getToken`)는 firebase-messaging 25.1 부터 "권장 안 함"이 됐다. 지금은 그대로 동작하고 없앨 날짜도 정해지지 않았지만, 언젠가 새 방식(Firebase 설치 ID 등록 `register()` + 서버 발송 필드 `fid`)으로 앱·서버를 함께 바꿔야 한다. Firebase 출시 노트에서 "token 필드 제거" 소식이 나오면 할 일.
- ☐ Play Console 등록, 업로드 키·앱 서명, 내부 테스트.

## 6. 기기 확인
- ☐ `docs/device_checklist.md`(S12) 전체, 특히 iPhone 캡처 알림·녹화 가림·보안 칸 가림(캡처가 빈 화면인지, 켠 상태에서 터치·키보드·QR 카메라·VoiceOver·iPad 화면 나누기가 정상인지), iPhone 미러링(macOS)에서 가려지는지, 재설치 후 이전 친구가 남지 않는지. Mac이 없어 개발 중에는 iOS를 빌드만 확인했다.
- ☐ (S10b 알림) Firebase 속성 **없이** 빌드한 Android 앱이 정상(알림만 꺼짐, 권한 창은 첫 친구 연결 뒤 뜸). 속성을 넣은 Android(13 이상): 첫 친구 연결 뒤 권한 창 한 번 → 앱을 뒤로 보내고 상대가 보냄 → 제목 없는 "New message"/"새 메시지" 알림 → 1시간 방이면 1시간 뒤 알림이 스스로 사라짐 → 앱을 열면 남은 알림이 지워짐 → 앱이 앞일 때는 알림 없음 → 알림을 누르면 앱이 열림. Android 7.x 기기가 있으면 만료 때 알림이 남고 앱을 열면 지워지는지(한계). Android 12 이하는 권한 창 없이 알림이 오는지.
- ☐ (S10b 알림) iOS(개발 서명): 같은 흐름 + 서버 로그에 `apns_sandbox` 로 발송, 앱이 앞일 때 알림이 뜨지 않음, 앱을 지우고 다시 깔면 옛 친구의 알림이 오지 않음(S10a 같은 토큰 지우기). TestFlight 빌드는 `apns`(운영)로 등록되는지. 잠금 화면에도 "새 메시지"만 보이는지.
- ☐ (S10b 알림) 합쳐진 매니페스트를 보고 firebase-messaging 이 ML Kit 의 `cct` 말고 다른 이름의 datatransport 전송 통로(backend:…)를 넣지 않는지, 그리고 통로를 빼도 알림 받기가 정상인지(FCM 전송 통계만 버려짐). 이 환경에서는 Google Maven 에 접속이 막혀 AAR 매니페스트를 직접 보지 못했다.

- ☐ (S11b 앱 잠금) iPhone(Face ID 기기·Touch ID 기기)과 Android(지문·얼굴·PIN만 있는 기기): 설정에서 앱 잠금 켜기 → 처음 Face ID 권한 창 문구 확인 → 홈으로 갔다 돌아오면 인증 창이 한 번 뜸 → 취소하면 흰 화면 + "잠금 풀기" → 누르면 다시. 얼굴·지문을 여러 번 틀린 뒤 기기 암호로 풀리는지. Android 에서 기기 암호 화면을 거쳐 풀 때 인증이 되풀이되지 않는지. 알림 센터·제어 센터를 내렸다 올리면 묻지 않는지. 앱 전환 화면에 대화가 보이지 않는지. 잠긴 채 앱을 완전히 끄고 다시 켜면 잠겨 있는지. Android 7~8 기기가 있으면 지문 창이 정상인지(AppCompat 테마). 앱을 다시 깔면 잠금이 꺼져 있는지. (넓은 검정 고침 뒤) Android 인증 창 부제가 "본인 확인"(한국어 휴대폰)인지, 휴대폰 화면 잠금을 끈 뒤 잠금 화면에 "화면 잠금을 먼저 설정해 주세요" 한 줄이 뜨는지, 잠긴 채 뒤로 버튼이 아무 일도 하지 않는지, 얼굴 인증 성공 순간 홈으로 넘기고 몇 초 뒤 돌아오면 다시 묻는지. (넓은 검정 10번) iPhone 에서 잠근 채 돌아올 때 대화가 한 순간도 보이지 않는지(화면 녹화로 한 프레임씩). (넓은 검정 11번) Android 14 이하에서 앱을 켤 때 시작 화면 동안 상태 표시줄이 회색이 아닌지(회색이면 테마에 흰색·밝은 상태 표시줄을 둠). 신고: 긴 한국어 글 하나를 Gmail 로 보낼 때 본문이 잘리지 않는지
- ☐ (S11b) 알림 안내 화면의 "설정 열기"가 iPhone(iOS 16+ 는 알림 설정, 15 는 앱 설정)·Android(8+ 알림 설정, 7 은 앱 정보)에서 이 앱 화면을 여는지. 신고 메일이 기본 메일 앱(Gmail·Apple Mail)에서 제목·본문(한글·줄바꿈)이 깨지지 않고 채워지는지

## 7. 그 밖
- ☐ 지원·신고 메일 주소 정하기. 정하면 앱 릴리스 빌드에 `--dart-define=CONTACT_SUPPORT_EMAIL=주소`(비면 신고 기능이 숨음, S11b)와 웹 `support@example.com` 자리에 넣기.
- ☐ 개인정보 처리방침 최종 문구 확인.
- ☐ 출시 전 외부 보안 점검(권장): 암호 조합(X3DH식 시작 + Double Ratchet + 봉인)을 우리가 직접 엮었기 때문.
- ☐ GitHub 브랜치 보호: main에 `ci-ok` 필수 검사 걸기.

## 8. CI 복구 후 확인
GitHub Actions가 결제 문제로 멈춘 동안(2026-12-21~) 로컬에서 할 수 없는 확인을 모아 둔다. CI가 돌아오면 해당 PR(또는 그 뒤 main)의 CI 결과로 확인한다.
- ☐ (S12, S11b 넓은 검정 13번) 릴리스 빌드 단계에 `--dart-define=CONTACT_SUPPORT_EMAIL` 이 있는지 검사하는 줄 두기 — 빠뜨리면 신고 기능이 소리 없이 숨어 사용자 생성 콘텐츠 앱 심사(App Store 1.2)에 걸릴 수 있음.
- ☐ PR #8(S5 친구 연결) Android/iOS 빌드 미확인: 매니페스트(앱 링크 `contactLinkHost`·miecontact·CAMERA·ML Kit 통계 통로 빼기)·`build.gradle.kts`(dart-defines 해석, 호스트 소문자 — 넓은 검정 4번)·앱 링크 경로 `android:path="/contact/i/"`(넓은 검정 5번), iOS entitlements·Info.plist·InfoPlist.strings·pbxproj 변경. CI `android-build`(합쳐진 매니페스트 검사 포함)·`ios-build` 초록인지.
- ☐ PR #7(S9a 캡처 막기) Android/iOS 빌드 미확인. Android 빌드(android-build)는 한 번도 못 돌았고, iOS 빌드는 cbdebb5 에서 통과했으나 넓은 검정 고침(dd948f4)으로 `ScreenGuard.swift` 가 바뀌었고 S5(PR #8)와 합치며 Info.plist·pbxproj·매니페스트가 함께 바뀌어 iOS 빌드(ios-build)도 다시 확인 필요.
- ☐ PR #15(S11a 설정·안전) Android/iOS 빌드 미확인 — 새 플러그인 `url_launcher` 6.3.3·`package_info_plus` 10.2.2 의 네이티브 코드가 빌드에 들어가고, 고침(넓은 검정 8번)에서 알림 채널에 `deleteToken` 을 더함(`PushChannel.kt` — `FirebaseMessaging.deleteToken()`, `Push.swift` — `unregisterForRemoteNotifications()`). CI `android-build`·`ios-build` 초록인지, 실제 기기에서 모두 지우기 뒤 다시 친구를 연결하면 알림이 다시 오는지.
- ☐ PR #14(S7 사진) Android/iOS 빌드 미확인: 새 플러그인 `image_picker` 1.2.4(image_picker_android·image_picker_ios), iOS `Info.plist`·`InfoPlist.strings`(en·ko)에 `NSPhotoLibraryUsageDescription`. CI `android-build`·`ios-build` 초록인지.
- ☐ PR #12(S10b 앱 알림) Android/iOS 빌드 미확인 — firebase-messaging BoM 35.3.0(26.0.3)·`androidx.core:core-ktx:1.16.0`, resValue(AGP 9.1 `buildFeatures.resValues`)·일부 속성이면 빌드 실패, `res/raw/keep.xml`, cct 제거 매니페스트 검사(새 CI 단계 "알림 매니페스트·자원 검사"·"가짜 Firebase 속성으로 빌드"), `PushService.kt`·`PushChannel.kt`·`MainActivity.kt`(권한 결과 넘김), `Push.swift`·`AppDelegate.swift`·`Runner.entitlements`(aps-environment)·pbxproj(Push.swift·Localizable.strings). CI `android-build`·`ios-build` 초록인지, Kotlin/Swift 경고(토큰 API deprecated 외) 없는지.
- ☑ PR #17(S11b 앱 잠금·신고·설정 열기) Android/iOS 빌드: CI 가 다시 돌아 37b986a 에서 `android-build`·`ios-build` 모두 초록(새 플러그인 `local_auth` 3.0.4, `FlutterFragmentActivity`, AppCompat 테마·`androidx.appcompat:appcompat:1.7.1`, `openSettings`, `NSFaceIDUsageDescription`). 실기기 동작은 6절.
