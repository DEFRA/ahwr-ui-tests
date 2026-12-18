# 📦 ahwr-ui-tests

## 📝 Table of Contents

- [📖 Overview](#-overview)
- [🚀 Prerequisites](#️-prerequisites)
- [🪟 Windows Setup (WSL2)](#-windows-setup-wsl2)
- [🧪 Running Automated Tests](#-running-automated-tests)
- [📦 Working with Pipeline Artifacts](#-Working-with-Pipeline-Artifacts)
- [🙈 Gotchas](#-gotchas)
- [Dependabot](#dependabot)
- [SonarCloud](#sonarcloud)

---

## 📖 Overview

This project is home to the Vets Visits teams automated acceptance tests using the public user ui. We pull the images for the services we need to run the project locally,
run them in a Docker container, and then run Webdriver IO automated tests to validate the key journeys work. These can be run in the pipeline as well as locally.

We use the pull_latest_images.sh script inside the /scripts folder to pull the latest images for the services we need to run from the Docker Hub. Once we have these, we can use the run_tests script to set some env vars, and it uses docker compose to start the needed services, before the Webdriver IO tests execute.

When you run the tests, they output the logs in a /logs directory which gets created in the root of your repo (note it's not committed to the repo). These
logs also get generated in the pipeline when it runs, and they can be accessed from the Github actions test executions.

---

## 🚀 Prerequisites

- On Windows: WSL2 with Ubuntu — see [🪟 Windows Setup (WSL2)](#-windows-setup-wsl2). Everything below is run from the Ubuntu terminal, not from PowerShell or cmd.
- Node version 24.22.1 (see `.nvmrc`)
- NVM (Node Version manager)
- Docker
- [jq](https://jqlang.org/)
- Create a .env file in the root of the repo: `cp .env.local-example .env`. The dummy values in that file are enough to run the tests locally (see [Running Automated Tests locally](#-running-automated-tests-locally)). Real queue and sign-in values are only needed if you want to use your own Azure queue.
- Add CLEANUP_FIRST=true to your .env file if you want to ensure a clean-up of logs and screenshots before running the tests locally
- Add USE_INSTANCES=10 to your .env file if you want to run tests in parallel, to make things faster
- You can find these values by speaking to the AHWR dev team

## 🪟 Windows Setup (WSL2)

The orchestration scripts in `/scripts` are bash-based, so on Windows the tests are run from inside WSL2 rather than PowerShell or cmd. The tests themselves run headless inside Docker containers, so results are identical to macOS/Linux.

### One-time setup

1. **Install WSL2 with Ubuntu** from an elevated PowerShell prompt, then restart when prompted:

   ```powershell
   wsl --install
   ```

   Launch Ubuntu from the Start menu and create a Linux username and password.

2. **Install Docker Desktop for Windows** with the WSL 2 based engine enabled (Settings → General) and WSL integration enabled for Ubuntu (Settings → Resources → WSL Integration). This makes the `docker` and `docker compose` commands available inside the Ubuntu terminal.

3. **In the Ubuntu terminal**, install the remaining prerequisites:

   ```bash
   sudo apt update && sudo apt install -y curl jq
   curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.39.0/install.sh | bash
   source ~/.bashrc
   ```

### Set up a separate SSH key for WSL

WSL is its own Linux environment with its own `~/.ssh` directory — it cannot use the SSH keys you set up for Git on the Windows side, so you need a separate key for WSL:

1. Generate a new key in the Ubuntu terminal and copy the public key:

   ```bash
   ssh-keygen -t ed25519 -C "your.name@defra.gov.uk"
   cat ~/.ssh/id_ed25519.pub
   ```

2. Add that public key to GitHub (**Settings → SSH and GPG keys → New SSH key**).

3. Verify it works:

   ```bash
   ssh -T git@github.com
   ```

If you would rather reuse your existing Windows key, you can copy the private key into WSL and fix its permissions:

```bash
mkdir -p ~/.ssh && cp /mnt/c/Users/<you>/.ssh/id_ed25519* ~/.ssh/ && chmod 600 ~/.ssh/id_ed25519
```

However, a separate key is recommended — shared keys mean revoking access for one environment revokes it for both.

### Clone into the Linux filesystem

Keep the repository inside the WSL filesystem (e.g. `~/repos/ahwr-ui-tests`), not under `/mnt/c/...`:

```bash
mkdir -p ~/repos && cd ~/repos
git clone git@github.com:DEFRA/ahwr-ui-tests.git
cd ahwr-ui-tests
nvm install   # picks up the version from .nvmrc
```

Bind mounts from the Windows drives are much slower under WSL2, and the tests stream screenshots, logs and Allure results through those mounts. To work with the files from Windows, use `\\wsl$\Ubuntu\home\<you>\repos\ahwr-ui-tests` in File Explorer or the WSL remote in VS Code.

### Line endings

Git inside WSL checks files out with LF endings by default, which is what the scripts and the `.env` parsing in `scripts/run_tests.sh` expect. If you have `core.autocrlf=true` set in your WSL git config, override it for this repo:

```bash
git config core.autocrlf input
```

### Running the tests

Everything from [Running Automated Tests locally](#-running-automated-tests-locally) works unchanged inside the Ubuntu terminal once your `.env` file is in place, e.g.:

```bash
./scripts/github_run_tests.sh mainSuite
```

Ports are forwarded from WSL2 to Windows automatically, so the services (and the Allure report served with `python3 -m http.server`) are reachable in your Windows browser as usual.

### Known limitations

- The compose file pins `platform: linux/amd64`. On Windows-on-ARM devices those images run under emulation and will be significantly slower.
- Do not run the `.sh` scripts from PowerShell or cmd — they will not work there.

## 🧪 Running Automated Tests locally

### Run a single test (quick start)

One-time setup, creates a working `.env` (dummy values, no secrets needed):

```bash
cp .env.local-example .env
```

Run one test file, then stop the services:

```bash
./scripts/run_tests.sh mainSuite --spec test/specs/mainSuite/test.beef.journeys.js; ./scripts/teardown.sh
```

Swap the path for any other file in `test/specs/mainSuite/`. To run the whole main suite, drop `--spec ...`:

```bash
./scripts/run_tests.sh mainSuite; ./scripts/teardown.sh
```

Docker must be running with about 8 GB of memory. A single file takes roughly 7-10 minutes. More detail is below.

### Setup Environment variables

`.env.local-example` has everything needed for a local run. The sections below describe the real values, which are used in the pipeline or if you want your own Azure queue. The environment variables are setup on github actions. Those variables will be used by the backend and the public user ui. For local you will have them under `.env`

The `MESSAGE_QUEUE_HOST` comes from Azure Service Bus. We are using the dev service bus instance, where there is a queue already created for use on CI, but you will need your own specific one for local development. The `EVENT_QUEUE_ADDRESS` follows the schema "ffc-ahwr-event-{your initials}".

The `MESSAGE_QUEUE_USER` will be "RootManageSharedAccessKey". You can find the key needed to be used under Settings->Shared access policies. You will set that up under `FCP_AHWR_EVENT_QUEUE_SA_KEY`

The `BACKOFFICE_UI_API_KEY` is needed if we cleanup data for any SBIs using the `cleanupSbi` endpoint.

The `BROWSERSTACK_USERNAME` and `BROWSERSTACK_ACCESS_KEY` are needed to run compatibility test suite in BrowserStack.

### Quick start

Run these from the root of the repo, after the prerequisites above and a filled-in `.env` are in place (`cp .env.local-example .env` is enough: its dummy values work for local runs):

```bash
# One spec file
./scripts/run_tests.sh mainSuite --spec test/specs/mainSuite/test.beef.journeys.js; ./scripts/teardown.sh

# The whole main suite
./scripts/run_tests.sh mainSuite; ./scripts/teardown.sh
```

`run_tests.sh` starts the services from `docker-compose.yml` (Mongo, Redis, LocalStack, backend, public user ui, backoffice ui and the `wdio-tests` container) and runs the tests inside the `wdio-tests` container. `teardown.sh` stops them again.

### Why not `npm run test:mainSuite` on its own?

The `npm run test:*` scripts only start WebdriverIO. They do not start the application. Without `DOCKER_MODE=true` the tests browse to `http://localhost:3003` (public user ui) and `http://localhost:3002` (backoffice ui), so with nothing listening there every test fails with `ERR_CONNECTION_REFUSED`. Inside the `wdio-tests` container `DOCKER_MODE=true` is set and the tests use the Docker network hostnames instead.

If you point the `npm run` commands at a dev stack you already have running, the specs will still fail: they rely on fixed businesses and agreements (for example SBI `123454321` with agreement `IAHW-KH2H-WNA1`) that are loaded from `fixtures/init-mongo.js` when the Mongo container of this repo starts. A normal dev database does not have them, so after login the farmer lands on the "What you can claim for as part of this agreement" page and the claim journeys cannot find `#start`. Use the Docker flow above unless you have loaded those fixtures yourself.

### Resources and ports

- Give Docker at least 8 GB of memory. With less, or with other heavy containers running, LocalStack can be killed (exit code 137) and `docker compose up` stops before any test runs.
- `USE_INSTANCES` in `.env` sets the number of parallel workers (`4` in `.env.example`). Set `USE_INSTANCES=1` when debugging a single failing spec.
- The compose file publishes ports 4001, 4002, 4003, 5566, 28017 and 6479. Stop other local stacks that use them first.
- The journeys create herds and claims for fixed businesses, so every run needs a fresh stack. `run_tests.sh` removes leftover services before starting; if you start the stack any other way, run `./scripts/teardown.sh` first.
- If a previous run left containers behind, remove them with `./scripts/teardown.sh`, or `docker ps -a --format '{{.Names}}' | grep -- '-journey-tests' | xargs docker rm -f`.

### Commands

To run all functional test suites (such as mainSuite and comp) with a single command, use:

```bash
./scripts/github_run_tests.sh
```

To run each step individually, use the following commands:

```bash
# Pull latest images
./scripts/pull_latest_images.sh

# Build test image
./scripts/build_wdio_test_image.sh

# Run main suite
./scripts/run_tests.sh mainSuite; ./scripts/teardown.sh

# Run compliance suite
./scripts/run_tests.sh comp 5; ./scripts/teardown.sh

# Run accessibility suite
./scripts/run_tests.sh accessibility; ./scripts/teardown.sh

# Run compatibility suite - This will run all the compatibility tests in BrowserStack for the defined capabilities
./scripts/run_tests.sh compatibility; ./scripts/teardown.sh
```

### Local Images

You can run local images when passing parameters to `./scripts/github_run_tests.sh`, in the form of `./scripts/github_run_tests.sh --local ahwr-public-user-ui`.

The assumption is that the local images exists and is called `app-development`. For example `ahwr-public-user-development:latest`

The image gets retagged so as to keep the names in the rest of the script(s) the same.

### Filtering suites and spec files

You now can pass the name of a suite to `./scripts/github_run_tests.sh` to execute only the tests on that suite. Also, you can pass `--spec <filename>` parameter to only execute the tests on that file. The suite name is still required: it selects the command and, for `compFA`, the feature flag. `run_tests.sh` runs only the given file when `--spec` is used (WebdriverIO ignores `--spec` and runs the whole suite if `--suite` is passed with it, so the script does not pass both, except for `accessibility`).

Some examples:

```bash
# Run all suites (original behavior)
./scripts/github_run_tests.sh
./scripts/github_run_tests.sh mainSuite
./scripts/github_run_tests.sh comp

# Run a specific file within a suite
./scripts/github_run_tests.sh mainSuite --spec test/specs/mainSuite/test.beef.journeys.js
```

To run a single spec file locally with `run_tests.sh` directly, and then stop the services:

```bash
./scripts/run_tests.sh mainSuite --spec test/specs/mainSuite/test.beef.journeys.js; ./scripts/teardown.sh
```

## 📦 Working with Pipeline Artifacts

When the automated tests run in the pipeline, several files are collected and uploaded as artifacts so they can be inspected after the run. These include:

- Allure report: The full test report in HTML format, generated from the test results.
- Logs: All logs captured from the running services and the tests themselves.
- Screenshots: Screenshots captured during test failures.

# 🔍 Accessing Artifacts in GitHub Actions

- Go to the ahwr-ui-tests repository in GitHub.
- Click on Actions in the top menu.
- Select the workflow run you want to inspect.
- At the bottom, you’ll see an Artifacts section. Click the artifact you want to download (e.g., allure-report, logs, or screenshots).
- Download the .zip file to your local machine.
- Screenshots and logs are simple to work with in this form, though the allure report is a little different (see below).

# 📂 Viewing Allure Report Locally

- Unzip the allure-report folder
- Via a terminal, go into the allure-report directory (cd ~/Downloads/allure-report)
- Run `python3 -m http.server 8080`
- Access http://localhost:8080/ in your browser

## 🙈 Gotchas

- We use the -auto queues that have been created in the DEV environment. When the tests run in the pipeline, they will use the -auto queues too. If this becomes an issue, we can create -pipe queues.

- The orchestration scripts are bash-based, so the tests must be run from macOS, Linux, or Windows via WSL2 (see [🪟 Windows Setup (WSL2)](#-windows-setup-wsl2)). They will not run from PowerShell or cmd.

- Screenshots have been added to the tests, and volume in the /screenshots folder. If any errors occur, they will be visible there.

- Artifacts are retained only for a limited time (default 90 days in GitHub Actions). Download them if you need a permanent copy.

## Dependabot

Currently setup to work into four groups, so we don't have PRs per package. The updates run once a week, on a Monday. Except for the security group, which is advisory-triggered and ignores the schedule.

## SonarCloud

This project is set up to integrate with sonarcloud, and scans will be performed on all pull requests, and on
publish to main branch. We follow the quality gates as per DEFRA standards, and if coverage falls below the
acceptable level, or new issues are introduced the build will fail.

