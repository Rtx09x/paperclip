import re
import signal
import subprocess
import sys
import urllib.parse
from pathlib import Path

check, java = sys.argv[1:]
def timed_out(_signal, _frame):
    raise TimeoutError("Link verification timed out")

signal.signal(signal.SIGALRM, timed_out)
signal.alarm(60)
server = subprocess.Popen([check + '/MacLinkCheck', check], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
def read_expected(expected):
    assert server.stdout.readline().strip() == expected, f"expected {expected}"
def command(value):
    server.stdin.write(value + '\n')
    server.stdin.flush()
def ticket():
    return {key: values[0] for key, values in urllib.parse.parse_qs(urllib.parse.urlsplit(server.stdout.readline().strip()).query).items()}
def peer(mode, values):
    subprocess.run([java, '-cp', check + '/peer.jar:' + check + '/android-json.jar', 'dev.paperclip.connection.LinkCheckKt', mode], input='\n'.join(values[key] for key in ('host', 'port', 'key')) + '\n', check=True, text=True)
    print(mode, 'passed', flush=True)

try:
    initial = ticket()
    for mode in ('wrong-key', 'truncated', 'overlong', 'not-hello'):
        peer(mode, initial)
    command('hide')
    read_expected('hidden')
    peer('closed', initial)
    command('show')
    current = ticket()
    assert initial['key'] != current['key']
    peer('expired-ticket', initial)
    peer('success', current)
    read_expected('connected')
    read_expected('disconnected')
    command('restart')
    read_expected('restarted')
    resolve = subprocess.Popen(['/usr/bin/dns-sd', '-L', current['service'], '_paperclip._tcp', 'local.'], text=True, stdout=subprocess.PIPE)
    try:
        for line in resolve.stdout:
            m = re.search(r'can be reached at \S+:([0-9]+)', line)
            if m:
                current['port'] = m.group(1)
                break
        else:
            raise AssertionError('Bonjour service was not resolved')
    finally:
        resolve.terminate()
        resolve.wait()
    peer('reconnect', current)
    read_expected('connected')
    read_expected('disconnected')
    for mode in ('file-legacy', 'file-binary', 'empty-chunk', 'oversized-chunk', 'negative-offset', 'invalid-chunk-id'):
        peer(mode, current)
        read_expected('connected')
        read_expected('disconnected')
    expected_file = bytes((i * 17 + 9) % 256 for i in range(965 * 1024))
    for received_file in ('kotlin-legacy.bin', 'kotlin-é.bin'):
        assert (Path(check) / 'Received' / received_file).read_bytes() == expected_file
    command('ble')
    local_ble = dict(current, host='127.0.0.1', port=str(int(server.stdout.readline().strip())))
    peer('ble-overlong', local_ble)
    peer('ble-frames', local_ble)
    peer('ble-payload', local_ble)
    peer('ble-wrong-key', local_ble)
    peer('ble-lan-hint', local_ble)
    peer('ble-proximity', local_ble)
finally:
    server.stdin.close()
    server.wait(timeout=5)
