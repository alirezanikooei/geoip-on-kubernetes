"""Lint the installed chart's rendered rules and test the actual SRE overrides."""
from collections import Counter
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

import yaml

root = Path(__file__).resolve().parents[1]
directory = root / 'kubernetes/monitoring'
for command in ['helm', 'promtool']:
    if not shutil.which(command):
        raise SystemExit(f'Install {command} in PATH or .cache/bin')
values = yaml.safe_load((directory / 'values.yaml').read_text())
spec = yaml.safe_load((directory / 'chart.yaml').read_text())
release = spec['chart'] + '-' + spec['version']
with tempfile.TemporaryDirectory() as tmp:
    chart = root / '.cache/monitoring/chart.tgz'
    if not chart.exists():
        subprocess.run(['helm','pull',spec['chart'],'--repo',spec['repo'],'--version',spec['version']],cwd=tmp,check=True)
        chart = Path(tmp) / (release+'.tgz')
    if hashlib.sha256(chart.read_bytes()).hexdigest() != spec['sha256']:
        raise SystemExit('Unexpected chart digest. Review chart pin before testing.')
    rendered = subprocess.check_output(['helm','template','monitoring',chart,'-n','monitoring',
        '--kube-version','1.35.11','-f',directory/'values.yaml'])
    groups = [g for d in yaml.safe_load_all(rendered) if d and d['kind']=='PrometheusRule' for g in d['spec']['groups']]
    counts = Counter(r['alert'] for g in groups for r in g['rules'] if 'alert' in r)
    for name, override in values['customRules'].items():
        assert counts[name] == 1, name
        rule = next(r for g in groups for r in g['rules'] if r.get('alert') == name)
        assert rule['for'] == override['for'] and rule['labels']['severity'] == override['severity'], name
    for group in values['additionalPrometheusRulesMap'].values():
        for g in group['groups']:
            expected = Counter(r['alert'] for r in g['rules'] if 'alert' in r)
            for name, count in expected.items():
                assert counts[name] == count, name
    assert not counts['KubeNodeUnreachable']
    # The upstream API availability group records four disjoint HTTP status
    # classes under one metric. Keep all four in syntax checks and unit tests.
    lint_groups = [dict(g, rules=[r for r in g['rules']
                   if r.get('record') != 'code_verb:apiserver_request_total:increase1h']) for g in groups]
    for filename, bundle, option in [('rules.yaml', groups, '--lint=none'),
                                     ('lint.yaml', lint_groups, '--lint-fatal')]:
        (Path(tmp) / filename).write_text(yaml.safe_dump({'groups': bundle}))
        subprocess.run(['promtool', 'check', 'rules', option, filename], cwd=tmp, check=True)
    # Parse every panel expression with the same PromQL parser as the alerts.
    dashboard = json.loads((directory / 'geoip.json').read_text())
    panels = dashboard['panels']
    assert panels and len({p['id'] for p in panels}) == len(panels)
    expressions = []
    for panel in panels:
        assert panel['datasource']['uid'] == 'prometheus' and panel['targets']
        for target in panel['targets']:
            expressions.append({'record': f"panel_{panel['id']}_{target['refId']}", 'expr': target['expr']})
    bundle = {'groups': [{'name': 'dashboard', 'rules': expressions}]}
    (Path(tmp) / 'dashboard.yaml').write_text(yaml.safe_dump(bundle))
    subprocess.run(['promtool', 'check', 'rules', 'dashboard.yaml'], cwd=tmp, check=True)
    shutil.copyfile(directory / 'tests.yaml', Path(tmp) / 'tests.yaml')
    subprocess.run(['promtool', 'test', 'rules', 'tests.yaml'], cwd=tmp, check=True)
