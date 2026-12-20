"""Prepare or start one macOS LaunchAgent for a confirmed GitHub account."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import time
import shutil
import subprocess
import sys
from monitor import api, write_json, computer_name, public_data
from collector import codex_command, read_limits

LABEL='local.chatgpt.quota-monitor'
ROOT=Path.home()/'Library'/'Application Support'/'ChatGPTQuotaMonitor'
PLIST=Path.home()/'Library'/'LaunchAgents'/(LABEL+'.plist')
SRC=Path(__file__).resolve().parent
UID='gui/'+str(os.getuid())

def agent(root):
    # launchd does not load the user's shell startup files.
    codex = shutil.which(codex_command())
    if not codex:
        sys.exit('Codex CLI not found. Check CODEX_BIN.')
    codex = os.path.abspath(codex)
    search_path = os.path.dirname(codex) + ':/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin'
    return {'Label':LABEL,'ProgramArguments':[sys.executable,'-B',str(root/'monitor.py'),'--sync'],
            'WorkingDirectory':str(root),'RunAtLoad':True,'StartInterval':3600,
            'ProcessType':'Background','LimitLoadToSessionType':'Aqua','ExitTimeOut':12,
            'EnvironmentVariables':{'PATH':search_path,'CODEX_BIN':codex,
                                    'LANG':'en_US.UTF-8','GH_PROMPT_DISABLED':'1','GH_NO_UPDATE_NOTIFIER':'1'}}

def install(repo, user, gh):
    if not re.fullmatch(r'[A-Za-z0-9-]+/[A-Za-z0-9_.-]+',repo) or not gh or not user:
        sys.exit('Specify --repo owner/repo and --login USER. Install gh or supply --gh /path/to/gh.')
    if api(gh,'user')['login'].casefold()!=user.casefold():
        sys.exit('Wrong GitHub account')
    info=api(gh,'repos/'+repo)
    if info.get('private')!=False or info.get('visibility')!='public' or info['full_name'].casefold()!=repo.casefold() or not info.get('has_issues'):
        sys.exit('Public repository with Issues required')
    if not info.get('permissions', {}).get('push'):
        sys.exit('Dashboard write access is required.')
    if PLIST.exists() or ROOT.exists():
        sys.exit('Monitor is already staged. No files changed.')
    ROOT.mkdir(mode=0o700,parents=True)
    for f in ['monitor.py','collector.py']:
        shutil.copyfile(SRC/f,ROOT/f)
    shutil.copy2(gh,ROOT/'gh')
    write_json(ROOT/'public.json',{'repo':repo,'login':user})
    print('Local files prepared. Run register once to publish this device.')

def register():
    path = ROOT/'public.json'
    board = json.loads(path.read_text())
    if board.get('issue'):
        sys.exit('Already registered. No new issue created.')
    gh, repo = str(ROOT/'gh'), board['repo']
    if api(gh,'user')['login'].casefold() != board['login'].casefold():
        sys.exit('Wrong GitHub account')
    if not api(gh,'repos/'+repo)['permissions'].get('push'):
        sys.exit('Dashboard write access is required.')
    limits = read_limits(codex_command())
    data = public_data(computer_name(), **limits)
    sent = int(time.time())
    body = json.dumps({**data,'reportedAt':sent},ensure_ascii=False,separators=(',',':'))
    item = api(gh,'repos/'+repo+'/issues','POST',
               {'title':data['name'],'body':body,'labels':['quota']})
    board.update(issue=item['number'], published=data, lastReport=sent)
    write_json(path,board)
    print(item['html_url'])

def update():
    """Upgrade the existing agent without registering another issue."""
    path = ROOT/'public.json'
    if not path.is_file() or not json.loads(path.read_text()).get('issue'):
        sys.exit('No registered device found.')
    for name in ('collector.py', 'monitor.py'):
        temp = ROOT/(name+'.new')
        shutil.copyfile(SRC/name, temp)
        temp.replace(ROOT/name)
    subprocess.run([sys.executable,'-B',str(ROOT/'monitor.py'),'--sync'],check=True)

def start():
    if PLIST.exists():
        sys.exit('Existing launch agent. No files changed.')
    if not (ROOT/'public.json').is_file() or not json.loads((ROOT/'public.json').read_text()).get('issue'):
        sys.exit('Register this device first.')
    config = agent(ROOT)
    PLIST.parent.mkdir(parents=True,exist_ok=True)
    with PLIST.open('xb') as fp:
        plistlib.dump(config,fp)
    subprocess.run(['/usr/bin/plutil','-lint',str(PLIST)],check=True)
    subprocess.run(['/bin/launchctl','bootstrap',UID,str(PLIST)],check=True)

if __name__=='__main__':
    os.umask(0o077)
    p=argparse.ArgumentParser()
    p.add_argument('mode',choices=['install','register','start','update','test-plist'])
    p.add_argument('--gh',default=shutil.which('gh'))
    p.add_argument('--repo',default='')
    p.add_argument('--login',default='')
    a=p.parse_args()
    if a.mode=='install':
        install(a.repo,a.login,a.gh)
    elif a.mode=='register':
        register()
    elif a.mode=='update':
        update()
    elif a.mode=='start':
        start()
    elif a.mode=='test-plist':
        sys.stdout.buffer.write(plistlib.dumps(agent(ROOT)))
