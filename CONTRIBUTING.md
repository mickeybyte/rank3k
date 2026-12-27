# Contributing

Found a bug or have an idea? Open an issue, with the output of `./rank3k.sh doctor` for a bug.

## Development

```bash
shellcheck rank3k.sh       # static analysis, must be clean
bats tests/                # unit tests, no cluster needed
```

The tests source `rank3k.sh` and test its functions directly; the script only runs `main`
when executed. GitHub Actions runs both on every push and pull request, on Linux and macOS
(see [`.github/workflows/ci.yml`](.github/workflows/ci.yml)).

The tests also check the links between the README, the files in [`docs/`](docs) and the
messages of the script.
