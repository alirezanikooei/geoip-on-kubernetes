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
