#!/usr/bin/env python3
"""Build local macOS .app with no package downloads. Run beside Sources and Web."""
import os,platform,sys,subprocess,plistlib,secrets
from pathlib import Path
here=Path(__file__).resolve().parent
os.chdir(here)
version=(here.parents[1]/'VERSION').read_text(encoding='ascii').strip()
build=here/'Build'
build.mkdir(exist_ok=True)
test='--test' in sys.argv
def read(name):
    return Path(name).read_text(encoding='utf8')
def command(*args):
    subprocess.run(list(map(str,args)),check=True)
def render(test=False):
    js=read('Web/domain.js')+'\n'+read('Web/app.js')
    if test: js+='\n'+read('Tests/ui.js')
    return read('Web/page.html').replace('/*CSS*/',read('Web/style.css')).replace('/*JS*/',js).replace('LOCALNONCE',secrets.token_hex(16))
def compile_app(target,test=False):
    command('swiftc','-target',platform.machine()+'-apple-macos14.0','-module-cache-path',build/'cache',*(['-D','TESTING'] if test else ['-O']),*sorted(Path('Sources').glob('*.swift')),*sorted(Path('../shared').glob('*.swift')),'-o',target)
if test:
    compile_app(build/'check',True)
    (build/'test.html').write_text(render(True))
    sys.exit()
app=build/'额度与续费.app'
contents=app/'Contents'
mac=contents/'MacOS'
res=contents/'Resources'
for p in (mac,res):p.mkdir(exist_ok=True,parents=True)
compile_app(mac/'QuotaLocal')
(res/'dashboard.html').write_text(render())
command('swift','-module-cache-path',build/'cache','icon.swift',build)
command('iconutil','--convert','icns',build/'AppIcon.iconset','--output',res/'AppIcon.icns')
with (contents/'Info.plist').open('wb') as f:
    plistlib.dump(dict(CFBundleIdentifier='local.quota.calendar',CFBundleName='额度与续费',
        CFBundleDisplayName='额度与续费',CFBundleExecutable='QuotaLocal',CFBundlePackageType='APPL',
        CFBundleVersion=version,CFBundleShortVersionString=version,CFBundleIconFile='AppIcon',
        LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,CFBundleDevelopmentRegion='zh_CN',
        CFBundleLocalizations=['zh_CN'],NSPrincipalClass='NSApplication',NSQuitAlwaysKeepsWindows=False),f)
command('codesign','--force','--sign','-','--options','runtime',app)
command('codesign','--verify','--strict',app)
print(app)
