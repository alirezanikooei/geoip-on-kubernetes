"""Read Alertmanager state and SMTP counters through the Kubernetes API proxy."""
import json
import subprocess
import sys
import time

PEERS = range(3)


def snapshot(kubectl, name, baseline):
    result = {}
    for index in PEERS:
        pod = f'alertmanager-monitoring-kube-prometheus-alertmanager-{index}'

        def get(path):
            url = f'/api/v1/namespaces/monitoring/pods/{pod}:9093/proxy/{path}'
            return subprocess.check_output(
                [*kubectl, 'get', '--request-timeout=10s', '--raw', url], text=True)

        if baseline and not any(r['name'] == 'sre-email' for r in json.loads(get('api/v2/receivers'))):
            sys.exit(f'{pod} has no sre-email receiver. Run make alerting first.')
        alerts = json.loads(get('api/v2/alerts?filter=alertname%3D%22' + name + '%22'))
        active = any(a['labels']['alertname'] == name and a['status']['state'] == 'active'
                     and any(r['name'] == 'sre-email' for r in a['receivers']) for a in alerts)
        metrics = {}
        for line in get('metrics').splitlines():
            if line.startswith('process_start_time_seconds ') or (
                    line.startswith('alertmanager_notification_requests_') and 'integration="email"' in line):
                key = line.split('{')[0].split()[0]
                metrics[key] = metrics.get(key, 0) + float(line.split()[-1])
        result[pod] = dict(start=metrics['process_start_time_seconds'], active=active,
                           sent=metrics['alertmanager_notification_requests_total'],
                           failed=metrics['alertmanager_notification_requests_failed_total'])
    return result


def confirmed(before, after, phase):
    for pod, current in after.items():
        old = before[pod]
        if current['start'] != old['start']:
            sys.exit(f'{pod} restarted. Rerun after monitoring stabilizes.')
        if current['failed'] > old['failed']:
            sys.exit(f'{pod} reported an SMTP failure. Check its logs and SMTP settings.')
    state = all(p['active'] == (phase == 'firing') for p in after.values())
    return state and any(p['sent'] > before[k]['sent'] for k, p in after.items())


def main(name, phase, *args):
    if phase == 'baseline':
        print(json.dumps(dict(peers=snapshot(args, name, True), expires=int(time.time()) + 600)))
        return
    before = json.loads(args[0])['peers']
    deadline = time.monotonic() + (300 if phase == 'firing' else 480)
    while time.monotonic() < deadline:
        after = snapshot(args[1:], name, False)
        if confirmed(before, after, phase):
            print(json.dumps(dict(peers=after)))
            return
        time.sleep(10)
    sys.exit(f'Timed out waiting for {name} {phase} and SMTP activity. Last snapshot: {after}')


if __name__ == '__main__':
    main(*sys.argv[1:])
