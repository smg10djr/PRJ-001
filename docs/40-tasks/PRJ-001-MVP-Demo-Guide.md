---
project: PRJ-001
id: MVP-DEMO-GUIDE
status: active
date: 2026-12-22
decision: ADR-DEV-024
---
# MVP 시연 환경 실행 안내

[MVP 작업서](PRJ-001-MVP.md) · [ADR-DEV-024](../30-decisions/ADR-DEV-024-MVP-Scope.md)

내 PC에서만 쓰는 시연 환경이다. 로그인은 개발·시연 전용이고 운영 인증이 아니다. 접속은 이 PC(127.0.0.1)에서만 된다. DB는 SQLite다.

## 1. 처음 한 번: 시연 DB 만들기 (Windows PowerShell)

```powershell
cd D:\Development\PRJ-001\app\wms
# 예전 개발 DB가 있으면 지운다 (시연 시드는 빈 DB에서만 동작한다)
Remove-Item storage\development.sqlite3* -ErrorAction SilentlyContinue
ruby bin/rails wms:demo:setup
ruby bin/rails tailwindcss:build
```

출력에 시연 사용자 세 명이 나온다.

|로그인 이름|묶음|할 수 있는 일 (S0 기준)|
|---|---|---|
|`demo-operator`|작업자|반입·적치 동작, 재고 조회|
|`demo-manager`|관리자|작업자 권한 + 감사 이벤트 조회|
|`demo-viewer`|조회|재고 조회만|

`demo-admin`은 계정 관리용이다. 조회 화면 권한은 없다.

## 2. 서버 실행

```powershell
cd D:\Development\PRJ-001\app\wms
$env:WMS_AUTH_MODE = "user"
$env:WMS_DEV_LOGIN = "1"
$env:WMS_DEV_LOGIN_SECRET = "<16자 이상, 직접 정한 값>"
$env:WMS_BUSINESS_DAY = "2026-12-15"   # 실습 데이터의 OPEN 업무일
ruby bin/rails server
```

브라우저에서 `http://localhost:3000/ui/login`을 연다. 이름과 위 비밀값을 넣으면 된다. 비밀값은 저장소나 문서에 적지 않는다.

## 3. 바로 해 볼 것

1. `demo-manager`로 로그인한다. 재고 화면에서 창고 1, 화주 1을 조회하면 실습 마스터의 재고 구획 3행이 보유 0으로 나온다(S1 반입 화면 전이라 수량 없음).
2. 감사 이벤트 화면에서 시드가 남긴 계정 생성·권한 부여 행을 본다.
3. 로그아웃한 뒤 `demo-viewer`로 들어가 감사 이벤트를 열면 403이 나온다. 다시 `demo-manager`로 들어가면 그 거절이 채널 `UI` 행으로 보인다.

## 3-1. 반입 해 보기 (S1)

`demo-operator` 또는 `demo-manager`로 로그인하고 메뉴의 "반입"을 연다. 위에서 아래 순서로 입력하면 앞 단계의 번호가 다음 칸에 자동으로 채워진다. 칸 아래 "있는 번호"에 입력할 수 있는 창고·화주·상품·위치·로트 번호가 보인다. 맨 위 "반입 현황" 표에서 예정 줄마다 예정·도착·확정·반송·미입고 수량을 확인한다(창고 1·화주 1, 최근 20줄, 재고 조회 권한 필요).

|단계|입력 예|
|---|---|
|1. 반입예정 등록|예정 문서 번호 `PO-001`, 상품 `1`, 예정 수량 `100`|
|2. 상품도착 등록|도착 문서 번호 `ARR-001`, 도착 상품 `1`, 도착 수량 `100` (로트는 비워 둠)|
|3. 반입검수 등록|합격 `90`, 불합격 `10`|
|4. 반입확정|반입 전표 번호 `RCPT-001`, 확정 수량 `90` (91을 넣으면 거절되는 것도 확인)|
|5. 미인수 반송|반송 수량 `10`|

재고 화면(창고 1, 화주 1, 상품 1)에서 보유 90이 보인다. 가용량은 0이다. 재고가 입고장 위치에 있어 적치(S2) 뒤에 가용량이 생긴다.

## 3-2. 적치 해 보기 (S2)

3-1을 마친 뒤(보유 90, 입고장 위치) `demo-operator` 또는 `demo-manager`로 메뉴의 "적치"를 연다. 맨 위 표에 반입 확정 줄과 지시 가능 수량, 만든 적치 지시 줄이 보인다(재고 조회 권한 필요). 적치 권한(`PUTAWAY`)은 S2부터 작업자·관리자 묶음에 들어 있으므로 **S1 때 만든 시연 DB는 다시 만들어야 한다**(1의 `Remove-Item`부터). `demo-viewer`는 화면은 열 수 있어도 실행하면 403이다.

|단계|입력 예|
|---|---|
|1. 적치지시 만들기|지시 문서 번호 `TP1`, 담당자 번호는 내 번호가 채워짐, 반입 줄 번호·출발 구획 번호·지시 수량 `90`은 표의 첫 지시 가능 줄 값이 채워짐, 도착 위치 `2`(보관)|
|2. 적치 실행|적치 전표 번호 `PA-001`, 적치 수량 `60` (지시 줄 번호는 자동으로 채워짐). 이어서 전표 번호 `PA-002`, 수량 `30`|

지시 수량을 91로 하면 "반입 확정 수량보다 많이"(RECEIPT_LIMIT), 실행 수량이 지시량을 넘으면 TASK_LIMIT으로 거절된다. 60을 옮기면 입고장 30·보관 60·가용 60, 30을 더 옮기면 입고장 0·보관 90·가용 90이고 지시 줄 상태가 DONE이 된다.

## 4. 문제가 생기면

|증상|원인과 조치|
|---|---|
|`demo setup refused: database is not empty`|1의 `Remove-Item`으로 DB를 지우고 다시 실행|
|부팅 시 `WMS_BUSINESS_DAY is accepted only with WMS_DEV_LOGIN=1`|시연 모드가 아닌데 업무일을 넣었다. `WMS_DEV_LOGIN=1`을 넣거나 업무일 변수를 지운다|
|부팅 시 `WMS_DEV_LOGIN_SECRET must be at least 16 characters`|비밀값을 16자 이상으로|
|화면 모양이 깨짐|`ruby bin/rails tailwindcss:build`|
|로그인 화면이 404|`WMS_DEV_LOGIN=1`이 없거나 다른 PC에서 접속했다|

처음부터 다시 하려면 서버를 끄고 1부터 반복한다.
