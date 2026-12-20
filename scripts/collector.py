"""Read quota windows and reset card availability from Codex. Python 3.9+."""
import json
import os
import shutil
import subprocess
import sys
import threading
import time

def plan_group(value):
    code = (value or '').lower().replace('_','').replace('-','').replace(' ','')
    if code in ('pro', 'prolite', 'pro100', 'pro200', 'pro500'):
        return 'pro'
    return code if code in ('plus', 'free') else None

def reset_cards(summary):
    """Keep only the count and the earliest confirmed expiry. Never export card IDs."""
    count = summary.get('availableCount') if isinstance(summary, dict) else None
    if type(count) is not int or count < 0:
        return None
    cards = {'count': count}
    rows = summary.get('credits')
    if not count or not isinstance(rows, list):
        return cards
    available = [r for r in rows if isinstance(r, dict) and r.get('status') == 'available']
    # Missing or capped details cannot establish which card expires first.
    if len(available) != count or any('expiresAt' not in r for r in available):
        return cards
    expiry = [r['expiresAt'] for r in available if r['expiresAt'] is not None]
    now = time.time()
    if all(type(t) is int and now < t <= 253402300799 for t in expiry):
        cards['nextExpiry'] = min(expiry, default=None)
    return cards

def read_limits(executable):
    proc = subprocess.Popen([executable, 'app-server', '--listen', 'stdio://'],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.DEVNULL, text=True, encoding='utf-8')
    timeout = threading.Timer(40, proc.kill)
    def send(obj):
        proc.stdin.write(json.dumps(obj) + '\n')
        proc.stdin.flush()

    def result(number):
        for line in proc.stdout:
            msg = json.loads(line)
            if msg.get('id') != number or 'method' in msg:
                continue
            if 'error' in msg:
                err = msg['error']
                raise RuntimeError('Codex RPC %s failed (%s)' % (number, err.get('code')))
            return msg['result']
        raise RuntimeError('Codex closed the connection or timed out')

    timeout.start()
    try:
        send({'id':1, 'method':'initialize', 'params':{'clientInfo':{
            'name':'quota_monitor', 'title':'Quota Monitor', 'version':'1.0.0'}}})
        result(1)
        send({'method':'initialized', 'params':{}})
        send({'id':2, 'method':'account/rateLimits/read',
              'params':{'excludeResetCreditDetails':False}})
        data = result(2)
        by_id = data.get('rateLimitsByLimitId') or {}
        bucket = by_id.get('codex') if by_id else data.get('rateLimits')
        if not bucket or bucket.get('limitId') not in ('codex', None):
            bucket = {}
        plan = plan_group(bucket.get('planType'))
        if not bucket.get('planType'):
            # Some accounts have a plan but no active quota window.
            send({'id':3, 'method':'account/read', 'params':{'refreshToken':False}})
            try:
                plan = plan_group((result(3).get('account') or {}).get('planType'))
            except RuntimeError:
                pass
    finally:
        timeout.cancel()
        try:
            proc.stdin.close()
            proc.wait(timeout=2)
        except (subprocess.TimeoutExpired, BrokenPipeError):
            proc.kill()
            proc.wait()
        proc.stdout.close()
    windows = []
    for key in ('primary','secondary'):
        w = bucket.get(key)
        if not w:
            continue
        used, duration, reset = (w.get(k) for k in ('usedPercent','windowDurationMins','resetsAt'))
        if type(duration) is not int or duration <= 0:
            raise RuntimeError('Quota duration unavailable')
        if type(used) not in (float, int):
            raise RuntimeError('Quota percentage unavailable')
        windows.append({'minutes':duration,'remaining':max(0,min(100,100-used)),
                        'resetsAt':reset if type(reset) is int else None})
    if not windows and plan != 'free':
        raise RuntimeError('No active quota window returned')
    limits = {'windows':windows,'plan':plan}
    if 'rateLimitResetCredits' in data:
        limits['resetCards'] = reset_cards(data['rateLimitResetCredits'])
    return limits

def codex_command():
    cli = os.environ.get('CODEX_BIN') or shutil.which('codex')
    if not cli and sys.platform == 'darwin':
        for name in ('/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex',
                     '/Applications/Codex.app/Contents/Resources/codex'):
            if os.access(name,os.X_OK):
                return name
    if not cli:
        raise RuntimeError('Set CODEX_BIN to the Codex CLI executable')
    return cli

if __name__ == '__main__':
    print(json.dumps(read_limits(codex_command())))
