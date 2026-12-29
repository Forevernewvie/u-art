# 🎭 U-Art (Ulsan Art & Performance)

![Flutter Version](https://img.shields.io/badge/Flutter-3.41-blue?logo=flutter)
![Dart Version](https://img.shields.io/badge/Dart-3.11-0175C2?logo=dart)
![License](https://img.shields.io/badge/License-MIT-green)
![Coverage](https://img.shields.io/badge/Coverage-99.44%25-brightgreen)
![Tests](https://img.shields.io/badge/Full--Stack%20Tests-111%2F111%20Passed-success)
![CI/CD](https://github.com/Forevernewvie/u-art/actions/workflows/ci.yml/badge.svg)

U-Art는 울산 시민들을 위한 **맞춤형 문화예술 공연 통합 플랫폼**입니다. KOPIS(공연예술통합전산망) 공공 API와 울산 관내 공연장(중구문화의전당, 울산문화예술회관 등) 데이터를 클라우드 배치 크롤러로 수집·병합하여 제공합니다.

---

## ✨ 핵심 기능 (Features)

- 🎫 **통합 공연 검색 & 필터링**: 울산 전역 공연 일정을 한곳에서 검색하고 장르별로 필터링
- ⚡ **SWR(Stale-While-Revalidate) 3단계 캐싱**: 메모리(L1) + `SharedPreferences` 디스크(L2) + 백그라운드 재검증으로 빠른 초기 렌더링 지원
- 🧠 **Smart Merge 파이프라인**: KOPIS 공공 데이터(포스터/메타)와 지자체 크롤링 데이터(상세 홀 명칭/예매 링크)를 정규화 병합
- 🛡️ **안전한 기본값 및 선택적 KOPIS HTTPS 보강**: 누락 가격을 '무료'로 왜곡하지 않고, `--dart-define=KOPIS_API_KEY=...` 주입 시 백엔드 장애·누락 메타를 KOPIS HTTPS API로 자동 폴백/보강
- ⭐ **찜 목록 & 알림**: 북마크 공연의 D-1 로컬 알림(`inexactAllowWhileIdle`) 및 기간 만료 항목 일괄 정리
- 📅 **캘린더 연동**: 탭 한 번으로 기기 기본 캘린더에 공연 일정 추가

---

## 🏗 클라우드 전용 아키텍처 (Cloud-Only Architecture)

로컬 서버/터널/Docker 운영 없이 **Render + MongoDB Atlas + GitHub Actions**만으로 무중단 운영됩니다.

```mermaid
flowchart TD
    App["Flutter 모바일 앱"]
    API["Render Web Service (Node.js Express API)"]
    DB[("MongoDB Atlas")]
    GHA["GitHub Actions Scheduled Crawler (6시간 주기)"]
    KOPIS["KOPIS Open API (HTTPS)"]
    LocalVenues["울산 관내 공연장 (HTTPS)"]

    App -->|"HTTPS 요청"| API
    API -->|"조회 (lean + regex escape)"| DB
    GHA -->|"Smart Merge 배치 적재"| DB
    GHA -.->|"공연 목록 수집"| KOPIS
    GHA -.->|"직예매/상세 홀 수집"| LocalVenues
    App -.->|"선택적 폴백/보강 (키 주입 시)"| KOPIS
```

---

## 🛠️ 기술 스택 (Tech Stack)

- **Frontend (Mobile)**: Flutter 3.41, Dart 3.11 (`strict-casts`, `strict-raw-types`), Riverpod, GoRouter, SharedPreferences, CachedNetworkImage
- **Backend (API)**: Node.js 20+, Express 4, Mongoose 7 (Render 무료/웹 서비스, `/api/health` 민감 정보 비노출, 정규식 이스케이프·비문자열 쿼리 차단)
- **Crawler**: Python 3.12+, Requests (HTTPS 검증), BeautifulSoup4, PyMongo (GitHub Actions 6시간 스케줄 실행)
- **Database**: MongoDB Atlas
- **CI/CD**: GitHub Actions (`ci.yml`, `crawler.yml`, `release.yml`)

---

## 🔐 환경 변수 및 시크릿 설정

모든 인증 정보는 저장소에서 제거되었으며, `.env.example`을 참고해 환경 변수 / GitHub Secrets / `--dart-define`으로 주입합니다.

- **Render Web Service (`backend/api`)**: `MONGO_URI`, `PORT`
- **GitHub Actions Secrets (`crawler.yml`)**: `MONGO_URI`, `KOPIS_API_KEY`, (선택) `SMTP_USER`, `SMTP_PASS`, `REPORT_EMAIL`
- **Flutter 빌드 타임 (`--dart-define`)**:
  - `UART_API_BASE_URL` (기본값: `https://u-art.onrender.com`)
  - `KOPIS_API_KEY` (선택: 미지정 시 직접 KOPIS 폴백/보강 비활성화)

---

## 🧪 테스트 및 품질 보증 (Testing & QA)

```bash
# 전체 5단계 풀스택 검증 (Format, Analyze, Flutter, Python, Node.js)
./run_all_tests.sh
```

- **포맷팅**: `dart format --output=none --set-exit-if-changed lib test` 통과
- **정적 분석**: `flutter analyze` ➔ **0 Warnings, 0 Errors**
- **테스트 현황**: **111 / 111 전원 통과** (Flutter 91 + Python 14 + Node.js 6)
- **라인 커버리지**: **99.44%** (`1,068 / 1,074` 라인)

---

## 🚀 모바일 앱 실행 (Getting Started)

```bash
# 저장소 클론
git clone https://github.com/Forevernewvie/u-art.git
cd u-art

# 패키지 설치
flutter pub get

# 앱 실행 (기본: Render 프로덕션 API 연결)
flutter run

# KOPIS HTTPS 폴백/보강 활성화 시
flutter run --dart-define=KOPIS_API_KEY=<your-kopis-api-key>
```

---

*Developed with ❤️ for Ulsan Citizens.*
