# Recruitment assignment for Site Reliability Engineers

This task is intended for candidates applying for an SRE position at the Visma 
e-conomic Site Reliability Engineering team. This assignment is built around some of the 
technologies used in our production environment.

We're super happy that you're considering to join us at e-conomic. The 
challenge below should hope to bring a small view into the life of an SRE, 
and serve as a entrypoint for a good discussion at the technical interview.

## Introduction

e-conomic runs a broad palette of services to provide the functionality our customers need.
A part of this functionality is provided by a layer of microservices. 

These microservices are hosted in Kubernetes and have different requirements in 
terms of availability and resilience, both from the requests they serve but also
the data that some of them hold.

To verify how well a candidate fit our needs, the test is built with the 
intention for you to show off your skills and strengths in some technologies we use on a
daily basis.  

Should you feel like expanding above and beyond the scope of the test, feel free
to do so. We will enjoy discussing your reasoning for doing so.

## Objectives of the SRE team

* Improve the reliability of the system.
* Empower product teams to deliver and operate software efficiently and reliably, 
by providing tools, advice and assistance. 

## The Assignment

1. Develop a microservice.
	1. It takes HTTP GET requests with a random ID (/1, /529852, etc.), requests a 
  document from the microservice we have provided in the `dummy-pdf-or-png` 
  subdirectory of this repository, and then returns the document with correct 
  mime-type.
	1. Provides an endpoint for health monitoring.
	1. Has tests, so regressions can be identified.
	1. Fails safe.
	1. Logs relevant info.
	1. Exposes prometheus metrics.



1. Provision the infrastructure.
	1. Use IaC.
	1. Provision resources needed to run the services.
	1. Provision resources needed to view the logs and metrics of the service.



1. Package and deploy the  service. 
	1. Provide a docker file and containerize the service. 
	1. Setup a CI/CD pipeline for the service. It should build the service, 
	run the tests and deploy it.
	1. Provide a k8s manifest or use helm charts.


1. Consider the developer experience.

## Important notes

_"Wow, this is a lot!"_
We realize that not everyone is well skilled in all these technologies. 
Pick the parts you're the best at and focus on those. Show us your strengths! 
And most importantly, communicate that to us, so we can adjust our expectations accordingly.

_"Develop a service?"_
Developing the service is not the most important part of the assignment. 
You're not interviewing for a developer position. Feel free to use any language
and bootstrap framework you're most comfortable with.

_"Does it need to be production ready?"_
We'd very much like that! But, we also want to respect your time. So, be prepared
to tell us what you'd improve, should you have to deploy this into prod. 

## Delivery and Interview

Fork this repository into a public repository on your own Github profile, and 
deliver your solution there.

We will invite you to a technical interview where the solution will 
be the basis of our discussion. You will have to share your screen,
walk us through the solution and highlight what you'd like to improve. 
Moreover, we'd like to see a demo; provision infra, run the CI/CD pipeline, 
run the service and see the metrics/logs.

## Questions?
If you have questions about the task or would like us to further specify some of
the tings written above, you can contact the person who gave you the assignment.

## Implementation

This solution is deployed with Helm. The chart at [`charts/doc-stack`](charts/doc-stack) packages the document service, dummy upstream, Prometheus, and Grafana, with values for local kind development and Amazon EKS. See [`charts/doc-stack/README.md`](charts/doc-stack/README.md) for build, install, upgrade, rollback, and uninstall instructions. The VPC, EKS cluster, EBS CSI driver, AWS Load Balancer Controller IAM role, ECR repositories, and GitHub OIDC role are provisioned with Terraform in [`terraform`](terraform). Container images are tested and published to Amazon ECR by GitHub Actions; a separate manually triggered production deploy workflow installs the AWS Load Balancer Controller, deploys the chart to EKS, and exposes the document endpoints and authenticated Grafana dashboard through a shared public ALB: numeric paths such as `/1` and `/529852` route to `doc-service`, `/grafana/` routes to Grafana, while Prometheus and `dummy-service` remain internal. Observability details are in [`OBSERVABILITY.md`](OBSERVABILITY.md).

## What was done

This implementation takes the assignment end to end: it builds the document microservice, containerizes and packages the full stack, provisions the AWS infrastructure with Terraform, publishes images through GitHub Actions, and deploys to Amazon EKS with Helm.

1. **Implemented `doc-service`**
   - Node.js 22 + Express service exposing `GET /<id>`, `GET /health`, and `GET /metrics`.
   - Fetches the document from the provided `dummy-service` (`dummy-pdf-or-png`) and returns it with the correct `Content-Type`.
   - Handles upstream failures safely instead of crashing, and logs structured JSON requests and errors with Pino.
   - Exposes Prometheus metrics with `@prometheus-io/client` (request counts, duration, and process/runtime metrics).
   - Has automated tests using the built-in `node:test` runner.

2. **Containerized all four components**
   - `doc-service`: `node:22-alpine` production image running as the non-root `node` user.
   - `dummy-service`: multi-stage Go build producing a static binary in a scratch image.
   - Prometheus: `prom/prometheus:v3.5.0` with the repository's scrape configuration baked in.
   - Grafana: `grafana/grafana:12.1.0` with provisioned Prometheus datasource and the **Doc Service Overview** dashboard baked in.
   - Images are built for `linux/amd64`.

3. **Provisioned AWS infrastructure with Terraform**
   - VPC across three availability zones with public/private subnets, Internet Gateway, and NAT Gateway.
   - EKS cluster (`1.37`) with a managed node group (`c7i-flex.large`), EKS add-ons, and EBS CSI driver IRSA role.
   - AWS Load Balancer Controller IAM policy and IRSA role so Kubernetes Ingresses can create and manage ALBs.
   - Four ECR repositories with scan-on-push and a lifecycle policy for untagged images.
   - GitHub Actions OIDC provider and `github-actions-images` role limited to `master` for image publishing.
   - Dedicated deploy IAM user and access key for the production deploy workflow.
   - `terraform.tfvars` and local state are intentionally gitignored; `terraform.tfvars.example` documents required inputs.

4. **Packaged the application stack with Helm**
   - One chart (`charts/doc-stack`) for `doc-service`, `dummy-service`, Prometheus, and Grafana, including Deployments, Services, ConfigMaps, PVCs, optional `gp3` StorageClass, and the ALB Ingress.
   - `values.yaml` for defaults, `values-kind.yaml` for local kind development, and `values-eks.yaml` for ECR images, two replicas for the app services, `gp3` storage, Grafana subpath `/grafana/`, and the public ALB Ingress.
   - Prometheus and Grafana use PVCs annotated with `helm.sh/resource-policy: keep` so Helm uninstall does not delete data.
   - Grafana admin credentials come from the external `grafana-admin` Secret, and the `doc-system` Namespace is also created outside Helm.

5. **Built the CI/CD pipelines**
   - `build-push-images.yml` runs on every pull request and every push/merge commit to `master`.
     - PRs run the `doc-service` tests and build all four images without logging in to AWS or pushing.
     - Pushes/merges to `master` and manual runs from `master` compute a shared `<branch>-<YYYYMMDDHHMM>` tag, test, build, assume the GitHub OIDC role, and push all four images tagged with that tag and `latest`.
     - Manual runs from non-`master` branches fail explicitly.
   - `deploy-prod.yml` is manual-only via `workflow_dispatch` with a required `image_tag`.
     - Uses the deploy IAM user's access keys (stored as GitHub repository secrets) instead of OIDC.
     - Installs/upgrades the AWS Load Balancer Controller chart `3.8.0` using the Terraform-created IRSA role.
     - Restarts the controller and waits for rollout to avoid the webhook certificate race on Ingress updates.
     - Creates/updates the `doc-system` Namespace and `grafana-admin` Secret from GitHub secrets.
     - Runs `helm upgrade --install --atomic --wait` with all four images pinned to `image_tag`.
     - Waits for the ALB and verifies `doc-service` at `http://<alb-hostname>/health` and `/1`, and Grafana at `http://<alb-hostname>/grafana/api/health`, then prints the document, Grafana, and dashboard URLs.

6. **Configured observability and controlled public access**
   - Prometheus scrapes `doc-service:8080/metrics` internally every 15 seconds and persists its data on a `gp3` EBS PVC.
   - Grafana queries Prometheus internally at `http://prometheus:9090` through a provisioned datasource and displays the `doc-service` dashboard.
   - The shared internet-facing ALB preserves the original document behavior: `/<numeric-id>` routes to `doc-service:8080`, while `/grafana/` routes to Grafana. Non-`/grafana` paths fall through to `doc-service`, including `/health` and `/metrics`.
   - All workloads use `ClusterIP` Services; `dummy-service` and Prometheus have no public route, and `doc-service` is externally reachable only through the shared ALB path rules.
   - Grafana sign-up is disabled, its own `/grafana/metrics` endpoint is disabled (`GF_METRICS_ENABLED=false`), and Grafana APIs require admin authentication. Public `/metrics` serves `doc-service` metrics as before.
   - The ALB is currently HTTP-only; production use should add ACM TLS and HTTPS before sending real credentials.

7. **Validated the result**
   - `doc-service` unit/integration tests pass, both Helm values files lint and render correctly, and Terraform reports no drift against the live infrastructure.
   - Live checks confirmed `/1` and `/529852` return documents with `200`, `/health` returns `200`, Grafana health returns `200`, unauthenticated Grafana API access returns `401`, and the ALB has healthy target groups for both backends with separate health checks (`/health` and `/grafana/api/health`). Only one shared Ingress and one ALB are required.

## Technologies used

| Area | Technology | Purpose |
| --- | --- | --- |
| Application | Node.js 22, Express, Pino, `@prometheus-io/client`, `node:test` | `doc-service` HTTP API, logging, Prometheus metrics, tests |
| Upstream | Go 1.17 (`dummy-pdf-or-png`) | Provided document backend, containerized as a static scratch image |
| Containers | Docker, Buildx, Amazon ECR | Image build, multi-platform build cache (`linux/amd64`), image registry with scan-on-push |
| Infrastructure as Code | Terraform (AWS provider) | VPC, EKS, node group, EBS CSI IRSA, ALB Controller IRSA, ECR, GitHub OIDC role, deploy IAM user |
| Kubernetes | Amazon EKS 1.37, managed node group, EBS CSI driver, `gp3` StorageClass | Managed container runtime and persistent volumes |
| Packaging | Helm 3, chart `doc-stack` | Deployments, Services, ConfigMaps, PVCs, StorageClass, Ingress, release rollback |
| Local development | kind, `values-kind.yaml`, `kubectl port-forward` | Local Kubernetes demonstration without AWS |
| Ingress / Load balancing | AWS Load Balancer Controller 3.8.0, Kubernetes Ingress, AWS Application Load Balancer | Shared public HTTP path routing to `doc-service` and Grafana, with per-Service health checks |
| IAM | EKS IRSA, GitHub Actions OIDC, IAM deploy user | Keyless GitHub-to-ECR publishing, scoped controller permissions, EKS deploy access |
| CI/CD | GitHub Actions | Test/build/publish pipeline and manual production deploy pipeline |
| Observability | Prometheus, Grafana | Internal metrics scraping, dashboard provisioning, authenticated dashboard access |
| Runtime config / secrets | Kubernetes ConfigMaps, external `grafana-admin` Secret | Prometheus scrape config, Grafana datasource/dashboard provisioning, admin credentials |

## End-to-end architecture diagram

```text
┌─────────────────────────────────────── Developer / GitHub ───────────────────────────────────────┐
│                                                                                                  │
│  Developer pushes commit / opens PR / waits for PR merge into master                             │
│          │                                                                                       │
│          ├── Pull request ──────────────────────────────────────────────┐                        │
│          │                                                              ▼                        │
│          │                                           GitHub Actions: Build and push images       │
│          │                                             ├─ prepare: compute master-YYYYMMDDHHMM  │
│          │                                             ├─ test: npm ci && npm test (doc-service)│
│          │                                             ├─ build matrix: 4 images (linux/amd64)   │
│          │                                             ├─ PR: build only, no AWS login/push      │
│          │                                             └─ master/manual: OIDC → push to ECR      │
│          │                                                                                       │
│          └── Push / merge commit to master ─────────────────────────────┘                        │
│                                                                                                  │
│  Operator triggers "Deploy to production" (workflow_dispatch, required image_tag)                │
│          │                                                                                       │
│          └── GitHub Actions: Deploy to production                                                │
│                ├─ deploy IAM user access keys → EKS kubeconfig                                   │
│                ├─ helm upgrade --install AWS Load Balancer Controller (IRSA role)                │
│                ├─ restart controller + wait for rollout (webhook certificate safety)             │
│                ├─ apply doc-system Namespace + grafana-admin Secret                              │
│                ├─ helm upgrade --install doc-stack -f values-eks.yaml --atomic                   │
│                └─ wait for ALB hostname, verify /health + /grafana/api/health, print URLs        │
│                                                                                                  │
└──────────────────────────────────────────────────────┬───────────────────────────────────────────┘
                                                       │
                       ┌───────────────────────────────┴────────────────────────────────┐
                       │                                                                │
                       ▼                                                                ▼
┌──────────────────────────────────── AWS Account (eu-west-1) ────────────────────────────────┐
│                                                                                            │
│  Terraform CLI (operator) ── AWS provider ──► state / resources                            │
│    Creates:                                                                                │
│    ├── VPC with 3 AZs, public subnets, private subnets, IGW, NAT Gateway                   │
│    ├── EKS cluster 1.37 + managed node group (c7i-flex.large) + EKS add-ons                │
│    ├── EBS CSI driver IRSA role ──────────────┐                                            │
│    ├── ALB Controller IRSA role + IAM policy ─┼─► used by AWS Load Balancer Controller pods │
│    ├── ECR repositories: dummy-service, doc-service, doc-prometheus, doc-grafana            │
│    ├── GitHub OIDC provider + role github-actions-images (trust: master only)              │
│    └── Deploy IAM user (used by deploy-prod workflow)                                       │
│                                                                                             │
│  ┌─────────────────────────────── Amazon EKS cluster ────────────────────────────────┐    │
│  │  kube-system                                                                      │    │
│  │    AWS Load Balancer Controller pods (IRSA)                                       │    │
│  │      watches Ingress ──► creates/updates ALB, listener rules, target groups       │    │
│  │                                                                                   │    │
│  │  doc-system namespace (created outside Helm)                                      │    │
│  │    Secret: grafana-admin (admin-user / admin-password)                            │    │
│  │                                                                                   │    │
│  │    Helm release: doc-stack                                                        │    │
│  │      ├─ Deployment doc-service (2 replicas)  ──► Service doc-service  ClusterIP 8080│    │
│  │      ├─ Deployment dummy-service (2 replicas) ──► Service dummy-service ClusterIP 3000│   │
│  │      ├─ Deployment prometheus (1 replica, PVC prometheus-data)                     │    │
│  │      │       └─ ConfigMap prometheus-config ──► scrape doc-service:8080/metrics    │    │
│  │      ├─ Deployment grafana (1 replica, PVC grafana-data)                          │    │
│  │      │       ├─ ConfigMap grafana-datasource ──► http://prometheus:9090           │    │
│  │      │       ├─ ConfigMap grafana-dashboards + provider                          │    │
│  │      │       └─ env GF_SERVER_ROOT_URL=/grafana/, GF_SERVER_SERVE_FROM_SUB_PATH=true│   │
│  │      ├─ StorageClass gp3 ──► EBS CSI driver ──► EBS volumes backing the PVCs       │    │
│  │      └─ Ingress grafana (ingressClassName: alb)                                   │    │
│  │             ├─ path /grafana (Prefix) ──► grafana:3000                            │    │
│  │             └─ path / (Prefix)         ──► doc-service:8080                       │    │
│  │                                                                                   │    │
│  │  Worker nodes pull images from ECR through node group role (ECR read-only).        │    │
│  └───────────────────────────────────────────────────────────────────────────────────┘    │
│                                                                                             │
│  ┌──────────────────────────── ALB (public subnets, HTTP :80) ────────────────────────┐    │
│  │  Listener rules:                                                                   │    │
│  │    priority 1: path-pattern /grafana, /grafana/* ──► target group (Grafana pods:3000)│  │
│  │    priority 2: path-pattern /*                    ──► target group (doc-service pods:8080)││
│  │  Health checks: doc-service GET /health; Grafana GET /grafana/api/health          │    │
│  │  Target type: ip (ALB forwards directly to Grafana pod IPs on port 3000)           │    │
│  └───────────────────────────────────────────────────────────────────────────────────┘    │
│                                                                                             │
└──────────────────────────────────────────▲──────────────────────────────────────────────────┘
                                           │
                                           │  Browser: http://<alb-hostname>/1 or /grafana/
                                           │
                         ┌─────────────────┴─────────────────┐
                         │           Internet user           │
                         │  signs in with Grafana admin      │
                         └───────────────────────────────────┘

Runtime request/data flow (inside the EKS cluster):

  Browser ──HTTP :80──► ALB ──► Ingress grafana (one shared ALB)
             │
             ├─ /grafana, /grafana/* ──► Service grafana:3000 ──► Grafana pod
             │       (admin auth from grafana-admin Secret)
             │       │  datasource query: http://prometheus:9090
             │       ▼
             │       Service prometheus:9090 ──► Prometheus pod
             │             │  scrape every 15s: http://doc-service:8080/metrics
             │             ▼
             │       Service doc-service:8080 ──► doc-service pods
             │
             └─ /<numeric-id>, /health, /metrics, other non-/grafana paths
                     ──► Service doc-service:8080 ──► doc-service pods
                           │  internal request: http://dummy-service:3000/<id>
                           ▼
                     Service dummy-service:3000 ──► dummy-service pods (return PDF/PNG)

  doc-service → Prometheus scrape → Grafana dashboard
  (Prometheus and dummy-service have no public route; doc-service is reachable through the shared ALB path rules)
```
