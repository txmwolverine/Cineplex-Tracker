#!/bin/zsh
# Double-click to initialize Git and push cineplex-tracker to your GitHub repository.
# Safe for public repos: .gitignore excludes telegram.env, .env, and GITHUB_SETUP.md.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

echo "=== Push Cineplex Tracker to GitHub ==="
echo ""
echo "Paste your GitHub repository URL (example: https://github.com/username/repo-name.git):"
read -r REPO_URL

if [[ -z "$REPO_URL" ]]; then
  echo "No URL entered. Exiting."
  exit 1
fi

if [[ ! -d .git ]]; then
  git init -b main
fi

if ! git config user.name >/dev/null 2>&1; then
  git config user.name "dipusultan"
fi
if ! git config user.email >/dev/null 2>&1; then
  git config user.email "dipusultan@users.noreply.github.com"
fi

if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$REPO_URL"
else
  git remote add origin "$REPO_URL"
fi

git add -A
if git diff --cached --quiet; then
  echo "No new changes to commit."
else
  git commit -m "Upgrade tracker for Star Cineplex & Jamuna Blockbuster"
fi

echo ""
echo "Pushing to GitHub (if asked for a password, use a GitHub Personal Access Token)..."
git push -u origin main --force-with-lease || git push -u origin main

echo ""
echo "Done! Now open your repo on GitHub -> Actions -> Run workflow to verify."
read -k 1 -s "?Press any key to close..."
