"""Run local regression checks without sending messages to Codex conversations."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import shutil


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--report', type=Path, help='Write command results as JSON')
    parser.add_argument('--ui', action='store_true', help='Include real Telescope UI tests (requires Telescope and Plenary)')
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    env = dict(os.environ, CODEX_REVIEW_ROOT=str(root))
    commands = [
        ['nvim', '--headless', '-u', 'NONE', '-l', str(root / 'tests' / name)]
        for name in ['routing.lua', 'failures.lua', 'context.lua']
    ]
    commands.append([sys.executable, '-W', 'error::ResourceWarning', str(root / 'tests/test_bridge.py')])
    if args.ui:
        commands.append(['nvim', '--headless', '-u', 'NONE', '-l', str(root / 'tests/ui.lua')])
    results = []
    for command in commands:
        result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=45)
        results.append({'command': command, 'exit_code': result.returncode,
                        'stdout': result.stdout, 'stderr': result.stderr})
        print(('PASS: ' if result.returncode == 0 else 'FAIL: ') + Path(command[-1]).name)
        if result.returncode:
            print(result.stdout + result.stderr)
    report = {'codex_version': subprocess.check_output(['codex', '--version'], text=True).strip() if shutil.which('codex') else 'not installed',
              'nvim_version': subprocess.check_output(['nvim', '--version'], text=True).splitlines()[0],
              'results': results, 'passed': all(item['exit_code'] == 0 for item in results)}
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + '\n')
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())
