# Specs

The project is built in phases. Each phase ends with something that runs and can be checked. See [ARCHITECTURE.md](ARCHITECTURE.md) for the design.

## Phase 0: Local environment

**Goal:** everything needed to develop runs locally.

- Install Go, Terraform, Docker, the AWS CLI and `lstk` (LocalStack CLI). Use `lstk aws ...` for all manual AWS CLI calls against LocalStack. `awslocal` and the other wrapper scripts are deprecated, so don't use them. Run `lstk setup aws` once to create the `localstack` profile.
- LocalStack is started by Docker Compose, not by `lstk start`, so `lstk` is pointed at it with `export LSTK_ENDPOINT_URL=http://localhost:4566`.
- Create a free LocalStack account (Hobby plan, non-commercial) and get an auth token. Since March 23, 2026, the LocalStack image needs `LOCALSTACK_AUTH_TOKEN` to start.
- `docker-compose.yml` with PostgreSQL (`postgres:18`) and LocalStack (`localstack/localstack:latest`), bound to `127.0.0.1` only. Both images were already available locally, so nothing new is pulled.
- PostgreSQL 18+ images keep data under `/var/lib/postgresql`, so the volume is mounted there (not `/var/lib/postgresql/data`).
- The LocalStack image has no `curl`, so its healthcheck uses `python3` (`urllib`) to call `/_localstack/health`.
- `.env.example` listing every config variable. The real `.env` is git-ignored.
- `Makefile` targets: `up`, `down`, `logs`.
- Create a versioned `tfstate` bucket with `scripts/bootstrap-localstack.sh`, run from the host with `lstk aws` after the containers are healthy. `make up` runs it. No LocalStack init hooks, because `lstk` is not available inside the container.

**Done when:** `make up` starts both containers and `lstk aws s3 ls` shows the `tfstate` bucket.

## Phase 1: Terraform modules

**Goal:** reusable modules that work on their own, without the API.

- `terraform/modules/s3_bucket`: name, versioning, tags. Public access block and encryption always on.
- `terraform/modules/sqs_queue`: name, visibility timeout, message retention, optional dead-letter queue, tags.
- `terraform/modules/iam_role`: role with a policy scoped to given resource ARNs, using a `read` or `read-write` preset.
- Every module has `variables.tf`, `main.tf`, `outputs.tf`, `versions.tf` and variable validation blocks.
- Modules pin `hashicorp/aws` to `~> 6.0` (latest is 6.75.0) and never configure the provider themselves. The caller does.
- An `examples/` folder that uses each module against LocalStack. Examples are run with `lstk tf init/apply/destroy`, which adds the LocalStack endpoint overrides automatically, and use local state.
- The `iam_role` example creates a bucket and a queue with the other two modules and passes their ARNs to `iam_role`, so it also tests that the modules work together.

**Done when:** `terraform apply` on each example creates the resource in LocalStack, and `terraform destroy` removes it.

## Phase 2: API skeleton and database

**Goal:** a running Go service that stores resource requests.

- Go module, `cmd/server/main.go`, config loaded from environment variables.
- SQL migrations for `resources`, `jobs` and `audit_log`.
- `internal/store` with queries for create, get and list.
- Endpoints:
  - `GET /healthz`
  - `POST /v1/resources` (stores the resource as `pending`, no Terraform yet)
  - `GET /v1/resources`
  - `GET /v1/resources/{id}`
- Structured JSON logging.

**Done when:** a `POST` with curl creates a row in PostgreSQL and `GET` returns it.

## Phase 3: Authentication and validation

**Goal:** only valid requests from known teams get through.

- API key middleware. Keys map to teams and come from an environment variable.
- All queries scoped to the caller's team.
- Validation rules:
  - Name format: lowercase, digits and hyphens, 3 to 40 characters. The final name becomes `<team>-<env>-<name>`.
  - Allowed environments: `dev`, `staging`.
  - Required tags: `owner`, `cost-center`.
  - Limits: SQS retention up to 4 days, visibility timeout up to 12 hours.
  - IAM roles may only reference resources owned by the same team.
  - No duplicate (`team`, `env`, `type`, `name`).
- Clear error responses (`400` with a list of field errors, `401`, `409`).
- Unit tests for every rule (table-driven tests).

**Done when:** invalid requests are rejected with readable errors, and `go test ./internal/validation/...` passes.

## Phase 4: Job queue and Terraform runner

**Goal:** requests actually provision infrastructure in the background.

- `POST /v1/resources` creates the resource and an `apply` job in one transaction, then returns `202` with both IDs.
- `GET /v1/jobs/{id}` returns status, error and plan summary.
- `internal/terraform`: builds a workdir per resource, writes `main.tf` (module call and S3 backend) and `terraform.tfvars.json`, then runs `init`, `plan -out`, `apply` and `output -json`.
- `internal/worker`: worker pool of N goroutines that claim jobs with `FOR UPDATE SKIP LOCKED`.
- Job lease, retries with backoff (max 3), and a timeout per Terraform command.
- Resource status updated to `active` with outputs, or `failed` with the error.
- Audit entries for request, job start, and job result.

**Done when:** a `POST` leads to a real bucket or queue in LocalStack and the resource shows `active` with its ARN.

## Phase 5: Destroy and lifecycle

**Goal:** resources can be removed cleanly.

- `DELETE /v1/resources/{id}` enqueues a `destroy` job and returns `202`.
- Block deletion of a resource while it has a running job.
- Block deletion of a bucket or queue that an active IAM role still references.
- Graceful shutdown: workers finish their current job on SIGTERM.

**Done when:** `DELETE` removes the resource from LocalStack and the status becomes `destroyed`.

## Phase 6: Drift detection

**Goal:** detect manual changes made outside the API.

- `internal/drift`: a ticker (interval from config) that enqueues `drift_check` jobs for `active` resources.
- `drift_check` runs `terraform plan -detailed-exitcode`. Exit code 2 marks the resource `drifted` and stores a plan summary.
- Alert by writing a `drift.detected` audit entry and a warning log. A webhook URL is optional.
- `POST /v1/resources/{id}/reconcile` enqueues an `apply` job that restores the declared config.

**Done when:** changing a resource by hand in LocalStack (for example, turning off bucket versioning) marks it `drifted`, and `reconcile` sets it back to `active`.

## Phase 7: Audit API

**Goal:** a readable history of every change.

- `GET /v1/audit?resource_id=&limit=` returns audit entries, scoped to the caller's team.
- Confirm that every state change writes an audit entry.

**Done when:** the full history of a resource (requested, applied, drifted, reconciled, destroyed) can be read from the API.

## Phase 8: Testing and CI

**Goal:** changes are checked automatically.

- Unit tests: validation, Terraform file generation, job state transitions.
- Integration test: the full flow (create, check active, drift, reconcile, destroy) against docker-compose.
- Jenkins running locally in Docker (`ci/jenkins/`), using a custom image with Go and Terraform installed.
- `Jenkinsfile` (declarative pipeline) with stages: Checkout, `go vet`, `go test`, `terraform fmt -check`, `terraform validate` on all modules, Docker image build.
- A Multibranch Pipeline job that polls the GitHub repo, so every branch and pull request gets a build.
- `Dockerfile` (multi-stage, includes the Terraform binary) and an `api` service in `docker-compose.yml`.

**Done when:** pushing a branch triggers a green Jenkins build, and `make test` runs the integration test locally.

## Phase 9: Documentation and results

**Goal:** the project is easy to understand and its results are measured.

- README with quickstart, API examples and a demo GIF.
- Measure and record:
  - Request-to-provision time for each resource type.
  - Number of invalid requests blocked in a test run, by rule.
  - Drift detection time (manual change until marked `drifted`).
- Add the measured numbers to the README and the resume.

**Done when:** a new user can clone the repo and provision a bucket by following the README.
