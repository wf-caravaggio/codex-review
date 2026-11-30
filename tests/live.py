"""Opt-in real Codex test. Creates and archives only its own read-only threads."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from bridge import WS


def wait_file(path, process, timeout=90):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        if path.exists():
            return
        if process.poll() is not None:
            raise RuntimeError('Neovim exited before ' + path.name)
        time.sleep(0.1)
    raise TimeoutError(path.name)


def completed(client, thread, previous_turn=None):
    end = time.monotonic() + 90
    while time.monotonic() < end:
        turns = client.req('thread/turns/list', {'threadId': thread, 'limit': 1, 'itemsView': 'full'})['data']
        if turns and turns[0]['id'] != previous_turn and turns[0]['status'] == 'completed':
            turn = turns[0]
            kinds = [item['type'] for item in turn.get('items', [])]
            assert set(kinds) <= {'userMessage', 'agentMessage', 'reasoning'}, kinds
            replies = [item['text'] for item in turn['items'] if item['type'] == 'agentMessage']
            assert replies, turn
            reply = json.loads(replies[-1])
            inputs = ['\n'.join(part.get('text', '') for part in item.get('content', []) if part.get('type') == 'text')
                      for item in turn['items'] if item['type'] == 'userMessage']
            return {'turnId': turn['id'], 'reply': reply, 'inputs': inputs, 'item_types': kinds}
        time.sleep(0.2)
    raise TimeoutError('completion for ' + thread)


def main():
    directory = Path(tempfile.mkdtemp(prefix='codex-review-live.'))
    client = WS(str(Path.home() / '.codex/app-server-control/app-server-control.sock'))
    threads, process = [], None
    result = {'directory': str(directory), 'threads': [], 'phases': {}}
    instruction = (
        'You are running an interface test, not a coding task. Never call tools, read files, or edit files. '
        'Return exactly one JSON object, without Markdown. Extract the absolute File path and Selected lines range from the latest message. '
        'For the first round return phase="initial", file=the path, selected=the range. '
        'If the latest message contains FOLLOWUP_NOTE, return phase="followup", file=the path, selected=the range, '
        'point=the numbered point named in that note (as a string), and line9=the captured source text on line 9 without its line-number prefix. '
        'Use the code context in the latest message, not an earlier round.'
    )
    try:
        for _ in range(2):
            thread = client.req('thread/start', {
                'cwd': str(directory), 'sandbox': 'read-only', 'approvalPolicy': 'never',
                'developerInstructions': instruction,
            })['thread']['id']
            threads.append(thread)
            client.req('thread/name/set', {'threadId': thread, 'name': 'Neovim validation (same name)'})
        result['threads'] = threads
        source = directory / 'source with spaces.c'
        source.write_text('\n'.join('source line ' + str(i) for i in range(1, 21)) + '\n')
        case = {'root': str(ROOT), 'directory': str(directory), 'a': threads[0], 'b': threads[1], 'source': str(source)}
        config = directory / 'case.json'
        config.write_text(json.dumps(case))
        env = dict(os.environ, CODEX_REVIEW_LIVE_CASE=str(config))
        log = (directory / 'nvim.log').open('w')
        process = subprocess.Popen(['nvim', '--headless', '-u', 'NONE', '-l', str(ROOT / 'tests/live.lua')], env=env, stdout=log, stderr=log)
        wait_file(directory / 'initial-ready', process)
        a = completed(client, threads[0]); b = completed(client, threads[1])
        assert a['reply'] == {'phase': 'initial', 'file': str(source), 'selected': '8-10'}, a
        assert b['reply'] == {'phase': 'initial', 'file': str(source), 'selected': '1-2'}, b
        result['phases']['initial_a'] = a; result['phases']['initial_b'] = b
        print('PASS: two same-name tasks received the correct absolute file and different line ranges', flush=True)
        updated = source.read_text().replace('source line 9\n', 'updated source line 9\n')
        source.write_text(updated)
        (directory / 'followup').write_text('go')
        wait_file(directory / 'followup-ready', process)
        followup = completed(client, threads[0], a['turnId'])
        assert followup['reply'] == {'phase': 'followup', 'file': str(source), 'selected': '8-10',
                                     'point': '3', 'line9': 'updated source line 9'}, followup
        payload = '\n'.join(followup['inputs'])
        assert 'FOLLOWUP_NOTE' in payload and '1. Keep the return value.' not in payload, payload
        assert 'New feedback round 2.' in payload and 'Revised' not in payload and '@@' not in payload, payload
        result['phases']['followup'] = followup
        assert completed(client, threads[1])['turnId'] == b['turnId'], 'task B received an unintended follow-up'
        assert source.read_text() == updated, 'source was changed outside the controlled test update'
        (directory / 'finish').write_text('go')
        process.wait(timeout=10); log.close()
        assert process.returncode == 0, (directory / 'nvim.log').read_text()
        result['status'] = 'passed'
        print('PASS: frozen round unchanged; new round carries updated code and point 3; task B untouched; no tools called', flush=True)
    finally:
        if process is not None and process.poll() is None:
            process.terminate(); process.wait(timeout=5)
        for thread in threads:
            try:
                client.req('thread/archive', {'threadId': thread})
            except Exception as error:
                result.setdefault('cleanup_errors', []).append(str(error))
        client.close()
        (directory / 'result.json').write_text(json.dumps(result, ensure_ascii=False, indent=2))
        print('Evidence: ' + str(directory / 'result.json'), flush=True)
    assert result.get('status') == 'passed'


if __name__ == '__main__':
    main()
