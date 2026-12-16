#!/usr/bin/env bash
# All workflow tools come from Ubuntu. A broken third-party feed on a
# hosted runner must not stop the gate before it has run a single test.
set -euo pipefail

opts=(-o Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources
	-o Dir::Etc::sourceparts=- -o Acquire::Retries=3)
sudo apt-get "${opts[@]}" update --error-on=any
sudo apt-get "${opts[@]}" install -y "$@"
