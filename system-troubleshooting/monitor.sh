
#!/bin/bash

# System Troubleshooting Monitor

LOG_FILE="${1:-/workspace/monitor.log}"
INTERVAL=1
PROCESS_NAME="agent-leak-app"
MODE="${2:-process}"
SEEN=0

mkdir -p "$(dirname "$LOG_FILE")"

if [[ "$MODE" != "process" && "$MODE" != "thread" ]]; then
    echo "Usage: $0 [log_file] [process|thread]"
    exit 1
fi

trap 'echo "Monitoring stopped."; exit 0' INT TERM

echo "Monitoring started: $(date)" | tee -a "$LOG_FILE"
echo "Mode: $MODE" | tee -a "$LOG_FILE"

while true; do

    # PID 탐색 및 실행 여부 기록
    PIDS=$(pgrep -x "$PROCESS_NAME")

    if [[ -n "$PIDS" ]]; then
        SEEN=1
    fi

    {
        echo "========================================"
        date '+%Y-%m-%d %H:%M:%S'

        if [[ -z "$PIDS" ]]; then
            if [[ "$SEEN" -eq 1 ]]; then
                echo "[INFO] Target processes exited"
            else
                echo "[INFO] Waiting for target process..."
            fi
        else
            PID_LIST=$(echo "$PIDS" | paste -sd, -)

            echo "=== Process Status ==="

            ps -p "$PID_LIST" \
                -o pid,ppid,pcpu,pmem,rss,stat,etime,comm

            echo "=== Interval CPU Usage ==="

            top -b -d "$INTERVAL" -n 2 -p "$PID_LIST" |
                awk '
                    /^ *PID / {
                        count++
                    }
                    count == 2 {
                        print
                    }
                '

            if [[ "$MODE" == "thread" ]]; then
                echo "=== Thread Status ==="

                ps -L -p "$PID_LIST" \
                    -o pid,tid,stat,pcpu,wchan:32,comm
            fi
        fi

        echo
    } | tee -a "$LOG_FILE"

    # 프로세스 종료 시 관제 종료
    if [[ "$SEEN" -eq 1 && -z "$PIDS" ]]; then
        break
    fi

    sleep "$INTERVAL"
done
