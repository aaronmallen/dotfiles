#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=bootstrap
source "$(dirname "${BASH_SOURCE[0]}")/../bootstrap"
setup_fnox
