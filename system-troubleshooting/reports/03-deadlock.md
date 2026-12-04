# [Bug] 멀티스레드 환경에서 자원 순환 대기로 인한 Deadlock 발생

## 1. Description

### 1.1. 장애 현상

`agent-leak-app`의 MULTI_THREAD_ENABLE을 true로 설정할 경우 두 작업 스레드가 서로 상대방이 보유한 자원을 기다리면서 교착상태(Deadlock)에 빠지는 현상이 발생하였다.

교착상태 발생 이후에도 프로세스는 종료되지 않았으나, 작업 진행이 중단되고 CPU 사용률 및 스레드 대기 상태가 장시간 정체되었다.

### 1.2. 발생 환경

- OS: Ubuntu 24.04 (Docker)
- Architecture: x86_64
- 실행 계정: agent (uid=1001)
- MEMORY_LIMIT: 512MB
- CPU_MAX_OCCUPY: 10%
- MULTI_THREAD_ENABLE: true

### 1.3. 재현 방법

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=10
export MULTI_THREAD_ENABLE=true

cd "$AGENT_HOME"
./agent-leak-app
```

애플리케이션 실행 초기 멀티스레드 설정에 대한 WARNING이 발생하였다.

```text
[ THREAD ] Concurrency: True [ WARNING ]

>>> SYSTEM WARNING: POTENTIAL DEADLOCK IN CONCURRENT MODE.
```

## 2. Evidence & Logs

### 2.1. 자원 점유 및 대기 로그

```text
2026-12-04 16:35:41,827 [INFO] [AgentWorker][Worker-Thread-1] LOCK ACQUIRED: [Shared_Memory_A]. (Holding...)

2026-12-04 16:35:41,828 [INFO] [AgentWorker][Worker-Thread-2] LOCK ACQUIRED: [Socket_Pool_B]. (Holding...)

2026-12-04 16:35:43,841 [INFO] [AgentWorker][Worker-Thread-1] WAITING for [Socket_Pool_B]... (Status: BLOCKED)

2026-12-04 16:35:43,841 [INFO] [AgentWorker][Worker-Thread-2] WAITING for [Shared_Memory_A]... (Status: BLOCKED)
```

로그를 통해 다음과 같은 자원 점유 및 대기 관계를 확인하였다.

| 스레드 | 보유 자원 | 대기 자원 |
|---|---|---|
| Worker-Thread-1 | Shared_Memory_A | Socket_Pool_B |
| Worker-Thread-2 | Socket_Pool_B | Shared_Memory_A |

두 작업 스레드가 서로 상대방이 보유한 자원을 기다리는 순환 대기 상태에 진입하였으며, 이후 작업 진행 로그가 출력되지 않았다.

### 2.2. 프로세스 생존 여부

`ps -ef` 명령어를 통해 교착상태 발생 이후에도 프로세스가 살아 있음을 확인하였다.

```text
agent  8305  2219  0  16:35  pts/3  00:00:00  ./agent-leak-app
agent  8307  8305  0  16:35  pts/3  00:00:00  ./agent-leak-app
```

| 구분 | PID | PPID |
|---|---:|---:|
| Launcher | 8305 | 2219 |
| Worker | 8307 | 8305 |

Worker의 PPID가 Launcher의 PID와 일치하므로 부모·자식 프로세스 관계를 확인하였다.

### 2.3. 스레드 상태 확인

`ps -L` 명령어를 통해 프로세스 내부의 스레드 상태를 확인하였다.

```text
PID    TID    STAT   %CPU  WCHAN
8305   8305   S+      0.0  do_wait
8307   8307   SNl+    0.0  futex_wait
8307   8344   SNl+    0.0  futex_wait
8307   8345   SNl+    0.0  futex_wait
```

Launcher는 do_wait 상태였으며, Worker에 속한 세 스레드는 모두 futex_wait 상태로 관측되었다.

futex_wait는 스레드가 동기화 조건의 충족을 기다리는 상태를 나타낸다.

다만 futex_wait 자체가 교착상태를 의미하는 것은 아니므로 애플리케이션의 순환 대기 로그 및 작업 진행 정체 현상을 함께 분석하였다.

### 2.4. CPU 및 메모리 정체 확인

`top -H` 명령어로 스레드별 CPU 사용량을 측정하였다.

16:37:23부터 16:37:32까지 총 10회의 측정에서 모든 대상 스레드의 CPU 사용률이 0.0%로 관측되었다.

추가로 5초 간격으로 30초 동안 프로세스 및 스레드 상태를 측정하였다.

| 측정 시각 | Worker CPU | Worker RSS |
|---|---:|---:|
| 16:37:54 | 0.0% | 10,892 KiB |
| 16:37:59 | 0.0% | 10,892 KiB |
| 16:38:04 | 0.0% | 10,892 KiB |
| 16:38:09 | 0.0% | 10,892 KiB |
| 16:38:14 | 0.0% | 10,892 KiB |
| 16:38:19 | 0.0% | 10,892 KiB |
| 16:38:24 | 0.0% | 10,892 KiB |

해당 측정 구간에서 CPU 사용률과 RSS가 동일하게 유지되었으며, Worker의 세 스레드도 지속적으로 futex_wait 상태였다.

전체 실험 기간에서는 RSS의 일부 변화가 있었으나 작업 진행이 재개된 증거는 확인되지 않았다.

### 2.5. 장애 지속 시간

| 시각 | 이벤트 |
|---|---|
| 16:35:34.787 | 서비스 시작 |
| 16:35:41.827 | Thread 1 자원 획득 |
| 16:35:41.828 | Thread 2 자원 획득 |
| 16:35:43.841 | 두 작업 스레드 BLOCKED |
| 16:39:17 | 교착상태 지속 확인 |
| 16:39:22 | 프로세스 종료 감지 |

서비스 시작 후 약 9.05초 만에 교착상태가 발생하였으며, 최소 약 213초 동안 동일한 대기 상태가 지속되었다.

실험 종료 코드는 120으로 기록되었다.

### 2.6. 증거자료

- [Before 환경 설정](../evidence/deadlock/before/config.txt)
- [Before 애플리케이션 로그](../evidence/deadlock/before/app.log)
- [Before 관제 로그](../evidence/deadlock/before/monitor.log)
- [Before 프로세스 상태](../evidence/deadlock/before/process-status.txt)
- [Before 스레드 상태](../evidence/deadlock/before/thread-status.txt)
- [Before top 스레드 관제](../evidence/deadlock/before/top-thread.log)
- [Before 정체 상태 측정](../evidence/deadlock/before/stall-check.log)
- [Before 종료 코드](../evidence/deadlock/before/exit-code.txt)

## 3. Root Cause Analysis

### 3.1. 자원 획득 순서 불일치

Worker-Thread-1은 Shared_Memory_A를 먼저 획득한 후 Socket_Pool_B를 요청하였다.

반면 Worker-Thread-2는 Socket_Pool_B를 먼저 획득한 후 Shared_Memory_A를 요청하였다.

두 스레드의 자원 획득 순서가 서로 반대이므로 각 스레드가 기존 자원을 보유한 상태에서 상대방의 자원 해제를 기다리는 순환 대기가 발생한 것으로 판단된다.

### 3.2. Deadlock 발생의 4가지 필요조건

| 조건 | 분석 결과 |
|---|---|
| 상호 배제 (Mutual Exclusion) | 각 작업 스레드가 서로 다른 자원의 Lock을 획득하였다. |
| 점유와 대기 (Hold and Wait) | 기존 자원을 보유한 상태에서 추가 자원을 요청하였다. |
| 비선점 (No Preemption) | 관측 기간 동안 기존 Lock이 강제로 회수되지 않았다. |
| 순환 대기 (Circular Wait) | 두 스레드가 서로 상대방의 자원 해제를 기다렸다. |

애플리케이션 로그와 운영체제 관제 결과를 종합하면 교착상태의 네 가지 필요조건과 일치하는 동작이 관측되었다.

### 3.3. 스레드 동기화 관점의 분석

멀티스레드 환경에서는 공유 자원에 대한 동시 접근으로 인한 데이터 불일치를 방지하기 위해 Lock과 같은 동기화 기법을 사용한다.

그러나 여러 자원을 서로 다른 순서로 획득할 경우 교착상태가 발생할 수 있다.

이번 실험에서는 Worker의 세 스레드가 futex_wait 상태로 유지되었으며, 애플리케이션 로그에서는 두 작업 스레드의 순환 대기 관계가 확인되었다.

### 3.4. CPU 스케줄링 관점의 분석

교착상태에 빠진 작업 스레드는 필요한 자원이 해제되기를 기다리므로 CPU를 할당받더라도 해당 작업을 정상적으로 진행하기 어렵다.

스케줄링 우선순위 변경이나 CPU 사용 기회 증가만으로는 순환 대기 관계를 해소할 수 없다.

따라서 교착상태를 예방하려면 자원 획득 순서 및 동기화 정책을 개선해야 한다.

## 4. Workaround & Verification

### 4.1. 우회 해결 방법

MULTI_THREAD_ENABLE을 true에서 false로 변경하였다.

```bash
export MEMORY_LIMIT=512
export CPU_MAX_OCCUPY=10
export MULTI_THREAD_ENABLE=false
```

멀티스레드 설정을 제외한 나머지 환경변수는 동일하게 유지하였다.

### 4.2. 정상 실행 확인

```text
[ THREAD ] Concurrency: False [ OK ]

>>> SYSTEM STATUS: STABLE. STARTING WORKLOAD MONITORING...

>>> Scenario Selected: [Healthy System Monitoring]
```

설정 변경 이후 초기 스레드 상태가 WARNING에서 OK로 변경되었다.

### 4.3. 작업 완료 확인

```text
2026-12-04 16:44:40,832 [INFO] [Thread-A] Resumed. Calculating... (100%)

2026-12-04 16:44:40,884 [INFO] [Thread-B] Resumed. Calculating... (100%)

2026-12-04 16:44:40,936 [INFO] [Thread-C] Resumed. Calculating... (100%)

2026-12-04 16:44:40,988 [INFO] [Scheduler] All tasks completed.
```

Scheduler에서 등록된 세 작업이 모두 정상적으로 완료되었다.

작업 실행 시작부터 완료까지 약 1.084초가 소요되었다.

### 4.4. 스레드 상태 변화 확인

```text
PID    TID    STAT   %CPU  WCHAN
9661   9661   S+      0.2  do_wait
9663   9663   SNl+    0.1  futex_wait
9663   9686   SNl+    1.2  do_select
9663   9687   SNl+    0.2  do_select
```

After 실험에서도 총 네 개의 OS 스레드가 관측되었다.

따라서 MULTI_THREAD_ENABLE=false는 모든 OS 스레드를 제거하는 설정이 아니라 교착상태를 유발하는 특정 동시성 처리 모드를 비활성화하는 설정으로 해석하였다.

또한 16:46:07에 TID 9686이 RNl+ 상태로 관측되었다.

R은 실행 중이거나 실행 가능한 상태를 의미하므로 해당 스레드가 지속적으로 동기화 대기에만 머물러 있지 않음을 확인하였다.

### 4.5. CPU 및 메모리 상태 변화

| 측정 시각 | Worker CPU | Worker RSS |
|---|---:|---:|
| 16:45:40 | 1.4% | 528,796 KiB |
| 16:45:45 | 1.3% | 16,844 KiB |
| 16:45:50 | 1.3% | 68,036 KiB |
| 16:45:55 | 1.2% | 93,652 KiB |
| 16:46:00 | 1.2% | 144,856 KiB |
| 16:46:05 | 1.2% | 192,272 KiB |
| 16:46:10 | 1.2% | 218,272 KiB |

Before와 달리 CPU 사용이 관측되었으며, 메모리 할당 및 정리에 따른 RSS 변화가 확인되었다.

또한 애플리케이션 로그에서 Memory Cache Cleanup과 CPU Cooldown이 반복적으로 작동하는 것을 확인하였다.

### 4.6. Before & After 비교

| 비교 항목 | Before | After |
|---|---|---|
| MEMORY_LIMIT | 512MB | 512MB |
| CPU_MAX_OCCUPY | 10% | 10% |
| MULTI_THREAD_ENABLE | true | false |
| 초기 THREAD 상태 | WARNING | OK |
| Deadlock | 발생 | 미발생 |
| 순환 대기 | 발생 | 미관측 |
| BLOCKED 로그 | 발생 | 미발생 |
| 작업 스레드 WCHAN | futex_wait | 주로 do_select |
| 전체 관측 스레드 수 | 4개 | 4개 |
| Worker 평균 CPU 사용률 | 0.0% | 1.2~1.4% |
| Worker RSS | 측정 구간 내 정체 | 증가 및 감소 반복 |
| 작업 완료 | 미확인 | 완료 |
| 정상 작업 진행 관측 시간 | 약 9초 후 교착 | 최소 265.3초 |
| 종료 코드 | 120 | 120 |

After 실험에서 목표 관측 시간인 240초 이상 정상적인 작업 진행을 확인하였으며, 관측 기간 동안 교착상태가 재발하지 않았다.

### 4.7. 근본적인 개선 방향

- 모든 작업 스레드의 Lock 획득 순서를 동일하게 유지
- 기존 자원을 보유한 상태에서 추가 자원을 기다리는 방식 최소화
- Lock 획득 시 Timeout 적용 및 실패 시 기존 자원 해제
- 임계구역(Critical Section)의 범위 최소화
- 교착상태 감지 및 복구 정책 도입

예를 들어 모든 작업 스레드가 Shared_Memory_A를 먼저 획득한 후 Socket_Pool_B를 획득하도록 자원 획득 순서를 통일하면 순환 대기 조건을 제거할 수 있다.

### 4.8. 실험의 한계

- 바이너리 내부 소스 코드를 분석하지 않았으므로 구체적인 Lock 구현 및 코드 수준의 결함을 확정하지 않았다.
- 애플리케이션 로그의 작업 스레드 이름과 실제 OS TID의 정확한 대응 관계는 확인하지 못하였다.
- futex_wait는 일반적인 동기화 대기에서도 나타날 수 있으므로 해당 상태만으로 Deadlock을 판단하지 않았다.
- Before와 After의 30초 정체 확인 구간은 프로세스 실행 후 서로 다른 시점에 측정하였다.
- MULTI_THREAD_ENABLE 변경은 근본적인 코드 수정이 아닌 우회 해결 방법이다.
- After 실험은 제한된 관측 시간 동안의 안정성을 검증한 것으로 모든 상황에서의 교착상태 미발생을 보장하지 않는다.
- 종료 코드 120의 구체적인 발생 원인은 확인하지 못하였다.

### 4.9. 증거자료

- [After 환경 설정](../evidence/deadlock/after/config.txt)
- [After 애플리케이션 로그](../evidence/deadlock/after/app.log)
- [After 관제 로그](../evidence/deadlock/after/monitor.log)
- [After 프로세스 상태](../evidence/deadlock/after/process-status.txt)
- [After 스레드 상태](../evidence/deadlock/after/thread-status.txt)
- [After top 스레드 관제](../evidence/deadlock/after/top-thread.log)
- [After 상태 변화 측정](../evidence/deadlock/after/stall-check.log)
- [After 종료 코드](../evidence/deadlock/after/exit-code.txt)

## 5. Conclusion

MULTI_THREAD_ENABLE=true 환경에서 두 작업 스레드가 서로 다른 순서로 자원을 획득하고 상대방의 자원을 기다리면서 교착상태가 발생하였다.

교착상태 발생 이후에도 프로세스는 살아 있었으나 작업 진행이 중단되었으며, 스레드의 동기화 대기 및 CPU 사용량 정체 현상을 확인하였다.

MULTI_THREAD_ENABLE을 false로 변경한 결과 Scheduler의 모든 작업이 정상적으로 완료되었으며, 최소 265.3초 동안 정상적인 작업 진행이 관측되었다.

이를 통해 환경변수 변경을 통한 교착상태 우회 해결 방법의 효과를 검증하였다.