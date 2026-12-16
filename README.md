# ShopLite: an e-commerce platform, built and run end to end

ShopLite is a small online shop (checkout API + order worker + database). I'm
taking it from a single Linux server all the way to Kubernetes on AWS, with
CI/CD, infrastructure as code and monitoring, and running it like a real
production system: incidents, postmortems, runbooks and design decisions included.

## Target architecture
```
Developer push -> GitHub Actions (test, build, scan) -> image to AWS ECR
              -> Argo CD syncs Helm chart -> EKS (checkout API + order worker)
              -> RDS (Postgres), SQS (order queue)
              -> Prometheus + Grafana (metrics, alerts)
All AWS infrastructure built with Terraform.
```

## Stages
| # | Stage | What it adds | Status |
|---|---|---|---|
| 1 | Linux server | systemd service, service user, least-privilege permissions, incident drills | In progress |
| 2 | Networking | ports, DNS, firewall, debugging connectivity | Planned |
| 3 | AWS foundations | IAM, VPC, EC2, budget alerts | Planned |
| 4 | Shell automation | health checks, log rotation, backups | Planned |
| 5 | Git workflow | branches, pull requests, reviews | Planned |
| 6 | Docker | containerised API + worker, docker compose | Planned |
| 7 | AWS services | ECR, RDS, SQS, ECS | Planned |
| 8 | Kubernetes | deployments, services, probes, config and secrets | Planned |
| 9 | Helm | packaged, versioned releases | Planned |
| 10 | Argo CD | GitOps deployments | Planned |
| 11 | GitHub Actions | CI/CD pipeline | Planned |
| 12 | Terraform | VPC, EKS, RDS as code | Planned |
| 13 | Python / Go tooling | ops scripts and small tools | Planned |
| 14 | Observability | metrics, dashboards, alerting | Planned |

## Repo layout
```
linux/        Stage 1: systemd unit and worker script
docs/
  postmortems/  incident write-ups (blameless, 5 whys, action items)
  decisions/    why X over Y
  runbooks/     step-by-step fixes for common failures
  interview-notes.md
```

## Highlights so far
- Order worker runs as a systemd service under a no-login service user, restarts on crash, starts on boot, and saves pending orders on a graceful stop.
- [Postmortem: checkout DB outage](docs/postmortems/2026-12-08-checkout-db-outage.md)
- [Postmortem: worker down after permission hardening](docs/postmortems/2026-12-15-worker-down-after-hardening.md)
- [Decision 001: systemd for the order worker](docs/decisions/001-systemd-for-order-worker.md)
