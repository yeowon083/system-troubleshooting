# [Bug] 메모리 누수 및 메모리 임계치 초과로 인한 프로세스 강제 종료

## 1. Description

### 장애 현상

`agent-leak-app` 실행 후 Worker 프로세스의 메모리 사용량이 지속적으로 증가하며, 설정된 메모리 임계치를 초과할 경우 프로세스가 강제 종료되는 현상이 발생하였다.

### 발생 환경

- OS: Ubuntu 24.04 (Docker)
- Architecture: x86_64
- 실행 계정: agent (uid=1001)
- MEMORY_LIMIT: 256MB
- CPU_MAX_OCCUPY: 50%
- MULTI_THREAD_ENABLE: false

### 재현 방법

```bash
export MEMORY_LIMIT=256
export CPU_MAX_OCCUPY=50
export MULTI_THREAD_ENABLE=false

cd "$AGENT_HOME"
./agent-leak-app
```

프로그램 실행 후 약 3초마다 Heap 사용량이 25MB씩 증가하였으며, 275MB에 도달하자 MemoryGuard가 작동하여 프로세스가 종료되었다.

## 2. Evidence & Logs

### 2.1. 프로세스 구조

| 구분 | PID | PPID |
|---|---:|---:|
| Launcher | 4856 | 2219 |
| Worker | 4858 | 4856 |

Worker의 PPID가 Launcher의 PID와 일치하므로 부모·자식 프로세스 관계임을 확인하였다.

### 2.2. 물리 메모리 사용량 변화

`monitor.sh`를 사용하여 프로세스의 RSS를 측정하였다.

| 측정 시각 | Launcher RSS (KiB) | Worker RSS (KiB) |
|---|---:|---:|
| 15:53:23 | 2,208 | 18,196 |
| 15:53:27 | 2,208 | 69,404 |
| 15:53:34 | 2,208 | 120,612 |
| 15:53:40 | 2,208 | 171,820 |
| 15:53:47 | 2,208 | 223,028 |
| 15:53:54 | 2,208 | 274,236 |

Launcher의 RSS는 일정하게 유지되었으나, Worker의 RSS는 약 17.77MiB에서 267.81MiB까지 증가하였다.

이를 통해 메모리 증가 현상이 Worker 프로세스에서 발생하고 있음을 확인하였다.

### 2.3. 애플리케이션 종료 로그

```text
2026-12-04 15:53:54,825 [INFO] [MemoryWorker] Current Heap: 275MB
2026-12-04 15:53:54,825 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)
2026-12-04 15:53:54,825 [CRITICAL] [MemoryGuard] Self-terminating process 4858 to prevent system instability.
```

### 2.4. 프로세스 종료 확인

```text
2026-12-04 15:53:56
[INFO] Target processes exited
```

```text
Application exit code: 137
```

종료 코드 137은 128 + 9로, SIGKILL에 의한 종료와 일치한다.

MemoryGuard의 로그와 종료 코드를 종합하여 애플리케이션 내부 보호 정책에 의해 프로세스가 강제 종료된 것으로 판단하였다.

### 2.5. 증거자료

- [Before 환경 설정](../evidence/oom/before/config.txt)
- [Before 관제 로그](../evidence/oom/before/monitor.log)
- [Before 애플리케이션 로그](../evidence/oom/before/app.log)
- [Before 종료 코드](../evidence/oom/before/exit-code.txt)

### 추가 검증: 메모리 장애 재현성 확인

애플리케이션 내부 로그(agent_app.log)를 추가로 분석한 결과, MEMORY_LIMIT가 256MB인 환경에서 총 9회의 메모리 임계치 위반 및 자체 종료 기록을 확인하였다.

모든 해당 실행에서 내부 메모리 사용량이 275MB에 도달하였을 때 MemoryGuard가 임계치 위반을 감지하였다.

정식 Before 실험에 해당하는 내부 로그는 다음과 같다.

```text
2026-12-04 15:53:54,825 [CRITICAL] [MemoryGuard] Memory limit exceeded (275MB >= 256MB) / (Recommend Over 256MB)

2026-12-04 15:53:54,825 [CRITICAL] [MemoryGuard] Self-terminating process 4858 to prevent system instability.
```

이를 통해 동일한 설정에서 메모리 관련 장애가 반복적으로 발생하였으며, 애플리케이션 내부 보호 정책에 의한 자체 종료가 시도되었음을 확인하였다.

단, Linux 커널의 OOM Killer에 의한 종료 여부는 확인하지 못하였다.

- [OOM 내부 로그 추가 검증](../evidence/oom/before/internal-log.txt)

## 3. Root Cause Analysis

### 3.1. 메모리 누수 및 Heap 증가

Heap은 프로그램 실행 중 동적으로 메모리를 할당하는 영역이다.

할당된 메모리가 적절히 해제되지 않으면 메모리 사용량이 지속적으로 증가하여 메모리 부족 또는 프로세스 종료로 이어질 수 있다.

이번 실험에서는 Worker의 Heap과 RSS가 지속적으로 증가하는 현상이 관측되었다. 이를 통해 메모리 누수 또는 메모리 회수 부족과 일치하는 동작을 확인하였다.

단, 제공된 바이너리의 내부 소스 코드에는 접근하지 않았으므로 구체적인 메모리 누수 발생 위치는 확인할 수 없다.

### 3.2. 메모리 임계치 초과

MEMORY_LIMIT이 256MB로 설정된 상태에서 프로그램 내부 Heap이 275MB에 도달하자 MemoryGuard가 작동하였다.

MemoryGuard는 시스템 불안정을 방지하기 위해 Worker 프로세스를 강제 종료하였다.

### 3.3. 운영체제 관점의 분석

운영체제는 프로세스에 메모리를 할당하고 물리 메모리 및 가상 메모리를 관리한다.

메모리 부족 상황에서는 Linux 커널의 OOM Killer가 프로세스를 종료할 수 있다.

그러나 이번 장애에서는 실제 시스템 전체의 메모리 고갈이 확인된 것이 아니라 애플리케이션에서 설정한 메모리 임계치를 초과하였으며, MemoryGuard의 자체 종료 로그가 관측되었다.

따라서 커널 OOM Killer에 의한 종료와 애플리케이션 내부 보호 정책에 의한 종료를 구분해야 한다.

## 4. Workaround & Verification

### 4.1. 우회 해결 방법

MEMORY_LIMIT을 256MB에서 512MB로 변경하였다.

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=50
export MULTI_THREAD_ENABLE=false
```

메모리 임계치 이외의 환경변수는 동일하게 유지하였다.

### 4.2. 메모리 복구 동작 확인

```text
2026-12-04 15:59:18,032 [INFO] [MemoryWorker] Current Heap: 525MB
2026-12-04 15:59:18,033 [WARNING] [MemoryWorker] Memory Usage Reached Limit (525MB). Starting cleanup...
2026-12-04 15:59:18,042 [INFO] [System] Memory Cache Flushed. Process Stabilized.

>>> [SYSTEM] MEMORY RECOVERED (Cache Cleared) <<<
```

메모리 임계치 변경 후 Healthy System Monitoring 시나리오가 선택되었다.

Heap이 525MB에 도달하였을 때 프로세스가 강제 종료되지 않고 메모리 정리 작업이 수행되었다.

첫 번째 메모리 정리 과정에서 Worker의 RSS는 약 516.48MiB에서 16.46MiB로 감소하였다.

실험 중 총 두 차례의 메모리 복구 동작을 확인하였다.

### 4.3. Before & After 비교

| 비교 항목 | Before | After |
|---|---|---|
| MEMORY_LIMIT | 256MB | 512MB |
| CPU_MAX_OCCUPY | 50% | 50% |
| MULTI_THREAD_ENABLE | false | false |
| 초기 메모리 상태 | WARNING | OK |
| 최대 관측 RSS | 267.81MiB | 516.48MiB |
| 메모리 정리 횟수 | 0회 | 2회 |
| 생존 시간 | 약 32.58초 | 최소 167초 |
| 종료 방식 | MemoryGuard에 의한 강제 종료 | 사용자 수동 종료 (Ctrl+C) |
| 종료 코드 | 137 | 120 |

After 실험에서는 Before 대비 최소 약 5.1배의 생존 시간이 확인되었다.

안정적인 실행 및 메모리 복구 동작을 확인한 후 사용자가 Ctrl+C를 입력하여 실험을 종료하였다. 종료 코드 120의 구체적인 발생 원인은 확인하지 못하였다.

### 4.4. 검증 결과

- 기존 장애 발생 시점 이후에도 프로세스가 정상적으로 실행되었다.
- 메모리 임계치 도달 시 메모리 정리 정책이 작동하였다.
- 실제 RSS 감소를 통해 메모리 복구 동작을 확인하였다.
- 관측 기간 동안 메모리 임계치 초과에 의한 강제 종료가 재발하지 않았다.

### 4.5. 근본적인 개선 방향

- 동적으로 할당한 메모리의 적절한 해제
- 불필요한 객체 참조 제거
- 주기적인 메모리 정리 및 회수
- 메모리 사용량에 대한 지속적인 모니터링
- 임계치 도달 이전의 예방적 메모리 관리

환경변수 변경은 장애를 완화하는 우회 해결 방법이며, 바이너리 내부의 메모리 누수 코드를 직접 수정한 것은 아니다.

### 4.6. 증거자료

- [After 환경 설정](../evidence/oom/after/config.txt)
- [After 관제 로그](../evidence/oom/after/monitor.log)
- [After 애플리케이션 로그](../evidence/oom/after/app.log)
- [After 종료 코드](../evidence/oom/after/exit-code.txt)

## 5. Conclusion

MEMORY_LIMIT이 256MB인 환경에서 Worker의 메모리 사용량이 지속적으로 증가하여 MemoryGuard에 의한 프로세스 강제 종료가 발생하였다.

MEMORY_LIMIT을 512MB로 변경한 결과 메모리 정리 및 복구 동작이 확인되었으며, 프로세스의 생존 시간이 최소 약 5.1배 증가하였다.

이를 통해 환경변수 조정을 통한 메모리 장애 완화 효과를 검증하였다.