#!/bin/bash

set -eo pipefail

TEST_COMMAND=""
CLAIM_COMPLIANCE_CHECK_RATIO=""
SPEC_FILE=""

# Parse arguments
while [[ $# -gt 0 ]]; do
  case $1 in
    --spec)
      SPEC_FILE="$2"
      shift 2
      ;;
    mainSuite|comp|compFA|accessibility|compatibility)
      TEST_COMMAND="$1"
      shift
      ;;
    [0-9]*)
      CLAIM_COMPLIANCE_CHECK_RATIO="$1"
      shift
      ;;
    *)
      echo "❌ Unknown argument: $1"
      exit 1
      ;;
  esac
done

if [ -z "$TEST_COMMAND" ]; then
  echo "❌ Error: No test command provided."
  echo "Usage: ./run_tests.sh <mainSuite|comp|compFA|accessibility|compatibility> [--spec <spec_file>]"
  echo "Examples:"
  echo "  ./run_tests.sh mainSuite"
  echo "  ./run_tests.sh mainSuite --spec test/specs/mainSuite/test.beef.journeys.js"
  echo "  ./run_tests.sh comp 5"
  exit 1
fi

case "$TEST_COMMAND" in
  mainSuite|accessibility|compatibility|comp)
    echo "No environment overrides required for test command: $TEST_COMMAND"
    ;;
  compFA)
    FEATURE_ASSURANCE_ENABLED=true
    ;;
  *)
    echo "❌ Invalid TEST_COMMAND: $TEST_COMMAND"
    echo "Expected one of: mainSuite, comp, compFA, accessibility, compatibility"
    exit 1
    ;;
esac

ENV_FILE=".env"

# Resolve Docker host IP (only needed for Linux/Jenkins)
if [[ "$OSTYPE" == "linux-gnu"* ]]; then
  HOST_INTERNAL_IP=$(ip -4 addr show docker0 | awk '/inet / {print $2}' | cut -d/ -f1)
  if [ -z "$HOST_INTERNAL_IP" ]; then
    echo "❌ Could not resolve Docker bridge IP. Are you running inside Jenkins/Docker?"
    exit 1
  fi
  echo "🔌 Using host IP for host.docker.internal: $HOST_INTERNAL_IP"
else
  echo "🖥️  Detected non-Linux OS ($OSTYPE) — skipping IP mapping, Docker handles host.docker.internal on Mac/Windows"
  HOST_INTERNAL_IP="host-gateway"
fi


if [ ! -f "$ENV_FILE" ]; then
  echo "No .env file found... assuming this is running on pipeline and required values are injected"
else
  MESSAGE_QUEUE_HOST=$(grep -E '^MESSAGE_QUEUE_HOST=' "$ENV_FILE" | cut -d '=' -f2-)
  EVENT_QUEUE_ADDRESS=$(grep -E '^EVENT_QUEUE_ADDRESS=' "$ENV_FILE" | cut -d '=' -f2-)
  MESSAGE_QUEUE_USER=$(grep -E '^MESSAGE_QUEUE_USER=' "$ENV_FILE" | cut -d '=' -f2-)
  FCP_AHWR_EVENT_QUEUE_SA_KEY=$(grep -E '^FCP_AHWR_EVENT_QUEUE_SA_KEY=' "$ENV_FILE" | cut -d '=' -f2-)
  USE_INSTANCES=$(grep -E '^USE_INSTANCES=' "$ENV_FILE" | cut -d '=' -f2-)
  AADAR_AUTHORITY_URL=$(grep -E '^AADAR_AUTHORITY_URL=' "$ENV_FILE" | cut -d '=' -f2-)
  AADAR_CLIENT_SECRET=$(grep -E '^AADAR_CLIENT_SECRET=' "$ENV_FILE" | cut -d '=' -f2-)
  AADAR_CLIENT_ID=$(grep -E '^AADAR_CLIENT_ID=' "$ENV_FILE" | cut -d '=' -f2-)
  CLEANUP_FIRST=$(grep -E '^CLEANUP_FIRST=' "$ENV_FILE" | cut -d '=' -f2-)
  if [[ "$TEST_COMMAND" == "compatibility" ]]; then
    BROWSERSTACK_USERNAME=$(grep -E '^BROWSERSTACK_USERNAME=' "$ENV_FILE" | cut -d '=' -f2-)
    BROWSERSTACK_ACCESS_KEY=$(grep -E '^BROWSERSTACK_ACCESS_KEY=' "$ENV_FILE" | cut -d '=' -f2-)
  fi
fi

REQUIRED_VARS=(
  MESSAGE_QUEUE_HOST
  EVENT_QUEUE_ADDRESS
  MESSAGE_QUEUE_USER
  FCP_AHWR_EVENT_QUEUE_SA_KEY
  AADAR_AUTHORITY_URL
  AADAR_CLIENT_SECRET
  AADAR_CLIENT_ID
)

if [[ "$TEST_COMMAND" == "compatibility" ]]; then
    REQUIRED_VARS+=(BROWSERSTACK_USERNAME BROWSERSTACK_ACCESS_KEY)
fi

for VAR in "${REQUIRED_VARS[@]}"; do
  if [ -z "${!VAR}" ]; then
    echo "❌ Error: Required env var '$VAR' is missing"
    exit 1
  fi
  if [[ "${!VAR}" == *"<"* ]]; then
    echo "❌ Error: Env var '$VAR' still has a <placeholder> value. Replace it with the real value in .env"
    exit 1
  fi
done

if [[ "$CLEANUP_FIRST" == "true" ]]; then
  echo "🧹 Cleaning up previous outputs..."
  ./scripts/cleanup_outputs.sh
fi

if [[ -n "${USE_INSTANCES:-}" ]]; then
  echo "Using multiple instances ($USE_INSTANCES) for pure speed 🔥"
fi

# The journeys create herds and claims for fixed businesses, so a stack left over from an earlier run
# makes the next run fail (e.g. the herd page shows "select herd" instead of "herd name"). Start clean.
echo "🧹 Removing any services left over from a previous run..."
docker compose down > /dev/null 2>&1 || true

echo "🚀 Starting services..."

# Run docker compose after injecting secrets and replacing host IP placeholder
SED_ARGS=(
  -e "s|(MESSAGE_QUEUE_HOST:).*|\1 ${MESSAGE_QUEUE_HOST}|g"
  -e "s|(EVENT_QUEUE_ADDRESS:).*|\1 ${EVENT_QUEUE_ADDRESS}|g"
  -e "s|(MESSAGE_QUEUE_USER:).*|\1 ${MESSAGE_QUEUE_USER}|g"
  -e "s|(FCP_AHWR_EVENT_QUEUE_SA_KEY:).*|\1 ${FCP_AHWR_EVENT_QUEUE_SA_KEY}|g"
  -e "s|(AADAR_AUTHORITY_URL:).*|\1 ${AADAR_AUTHORITY_URL}|g"
  -e "s|(AADAR_CLIENT_SECRET:).*|\1 ${AADAR_CLIENT_SECRET}|g"
  -e "s|(AADAR_CLIENT_ID:).*|\1 ${AADAR_CLIENT_ID}|g"
)

if [[ "$TEST_COMMAND" == "compatibility" ]]; then
  SED_ARGS+=(
    -e "s|(BROWSERSTACK_USERNAME:).*|\1 ${BROWSERSTACK_USERNAME}|g"
    -e "s|(BROWSERSTACK_ACCESS_KEY:).*|\1 ${BROWSERSTACK_ACCESS_KEY}|g"
  )
fi

if [[ -n "${USE_INSTANCES:-}" ]]; then
  SED_ARGS+=(-e "s|(USE_INSTANCES:).*|\1 ${USE_INSTANCES}|g")
fi
if [[ -n "${CLAIM_COMPLIANCE_CHECK_RATIO:-}" ]]; then
  SED_ARGS+=(-e "s|(CLAIM_COMPLIANCE_CHECK_RATIO:).*|\1 ${CLAIM_COMPLIANCE_CHECK_RATIO}|g")
fi
if [[ -n "${FEATURE_ASSURANCE_ENABLED:-}" ]]; then
  SED_ARGS+=(-e "s|(FEATURE_ASSURANCE_ENABLED:).*|\1 ${FEATURE_ASSURANCE_ENABLED}|g")
fi

LOG_DIR="logs"
if [[ "$TEST_COMMAND" == "comp" ]]; then
  LOG_DIR="logsComp"
elif [[ "$TEST_COMMAND" == "compFA" ]]; then
  LOG_DIR="logsCompFA"
fi

mkdir -p "$LOG_DIR"
export LOG_DIR

UP_STATUS=0
sed -E "${SED_ARGS[@]}" docker-compose.yml | docker compose -f - up -d || UP_STATUS=$?

if [ "$UP_STATUS" -ne 0 ]; then
  echo "❌ 'docker compose up' failed (exit $UP_STATUS). Saving container logs to $LOG_DIR/ before exiting..."
  for c in $(docker ps -a --format '{{.Names}}' | grep -- '-journey-tests'); do
    echo "  → $LOG_DIR/$c.log"
    docker logs "$c" > "$LOG_DIR/$c.log" 2>&1 || true
  done
  exit "$UP_STATUS"
fi

WDIO_CONTAINER=$(docker ps -qf "name=wdio-tests")

if [ -z "$WDIO_CONTAINER" ]; then
  echo "❌ Error: WDIO container not found!"
  exit 1
fi

echo "🧪 Running WDIO tests: $TEST_COMMAND"

docker image ls --format "{{.Repository}}" \
  | grep '^ahwr-' \
  | xargs -I {} sh -c '
      docker compose logs -f "$1" > "$LOG_DIR/$1.log" 2>&1 &
    ' sh {}

if [ -n "$SPEC_FILE" ]; then
  echo "📄 Running specific spec file: $SPEC_FILE"
  # When --suite is passed together with --spec, wdio runs every spec in the suite and ignores --spec,
  # so only pass --spec to run the single file. Accessibility keeps the suite flag.
  if [[ "$TEST_COMMAND" == "accessibility" ]]; then
    docker exec -i --user root "$WDIO_CONTAINER" npx wdio run wdio.conf.js --suite "$TEST_COMMAND" --spec "$SPEC_FILE" | tee "$LOG_DIR/wdio_test_output.log"
  else
    docker exec -i --user root "$WDIO_CONTAINER" npx wdio run wdio.conf.js --spec "$SPEC_FILE" | tee "$LOG_DIR/wdio_test_output.log"
  fi
else
  docker exec -i --user root "$WDIO_CONTAINER" npm run test:"$TEST_COMMAND" | tee "$LOG_DIR/wdio_test_output.log"
fi
EXIT_CODE=${PIPESTATUS[0]}

exit $EXIT_CODE
