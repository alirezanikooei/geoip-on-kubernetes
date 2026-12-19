# Alerting

Use the repository root and the same SSH settings as [monitoring](monitoring.md).
Run `make alerting-check` for syntax checks. No node outage is needed.

## End-to-end test

Run `make test-alerting` with monitoring already installed. No SMTP account
is required. Each run creates a uniquely named temporary Pod, Service,
AlertmanagerConfig and PrometheusRule in monitoring. The Operator merges
the namespace-scoped route. The rule must remain true for 20 seconds.
After the HTTP receiver logs firing, Ansible changes the rule to return
an empty vector and requires a resolved notification. The playbook
attempts cleanup even on failure. If interrupted, inspect leftover objects
with `kubectl -n monitoring get po,svc,alertmanagerconfig,prometheusrule | grep sre-test-`.
The webhook test proves internal notification delivery only.

## External notifications

Use a dedicated authenticated SMTP account with STARTTLS. Use a provider
app password if required. Supply credentials from a secret manager or
enter them locally in a Bash subshell. Never paste passwords into chat,
Git or shell history. Use the actual sender and recipient addresses.

```bash
(
  export SMTP_SMARTHOST=smtp.gmail.com:587
  export SMTP_USER=sender@example.com
  export ALERT_EMAIL=recipient@example.com
  read -rsp 'SMTP password: ' SMTP_PASSWORD
  echo
  export SMTP_PASSWORD
  make alerting
)
```

SMTP_FROM defaults to SMTP_USER. Set it explicitly for non-email usernames.
This enables live delivery including any already-active matching alerts.
The task writes a Secret through kubectl stdin with Ansible logging disabled.
Restrict Secret access and protect etcd backups. Helm references the Secret
by name. Subsequent monitoring applies preserve this selection while the
Secret exists. Re-run make alerting after rotating credentials or rebuilding.

The playbook checks the receiver name on all three peers. It cannot prove
that a mail provider accepted a message. Confirm actual delivery and recovery
in the destination inbox before relying on it. Critical alerts wait 10 seconds
and repeat hourly. Warnings wait 30 seconds and repeat every four hours.
Both notify on resolution. Watchdog, informational and synthetic test alerts
are excluded from email. A matching critical alert inhibits a warning with
the same namespace, alert name, instance and pod.

## Real SMTP test

Run `make test-alerting-email` once after configuring SMTP. This explicitly
sends real notifications to the configured recipient using the warning route.
No credential exports are needed. Search the inbox and spam folder for the
printed SREEmailTest identifier. Confirm both FIRING and RESOLVED subjects.

The test checks each peer for the receiver, captures email request counters,
creates a unique warning, and waits for active state and SMTP activity.
It clears the condition and checks recovery and another email request.
Expect a 20-second pending interval, 30-second group wait, and up to about
five minutes between emails due to grouping. Do not run simultaneous tests.
The counters are aggregate per integration. Other alerts can affect the
result, and SMTP acceptance alone cannot verify inbox delivery.

The rule expires logically after ten minutes even if the controller is
interrupted. The playbook attempts deletion on success and failure.
If interrupted, inspect `kubectl -n monitoring get prometheusrule | grep sreemailtest-`
and delete only the matching leftover rule. If notification requests fail,
check Alertmanager logs privately and verify SMTP credentials and connectivity.

## Monitoring thresholds and HA

Run `make test-rules` locally before `make monitoring`, then run
`make verify-monitoring`. The latter checks both Prometheus instances.
Use Helm 3, promtool 3.17.0 and Python with PyYAML. The test target also
accepts local tools in .cache/bin. It verifies the upstream chart archive
against kubernetes/monitoring/chart.yaml, using the existing local archive
if present. No cluster, SMTP credentials or live alerts are needed.
The syntax check covers every rendered rule. Strict duplicate lint skips
only the upstream API recording metric split across 2xx through 5xx.

| Signal | Warning | Critical |
|---|---|---|
| CPU busy excluding idle and I/O wait, 2m rate | >90% for 15m | >95% for 30m |
| Memory utilization | >90% for 10m | >95% for 15m |
| Mounted PVC space used | >85% for 10m | >95% for 5m |
| Schedulable node loses Ready | — | 5m |
| CrashLoopBackOff observed in rolling 5m | 5m | — |
| Deployment or StatefulSet mismatch | 5m after rollout guard | — |
| Missing or undersized HA workload | 5m | — |
| Keepalived service inactive | 2m | — |
| Stale or missing VIP probe on a scraped node | 2m after freshness check fails | — |
| Observed VIP owner count differs from one | — | 1m |
| All reporting nodes fail API readiness through VIP | — | 1m |

The chart's existing replica mismatch alerts handle failed replicas for
all Deployments and StatefulSets. They wait for updated replica counts
to stabilize over a 10m window. The separate HA rules check desired counts
against the minimums of two Prometheus, three Alertmanager and two Thanos
Query replicas, including deleted workloads while kube-state-metrics is up.
An undersized workload with additional failed pods can exhibit both faults.
Threshold escalation suppresses the warning while its critical rule fires.
The PVC threshold pair replaces the chart's predictive and near-full pair.
Node readiness replaces a separate unreachable-taint warning. Cordoned nodes
are excluded. Other distinct alert signals can still share a root cause.

On every RKE2 server, sre-vip-metrics.timer runs a local probe every 30s.
It writes only numeric samples atomically to /var/lib/sre-metrics/vip.prom.
Node exporter mounts this directory read-only. Check systemctl status
sre-vip-metrics.timer and journalctl -u sre-vip-metrics.service if stale.
For a VIP incident, compare ip -o -4 addr show on all servers, inspect
journalctl -u keepalived, and confirm API /readyz through the VIP and
locally. Do not assign the address manually. A missing scrape can hide
an owner. These checks cannot notify during a complete monitoring outage.
