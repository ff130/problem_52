#!/usr/bin/env bash
# devcontainer 作成後の準備(README「4」)

if python3 -m pytest --version >/dev/null 2>&1; then
  echo "pytest は導入済みです"
else
  sudo apt-get update && sudo apt-get install -y python3-pytest
fi

if command -v jq >/dev/null 2>&1; then
  echo "jq は導入済みです"
else
  sudo apt-get update && sudo apt-get install -y jq
fi

npx --yes playwright install-deps chromium

bash "$(dirname "$0")/claude/install.sh"
