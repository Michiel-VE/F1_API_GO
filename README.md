# F1 API (Go)

A REST API for Formula 1 data: drivers, teams, races and results, plus a
prediction game where users create pools and predict outcomes. It powers the
frontend at <https://f1.michielve.be> and is served at <https://f1-api.michielve.be>.

## Features

- **Reference data:** drivers (with career history and per-race results), teams per season, race calendar per season
- **Prediction pools:** create or join a pool, submit predictions and team predictions, view pool standings, leave a pool, or kick a member
- **Accounts:** email/password registration and login (JWT), and Google sign-in
- **Scrapers:** scheduled jobs that keep races, drivers, teams, standings and race results up to date
- **Caching:** optional Redis cache for read-heavy endpoints, evicted automatically after each scraper run
- **Alerts:** an email is sent when a scraper run fails

## Tech stack

Go, [gin](https://github.com/gin-gonic/gin), [GORM](https://gorm.io) with PostgreSQL,
[Upstash](https://upstash.com) Redis for caching, JWT auth, Google OAuth, and
[Resend](https://resend.com) for alert emails.
It runs on AWS Lambda behind API Gateway (see [docs/infrastructure.md](docs/infrastructure.md)).

## Project structure

```
.
|- main.go                 Entry point: starts the API server, or runs a scraper (RUN_MODE)
|- cmd/scraper/            Scraper command
|- config/                 App configuration, CORS and all route registration
|- controller/             HTTP handlers (auth, OAuth, profile, drivers, teams, races, predictions)
|- services/               Business logic
|  `- scrapers/            Data scrapers (races, drivers/teams, standings, race results)
|- repository/             Database access (GORM)
|- security/               JWT filter / authentication middleware
|- alerts/                 Scraper failure notifications
|- exceptions/             Application error types
|- internal/
|  |- models/              Database models
|  |- domain/              Domain types
|  |- dto/                 Data transfer objects
|  |- requests/            Request payloads
|  |- response/            Response payloads
|  `- convertor/           Conversions between models, DTOs and responses
|- scripts/                Helper scripts
|- infra/                  Terraform (AWS infrastructure)
|- docs/                   Documentation
`- .github/workflows/      CI/CD pipeline
```

## Getting started

**Prerequisites:** Go (TODO: version from `go.mod`) and a PostgreSQL database.
Redis is optional locally, since caching is off by default.

```bash
git clone https://github.com/Michiel-VE/F1_API_GO.git
cd F1_API_GO
cp local.env.example local.env   # then fill in your values
go run .
```

The server listens on `PORT` (default `8080`). `local.env` holds secrets, so keep it out of git.

## Configuration

Configuration is loaded once at startup (`config/dotenv_initializer.go`). The `ENV`
variable decides where the values come from:

| `ENV` | Source |
|---|---|
| `prod` | AWS Secrets Manager. The secret name comes from `APP_SECRET_NAME`. Caching is always on. |
| anything else | The `local.env` file (plus real environment variables) |

### Environment variables (all modes)

| Variable | Default | Purpose |
|---|---|---|
| `ENV` | (unset) | `prod` enables production mode: secrets from AWS, gin release mode, no localhost CORS origins |
| `APP_SECRET_NAME` | (required in prod) | Name of the Secrets Manager secret |
| `PORT` | `8080` | HTTP port |
| `BASE_URL` | `http://localhost:8080` | Public URL of the API. |
| `CORS_ALLOW_LOCALHOST` | `false` | `true` allows `localhost:4200` and `localhost:8080` in production too |
| `CACHE_ENABLED` | `false` | Local only. Set `true` to use Redis caching locally |


### Fixed settings

JWTs expire after 1 hour. The Redis cache TTL is 1 hour. The database pool is kept small
(max 2 connections) for Lambda, and connections go through a pooler on port `6543`.

## Scrapers

The same binary runs a scraper when `RUN_MODE` is set instead of starting the API:

| `RUN_MODE` | Updates |
|---|---|
| `scraper-race` | Race calendar |
| `scraper-driver-team` | Teams |
| `scraper-driver` | Drivers |
| `scraper-standing` | Driver and team standings / points |
| `scraper-race-result` | Race results for finished races |

Optional settings for local runs:

| Variable | Effect |
|---|---|
| `RUN_YEAR` | Season to process (default: current year; also the previous year until the end of February) |
| `BACKFILL` | `true` enables backfill mode for drivers and standings |

```bash
RUN_MODE=scraper-race go run .
RUN_MODE=scraper-standing RUN_YEAR=2024 go run .
```

After a run, the matching Redis caches are evicted, and a failure sends an alert email.
In production the scrapers run on a schedule; see the infrastructure doc.

## Deployment

The API is packaged as a container image and deployed to AWS Lambda by GitHub Actions
on every push to `main`. Infrastructure is defined in Terraform.
