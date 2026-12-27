# Roadmap

Ideas and open questions for rank3k. Nothing here is planned for a specific release yet.

## Investigate moving from a shell script to another language

rank3k is one Bash script of almost 5,000 lines.

**Goal:** decide whether to stay with Bash or move to another language.

To investigate:

- What Bash costs today: error handling, building JSON and YAML as text, and tests that
  need a fake `kubectl`.
- What must stay easy: installing a single file, and running on Linux, WSL and macOS.
- Which languages fit, and whether they can use the Kubernetes API directly instead of
  calling `kubectl`, `helm` and `k3kcli`.
- Whether to move step by step or rewrite in one go, and how to reuse the existing tests.
