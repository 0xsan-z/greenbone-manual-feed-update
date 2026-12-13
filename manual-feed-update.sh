#!/usr/bin/env bash
#
# Greenbone Community Edition
# Production Manual Feed Update and Validation
#
# Performs:
#   1. Pre-flight checks and concurrency protection
#   2. Pull all seven Greenbone feed images
#   3. Restart feed containers to populate persistent volumes
#   4. Wait for feed containers to become healthy
#   5. Verify PostgreSQL, GVMD and OpenVAS scanner
#   6. Rebuild GVMD data objects
#   7. Validate CERT database records
#   8. Validate SCAP and CERT feed timestamps
#   9. Verify report formats through GMP
#  10. Review GVMD and scanner logs
#  11. Print final operational summary
#
# Installation:
#   /opt/greenbone/manual-feed-update.sh
#
# ============================================================

set -Eeuo pipefail

# ============================================================
# CONFIGURATION
# ============================================================

GREENBONE_DIR="/opt/greenbone"
COMPOSE_FILE="${GREENBONE_DIR}/compose.yaml"
PROJECT="greenbone-community-edition"

LOG_FILE="/var/log/greenbone-manual-feed-update.log"
LOCK_FILE="/var/lock/greenbone-feed-update.lock"

WAIT_TIMEOUT=3600
POLL_INTERVAL=15

FEED_SERVICES=(
    notus-data
    vulnerability-tests
    scap-data
    dfn-cert-data
    cert-bund-data
    report-formats
    data-objects
)

# RFC3339 UTC timestamp required by Docker Compose --since.
START_TIME="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"
START_EPOCH="$(date +%s)"

GMP_OUTPUT=""

# ============================================================
# LOGGING AND ERROR HANDLING
# ============================================================

mkdir -p "$(dirname "$LOG_FILE")"

exec > >(tee -a "$LOG_FILE") 2>&1

log() {
    echo "[$(date -u '+%Y-%m-%d %H:%M:%S UTC')] $*"
}

section() {
    echo
    echo "============================================================"
    echo "$*"
    echo "============================================================"
}

die() {
    log "❌ FAILED: $*"
    exit 1
}

cleanup() {
    if [[ -n "${GMP_OUTPUT:-}" ]]; then
        rm -f -- "$GMP_OUTPUT"
        GMP_OUTPUT=""
    fi
}

on_error() {
    local rc=$?
    log "❌ ERROR at line ${BASH_LINENO[0]}: exit code ${rc}"
    exit "$rc"
}

trap cleanup EXIT
trap on_error ERR

# ============================================================
# DOCKER COMPOSE
# ============================================================

dc() {
    docker compose \
        -p "$PROJECT" \
        -f "$COMPOSE_FILE" \
        "$@"
}

# ============================================================
# CONTAINER HEALTH CHECK
# ============================================================

wait_healthy() {

    local service="$1"
    local elapsed=0
    local container_id
    local health

    log "⏳ Waiting for ${service}..."

    while (( elapsed < WAIT_TIMEOUT )); do

        container_id="$(dc ps -q "$service")"

        if [[ -n "$container_id" ]]; then

            health="$(docker inspect \
                --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' \
                "$container_id")"

            case "$health" in
                healthy)
                    log "✅ ${service}: HEALTHY"
                    return 0
                    ;;
                unhealthy)
                    log "❌ ${service}: UNHEALTHY"
                    dc logs --tail=50 "$service"
                    return 1
                    ;;
            esac
        fi

        sleep "$POLL_INTERVAL"
        elapsed=$((elapsed + POLL_INTERVAL))

    done

    log "❌ Timeout waiting for ${service}"
    dc ps -a "$service"
    return 1
}

# ============================================================
# START
# ============================================================

section "🟢 GREENBONE MANUAL FEED UPDATE"

log "Project: ${PROJECT}"
log "Compose: ${COMPOSE_FILE}"
log "Started: ${START_TIME}"
log "Log: ${LOG_FILE}"

if [[ "$EUID" -ne 0 ]]; then
    die "Run using sudo."
fi

for command in docker flock awk grep; do
    command -v "$command" >/dev/null ||
        die "Required command missing: ${command}"
done

[[ -f "$COMPOSE_FILE" ]] ||
    die "Compose file not found."

# ============================================================
# STEP 1 - LOCK AND PRE-FLIGHT
# ============================================================

section "🔍 STEP 1 - PRE-FLIGHT CHECKS"

exec 9>"$LOCK_FILE"

flock -n 9 ||
    die "Another feed update is already running."

docker info >/dev/null ||
    die "Docker daemon unavailable."

dc config -q ||
    die "Docker Compose configuration invalid."

log "✅ Docker daemon available."
log "✅ Compose configuration valid."
log "✅ Update lock acquired."

dc ps

# ============================================================
# STEP 2 - PULL FEED IMAGES
# ============================================================

section "📥 STEP 2 - DOWNLOAD LATEST FEED IMAGES"

dc pull "${FEED_SERVICES[@]}" ||
    die "Feed image download failed."

log "✅ All seven feed images downloaded."

# ============================================================
# STEP 3 - START FEED CONTAINERS
# ============================================================

section "🚀 STEP 3 - START FEED CONTAINERS"

dc up -d "${FEED_SERVICES[@]}" ||
    die "Unable to start feed containers."

log "✅ Feed containers started."

# ============================================================
# STEP 4 - WAIT FOR FEED CONTAINERS
# ============================================================

section "⏳ STEP 4 - WAIT FOR FEED CONTAINER HEALTH"

for service in "${FEED_SERVICES[@]}"; do

    wait_healthy "$service" ||
        die "${service} failed health validation."

done

log "✅ All seven feed containers are healthy."

# ============================================================
# STEP 5 - CORE SERVICE HEALTH
# ============================================================

section "🏥 STEP 5 - CORE SERVICE HEALTH"

wait_healthy pg-gvm ||
    die "PostgreSQL unhealthy."

wait_healthy gvmd ||
    die "GVMD unhealthy."

for service in ospd-openvas; do

    container_id="$(dc ps -q "$service")"

    [[ -n "$container_id" ]] ||
        die "${service} container missing."

    running="$(docker inspect \
        --format '{{.State.Running}}' "$container_id")"

    [[ "$running" == "true" ]] ||
        die "${service} not running."

    log "✅ ${service}: RUNNING"

done

# ============================================================
# STEP 6 - REBUILD GVMD DATA OBJECTS
# ============================================================

section "🔄 STEP 6 - REBUILD GVMD DATA OBJECTS"

REBUILD_OUTPUT="$(
    dc exec -T -u gvmd gvmd gvmd --rebuild-gvmd-data=all 2>&1
)" || {
    echo "$REBUILD_OUTPUT"
    die "GVMD data rebuild failed."
}

echo "$REBUILD_OUTPUT"

for expected in \
    "Rebuilt configs from feed." \
    "Rebuilt port lists from feed." \
    "Rebuilt report formats from feed."; do

    grep -Fq "$expected" <<< "$REBUILD_OUTPUT" ||
        die "Missing GVMD rebuild confirmation: ${expected}"

    log "✅ ${expected}"

done

# ============================================================
# STEP 7 - CERT DATABASE VALIDATION
# ============================================================

section "🗄️ STEP 7 - CERT DATABASE VALIDATION"

CERT_COUNTS="$(
    dc exec -T pg-gvm psql -U gvmd -d gvmd -At -F '|' -c "
        SELECT 'CERT-Bund advisories', COUNT(*)
        FROM cert.cert_bund_advs
        UNION ALL
        SELECT 'CERT-Bund CVEs', COUNT(*)
        FROM cert.cert_bund_cves
        UNION ALL
        SELECT 'DFN-CERT advisories', COUNT(*)
        FROM cert.dfn_cert_advs
        UNION ALL
        SELECT 'DFN-CERT CVEs', COUNT(*)
        FROM cert.dfn_cert_cves;
    "
)" || die "CERT database query failed."

echo "$CERT_COUNTS"

CERT_RECORDS="$(
    awk -F'|' '
        NF != 2 || $2 !~ /^[0-9]+$/ || $2 == 0 {
            failed=1
        }
        {
            total += $2
            count++
        }
        END {
            if (failed || count != 4) exit 1
            print total
        }
    ' <<< "$CERT_COUNTS"
)" || die "CERT database validation failed."

log "✅ All four CERT tables populated."
log "Total CERT records: ${CERT_RECORDS}"

# ============================================================
# STEP 8 - SCAP / CERT FEED TIMESTAMPS
# ============================================================

section "🕒 STEP 8 - SCAP / CERT TIMESTAMPS"

TIMESTAMPS="$(
    dc exec -T gvmd sh -c '
        set -eu

        for feed in scap-data cert-data; do

            case "$feed" in
                scap-data)
                    path="/var/lib/gvm/scap-data/timestamp"
                    ;;
                cert-data)
                    path="/var/lib/gvm/cert-data/timestamp"
                    ;;
            esac

            [ -s "$path" ] || {
                echo "ERROR: Missing $path"
                exit 1
            }

            value="$(cat "$path")"

            echo "$value" | grep -Eq "^[0-9]{12}$" || {
                echo "ERROR: Invalid timestamp $value"
                exit 1
            }

            echo "$feed: $value"

        done
    '
)" || die "SCAP/CERT timestamp validation failed."

echo "$TIMESTAMPS"

log "✅ SCAP timestamp valid."
log "✅ CERT timestamp valid."

# ============================================================
# STEP 9 - GMP REPORT FORMAT VALIDATION
# ============================================================

section "📋 STEP 9 - GMP REPORT FORMAT VALIDATION"

GMP_OUTPUT="$(mktemp)"

log "Querying GVMD using GMP."

if ! dc run --rm -T gvm-tools \
    gvm-cli --gmp-username admin \
    socket --socketpath /run/gvmd/gvmd.sock \
    --pretty --xml "<get_report_formats/>" > "$GMP_OUTPUT"; then

    die "GMP query failed. Check admin authentication."

fi

grep -q 'status="200"' "$GMP_OUTPUT" ||
    die "GMP returned an unsuccessful response."

FORMAT_COUNT="$(
    grep -cF '<report_format id=' "$GMP_OUTPUT" || true
)"

echo "Available report formats: ${FORMAT_COUNT}"

[[ "$FORMAT_COUNT" -ge 5 ]] ||
    die "Expected at least five report formats."

for format in \
    "Anonymous XML" \
    "CSV Results" \
    "PDF" \
    "TXT" \
    "XML"; do

    grep -Fq "<name>${format}</name>" "$GMP_OUTPUT" ||
        die "Missing report format: ${format}"

    log "✅ Report format available: ${format}"

done

rm -f "$GMP_OUTPUT"
GMP_OUTPUT=""

# ============================================================
# STEP 10 - FEED LOADING LOG REVIEW
# ============================================================

section "📖 STEP 10 - FEED LOADING LOG REVIEW"

log "Reviewing GVMD and OSPD Docker logs."
log "Log collection started at: ${START_TIME}"

GVMD_LOGS="$(mktemp)"
OSPD_LOGS="$(mktemp)"

if ! dc logs --no-color --since 24h gvmd > "$GVMD_LOGS" 2>&1; then
    rm -f "$GVMD_LOGS" "$OSPD_LOGS"
    die "Unable to retrieve GVMD logs."
fi

if ! dc logs --no-color --since 24h ospd-openvas > "$OSPD_LOGS" 2>&1; then
    rm -f "$GVMD_LOGS" "$OSPD_LOGS"
    die "Unable to retrieve OSPD logs."
fi

echo
echo "========== GVMD FEED LOADING MESSAGES =========="

if ! grep -Ei \
    'Updating SCAP info succeeded|Updating CERT info succeeded|update.*SCAP|update.*CERT|feed|error|failed|warning' \
    "$GVMD_LOGS" | tail -40; then
    log "No matching GVMD messages found."
fi

echo
echo "========== OSPD VT LOADING MESSAGES =========="

if ! grep -Ei \
    'Loading VTs|Finished loading VTs|VTs were up to date|ERROR|WARNING' \
    "$OSPD_LOGS" | tail -40; then
    log "No matching OSPD messages found."
fi

echo
echo "========== FEED LOADING COMPLETION MESSAGES =========="

if grep -Eqi \
    'Updating SCAP info succeeded|Updating CERT info succeeded' \
    "$GVMD_LOGS"; then
    log "GVMD SCAP/CERT completion messages found."
else
    log "No SCAP/CERT completion messages found in the last 24 hours."
fi

if grep -Eqi \
    'Finished loading VTs|VTs were up to date' \
    "$OSPD_LOGS"; then
    log "OSPD VT loading completion message found."
else
    log "No VT loading completion message found in the last 24 hours."
fi

echo
echo "========== RELEVANT WARNINGS / ERRORS =========="

grep -Ei 'warning|error|failed|fatal' "$GVMD_LOGS" "$OSPD_LOGS" |
    grep -Eiv \
    'Failed to create user: Invalid characters in user name|Broken pipe' |
    tail -30 || log "No matching warnings or errors found."

rm -f "$GVMD_LOGS" "$OSPD_LOGS"

log "Step 10 log review completed."

# ============================================================
# STEP 11 - FINAL SERVICE STATUS
# ============================================================

section "📊 STEP 11 - FINAL SERVICE STATUS"

dc ps

# ============================================================
# FINAL SUMMARY
# ============================================================

END_TIME="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
DURATION=$(( $(date +%s) - START_EPOCH ))

section "🏁 GREENBONE MANUAL FEED UPDATE COMPLETED"

log "Started: ${START_TIME}"
log "Finished: ${END_TIME}"
log "Duration: ${DURATION} seconds"

echo
echo "============================================================"
echo "                 VALIDATION SUMMARY"
echo "============================================================"
echo
echo "  [PASS] Feed image downloads"
echo "  [PASS] Seven feed containers healthy"
echo "  [PASS] PostgreSQL healthy"
echo "  [PASS] GVMD healthy"
echo "  [PASS] OpenVAS scanner running"
echo "  [PASS] GVMD configurations rebuilt"
echo "  [PASS] GVMD port lists rebuilt"
echo "  [PASS] GVMD report formats rebuilt"
echo "  [PASS] CERT database populated"
echo "  [PASS] SCAP timestamp valid"
echo "  [PASS] CERT timestamp valid"
echo "  [PASS] GMP report format verification"
echo "  [PASS] GVMD and OSPD log retrieval"
echo
echo "  CERT database records: ${CERT_RECORDS}"
echo
echo "============================================================"
echo "             FINAL OPERATOR VERIFICATION"
echo "============================================================"
echo
echo "Open Greenbone Security Assistant:"
echo
echo "Administration -> Feed Status"
echo
echo "Verify:"
echo "  NVT       : Current"
echo "  SCAP      : Current"
echo "  CERT      : Current"
echo "  GVMD_DATA : Current"
echo
echo "Confirm scanner has finished loading VTs."
echo "Confirm GVMD NVT database feed version matches scanner."
echo
echo "Full log:"
echo "${LOG_FILE}"
echo
echo "============================================================"

log "✅ Manual feed update and automated checks completed."

exit 0
