#!/usr/bin/env bash
set -uo pipefail

# Runs mypy and checks the error count against an optional
# budget (INPUT_MYPY_MAX_ERRORS).  Without a budget, any
# mypy error fails the step.  With a budget, the step fails
# only when the count goes above it, so a repo can turn
# mypy on before it has fixed every error and lower the
# budget as it fixes them.

MAX_ERRORS="${INPUT_MYPY_MAX_ERRORS:-}"
if [ -n "$MAX_ERRORS" ] && ! [[ "$MAX_ERRORS" =~ ^[0-9]+$ ]]; then
  echo "::error::mypy-max-errors must be a whole number," \
    "not '${MAX_ERRORS}'."
  exit 1
fi

OUTPUT_FILE=$(mktemp)
if [ -n "$INPUT_MYPY_CMD" ]; then
  echo "Running custom mypy command: ${INPUT_MYPY_CMD}"
  bash -c "$INPUT_MYPY_CMD" 2>&1 | tee "$OUTPUT_FILE"
else
  echo "Running mypy on: ${INPUT_SOURCES}"
  # Skip the build-common checkout path when callers pass
  # sources like ".".  CLI --exclude replaces the config
  # exclude, so repos with their own excludes need
  # mypy-command instead.
  # Word splitting is intentional: INPUT_SOURCES is space-separated
  # shellcheck disable=SC2086
  mypy --exclude '(^|/)\.build-common/' $INPUT_SOURCES 2>&1 \
    | tee "$OUTPUT_FILE"
fi
status=${PIPESTATUS[0]}

# Count only "file:line: error:" lines, so a fatal
# "mypy: error: ..." message is not taken as a code error.
error_count=$(grep -cE '^[^:]+:[0-9]+(:[0-9]+)*: error:' "$OUTPUT_FILE")
rm -f "$OUTPUT_FILE"

if [ -z "$MAX_ERRORS" ]; then
  echo "mypy: ${error_count} errors" >> "${GITHUB_STEP_SUMMARY:-/dev/null}"
  exit "$status"
fi

echo "mypy: ${error_count} errors (budget ${MAX_ERRORS})" \
  >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

# mypy exits with 2 when a blocking error (for example a
# syntax error) stops it before it checks every file, so
# the count is not complete.  A non-zero exit with no
# counted errors means mypy itself failed (bad config,
# crash), not that the code has errors.
if [ "$status" -gt 1 ] \
    || { [ "$status" -ne 0 ] && [ "$error_count" -eq 0 ]; }; then
  echo "::error::mypy exited with status ${status}, so it" \
    "did not check every file."
  exit "$status"
fi

if [ "$error_count" -gt "$MAX_ERRORS" ]; then
  echo "::error::mypy found ${error_count} errors, more than" \
    "the budget of ${MAX_ERRORS}.  Fix the new errors."
  exit 1
fi

if [ "$error_count" -lt "$MAX_ERRORS" ]; then
  echo "::notice::mypy found ${error_count} errors, fewer than" \
    "the budget of ${MAX_ERRORS}.  Lower mypy-max-errors" \
    "to ${error_count}."
fi
echo "mypy: ${error_count} errors, within the budget of ${MAX_ERRORS}."
