# System Troubleshooting

Linux 환경에서 발생하는 시스템 장애를 재현하고, 운영체제의 자원 관제 도구를 활용하여 원인을 분석하고 우회 해결 방법을 검증하는 프로젝트입니다.

## 1. Project Objectives

- Linux 기반 애플리케이션 실행 환경 구축
- Bash 기반 시스템 관제 스크립트 구현
- 프로세스 및 스레드 상태 분석
- 메모리 누수 및 OOM 장애 분석
- CPU 부하 증가 및 임계치 위반 분석
- 멀티스레드 환경에서의 Deadlock 분석
- 환경변수 변경을 통한 장애 완화 및 검증
- 장애 분석 기술 리포트 작성

## 2. Environment

| 항목 | 실행 환경 |
|---|---|
| Host OS | macOS |
| Container Engine | OrbStack (Docker) |
| Container OS | Ubuntu 24.04 |
| Architecture | x86_64 |
| Container Name | system-lab |
| Service User | agent |
| Application | agent-leak-app |
| Port | 15034 |
| Shell | Bash |
| Monitoring Tools | ps, top, pgrep |

## 3. Project Structure

```text
.
├── .gitignore
├── README.md
└── system-troubleshooting/
    ├── monitor.sh
    ├── evidence/
    │   ├── environment/
    │   ├── oom/
    │   │   ├── before/
    │   │   └── after/
    │   ├── cpu/
    │   │   ├── before/
    │   │   ├── after/
    │   │   └── trial-10/
    │   └── deadlock/
    │       ├── before/
    │       └── after/
    └── reports/
        ├── 01-oom.md
        ├── 02-cpu.md
        └── 03-deadlock.md
```

| 파일 및 디렉터리 | 설명 |
|---|---|
| monitor.sh | 프로세스 및 스레드 관제 스크립트 |
| evidence/environment | 실행 환경 및 관제 기능 검증 자료 |
| evidence/oom | OOM 장애 실험 증거자료 |
| evidence/cpu | CPU 장애 실험 증거자료 |
| evidence/deadlock | Deadlock 장애 실험 증거자료 |
| reports | 장애별 기술 리포트 |

## 4. Installation & Setup

### 4.1. Docker 컨테이너 생성

Git 저장소 루트에서 내부 프로젝트 폴더로 이동합니다.

```bash
cd system-troubleshooting
```

Ubuntu 컨테이너를 생성합니다.

```bash
docker run -dit \
    --name system-lab \
    -p 127.0.0.1:15034:15034 \
    -v "$(pwd):/workspace" \
    ubuntu:24.04 bash
```

### 4.2. 필수 패키지 설치

```bash
docker exec -it system-lab bash
```

```bash
apt update
apt install -y python3 procps htop psmisc iproute2 curl file
```

### 4.3. 일반 사용자 계정 생성

```bash
useradd -m -s /bin/bash agent
su - agent
```

애플리케이션은 root가 아닌 일반 사용자 계정에서 실행합니다.

### 4.4. 환경변수 설정

```bash
export AGENT_HOME=/home/agent/agent
export AGENT_PORT=15034
export AGENT_UPLOAD_DIR=$AGENT_HOME/upload_files
export AGENT_KEY_PATH=$AGENT_HOME/api_keys
export AGENT_LOG_DIR=$AGENT_HOME/logs

export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=10
export MULTI_THREAD_ENABLE=false
```

### 4.5. 필수 디렉터리 생성

```bash
mkdir -p "$AGENT_UPLOAD_DIR"
mkdir -p "$AGENT_KEY_PATH"
mkdir -p "$AGENT_LOG_DIR"
```

미션에서 제공한 인증 정보를 사용하여 `$AGENT_KEY_PATH/secret.key` 파일을 생성합니다.

```bash
chmod 600 "$AGENT_KEY_PATH/secret.key"
```

### 4.6. 애플리케이션 준비

미션에서 제공한 바이너리를 실행 환경의 아키텍처에 맞게 선택합니다.

```bash
uname -m
```

x86_64 환경에서는 다음과 같이 실행 파일을 준비합니다.

```bash
cp /workspace/agent-leak-app-x86 "$AGENT_HOME/agent-leak-app"
chmod +x "$AGENT_HOME/agent-leak-app"
```

ARM64 환경에서는 제공된 arm64 바이너리를 사용합니다.

제공된 바이너리 및 인증 키 파일은 Git 저장소에 포함하지 않았으므로 별도로 준비해야 합니다.

## 5. Usage

### 5.1. 애플리케이션 실행

```bash
cd "$AGENT_HOME"
./agent-leak-app
```

정상 실행 시 Boot Check 6개 항목을 통과하고 15034 포트에서 서비스를 시작합니다.

### 5.2. 시스템 관제 스크립트 실행

별도의 터미널에서 동일한 Docker 컨테이너에 접속합니다.

```bash
docker exec -it -u agent system-lab bash
cd /workspace
chmod +x monitor.sh
```

#### Process Mode

```bash
./monitor.sh /workspace/monitor.log process
```

프로세스 단위의 CPU 및 메모리 사용량을 관측합니다.

#### Thread Mode

```bash
./monitor.sh /workspace/monitor-thread.log thread
```

프로세스 상태와 함께 스레드별 실행 상태 및 커널 대기 위치를 관측합니다.

### 5.3. 관제 항목

| 항목 | 설명 |
|---|---|
| PID | 프로세스 식별 번호 |
| PPID | 부모 프로세스 식별 번호 |
| TID | 스레드 식별 번호 |
| %CPU | CPU 사용률 |
| %MEM | 메모리 사용 비율 |
| RSS | 실제 물리 메모리 상주 크기 |
| STAT | 프로세스 및 스레드 상태 |
| ELAPSED | 프로세스 실행 경과 시간 |
| WCHAN | 커널에서 대기 중인 위치 |

monitor.sh는 대상 프로세스가 시작되기를 기다리며, 실행 이후 프로세스 및 스레드 상태를 주기적으로 기록합니다.

대상 프로세스가 종료되면 이를 감지하고 관제를 종료합니다.

## 6. Troubleshooting

### 6.1. OOM (Out of Memory)

**장애 현상**

애플리케이션 내부 Heap과 실제 프로세스 RSS가 지속적으로 증가하였으며, 메모리 임계치 초과 이후 프로세스가 종료되었습니다.

**원인 분석**

메모리 사용량이 지속적으로 증가하는 상태에서 애플리케이션의 MemoryGuard가 설정된 메모리 임계치 위반을 감지한 것으로 판단하였습니다.

**우회 해결 방법**

MEMORY_LIMIT를 256MB에서 512MB로 변경하였습니다.

**검증 결과**

- Before: 약 32.58초 후 종료
- After: 최소 167초 동안 실행
- 생존 시간 최소 약 5.1배 증가
- 메모리 정리 및 회복 동작 확인

종료 로그와 종료 코드 137을 확보하였으나, Linux 커널 OOM Killer에 의한 종료로 확정하지는 않았습니다.

[OOM Technical Report](system-troubleshooting/reports/01-oom.md)

### 6.2. CPU Threshold Violation

**장애 현상**

애플리케이션 내부 CPU 부하가 5%에서 50.3%까지 증가하였으며, CPU 임계치 위반 메시지와 함께 프로세스가 종료되었습니다.

**원인 분석**

높은 CPU 허용 설정과 애플리케이션 내부 보호 정책이 관련된 장애로 판단하였습니다.

**우회 해결 방법**

CPU_MAX_OCCUPY를 100%에서 10%로 변경하였습니다.

**검증 결과**

- Before: 약 36.42초 후 종료
- After: 최소 132초 동안 실행
- 생존 시간 최소 약 3.6배 증가
- 내부 CPU 부하 5~10% 범위 유지
- Cooldown 반복 동작 확인

실제 OS 수준의 CPU Spike 및 명시적인 WATCHDOG 로그는 확보하지 못하였습니다.

종료 코드 143과 CPU 임계치 위반 로그를 바탕으로 SIGTERM에 의한 종료를 추정하였습니다.

[CPU Technical Report](system-troubleshooting/reports/02-cpu.md)

### 6.3. Deadlock

**장애 현상**

두 작업 스레드가 서로 상대방의 자원을 기다리면서 교착상태가 발생하였습니다.

프로세스가 살아 있는 상태에서 작업 진행이 중단되었으며, CPU 사용률과 스레드 대기 상태가 정체되었습니다.

**원인 분석**

| 스레드 | 보유 자원 | 대기 자원 |
|---|---|---|
| Worker-Thread-1 | Shared_Memory_A | Socket_Pool_B |
| Worker-Thread-2 | Socket_Pool_B | Shared_Memory_A |

서로 다른 자원 획득 순서에 의해 순환 대기가 발생한 것으로 판단하였습니다.

**우회 해결 방법**

MULTI_THREAD_ENABLE을 true에서 false로 변경하였습니다.

**검증 결과**

- Before: 서비스 시작 약 9.05초 후 교착상태 발생
- 교착상태 최소 약 213초 지속 확인
- After: Scheduler의 모든 작업 완료
- 최소 265.3초 동안 정상 작업 진행 확인
- 관측 기간 동안 교착상태 미발생

[Deadlock Technical Report](system-troubleshooting/reports/03-deadlock.md)

## 7. Before & After

### 7.1. 환경변수 비교

| 장애 | 환경변수 | Before | After |
|---|---|---|---|
| OOM | MEMORY_LIMIT | 256 | 512 |
| CPU | CPU_MAX_OCCUPY | 100 | 10 |
| Deadlock | MULTI_THREAD_ENABLE | true | false |

각 장애 실험에서는 분석 대상 환경변수를 변경하고 나머지 자원 관련 설정을 동일하게 유지하였습니다.

### 7.2. 장애 완화 결과

| 장애 | Before | After |
|---|---|---|
| OOM | 메모리 임계치 초과 및 종료 | 메모리 정리 및 실행 지속 |
| CPU | 내부 CPU 임계치 위반 및 종료 | Cooldown을 통한 내부 부하 조절 |
| Deadlock | 순환 대기 및 작업 정체 | 정상 작업 완료 및 실행 지속 |

### 7.3. 최종 안정 설정

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=10
export MULTI_THREAD_ENABLE=false
```

해당 설정에서 Scheduler 작업 완료, 메모리 회복 및 CPU Cooldown이 정상적으로 작동하는 것을 관측하였습니다.

## 8. Technical Reports

각 기술 리포트는 GitHub Issue 형식으로 작성하였습니다.

| Report | Markdown Report | GitHub Issue |
|---|---|---|
| OOM | [01-oom.md](system-troubleshooting/reports/01-oom.md) | [Issue #1](https://github.com/yeowon083/system-troubleshooting/issues/1) |
| CPU | [02-cpu.md](system-troubleshooting/reports/02-cpu.md) | [Issue #2](https://github.com/yeowon083/system-troubleshooting/issues/2) |
| Deadlock | [03-deadlock.md](system-troubleshooting/reports/03-deadlock.md) | [Issue #3](https://github.com/yeowon083/system-troubleshooting/issues/3) |

## 9. Evidence

| 실험 | Before | After |
|---|---|---|
| OOM | [Before](system-troubleshooting/evidence/oom/before/) | [After](system-troubleshooting/evidence/oom/after/) |
| CPU | [Before](system-troubleshooting/evidence/cpu/before/) | [After](system-troubleshooting/evidence/cpu/after/) |
| Deadlock | [Before](system-troubleshooting/evidence/deadlock/before/) | [After](system-troubleshooting/evidence/deadlock/after/) |

추가 증거자료:

- [실행 환경 및 관제 기능 검증](system-troubleshooting/evidence/environment/)
- [CPU 초기 탐색 실험](system-troubleshooting/evidence/cpu/trial-10/)
- [OOM 내부 로그 추가 검증](system-troubleshooting/evidence/oom/before/internal-log.txt)
- [CPU pidstat 추가 검증](system-troubleshooting/evidence/cpu/retest-100/)

## 10. Limitations

- 제공된 바이너리를 블랙박스로 취급하였으며, 디컴파일 및 역공학을 수행하지 않았습니다.
- 애플리케이션 내부 CPU 부하와 운영체제에서 측정한 CPU 사용률을 구분하여 분석하였습니다.
- 실제 OS 수준의 CPU Spike 및 명시적인 WATCHDOG 로그는 확보하지 못하였습니다.
- 종료 코드만으로 시그널의 발생 주체 및 구체적인 종료 원인을 확정하지 않았습니다.
- 애플리케이션 작업 스레드 이름과 실제 OS TID의 정확한 대응 관계는 확인하지 못하였습니다.
- 환경변수 변경은 근본적인 소스 코드 수정이 아닌 우회 해결 방법입니다.
- 제한된 실험 시간 동안 안정성을 검증하였으며, 모든 실행 환경에서의 안정성을 보장하지는 않습니다.
- pidstat을 활용한 추가 실험에서도 실제 OS 수준의 CPU 과점유는 확인되지 않았으나, 내부 CPU 임계치 위반 장애의 재현성을 검증하였습니다.

## 11. Conclusion

Linux 환경에서 발생하는 메모리, CPU 및 스레드 관련 장애를 재현하고, 시스템 관제 도구와 애플리케이션 로그를 활용하여 장애 원인을 분석하였습니다.

각 장애에 해당하는 환경변수를 변경하여 장애 완화 효과를 검증하였으며, 최종 안정 설정에서 Scheduler 작업 완료, 메모리 회복 및 CPU 부하 조절 동작을 확인하였습니다.

이를 통해 Linux 프로세스 관리, CPU 스케줄링, 메모리 관리 및 스레드 동기화에 대한 이해를 높이고 시스템 장애 분석 역량을 강화하였습니다.