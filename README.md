# Self-Service Infra API

A Go REST API that lets developers provision cloud resources (S3 buckets, SQS queues, IAM roles) on their own, without raising tickets. Every request is checked against platform rules, then provisioned with Terraform in the background. All changes are audited, and resources are checked for drift on a schedule.

It runs fully locally. AWS is emulated with [LocalStack](https://www.localstack.cloud/), so no AWS account is needed.

> **Status:** in development. See [SPECS.md](SPECS.md) for the build phases.

## Why

In many teams, getting a bucket or a queue means raising a ticket and waiting for the infra team. Resources created by hand end up with inconsistent names, missing tags and unsafe settings, and they drift away from their code over time.

This project turns that ticket into an API call:

- **Self-service:** developers get resources in minutes.
- **Guardrails:** naming, tags, limits and least-privilege IAM are enforced automatically.
- **Infrastructure as Code:** every resource is created by a Terraform module with secure defaults.
- **Drift detection:** manual changes are caught and can be reconciled.
- **Audit log:** every request and change is recorded.

## Features

- REST API for creating, listing, inspecting and deleting resources
- Validation of names, environments, tags, size limits and IAM scope
- Async Terraform execution with a goroutine worker pool, retries and timeouts
- PostgreSQL-backed job queue that survives restarts
- Separate Terraform state per resource
- Scheduled drift detection with a manual `reconcile` endpoint
- Team isolation through per-team API keys

## Architecture

```
Developer ──► REST API ──► Validation ──► PostgreSQL (resources, jobs, audit_log)
                                                │
                                   Worker pool ◄┘
                                        │
                                        ▼
                         Terraform modules ──► LocalStack (S3, SQS, IAM)
```

Details are in [ARCHITECTURE.md](ARCHITECTURE.md).

## Prerequisites

- [Go](https://go.dev/dl/) 1.22+
- [Terraform](https://developer.hashicorp.com/terraform/install) 1.6+
- [Docker](https://docs.docker.com/get-docker/) with Docker Compose
- [AWS CLI](https://aws.amazon.com/cli/) and [lstk](https://docs.localstack.cloud/aws/developer-tools/running-localstack/lstk/) (optional, to inspect LocalStack)
- A free [LocalStack account](https://app.localstack.cloud/) and its [auth token](https://docs.localstack.cloud/aws/getting-started/auth-token)

## Quickstart

```bash
git clone https://github.com/ashutosh-7503/self-service-infra-api.git
cd self-service-infra-api

cp .env.example .env    # then set your own values
read -rs "LOCALSTACK_AUTH_TOKEN?LocalStack token: " && export LOCALSTACK_AUTH_TOKEN
make up                 # starts the API, PostgreSQL and LocalStack
```

The LocalStack token is exported in the shell instead of stored in `.env`. Docker Compose picks it up from the environment.

Check that it is running:

```bash
curl http://localhost:8080/healthz
```

## Configuration

All configuration comes from environment variables. See `.env.example`.

| Variable | Description | Example |
|---|---|---|
| `HTTP_ADDR` | Address the API listens on | `:8080` |
| `DATABASE_URL` | PostgreSQL connection string | `postgres://user:pass@postgres:5432/infra?sslmode=disable` |
| `API_KEYS` | Team-to-key mapping | `payments:<key>,checkout:<key>` |
| `AWS_ENDPOINT_URL` | LocalStack endpoint | `http://localstack:4566` |
| `LOCALSTACK_AUTH_TOKEN` | LocalStack auth token (free account), required to start LocalStack. Export it in your shell, don't put it in `.env` | |
| `WORKER_COUNT` | Number of parallel Terraform workers | `4` |
| `TERRAFORM_TIMEOUT` | Timeout per Terraform command | `10m` |
| `DRIFT_CHECK_INTERVAL` | How often drift checks run | `15m` |
| `ALERT_WEBHOOK_URL` | Optional webhook for drift alerts | |

Never commit `.env` or real keys.

## Usage

Every request needs your team's API key in the `X-API-Key` header. Your team comes from the key.

### Create a resource

```bash
curl -X POST http://localhost:8080/v1/resources \
  -H "X-API-Key: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "type": "s3_bucket",
    "name": "invoices",
    "env": "dev",
    "tags": { "owner": "ashutosh", "cost-center": "payments" },
    "config": { "versioning": true }
  }'
```

Response (`202 Accepted`):

```json
{ "resource_id": "6f1c...", "job_id": "a92e...", "status": "pending" }
```

The bucket is created as `payments-dev-invoices`.

### Check the job

```bash
curl http://localhost:8080/v1/jobs/<job_id> -H "X-API-Key: $API_KEY"
```

### List and inspect resources

```bash
curl http://localhost:8080/v1/resources -H "X-API-Key: $API_KEY"
curl http://localhost:8080/v1/resources/<resource_id> -H "X-API-Key: $API_KEY"
```

### Fix drift

```bash
curl -X POST http://localhost:8080/v1/resources/<resource_id>/reconcile -H "X-API-Key: $API_KEY"
```

### Delete a resource

```bash
curl -X DELETE http://localhost:8080/v1/resources/<resource_id> -H "X-API-Key: $API_KEY"
```

### Read the audit log

```bash
curl "http://localhost:8080/v1/audit?resource_id=<resource_id>" -H "X-API-Key: $API_KEY"
```

## API reference

| Method | Path | Description |
|---|---|---|
| `GET` | `/healthz` | Health check |
| `POST` | `/v1/resources` | Request a new resource (async) |
| `GET` | `/v1/resources` | List your team's resources |
| `GET` | `/v1/resources/{id}` | Get one resource with its status and outputs |
| `DELETE` | `/v1/resources/{id}` | Destroy a resource (async) |
| `POST` | `/v1/resources/{id}/reconcile` | Re-apply the declared config after drift (async) |
| `GET` | `/v1/jobs/{id}` | Get job status, error and plan summary |
| `GET` | `/v1/audit` | Read audit entries |

## Supported resources

| Type | Config options | Outputs |
|---|---|---|
| `s3_bucket` | `versioning` | `arn`, `bucket_name` |
| `sqs_queue` | `visibility_timeout_seconds`, `message_retention_seconds`, `dead_letter_queue` | `arn`, `queue_url` |
| `iam_role` | `access` (`read` or `read-write`), `resource_ids` | `arn`, `role_name` |

## Validation rules

| Rule | Value |
|---|---|
| Name | Lowercase letters, digits and hyphens, 3 to 40 characters |
| Final name | `<team>-<env>-<name>` |
| Environments | `dev`, `staging` |
| Required tags | `owner`, `cost-center` |
| SQS retention | Up to 4 days |
| SQS visibility timeout | Up to 12 hours |
| IAM roles | Only resources owned by your team, no wildcard actions |
| S3 | Public access always blocked, encryption always on |

## Resource status

| Status | Meaning |
|---|---|
| `pending` | Request accepted, waiting for a worker |
| `provisioning` | Terraform is running |
| `active` | Resource exists and matches its config |
| `failed` | Terraform failed after retries. See the job error |
| `drifted` | Real resource no longer matches its config |
| `destroying` / `destroyed` | Deletion in progress or finished |

## Development

```bash
make up        # start all services
make down      # stop all services
make logs      # follow logs
make test      # unit and integration tests
make jenkins   # start the local Jenkins CI server on http://localhost:8081
```

CI runs on Jenkins using the declarative pipeline in `Jenkinsfile`: `go vet`, `go test`, `terraform fmt -check`, `terraform validate` and a Docker image build.

Inspect what Terraform created in LocalStack. `lstk aws` runs the host AWS CLI with the LocalStack endpoint and test credentials already set. Run `lstk setup aws` once to create the `localstack` AWS profile. Because LocalStack runs through Docker Compose, point `lstk` at it first:

```bash
export LSTK_ENDPOINT_URL=http://localhost:4566
lstk aws s3 ls
lstk aws sqs list-queues
```

## Results

To be filled in after measurement (see Phase 9 in [SPECS.md](SPECS.md)):

- Request-to-provision time: _TBD_
- Invalid requests blocked in test run: _TBD_
- Drift detection time: _TBD_
