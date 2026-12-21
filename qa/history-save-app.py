import json, pathlib, subprocess, sys, time, uuid

app = pathlib.Path(sys.argv[1]).resolve()
helper = pathlib.Path(sys.argv[2])
fixture_id = 'com.chenkahana.Edison'
store = pathlib.Path.home() / 'Library/Application Support/Edison/history.json'

def command(*args, **kwargs):
    return subprocess.run(args, timeout=15, check=True, **kwargs)

def wait_for(check, label, seconds=14):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if check(): return
        time.sleep(0.03)
    raise AssertionError(label)

def running():
    p = subprocess.run([str(helper), fixture_id, 'check'], timeout=5)
    assert p.returncode in (0, 1), p.returncode
    return p.returncode == 0

def quit_app():
    command(str(helper), fixture_id, 'quit')
    wait_for(lambda: not running(), 'graceful quit did not finish')

def captured(fixture):
    try:
        data = json.loads(store.read_text())
        return any(x.get('payload', {}).get('text', {}).get('_0') == fixture for x in data['items'])
    except (OSError, ValueError, KeyError, TypeError):
        return False

assert not store.exists(), 'refusing to touch existing history; disposable host required'
assert not running(), 'refusing to touch an already running app'
command('open', '-n', '-g', str(app))
try:
    wait_for(running, 'app did not launch')
    time.sleep(2)
    text = 'edison-qa-' + uuid.uuid4().hex
    command('pbcopy', input=text.encode())
    wait_for(lambda: captured(text), 'real clipboard marker never persisted')
    print('HISTORY_APP clipboard_copy_and_real_json_write=pass', flush=True)
    quit_app()
    assert captured(text), 'normal AppKit quit lost marker'
    command('open', '-n', '-g', str(app))
    wait_for(running, 'app did not relaunch')
    time.sleep(2)
    second = 'edison-qa-' + uuid.uuid4().hex
    command('pbcopy', input=second.encode())
    wait_for(lambda: captured(second), 'reopened app did not record new copy')
    assert captured(text), 'reopened app did not preserve previous history while saving the next copy'
    quit_app()
    print('HISTORY_APP graceful_quit_relaunch_and_append_retains_prior_item=pass', flush=True)
finally:
    if running(): quit_app()
