#!/usr/bin/env bash
# =============================================================================
# Run the full warehouse load: start the database, run the pipeline,
# run the automated checks. Works by hand and from cron.
#
# Usage:   scripts/run.sh
# Logs:    logs/pipeline_<date>_<time>.log  (older than KEEP_DAYS are deleted)
# Exit:    0 = success, anything else = the exit code of the failed step
# =============================================================================
set -euo pipefail                      # stop on errors, unset variables and failed pipes

# cron starts with a minimal PATH: add the usual places so docker is found
export PATH="$PATH:/usr/local/bin:/usr/bin:/bin"

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # repo root, wherever we are called from
LOG_DIR="$PROJECT_DIR/logs"
KEEP_DAYS=14
LOG_FILE="$LOG_DIR/pipeline_$(date +%Y-%m-%d_%H-%M-%S).log"

log() {                                # log "message" -> "2026-12-21 06:30:00 | message"
    echo "$(date '+%Y-%m-%d %H:%M:%S') | $*"
}

step() {                               # step "name" command... -> run it, log OK/FAILED and the duration
    local name="$1"; shift
    local started=$SECONDS
    log "START  $name"
    if "$@"; then
        log "OK     $name ($((SECONDS - started)) s)"
    else
        local code=$?
        log "FAILED $name (exit code $code)"
        exit "$code"
    fi
}

main() {
    # Only one run at a time: if the previous run is still busy, skip this one
    exec 9>"$LOG_DIR/.run.lock"
    if ! flock -n 9; then
        log "SKIPPED: another run is still in progress"
        exit 0
    fi

    local started=$SECONDS
    log "=========== Run started ($PROJECT_DIR) ==========="

    step "start database"   docker compose up -d --wait
    step "build image"      docker compose build pipeline
    step "pipeline"         docker compose run --rm -T pipeline
    step "automated checks" docker exec -i dwh-postgres \
                                psql -U dwh -d datawarehouse -v ON_ERROR_STOP=1 < tests/ci_checks.sql

    # Housekeeping: delete old logs
    find "$LOG_DIR" -name 'pipeline_*.log' -mtime +"$KEEP_DAYS" -delete

    log "=========== SUCCESS in $((SECONDS - started)) s ==========="
}

cd "$PROJECT_DIR"
mkdir -p "$LOG_DIR"
main 2>&1 | tee -a "$LOG_FILE"         # everything goes to the screen AND the log file
