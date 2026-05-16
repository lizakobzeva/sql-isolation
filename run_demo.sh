#!/usr/bin/env bash
# Автоматический прогон демонстраций (параллельные сессии через фоновые mysql-клиенты)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="$ROOT/logs"
mkdir -p "$LOG_DIR"

MYSQL=(docker exec -i sql-isolation-mysql mysql -uroot -proot --default-character-set=utf8mb4 isolation_lab)

reset_db() {
  docker exec -i sql-isolation-mysql mysql -uroot -proot < "$ROOT/scripts/00_setup.sql" > /dev/null
}

mysql_batch() {
  local logfile="$1"
  shift
  echo ">>> $(date '+%H:%M:%S') $*" | tee -a "$logfile"
  printf '%s\n' "$@" | "${MYSQL[@]}" 2>&1 | tee -a "$logfile"
}

wait_for_log() {
  local file="$1" pattern="$2" timeout="${3:-30}"
  local i=0
  while ! grep -q "$pattern" "$file" 2>/dev/null; do
    sleep 0.2
    i=$((i + 1))
    if (( i * 200 > timeout * 1000 )); then
      echo "Timeout waiting for '$pattern' in $file" >&2
      return 1
    fi
  done
}

echo "=== Сброс БД ==="
reset_db

# --- 1. Dirty read ---
LOG="$LOG_DIR/01_dirty_read.log"
: > "$LOG"

(
  mysql_batch "$LOG" \
    "SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;" \
    "START TRANSACTION;" \
    "UPDATE accounts SET balance = 500.00 WHERE id = 1;" \
    "SELECT 'A: updated, not committed' AS step, balance FROM accounts WHERE id = 1;" \
    "SELECT SLEEP(5);" \
    "ROLLBACK;" \
    "SELECT 'A: after rollback' AS step, balance FROM accounts WHERE id = 1;"
) &
PID_A=$!

sleep 1
mysql_batch "$LOG" \
  "SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;" \
  "START TRANSACTION;" \
  "SELECT 'B: dirty read' AS step, balance FROM accounts WHERE id = 1;" \
  "COMMIT;"

wait "$PID_A"
echo "Dirty read log: $LOG"

# --- 2. Non-repeatable read ---
reset_db
LOG="$LOG_DIR/02_non_repeatable_read.log"
: > "$LOG"

(
  mysql_batch "$LOG" \
    "SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED;" \
    "START TRANSACTION;" \
    "SELECT 'A: first read' AS step, balance FROM accounts WHERE id = 1;" \
    "SELECT SLEEP(5);" \
    "SELECT 'A: second read' AS step, balance FROM accounts WHERE id = 1;" \
    "COMMIT;"
) &
PID_A=$!

sleep 1
mysql_batch "$LOG" \
  "START TRANSACTION;" \
  "UPDATE accounts SET balance = 750.00 WHERE id = 1;" \
  "COMMIT;" \
  "SELECT 'B: after commit' AS step, balance FROM accounts WHERE id = 1;"

wait "$PID_A"
echo "Non-repeatable read log: $LOG"

# --- 3. Phantom read ---
reset_db
LOG="$LOG_DIR/03_phantom_read.log"
: > "$LOG"

(
  mysql_batch "$LOG" \
    "SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED;" \
    "START TRANSACTION;" \
    "SELECT 'A: first count' AS step, COUNT(*) AS cnt FROM employees WHERE age > 25;" \
    "SELECT SLEEP(5);" \
    "SELECT 'A: second count' AS step, COUNT(*) AS cnt FROM employees WHERE age > 25;" \
    "COMMIT;"
) &
PID_A=$!

sleep 1
mysql_batch "$LOG" \
  "START TRANSACTION;" \
  "INSERT INTO employees (id, name, age) VALUES (4, 'Petr', 40);" \
  "COMMIT;" \
  "SELECT 'B: after insert' AS step, COUNT(*) AS cnt FROM employees WHERE age > 25;"

wait "$PID_A"
echo "Phantom read log: $LOG"

# --- 4. Lost update ---
reset_db
LOG="$LOG_DIR/04_lost_update.log"
: > "$LOG"

(
  mysql_batch "$LOG" \
    "START TRANSACTION;" \
    "SELECT @b := balance FROM accounts WHERE id = 1;" \
    "SELECT 'A: read' AS step, @b AS balance;" \
    "SELECT SLEEP(5);" \
    "UPDATE accounts SET balance = @b + 100 WHERE id = 1;" \
    "SELECT 'A: wrote +100' AS step, balance FROM accounts WHERE id = 1;" \
    "COMMIT;"
) &
PID_A=$!

sleep 1
mysql_batch "$LOG" \
  "START TRANSACTION;" \
  "SELECT @b := balance FROM accounts WHERE id = 1;" \
  "SELECT 'B: read' AS step, @b AS balance;" \
  "UPDATE accounts SET balance = @b + 200 WHERE id = 1;" \
  "COMMIT;" \
  "SELECT 'final' AS step, balance FROM accounts WHERE id = 1;"

wait "$PID_A"
echo "Lost update log: $LOG"

echo ""
echo "Все демонстрации завершены. Логи в: $LOG_DIR"
