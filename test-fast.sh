#!/usr/bin/env bash
# Fast local entry point: the whole suite runs offline, in a few seconds.
exec bash "$(dirname "$0")/test/run.sh"
