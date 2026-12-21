"""Preview local quota, or update this Mac's existing public dashboard issue."""
import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from zoneinfo import ZoneInfo
from collector import codex_command, read_limits

CN = ZoneInfo('Asia/Shanghai')
SOURCE = Path(__file__).resolve().parent
BASE = Path(os.environ.get('QUOTA_ROOT', SOURCE))
VERSION = (SOURCE.parent if SOURCE.name == 'scripts' else SOURCE).joinpath('VERSION').read_text().strip()
UPDATE_STATUS = os.environ.get('QUOTA_UPDATE_STATUS', 'ok')

def computer_name():
    raw = subprocess.check_output(['/usr/sbin/scutil', '--get', 'ComputerName'],
                                  encoding='utf-8', timeout=5)
    clean = ' '.join(raw.split()).replace('@','＠').replace('#','＃')
    if not clean:
        raise RuntimeError('macOS ComputerName is empty')
    return clean[:75]

def render(name, windows):
    if not windows:
        return name + ' ｜ Free ｜ 暂无额度数据'
    lowest = min(w['remaining'] for w in windows)
    color = '🟢' if lowest > 50 else '🟡' if lowest > 20 else '🔴'
    parts = [color + ' ' + name]
    for w in sorted(windows,key=lambda x:x['minutes']):
        minutes, value, reset = w['minutes'], w['remaining'], w['resetsAt']
        cycle = {10080:'本周', 300:'5小时'}.get(minutes, str(minutes)+'分钟')
        date = datetime.fromtimestamp(reset,CN).strftime('%m月%d日 %H:%M')+' 刷新' if reset else '刷新时间待确认'
        parts.extend([f'{cycle}剩余 {value:g}%',date])
    return ' ｜ '.join(parts) + '（北京时间）'

def api(gh, path, method='GET', body=None):
    cmd = [gh, 'api', '--hostname', 'github.com', '--method', method, path]
    env = dict(os.environ,GH_PROMPT_DISABLED='1', GH_NO_UPDATE_NOTIFIER='1')
    data = None
    if body is not None:
        cmd.extend(['--input','-'])
        data=json.dumps(body, ensure_ascii=False)
    res = subprocess.run(cmd, text=True, input=data, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, encoding='utf-8',timeout=28,env=env)
    if res.returncode:
        status = re.search(r'HTTP (\d{3})',res.stderr)
        raise RuntimeError('GitHub '+method+' failed, '+(status[0] if status else 'check GitHub CLI login and network'))
    return json.loads(res.stdout)

def write_json(path, obj):
    temp=path.with_suffix('.tmp')
    temp.write_text(json.dumps(obj,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    temp.replace(path)

def card_text(cards):
    if cards is None:
        return '重置卡待确认'
    count = cards['count']
    if not count:
        return '重置卡 0 张'
    if 'nextExpiry' not in cards:
        expiry = '到期时间待确认'
    elif cards['nextExpiry'] is None:
        expiry = '无到期日'
    else:
        when = datetime.fromtimestamp(cards['nextExpiry'], CN)
        expiry = when.strftime('最近到期 %m月%d日 %H:%M（北京时间）')
    return f'重置卡 {count} 张 ｜ {expiry}'

def public_data(name, windows, plan, resetCards=None):
    data = {'name': name, 'windows': windows, 'version': VERSION, 'updateStatus': UPDATE_STATUS}
    if plan in ('pro','plus','free'):
        data['plan'] = plan
    if resetCards is not None:
        data['resetCards'] = {k:resetCards[k] for k in ('count','nextExpiry') if k in resetCards}
    return data

def publish(data, root):
    path = root / 'public.json'
    board = json.loads(path.read_text(encoding='utf-8'))
    number = int(board['issue'])
    repo = board['repo']
    url = f'https://github.com/{repo}/issues/{number}'
    sent = int(time.time())
    # Avoid duplicate writes just after registration or a quick restart.
    if board.get('published') == data and 0 <= sent - board.get('lastReport', 0) < 870:
        return 'local', url
    body = json.dumps({**data,'reportedAt':sent}, ensure_ascii=False, separators=(',',':'))
    api(str(root/'gh'), f'repos/{repo}/issues/{number}', 'PATCH',
        {'title':data['name'], 'body':body})
    board.update(published=data, lastReport=sent)
    write_json(path, board)
    return 'updated', url

def run_once(sync):
    name = computer_name()
    limits = read_limits(codex_command())
    windows = limits['windows']
    title = render(name, windows) + ' ｜ ' + card_text(limits.get('resetCards'))
    print(title)
    if not sync:
        return
    now = datetime.now(timezone.utc)
    action, url = publish(public_data(name, **limits), BASE)
    print(action, url)
    write_json(BASE/'status.json', {'ok':True,'version':VERSION,'updateStatus':UPDATE_STATUS,'checked':now.isoformat(),'action':action,
                                    'url':url,'title':title})

def attempt(sync):
    try:
        run_once(sync)
        return 0
    except Exception as err:
        message=str(err) if type(err) is RuntimeError else type(err).__name__
        if sync:
            write_json(BASE/'status.json',{'ok':False,'version':VERSION,'updateStatus':UPDATE_STATUS,
                                           'checked':datetime.now(timezone.utc).isoformat(),'error':message})
        print(message,file=sys.stderr)
        # Keep transient service and login errors separate from broken releases.
        transient = isinstance(err, (RuntimeError, OSError, subprocess.SubprocessError))
        return 75 if transient else 1

def main():
    os.umask(0o077)
    arg=argparse.ArgumentParser(description=__doc__)
    arg.add_argument('--sync',action='store_true',help='update the configured public dashboard issue')
    opts=arg.parse_args()
    code = attempt(opts.sync)
    # Trials, rollback checks and legacy launchers must finish in one attempt.
    if code and opts.sync and os.environ.get('QUOTA_SLOT') == 'current':
        time.sleep(30 * 60)
        return attempt(True)
    return code

if __name__=='__main__':
    sys.exit(main())
