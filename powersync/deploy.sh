#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
powersync deploy sync-config
