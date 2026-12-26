#!/bin/sh
# Xcode Cloud runs this after cloning. TestFlight builds get the film, TV and
# game search keys from the workflow's secret environment variables
# TMDB_READ_ACCESS_TOKEN and RAWG_API_KEY, written to the ignored
# Secrets.xcconfig.local that Config.xcconfig includes. A key that is unset
# stays empty, and testers can still enter one in Settings.
set -eu

secrets="$CI_PRIMARY_REPOSITORY_PATH/Configuration/Secrets.xcconfig.local"
{
  echo "TMDB_READ_ACCESS_TOKEN = ${TMDB_READ_ACCESS_TOKEN:-}"
  echo "RAWG_API_KEY = ${RAWG_API_KEY:-}"
} > "$secrets"

[ -n "${TMDB_READ_ACCESS_TOKEN:-}" ] && echo "TMDB key: set" || echo "TMDB key: missing"
[ -n "${RAWG_API_KEY:-}" ] && echo "RAWG key: set" || echo "RAWG key: missing"
