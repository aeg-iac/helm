# AGENT.md — hpa-scaling-cronjob

Context for AI agents working on this chart. Written 2026-08-20, covering a review-and-fix
pass over the unreleased `1.2608.0` changes. Read alongside [README.md](README.md), which
is the user-facing doc; this file records *why* things are the way they are and which
mistakes are easy to repeat.

Verify anything here against the files before relying on it.

## What the chart does

Patches an existing HPA's `minReplicas`/`maxReplicas` on a time-of-day schedule. It does
not create the HPA and never sets `replicas`.

A CronJob runs on `cronSchedule`, with two steps sharing an `emptyDir`:

1. **Init container** (`python:3.13-slim`) runs a generated script passed inline via
   `python3 -c`. It picks the `scalingParameters` entry for the current time and writes
   `/output/patch.json`. **Makes no API calls.**
2. **Main container** (`registry.k8s.io/kubectl`) runs
   `kubectl patch hpa <hpaName> --patch-file /output/patch.json`.

Renders 4 resources: ServiceAccount (optional), Role, RoleBinding, CronJob.

## Layout

| File | Notes |
| --- | --- |
| [templates/cronjob.yaml](templates/cronjob.yaml) | CronJob. Line 1 calls the scaling-parameter validation guard. |
| [templates/_helpers.script.tpl](templates/_helpers.script.tpl) | The Python script, as a named template. |
| [templates/_helpers.tpl](templates/_helpers.tpl) | Names, labels, image ref, validation guard. |
| [templates/serviceaccount.yaml](templates/serviceaccount.yaml) | ServiceAccount + Role + RoleBinding. |
| [values.schema.json](values.schema.json) | `additionalProperties: false` at root — new values must be added here or rendering fails. |
| [ci/](ci/) | `chart-testing` fixtures. Excluded from the package via `.helmignore`. |

## Invariants — do not break these

Each of these encodes a bug that was found and fixed. They look like arbitrary style until
you know the failure.

### `schedule` must be quoted
[cronjob.yaml](templates/cronjob.yaml) uses `{{ .Values.cronSchedule | quote }}`. Unquoted,
any schedule starting with `*` or `@` is invalid YAML and rendering dies with a parse
error. The default `0/15 * * * *` masks this by starting with a digit — so a manual test
with the default value will not catch a regression. Test with `*/15 * * * *` and `@daily`.

### Resource names truncate at 52, not 63
`resourceName` uses `trunc 52`. CronJob names are capped at 52 characters because the
controller appends suffixes for Jobs and then pods. 63 is the DNS-subdomain limit and is
wrong here. Helm independently caps release names at 53, so 53 is the real worst case to
test.

### The `app` label carries the chart-name suffix
`app: <release>-<chart>`, not bare `<release>`. **This was regressed once during review and
must not be regressed again.** As a subchart these labels land on the CronJob's pods; a
parent Service selecting `app: <release>` would then match a short-lived kubectl pod with
no listener, causing intermittent connection failures during every scaling run. Selection
is subset-matching, so a single shared label is enough to collide.

`app.kubernetes.io/name` is the **chart** name (not the release name), and
`app.kubernetes.io/component: hpa-scaler` exists for the same disambiguation purpose.

Residual, unfixable from inside the chart: a parent selecting
`app.kubernetes.io/instance: <release>` **alone** will match these pods, because they
genuinely are part of the release. Documented in README under "Labels and Service
selectors". Do not attempt to fix by removing `instance` — that breaks Helm convention.

### `scalingParameters` ordering is enforced at render time
`validateScalingParameters` in [_helpers.tpl](templates/_helpers.tpl) fails rendering on
unordered times, duplicate times, and `minReplicas > maxReplicas`.

This guard is **required for correctness, not cosmetic**. The script walks the list in
reverse and takes the first entry at or before now, so unsorted input silently selects the
wrong window — verified: `[18:00, 08:00]` at 09:00 picks the 18:00 entry. JSON Schema
cannot express sortedness, which is why this lives in a template.

The guard is invoked from `cronjob.yaml:1`. It previously lived in `configmap.yaml`; when
that file was deleted the guard had to move, and deleting a template that hosts a guard is
an easy way to silently drop validation. If you split or remove templates, check where the
guard is called from.

### RBAC: `get` and `patch` only
The Role is scoped to `hpaName` via `resourceNames`. Do not add `list` or `watch`:
`resourceNames` cannot restrict collection-level verbs, so those grant nothing while
reading as working authorization. `update` is unused by `kubectl patch`.

Because the Role names the HPA, `hpaName` is required at render time.

### Empty `hpaName` must stay schema-valid
The schema pattern is `^$|^[a-z0-9]...`. Tightening this to `minLength: 1` **breaks the
documented subchart path** where a parent overrides the `hpa-scaling-cronjob.hpaName`
helper and leaves the value empty. This was tried during review and reverted. Enforcement
belongs to the `required` call in the helper, not the schema.

### `digest` replaces the tag
`hpa-scaling-cronjob.image` emits `repo@sha256:...` when `digest` is set, else `repo:tag`.
It is not `repo:tag@digest` — that form silently ignores the tag while displaying it,
which is misleading. Field is singular `digest` (was `digests`, which held one value).

### `startingDeadlineSeconds` must stay set
`concurrencyPolicy` is `Forbid`. Without a deadline, a CronJob that misses more than 100
schedules stops scheduling **permanently**.

## Deliberate design decisions

- **Script inlined via `python3 -c`, no ConfigMap.** Requested during this work. Upside:
  4 resources instead of 5, and the script cannot drift from the CronJob that runs it
  (previously a ConfigMap edit silently changed what already-scheduled jobs executed).
  Downside: no `kubectl edit cm` hot-patch. Size is a non-issue — 1.5KB script, 4.8KB
  CronJob, against a ~1.5MiB etcd object limit; a 48-entry `scalingParameters` still
  validates.
- **`command: [python3, -c]` with the script in `args`**, rather than all three in
  `command`, so the script reads as the argument it is.
- **Overrides via helper redefinition, not values.** `resourceName`,
  `serviceAccountName`, and `hpaName` are overridden by a parent redefining the named
  template (Helm's template namespace is global). This is the author's deliberate choice
  over conventional `fullnameOverride`-style values. It was flagged as slightly fragile —
  it relies on template load order and breaks under aliased double-inclusion — and kept.
  All three README examples were verified to render. Don't "fix" this into values without
  asking.
- **`timeZone`** applies to both `cronSchedule` (via CronJob `spec.timeZone`) and the
  script (via `zoneinfo`). Empty means UTC. `zoneinfo` is available in `python:3.13-slim`.

## Known open items

- **ServiceAccount name collision in subchart use.** `resourceName` and
  `serviceAccountName` both default to bare `.Release.Name`, so a parent that names its
  own SA after the release produces two `ServiceAccount/<release>` documents in one
  manifest. Helm does not error; the API server applies last-wins. Predates this work.
  The README's `resourceName` override covers it. Suffixing the default was offered and
  **left to the user's decision** — it's a breaking rename for existing subchart users.
- `helm lint` reports `[INFO] Chart.yaml: icon is recommended`. Left alone; no URL known.
- `imagePython.tag` is `3.13-slim`. Pinning by digest would be stronger; raised, not done.
- `charts/` inside the chart dir is an empty untracked `helm create` leftover. Harmless.

## How to verify changes

```sh
C=charts/hpa-scaling-cronjob

# Lint both fixtures. Neither should fail.
for f in default full; do helm lint $C --values $C/ci/$f-values.yaml; done

# Server-side validation. Needs live cluster credentials.
for f in default full; do
  helm template rel $C -f $C/ci/$f-values.yaml | kubectl apply --dry-run=server -f -
done

# The inlined Python must compile. `helm lint` cannot catch a syntax error in it.
helm template rel $C -f $C/ci/full-values.yaml | python3 -c "
import sys, re
m = re.search(r'args:\n              - \|\n((?:                .*\n|\n)+)', sys.stdin.read())
compile('\n'.join(l[16:] for l in m.group(1).split('\n')), 'i', 'exec')
print('script OK')"
```

Regression checks worth keeping:

- Schedules `*/15 * * * *` and `@daily` render (quoting).
- A 53-char release name yields no name over 52 and no label value over 63.
- Unordered / duplicate / `min>max` `scalingParameters` all fail rendering.
- A typo'd top-level key (`cronSchedul`) is rejected by the schema.
- Empty `hpaName` renders when a parent overrides the helper, and fails when it doesn't.
- Subchart: build a parent with a Service selecting `app: <release>` and confirm it does
  **not** select the CronJob pod. Parse with a YAML parser, not regex — a regex pass over
  the rendered output gave a wrong answer during this work by over-capturing.

End-to-end, the init container can be run the way Kubernetes invokes it:

```sh
mkdir -p /tmp/out && SCRIPT=$(...extract from rendered args...)
docker run --rm --read-only --user 65534:65533 -v /tmp/out:/output \
  mirror.gcr.io/library/python:3.13-slim python3 -c "$SCRIPT"
cat /tmp/out/patch.json
```

This was verified working under the chart's real security context (read-only rootfs,
uid 65534). `kubectl` also tolerates the read-only rootfs — it logs
`skipped caching discovery info` and proceeds.

## Verification status as of writing

`helm lint` passes for both fixtures; both render; the inlined script compiles.
Server-side dry-run passed against a live GKE v1.34 cluster earlier in the session
(all 4 resources, standalone and as a subchart, with and without helper overrides), but
those credentials have since expired — re-run it when credentials are available. The only
change after that check was removing the `app.kubernetes.io/managed-by` label.

## Repo conventions

- Version scheme is `1.<YYMM>.<patch>` (e.g. `1.2608.0`). Bump `Chart.yaml` version on
  every change; CI releases from `main` via `chart-releaser`.
- CI is `ct lint` + `ct install` on PRs ([.github/workflows/lint.yaml](../../.github/workflows/lint.yaml)).
  `ct` requires `ci/*-values.yaml` — `render-tests/` is not a name it recognizes, and the
  chart cannot install with default values because `hpaName` is required.
- Sibling chart [asm-ingressgateway](../asm-ingressgateway/README.md) sets the README
  convention: `## How to use` with `helm repo add`, then a `## Release` changelog with
  newest version first.
- Nothing in this work was committed. Changes are staged/unstaged in the working tree.
