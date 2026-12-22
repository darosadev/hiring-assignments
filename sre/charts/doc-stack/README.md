# doc-stack Helm chart

Deploys the complete document-service stack into one namespace:

| Component | Workload | Service | Port |
| --- | --- | --- | ---: |
| Dummy document provider | Deployment | `dummy-service` | 3000 |
| Document service | Deployment | `doc-service` | 8080 |
| Prometheus | Deployment + PVC | `prometheus` | 9090 |
| Grafana | Deployment + PVC | `grafana` | 3000 |

All Services are `ClusterIP`, so components reach each other through Kubernetes DNS:

```text
http://dummy-service:3000
http://doc-service:8080/metrics
http://prometheus:9090
http://grafana:3000
```

Fully qualified names use `<service>.<namespace>.svc.cluster.local`.

The chart intentionally does **not** template the Namespace or the Grafana credentials. Create both before installing.

## Requirements

- Helm 3.12+ or Helm 4
- A reachable cluster and a `kubectl` context pointing at it
- Container images available to that cluster (loaded locally for kind, or pulled from a container registry for a remote cluster)

## Values files

| File | Purpose |
| --- | --- |
| `values.yaml` | Defaults shared by every environment |
| `values-kind.yaml` | Local kind cluster: local image names, `IfNotPresent` pull policy, default StorageClass |
| `values-eks.yaml` | EKS: ECR image URLs, `Always` pull policy, `gp3` StorageClass, two app replicas, shared public ALB Ingress for `doc-service` and Grafana |

Override images, replicas, storage, and resources through your own values file when targeting a different cluster. Do not commit environment-specific secrets.

## Build and load local images (kind)

From the `sre` directory:

```sh
docker build -t dummy-service ./dummy-pdf-or-png
docker build -t doc-service ./doc-service
docker build -t doc-prometheus ./prometheus
docker build -t doc-grafana ./grafana

kind create cluster --name doc-service --wait 120s

kind load docker-image --name doc-service \
  dummy-service:latest doc-service:latest \
  doc-prometheus:latest doc-grafana:latest
```

## Create the Grafana Secret

Credentials are read from an existing Secret so they never live in the chart or in git. The keys are configurable through `grafana.admin.userKey` and `grafana.admin.passwordKey`.

```sh
kubectl create namespace doc-system --dry-run=client -o yaml | kubectl apply -f -

kubectl -n doc-system create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='replace-with-a-secure-password' \
  --dry-run=client -o yaml | kubectl apply -f -
```

## Install

```sh
helm upgrade --install doc-stack ./charts/doc-stack \
  --namespace doc-system \
  --create-namespace \
  -f ./charts/doc-stack/values-kind.yaml \
  --wait --timeout 5m
```

`upgrade --install` is idempotent: it installs on the first run and upgrades afterwards.

## Deploy to EKS

The EKS cluster, VPC, and EBS CSI driver are provisioned by the Terraform stack in [`../../terraform`](../../terraform). After `terraform apply`:

```sh
aws eks update-kubeconfig --region eu-west-1 --name doc-stack
kubectl config current-context
kubectl get nodes
```

Create the namespace and the Grafana Secret before installing manually, because the chart does not template either. The GitHub Actions deploy workflow performs these steps automatically when you deploy through the pipeline:

```sh
kubectl create namespace doc-system --dry-run=client -o yaml | kubectl apply -f -

kubectl -n doc-system create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='replace-with-a-secure-password' \
  --dry-run=client -o yaml | kubectl apply -f -
```

Install with the EKS values file. `values-eks.yaml` points the four images at Amazon ECR, enables a `gp3` StorageClass (created before the PVCs), configures Grafana to serve from the `/grafana/` subpath, and enables a shared internet-facing ALB Ingress. Run this from the repository root:

```sh
helm upgrade --install doc-stack ./sre/charts/doc-stack \
  --namespace doc-system \
  --create-namespace \
  -f ./sre/charts/doc-stack/values-eks.yaml \
  --wait --timeout 10m
```

Nodes pull from ECR through the managed node group's IAM role, which includes `AmazonEC2ContainerRegistryReadOnly`. No image pull Secret is required.

The ALB Ingress requires the AWS Load Balancer Controller and the IRSA role created by Terraform. The deploy workflow installs the controller automatically. For a manual install, run the Helm command in the [Terraform README](../../terraform/README.md#github-actions-deploy-pipeline). After the controller creates the ALB, read its public DNS name:

```sh
kubectl -n doc-system get ingress grafana
kubectl -n doc-system get ingress grafana \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'
```

The ALB routes `http://<alb-hostname>/grafana/` to Grafana (protected by its admin login from the `grafana-admin` Secret) and preserves the document routes: `http://<alb-hostname>/<numeric-id>` goes to `doc-service`. Non-`/grafana` paths such as `/health` and `/metrics` also go to `doc-service`. Grafana reaches Prometheus internally through Kubernetes DNS (`http://prometheus:9090`), while Prometheus scrapes `doc-service` internally. All workloads use ClusterIP Services; `dummy-service` and Prometheus have no public route.

The workflow publishes `latest` and `<branch>-<YYYYMMDDHHMM>`. Pin a specific build by overriding the four tags:

```sh
helm upgrade --install doc-stack ./sre/charts/doc-stack \
  --namespace doc-system \
  -f ./sre/charts/doc-stack/values-eks.yaml \
  --set docService.image.tag=master-202612221145 \
  --set dummyService.image.tag=master-202612221145 \
  --set prometheus.image.tag=master-202612221145 \
  --set grafana.image.tag=master-202612221145 \
  --wait --timeout 10m
```

If you deploy to another AWS account or region, update the registry in `values-eks.yaml`. The `ecr_registry` Terraform output prints the correct value.

### Manual production deploy from GitHub Actions

The workflow at [`.github/workflows/deploy-prod.yml`](../../../.github/workflows/deploy-prod.yml) is triggered manually via **Actions → Deploy to production → Run workflow** with an `image_tag` input. It installs the AWS Load Balancer Controller, automates the namespace and Grafana Secret, runs `helm upgrade --install` with all four workloads pinned to the supplied tag, verifies both public backends, and prints the document, Grafana, and dashboard URLs. Grafana credentials come from the `GRAFANA_ADMIN_USER` and `GRAFANA_ADMIN_PASSWORD` repository secrets. See [the Terraform deploy pipeline section](../../terraform/README.md#github-actions-deploy-pipeline) for the required AWS user and repository secrets.

## Access

On EKS, use the public ALB DNS name shown by `kubectl -n doc-system get ingress grafana`. Documents are available at `http://<alb-hostname>/<numeric-id>` (for example `/1` or `/529852`), with `doc-service` health and metrics at `/health` and `/metrics`. Grafana is reachable at `http://<alb-hostname>/grafana/`; sign in with the credentials stored in the `grafana-admin` Secret. Its dashboard is at `http://<alb-hostname>/grafana/d/doc-service-overview/doc-service-overview`. Prometheus and `dummy-service` remain internal. On kind, and for internal EKS components, forward ClusterIP Services for local access, each in its own terminal:

```sh
kubectl -n doc-system port-forward svc/doc-service 8080:8080
kubectl -n doc-system port-forward svc/prometheus 9090:9090
kubectl -n doc-system port-forward svc/grafana 3001:3000
```

Then open:

- Document service: http://localhost:8080
- Prometheus: http://localhost:9090
- Grafana: http://localhost:3001 (kind; on EKS port-forward it redirects to /grafana/)
- Dashboard: http://localhost:3001/d/doc-service-overview/doc-service-overview (or /grafana/d/... on EKS)
- Document service metrics: http://localhost:8080/metrics

Generate traffic so Prometheus has something to scrape:

```sh
for id in 1 2 3 4 5; do
  curl -o /dev/null "http://localhost:8080/$id"
done
```

## Verify

```sh
helm -n doc-system status doc-stack
helm -n doc-system list
kubectl -n doc-system get deployments,pods,services,pvc,ingress
kubectl -n doc-system rollout status deployment/doc-service
```

Check internal DNS with a throwaway pod:

```sh
kubectl -n doc-system run dns-check --rm -it \
  --image=busybox:1.37 --restart=Never -- \
  nslookup doc-service
```

## Upgrade

Edit `values.yaml` or your environment values file, then rerun the same install command. Helm records each change as a revision.

Prometheus and Grafana pods carry checksum annotations derived from their ConfigMaps, so changing scrape configuration, datasources, or dashboards rolls the affected pods automatically.

After rebuilding an image with the same tag (for example `doc-service:latest`), force a rollout:

```sh
kubectl -n doc-system rollout restart deployment/doc-service
```

Prefer immutable versioned tags for anything beyond local development.

## Rollback

```sh
helm -n doc-system history doc-stack
helm -n doc-system rollback doc-stack <revision>
```

Rollback reverts chart-managed resources. It does not restore data written to a PersistentVolumeClaim.

## Uninstall

```sh
helm -n doc-system uninstall doc-stack
```

This removes chart-managed Deployments, Services, ConfigMaps, and the ALB Ingress (the AWS Load Balancer Controller deletes the ALB). Both PersistentVolumeClaims carry `helm.sh/resource-policy: keep`, so Helm intentionally leaves them in place to protect your data. Delete them explicitly when you no longer need the data:

```sh
kubectl -n doc-system delete pvc prometheus-data grafana-data
```

The `grafana-admin` Secret and the namespace are also left behind. Remove them separately:

```sh
kubectl -n doc-system delete secret grafana-admin --ignore-not-found
kubectl delete namespace doc-system
```

## Adopting existing resources

If the stack was previously deployed with `kubectl apply -k ./k8s`, Helm refuses to take over objects it does not own. To migrate without deleting PVC data:

```sh
resources=(
  deployment/doc-service deployment/dummy-service deployment/prometheus deployment/grafana
  service/doc-service service/dummy-service service/prometheus service/grafana
  configmap/grafana-dashboard-provider configmap/grafana-dashboards configmap/grafana-datasource configmap/prometheus-config
  persistentvolumeclaim/grafana-data persistentvolumeclaim/prometheus-data
)

for resource in "${resources[@]}"; do
  kubectl -n doc-system annotate "$resource" \
    meta.helm.sh/release-name=doc-stack \
    meta.helm.sh/release-namespace=doc-system --overwrite
  kubectl -n doc-system label "$resource" \
    app.kubernetes.io/managed-by=Helm --overwrite
done

helm upgrade --install doc-stack ./charts/doc-stack \
  --namespace doc-system \
  -f ./charts/doc-stack/values-kind.yaml \
  --server-side=false \
  --wait --timeout 5m
```

Client-side apply (`--server-side=false`) avoids field-manager conflicts with objects previously written by `kubectl apply`. If Helm still reports a conflict, add `--force-conflicts` with server-side apply, or `--take-ownership` when only the Helm ownership metadata is missing.

Once Helm owns a resource, do not also apply it with Kustomize. One owner per resource.

## Chart layout

```text
charts/doc-stack/
├── Chart.yaml
├── values.yaml
├── values-kind.yaml
├── values-eks.yaml
├── dashboards/
│   └── doc-service.json
└── templates/
    ├── _helpers.tpl
    ├── NOTES.txt
    ├── dummy-deployment.yaml
    ├── dummy-service.yaml
    ├── doc-deployment.yaml
    ├── doc-service.yaml
    ├── prometheus-configmap.yaml
    ├── prometheus-deployment.yaml
    ├── prometheus-pvc.yaml
    ├── prometheus-service.yaml
    ├── grafana-datasource-configmap.yaml
    ├── grafana-dashboard-provider-configmap.yaml
    ├── grafana-dashboards-configmap.yaml
    ├── grafana-deployment.yaml
    ├── grafana-pvc.yaml
    ├── grafana-service.yaml
    ├── ingress.yaml
    └── storageclass.yaml
```

## Validate changes

```sh
helm lint ./charts/doc-stack -f ./charts/doc-stack/values-kind.yaml

helm template doc-stack ./charts/doc-stack \
  --namespace doc-system \
  -f ./charts/doc-stack/values-kind.yaml \
  | kubeconform -strict -summary -
```
