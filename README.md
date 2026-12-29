# 🎭 U-Art (Ulsan Art & Performance)

![Flutter Version](https://img.shields.io/badge/Flutter-3.41-blue?logo=flutter)
![Dart Version](https://img.shields.io/badge/Dart-3.11-0175C2?logo=dart)
![Node API](https://img.shields.io/badge/Express-5.3%20%7C%20Mongoose%209-339933?logo=node.js)
![Coverage](https://img.shields.io/badge/Coverage-98.85%25-brightgreen)
![Tests](https://img.shields.io/badge/Full--Stack%20Tests-141%2F141%20Passed-success)
![CI/CD](https://github.com/Forevernewvie/u-art/actions/workflows/ci.yml/badge.svg)

U-Art는 울산 시민들을 위한 **맞춤형 문화예술 공연 통합 플랫폼**입니다. KOPIS(공연예술통합전산망) 공공 API(목록 + 상세)와 울산 관내 공연장(중구문화의전당, 울산문화예술회관 등) 데이터를 클라우드 배치 크롤러로 수집·병합하여 제공합니다.

---

## ✨ 핵심 기능 (Features)

- 🎫 **통합 공연 검색 & 필터링**: 울산 전역 공연 일정을 한곳에서 검색하고 장르별로 필터링
- ⚡ **SWR(Stale-While-Revalidate) 3단계 캐싱**: 메모리(L1) + `SharedPreferences` 디스크(L2) + 백그라운드 재검증(장애·빈 응답 시 기존 캐시 보호)
- 🧠 **Smart Merge & 서버 측 KOPIS 상세 보강**: 백엔드 크롤러가 KOPIS 상세 API(`price`, `cast`, `runtime`, `timeGuidance`, `ageLimit`, `detailImages`, `bookingLinks`)와 지자체 크롤링 데이터(상세 홀·직예매 링크·가격, 연도 전환 처리)를 HTTPS로 수집·병합해 MongoDB에 적재
- 🔑 **Keyless 모바일 클라이언트**: Flutter 앱은 API 키나 `xml` 의존성을 내장하지 않으며, 레거시 HTTP KOPIS 이미지 URL을 HTTPS로 자동 정규화
- ⭐ **찜 목록 & 알림**: 배치 조회(`GET /api/performances?ids=...`) + `aliases` 병합 키 매핑, 만료 항목 자동 제거 및 찾을 수 없는 ID 정리 배너, D-1 로컬 알림(`inexactAllowWhileIdle`) 탭 상세 이동·콜드스타트 재스케줄링·권한 거부 안내 SnackBar
- 📅 **캘린더 연동**: 탭 한 번으로 기기 기본 캘린더에 공연 일정 추가

---

## 🏗 클라우드 전용 아키텍처 (Cloud-Only Architecture)

로컬 서버/터널/Docker 운영 없이 **Render + MongoDB Atlas + GitHub Actions**만으로 운영됩니다.

```mermaid
flowchart TD
    App["Flutter 모바일 앱 (Keyless)"]
    API["Render Web Service (Node 22 ESM / Express 5 / Mongoose 9)"]
    DB[("MongoDB Atlas")]
    GHA["GitHub Actions Scheduled Crawler (6시간 주기)"]
    KOPIS["KOPIS Open API (목록 + 상세 HTTPS)"]
    LocalVenues["울산 관내 공연장 (HTTPS)"]

    App -->|"HTTPS 요청"| API
    API -->|"조회 (lean + regex escape)"| DB
    GHA -->|"Smart Merge 배치 적재"| DB
    GHA -.->|"공연 목록 & 상세 수집"| KOPIS
    GHA -.->|"직예매/가격/상세 홀 수집"| LocalVenues
```

---

## 🛠️ 기술 스택 (Tech Stack)

- **Frontend (Mobile)**: Flutter 3.41, Dart 3.11 (`strict-casts`, `strict-raw-types`, `ko_KR` 로컬라이제이션), Riverpod, GoRouter, SharedPreferences, CachedNetworkImage
- **Backend (API)**: Node.js 22 (ESM), Express 5.3, Mongoose 9.13 (Render Docker non-root `USER node`, 보안 헤더·엄격 입력 검증·`maxTimeMS`·`/api/live` vs `/api/health` 분리·`?ids=` 배치 조회·`aliases` 조회·JSON 404·결정론적 페이지네이션)
- **Crawler**: Python 3.12+, Requests (HTTPS 검증 + Retry Session + `resp.content` 바이트 파싱), BeautifulSoup4, PyMongo (SHA 고정 해시 락파일 `requirements.lock`, `ensure_indexes.py` 멱등 인덱스 보장, GitHub Actions `TZ: Asia/Seoul` 6시간 스케줄 + `deduplicate.py` `aliases` 보존/백업 한도 + `validate_data_quality.py` 품질 게이트 후 통합 이메일 리포트)
- **Database**: MongoDB Atlas
- **CI/CD**: GitHub Actions (`ci.yml`, `crawler.yml`, `release.yml`, `security-audit.yml` — 전 액션 커밋 SHA 고정, CI Docker 빌드 검증, 주간 `npm audit` 분리)

---

## 🔐 환경 변수 및 시크릿 설정

모든 인증 정보는 저장소에서 제거되었으며, `.env.example`을 참고해 환경 변수 / GitHub Secrets / `--dart-define`으로 주입합니다.

- **Render Web Service (`backend/api`)**: `NODE_VERSION=22`, `MONGO_URI`, `PORT`
- **GitHub Actions Secrets (`crawler.yml`)**: `MONGO_URI`, `KOPIS_API_KEY`, (선택·실패/경고 시 알림) `SMTP_USER`, `SMTP_PASS`(Gmail 앱 비밀번호), `REPORT_EMAIL`, `SMTP_HOST`(기본 `smtp.gmail.com`), `SMTP_PORT`(기본 `587`)
- **데이터 신선도 감지**: `GET /api/health`가 `latestUpdatedAt`, `dataAgeHours`, `dataStale`(18시간 초과 시 `true`, HTTP `200` 유지)을 반환하며 `./scripts/verify_and_sync.sh`가 지연/누락 스케줄을 탐지합니다.
- **Flutter 빌드 타임 (`--dart-define`)**:
  - `UART_API_BASE_URL` (기본값: `https://u-art.onrender.com`, API 키 불필요)

---

## 🧪 테스트 및 품질 보증 (Testing & QA)

```bash
# 전체 5단계 풀스택 검증 (Format, Analyze, Flutter, Python, Node.js)
./run_all_tests.sh

# Flutter E2E 통합 테스트 (시뮬레이터 / 실기기)
flutter test integration_test/app_e2e_test.dart -d <device-id>
```

- **포맷팅**: `dart format --output=none --set-exit-if-changed lib test integration_test` 통과
- **정적 분석**: `flutter analyze` ➔ **0 Warnings, 0 Errors**
- **테스트 현황**: **141 / 141 전원 통과** (Flutter 100 + Python 28 + Node.js 13) + `integration_test` (iPhone 17 Pro iOS 26.2)
- **라인 커버리지**: **98.85%** (`1462 / 1479` 라인, `.g.dart` 제외)

---

## 🚀 모바일 앱 실행 (Getting Started)

```bash
# 저장소 클론
git clone https://github.com/Forevernewvie/u-art.git
cd u-art

# 패키지 설치
flutter pub get

# 앱 실행 (API 키 없이 Render 프로덕션 API 연결)
flutter run
```

---

*Developed with ❤️ for Ulsan Citizens.*
