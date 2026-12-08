# Contributing

1. Fork and branch from `main`.
2. Run the checks before you open a pull request:

   ```bash
   make test     # unit tests
   make lint     # ruff + shellcheck
   make config   # compose.yaml is valid
   make smoke    # full stack over HTTPS, then backup and restore
   ```

3. Keep changes small and explain *why* in the PR description.
4. Never commit `.env`, keys, certificates or backup files. `.gitignore` covers them;
   CI fails if a key or `.env` is tracked.
