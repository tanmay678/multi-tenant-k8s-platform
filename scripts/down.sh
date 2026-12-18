#!/usr/bin/env bash
# Deletes the local cluster and everything in it. Safe to run any time.
set -euo pipefail
kind delete cluster --name platform
echo "Cluster deleted."
