# [Bug] CPU 부하 증가 및 임계치 위반으로 인한 프로세스 종료

## 1. Description

### 장애 현상

`agent-leak-app` 실행 환경에서 CPU_MAX_OCCUPY를 100으로 설정할 경우 애플리케이션 내부 CPU 부하가 지속적으로 증가하며, 일정 수준에 도달하면 CPU 임계치 위반 메시지와 함께 프로세스가 종료되는 현상이 발생하였다.

### 발생 환경

- OS: Ubuntu 24.04 (Docker)
- Architecture: x86_64
- 실행 계정: agent (uid=1001)
- MEMORY_LIMIT: 512MB
- CPU_MAX_OCCUPY: 100%
- MULTI_THREAD_ENABLE: false

### 재현 방법

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=100
export MULTI_THREAD_ENABLE=false

cd "$AGENT_HOME"
./agent-leak-app
```

실행 초기 CPU 설정에 대한 WARNING이 발생하였으며, 내부 CPU 부하가 5%에서 50.3%까지 증가한 후 프로세스가 종료되었다.

## 2. Evidence & Logs

### 2.1. 프로세스 구조

| 구분 | PID | PPID |
|---|---:|---:|
| Launcher | 7190 | 2219 |
| Worker | 7192 | 7190 |

Worker의 PPID가 Launcher의 PID와 일치하여 부모·자식 프로세스 관계를 확인하였다.

### 2.2. CPU 부하 증가 추이

| 측정 시각 | 애플리케이션 내부 CPU 부하 |
|---|---:|
| 16:17:59 | 5.00% |
| 16:18:05 | 8.55% |
| 16:18:12 | 20.00% |
| 16:18:18 | 21.69% |
| 16:18:24 | 26.74% |
| 16:18:27 | 33.60% |
| 16:18:30 | 43.36% |
| 16:18:33 | 50.30% |

애플리케이션 내부 CPU 부하가 지속적으로 증가하는 현상을 확인하였다.

### 2.3. CPU 임계치 위반 로그

```text
[ CPU ] Limit: 100% [ WARNING: Recommend Under 50% ]
```

```text
2026-12-04 16:18:33,977 [INFO] [CpuWorker] Current Load: 50.30%

2026-12-04 16:18:34,078 [CRITICAL] [CpuWorker] CPU Threshold Violated! (50.3%).
```

CPU_MAX_OCCUPY를 100으로 설정하였으나 내부 CPU 부하가 50.3%에 도달한 시점에서 임계치 위반이 발생하였다.

이를 통해 CPU_MAX_OCCUPY 설정값과 실제 장애를 발생시키는 보호 정책의 기준이 서로 다를 가능성을 확인하였다.

### 2.4. 프로세스 종료 확인

```text
2026-12-04 16:18:36
[INFO] Target processes exited
```

```text
Application exit code: 143
```

종료 코드 143은 128 + 15로, SIGTERM에 의한 종료와 일치한다.

CPU 임계치 위반 로그와 종료 코드를 종합하여 애플리케이션의 CPU 보호 정책에 의한 종료로 판단하였다.

단, 별도의 WATCHDOG 또는 SIGTERM 메시지는 애플리케이션 로그와 내부 로그 파일에서 확인되지 않았다.

### 2.5. 운영체제 CPU 사용량 측정

| 측정 항목 | 결과 |
|---|---:|
| 애플리케이션 내부 최대 CPU 부하 | 50.3% |
| monitor.sh 최대 구간 CPU 사용률 | 3.0% |
| 별도 top CPU 사용률 | 0.0% |
| 종료 직전 Worker 평균 CPU 사용률 | 0.9% |
| Worker 안정화 이후 RSS | 18,244 KiB |

애플리케이션 내부 CPU 부하와 운영체제에서 측정한 실제 CPU 사용률 사이에 차이가 존재하였다.

따라서 OS 수준의 실제 CPU 과점유 현상은 확인하지 못하였으며, 애플리케이션 내부 부하 수치에 따른 임계치 위반 및 프로세스 종료 현상을 확인하였다.

### 2.6. 증거자료

- [Before 환경 설정](../evidence/cpu/before/config.txt)
- [Before 관제 로그](../evidence/cpu/before/monitor.log)
- [Before 애플리케이션 로그](../evidence/cpu/before/app.log)
- [Before top 로그](../evidence/cpu/before/top.log)
- [Before 종료 코드](../evidence/cpu/before/exit-code.txt)
- [내부 로그 검색 결과](../evidence/cpu/before/internal-log.txt)

## 3. Root Cause Analysis

### 3.1. CPU 부하 증가 및 보호 정책

CPU_MAX_OCCUPY가 100으로 설정된 상태에서는 애플리케이션 내부 CPU 부하가 지속적으로 증가하였다.

내부 부하가 50.3%에 도달하자 CPU 임계치 위반 메시지가 발생하였으며, 이후 프로세스가 종료되었다.

이는 과도하게 높은 CPU 허용 설정과 애플리케이션 내부 보호 정책이 관련된 장애로 판단된다.

단, 바이너리 내부 소스 코드를 확인하지 않았으므로 구체적인 CPU 부하 계산 방식이나 종료 정책의 구현은 확정할 수 없다.

### 3.2. CPU 스케줄링 관점의 분석

운영체제의 CPU 스케줄러는 실행 가능한 프로세스에 CPU 사용 기회를 할당한다.

특정 프로세스가 CPU를 과도하게 사용할 경우 다른 프로세스의 실행 기회가 감소하고 시스템 응답성이 저하될 수 있다.

실행 로그에서는 SafetyGuard가 Worker의 nice 값을 10으로 설정하는 동작이 확인되었다.

```text
[SafetyGuard] Process priority lowered (nice=10).
```

nice 값을 증가시키면 일반적인 Linux 스케줄링 환경에서 상대적으로 낮은 CPU 스케줄링 우선순위를 부여받는다.

이는 다른 프로세스의 CPU 사용 기회를 보호하는 데 도움이 될 수 있지만, CPU 사용률 자체를 특정 비율로 제한하는 기능은 아니다.

### 3.3. 애플리케이션 내부 부하와 실제 CPU 사용량

애플리케이션에서 기록하는 Current Load와 운영체제의 top 및 ps에서 측정한 CPU 사용률은 서로 다른 지표이다.

이번 실험에서는 내부 부하가 50.3%에 도달했으나 monitor.sh에서 관측한 최대 구간 CPU 사용률은 3.0%였다.

따라서 내부 부하 증가를 실제 물리적 CPU 과점유로 단정할 수 없다.

측정 간격보다 짧은 부하 변화가 누락되었을 가능성도 존재하지만, 확보된 증거만으로 실제 CPU Spike의 발생을 확정할 수 없다.

## 4. Workaround & Verification

### 4.1. 우회 해결 방법

CPU_MAX_OCCUPY를 100에서 10으로 변경하였다.

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=10
export MULTI_THREAD_ENABLE=false
```

CPU 관련 환경변수 이외의 설정은 동일하게 유지하였다.

### 4.2. Cooldown 동작 확인

```text
2026-12-04 16:25:23,434 [INFO] [CpuWorker] Peak reached (10.00%). Starting cooldown...

2026-12-04 16:25:24,441 [INFO] [CpuWorker] Current Load: 10.00%

2026-12-04 16:25:29,673 [INFO] [CpuWorker] Cooldown complete (5.00%). Resuming load increase...
```

CPU 부하가 10%에 도달하였을 때 Cooldown이 작동하였으며, 부하가 5%까지 감소한 후 작업이 재개되었다.

이 과정이 반복되면서 애플리케이션 내부 CPU 부하가 5~10% 범위에서 유지되었다.

### 4.3. Before & After 비교

| 비교 항목 | Before | After |
|---|---|---|
| MEMORY_LIMIT | 512MB | 512MB |
| CPU_MAX_OCCUPY | 100% | 10% |
| MULTI_THREAD_ENABLE | false | false |
| 초기 CPU 상태 | WARNING | OK |
| 내부 최대 CPU 부하 | 50.3% | 10% |
| OS 최대 구간 CPU 사용률 | 3.0% | 5.0% |
| Cooldown | 미발생 | 반복 작동 |
| CPU 임계치 위반 | 발생 | 미발생 |
| 생존 시간 | 약 36.42초 | 최소 132초 |
| 종료 방식 | CPU 보호 정책에 의한 종료로 판단 | 사용자 수동 종료 (Ctrl+C) |
| 종료 코드 | 143 | 120 |

환경변수 변경 이후 프로세스의 생존 시간이 최소 약 3.6배 증가하였다.

애플리케이션 내부 최대 CPU 부하는 약 80.1% 감소하였다.

이는 실제 운영체제 CPU 사용률의 감소율이 아니라 애플리케이션 내부 부하 수치의 감소율이다.

After 실험은 안정적인 동작을 확인한 후 수동으로 종료하였다. 종료 코드 120의 구체적인 발생 원인은 확인하지 못하였다.

### 4.4. 추가 검증

초기 탐색 실험에서도 CPU_MAX_OCCUPY를 10으로 설정하였을 때 Cooldown이 반복적으로 작동하였으며, 최소 158초 동안 CPU 임계치 위반 없이 실행되었다.

이를 통해 동일한 설정에서 안정적인 동작이 반복적으로 관측되었음을 확인하였다.

- [초기 탐색 실험 로그](../evidence/cpu/trial-10/app.log)
- [초기 탐색 실험 관제 로그](../evidence/cpu/trial-10/monitor.log)

### 4.5. 스케줄링 동작 확인

After 실험에서는 Thread-A, Thread-B, Thread-C 작업이 일정량의 연산을 수행한 후 실행을 중단하고 다음 작업에 실행 기회를 부여하는 동작을 확인하였다.

```text
[Thread-A] Preempted. Progress saved at (40%)
[Thread-B] Preempted. Progress saved at (40%)
[Thread-C] Preempted. Progress saved at (40%)
```

이후 각 작업이 다시 실행되었으며 최종적으로 모든 작업이 완료되었다.

```text
[Scheduler] All tasks completed.
```

이는 Round Robin 스케줄링과 유사한 애플리케이션 내부 작업 처리 방식으로 해석할 수 있다.

단, 실제 Linux 커널의 스케줄링 정책이나 OS 수준의 스레드 선점 동작을 검증한 것은 아니다.

### 4.6. 근본적인 개선 방향

- CPU 집약적인 연산 최적화
- 불필요한 반복 연산 제거
- CPU 부하에 따른 작업량 조절
- 임계치 도달 이전의 예방적 부하 제어
- 실제 OS CPU 사용량에 대한 지속적인 모니터링
- 필요시 Linux cgroups를 통한 CPU 자원 제한

### 4.7. 실험의 한계

- 실제 운영체제 수준의 CPU 과점유 및 CPU Spike는 확인하지 못하였다.
- 명시적인 WATCHDOG 및 SIGTERM 로그는 확보하지 못하였다.
- 종료 코드 143과 CPU 임계치 위반 로그를 바탕으로 종료 원인을 추정하였다.
- 별도 top 관제의 측정 간격은 Before 0.5초, After 1초로 동일하지 않았다.
- 바이너리 내부 구현을 확인하지 않았으므로 근본적인 코드 결함을 확정하거나 수정한 것은 아니다.

### 4.8. 증거자료

- [After 환경 설정](../evidence/cpu/after/config.txt)
- [After 관제 로그](../evidence/cpu/after/monitor.log)
- [After 애플리케이션 로그](../evidence/cpu/after/app.log)
- [After top 로그](../evidence/cpu/after/top.log)
- [After 종료 코드](../evidence/cpu/after/exit-code.txt)
- [After 수동 종료 기록](../evidence/cpu/after/termination.txt)

### 추가 검증: pidstat 기반 CPU 사용량 측정

기존 관제 방식에서 짧은 CPU Spike가 누락되었을 가능성을 검토하기 위해 sysstat 패키지의 pidstat을 활용한 추가 실험을 진행하였다.

#### 측정 방법

```bash
pidstat -u -t -C agent-leak-app 1
```

#### 실험 환경

- MEMORY_LIMIT: 512MB
- CPU_MAX_OCCUPY: 100%
- MULTI_THREAD_ENABLE: false
- Launcher PID: 12128
- Worker PID: 12130

#### 실험 결과

| 측정 항목 | 결과 |
|---|---:|
| 애플리케이션 내부 최대 CPU 부하 | 54.11% |
| pidstat Worker 최대 CPU 사용률 | 5.0% |
| monitor.sh Worker 최대 구간 CPU 사용률 | 3.0% |
| 장애 발생까지의 시간 | 30.19초 |
| 종료 코드 | 143 |

```text
2026-12-04 17:17:23,363 [INFO] [CpuWorker] Current Load: 54.11%

2026-12-04 17:17:23,465 [CRITICAL] [CpuWorker] CPU Threshold Violated! (54.110000000000014%).
```

기존 Before 실험에서는 내부 CPU 부하가 50.3%에 도달하였을 때 프로세스가 종료되었으며, 추가 실험에서도 54.11%에 도달하였을 때 동일한 임계치 위반 및 종료 현상이 발생하였다.

두 실험에서 모두 종료 코드 143을 확인하였으며, 이를 통해 CPU 임계치 위반 장애의 재현성을 검증하였다.

그러나 pidstat을 통해 측정한 실제 Worker의 최대 구간 CPU 사용률은 5.0%였으며, 명시적인 WATCHDOG 및 SIGTERM 로그도 추가로 확인되지 않았다.

따라서 애플리케이션 내부 CPU 부하와 실제 운영체제 CPU 사용률은 구분하여 해석하였으며, OS 수준의 CPU 과점유 및 종료 시그널의 발생 주체는 확정하지 않았다.

1초 단위의 측정 간격보다 짧은 CPU Spike가 누락되었을 가능성도 존재한다.

#### 추가 증거자료

- [추가 실험 환경](../evidence/cpu/retest-100/config.txt)
- [애플리케이션 로그](../evidence/cpu/retest-100/app.log)
- [시스템 관제 로그](../evidence/cpu/retest-100/monitor.log)
- [pidstat 측정 로그](../evidence/cpu/retest-100/pidstat.log)
- [종료 코드](../evidence/cpu/retest-100/exit-code.txt)
- [내부 로그](../evidence/cpu/retest-100/internal-log.txt)

## 5. Conclusion

CPU_MAX_OCCUPY가 100으로 설정된 환경에서 애플리케이션 내부 CPU 부하가 지속적으로 증가하였으며, 50.3%에 도달하자 임계치 위반과 함께 프로세스가 종료되었다.

CPU_MAX_OCCUPY를 10으로 변경한 결과 Cooldown 동작이 활성화되었으며, 내부 CPU 부하가 5~10% 범위에서 유지되었다.

프로세스 생존 시간은 최소 약 3.6배 증가하였으며, 관측 기간 동안 CPU 임계치 위반에 의한 종료가 재발하지 않았다.

이를 통해 환경변수 조정을 통한 애플리케이션 CPU 부하 관련 장애의 완화 효과를 검증하였다.