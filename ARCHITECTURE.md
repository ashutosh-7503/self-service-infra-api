# Architecture

## Overview

Self-Service Infra API lets developers request cloud resources (S3 buckets, SQS queues, IAM roles) through a REST API instead of raising tickets. The API validates each request against platform rules, then provisions it with Terraform in the background. It keeps every change in an audit log and checks resources for drift on a schedule.

AWS is emulated locally with LocalStack, so the whole system runs on one machine with Docker.

## High-level diagram

```mermaid
flowchart LR
    Dev[Developer / curl] -->|REST + X-API-Key| API

    subgraph Service[infra-api]
        API[HTTP API] --> Val[Validation layer]
        Val -->|insert resource + job| DB
        Workers[Worker pool<br/>goroutines] -->|claim job| DB
        Workers --> TF[Terraform runner]
        Drift[Drift detector<br/>scheduler] -->|enqueue drift_check jobs| DB
    end

    DB[(PostgreSQL<br/>resources, jobs, audit_log)]
    TF -->|terraform init / plan / apply / destroy| LS[LocalStack<br/>S3, SQS, IAM]
    TF -->|remote state| State[(LocalStack S3<br/>tfstate bucket)]
    Modules[Terraform modules<br/>s3_bucket, sqs_queue, iam_role] --> TF
```

## Components

| Component | Responsibility |
|---|---|
| **HTTP API** | Authenticates the caller, parses requests, returns `202 Accepted` with a job ID for anything that changes infrastructure. |
| **Validation layer** | Enforces platform rules (naming, environments, required tags, size limits, allowed IAM access) before anything reaches Terraform. |
| **PostgreSQL** | Source of truth for resources, jobs and the audit log. The `jobs` table also works as the job queue. |
| **Worker pool** | A fixed number of goroutines that claim queued jobs and run them through the Terraform runner. |
| **Terraform runner** | Builds a working directory per resource, writes variables, runs Terraform CLI commands, and captures outputs and errors. |
| **Drift detector** | A scheduler that periodically enqueues `drift_check` jobs for active resources. |
| **Terraform modules** | Reusable, opinionated modules with secure defaults (for example, S3 public access is always blocked). |
| **LocalStack** | Local AWS emulator for S3, SQS and IAM. Also stores Terraform state. |

## Request lifecycle

```mermaid
sequenceDiagram
    participant D as Developer
    participant A as API
    participant P as PostgreSQL
    participant W as Worker
    participant T as Terraform + LocalStack

    D->>A: POST /v1/resources
    A->>A: Authenticate (team from API key) and validate
    A->>P: INSERT resource (pending), job (queued), audit entry
    A-->>D: 202 {resource_id, job_id}
    W->>P: Claim job (FOR UPDATE SKIP LOCKED)
    W->>T: init, plan, apply
    T-->>W: outputs (ARN, URL) or error
    W->>P: Update resource (active/failed), job, audit entry
    D->>A: GET /v1/jobs/{id}
    A-->>D: status + plan summary
```

## Data model

**resources**

| Column | Notes |
|---|---|
| `id` | UUID |
| `team`, `env`, `type`, `name` | `type` is `s3_bucket`, `sqs_queue` or `iam_role` |
| `config`, `tags` | JSONB |
| `status` | `pending`, `provisioning`, `active`, `failed`, `drifted`, `destroying`, `destroyed` |
| `outputs` | JSONB, for example the ARN or queue URL |
| `last_drift_check_at`, `created_at`, `updated_at` | Timestamps |

Unique constraint on (`team`, `env`, `type`, `name`).

**jobs**

| Column | Notes |
|---|---|
| `id` | UUID |
| `resource_id` | FK to `resources` |
| `action` | `apply`, `destroy`, `drift_check` |
| `status` | `queued`, `running`, `succeeded`, `failed` |
| `attempts`, `error`, `plan_summary` | Retry count, last error, short plan summary |
| `lease_expires_at` | Lets a job be reclaimed if its worker crashes |
| `created_at`, `started_at`, `finished_at` | Timestamps |

**audit_log** (append-only)

| Column | Notes |
|---|---|
| `id` | Big serial |
| `actor` | Team name, or `system` for workers and the drift detector |
| `action` | For example `resource.requested`, `job.succeeded`, `drift.detected` |
| `resource_id`, `details` | Details as JSONB |
| `created_at` | Timestamp |

## Key design decisions

| Decision | Choice | Reason |
|---|---|---|
| Job queue | PostgreSQL table with `SELECT ... FOR UPDATE SKIP LOCKED` | Durable, survives restarts, and needs no extra queue system. |
| Execution model | Async jobs, API returns `202` | Terraform runs take seconds to minutes. HTTP requests should not block on them. |
| Concurrency | Fixed-size goroutine worker pool | Caps parallel Terraform runs. Only one active job per resource at a time. |
| State isolation | One Terraform state per resource (`resources/<id>/terraform.tfstate`) | A failure or lock on one resource never affects another. Destroy is clean. |
| Terraform invocation | Terraform CLI via `os/exec` | Simple and transparent. The same commands an engineer would run by hand. |
| Authentication | API key per team, sent in `X-API-Key` | The team comes from the key, not the request body, so a team cannot act as another team. |
| Drift detection | `terraform plan -detailed-exitcode` (exit code 2 means drift) | Uses Terraform's own comparison of code against real infrastructure. |
| Drift handling | Mark as `drifted` and alert. Fix only on explicit `reconcile` call | Silent auto-fixes can undo an emergency hotfix. A person decides. |

## Failure handling

- **Terraform error:** the job is retried up to 3 times with backoff. After that, the job and resource are marked `failed` and the error is stored.
- **Worker crash:** a running job holds a lease. If the lease expires, another worker reclaims the job.
- **API restart:** queued jobs stay in PostgreSQL, so nothing is lost.
- **Timeouts:** each Terraform command runs with a context timeout.
- **Shutdown:** on SIGTERM, the API stops accepting requests and workers finish their current job before exiting.

## Security

- **Least privilege:** the `iam_role` module grants access only to resources owned by the same team, and only through fixed presets (`read`, `read-write`). Wildcard actions are not allowed.
- **Secure defaults:** S3 buckets always block public access and enable encryption.
- **Team isolation:** every query is scoped to the caller's team.
- **Secrets:** API keys and database credentials come from environment variables and are never logged.
- **Audit trail:** every request, job result, drift event and deletion is written to `audit_log`.

## Project layout

```
.
├── cmd/server/            # main: wires config, DB, API, workers, drift detector
├── internal/
│   ├── api/               # HTTP handlers, routing, auth middleware
│   ├── validation/        # platform rules
│   ├── store/             # PostgreSQL queries
│   ├── worker/            # job claiming and worker pool
│   ├── terraform/         # Terraform runner (workdir, exec, outputs)
│   └── drift/             # drift detection scheduler
├── migrations/            # SQL schema
├── terraform/modules/     # s3_bucket, sqs_queue, iam_role
├── docker-compose.yml     # api, postgres, localstack
├── scripts/               # bootstrap-localstack.sh (creates the tfstate bucket via lstk)
├── Dockerfile
├── Makefile
├── Jenkinsfile            # CI pipeline
└── ci/jenkins/            # Jenkins image (Go + Terraform) and compose file
```
