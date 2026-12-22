# GitOps demo (Argo CD on kind)

Runs the tenant deployment model from [modules/tenant/gitops.tf](../modules/tenant/gitops.tf) live: team-booking's namespace is handed to Argo CD and its AppProject guardrails are tested against a real cluster.

| Path | Role |
|---|---|
| `argocd.yaml` | team-booking AppProject + root Application, same specs as the Terraform module, pointed at this repo |
| `tenants/local/team-booking/` | What would live in the GitOps repo. CI bumps `newTag`; teams change replicas |
| `attempts/network-policy.yaml` | A tenant trying to open its namespace through Git. Must be refused |
| `demo.sh` | Installs Argo CD, applies the above, runs the checks |

## Run

Needs the kind cluster from [3_observability](../../3_observability) (`bash 3_observability/scripts/up.sh`) and this folder on `main`.

```bash
bash 2_infrastructure/gitops-demo/demo.sh
```

Checks, each printed as PASS or FAIL:

1. team-booking is Synced and Healthy from Git.
2. Deleting `deployment/loadgen` by hand is reverted (self-heal).
3. An Application in team-booking's project targeting `team-search` is refused.
4. An Application shipping a NetworkPolicy is refused, and nothing reaches the cluster.

Argo CD after the run: synced to the pushed commit, healthy, and `loadgen` younger than `orders-api` because the self-heal check recreated it.

![Argo CD team-booking-root](argocd.png)

The cluster: Argo CD components, team-booking managed by Argo CD (loadgen recreated 14 minutes ago), the collectors and the other tenants:

![Pods in the kind cluster](pods.png)

## Deploy through Git

Change `count: 2` to `3` in `tenants/local/team-booking/kustomization.yaml`, commit, push, then:

```bash
kubectl --context kind-hrs-obs -n argocd annotate application team-booking-root argocd.argoproj.io/refresh=normal --overwrite
kubectl --context kind-hrs-obs -n team-booking get pods -w
```

Argo CD also polls every 3 minutes without the annotation. In production a GitHub webhook triggers the sync immediately.

## Differences from production

- One repo instead of a separate GitOps repo; SSO roles on the AppProject are left out (no identity provider locally).
- Only team-booking is managed by Argo CD here; the other tenants stay on `up.sh`. Rerunning `up.sh` is harmless, as it applies the same manifests.
