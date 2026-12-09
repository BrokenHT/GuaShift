"""Cross-build the Apple Silicon AppKit application and macOS Installer package."""
from pathlib import Path
import argparse
import os
import plistlib
import shutil
import struct
import subprocess

from PIL import Image

dist=Path(__file__).resolve().parent
pet=dist.parent
build=dist/'build'
tools=Path(os.environ.get('NAIWA_BUILD_TOOLS',dist/'tools'))
parser=argparse.ArgumentParser()
parser.add_argument('--sdk',required=True,type=Path)
args=parser.parse_args()
sdk=args.sdk.resolve()
payload=build/'payload'
app=payload/'奶蛙桌宠 AI 试用.app'
contents=app/'Contents'
resources=contents/'Resources'
frames=resources/'frames'
bin_dir=contents/'MacOS'
frames.mkdir(parents=True,exist_ok=True)
bin_dir.mkdir(parents=True,exist_ok=True)
package=pet.parents[1]/'outputs/安装包/奶蛙桌宠-macOS-AppleSilicon-arm64.pkg'
package.parent.mkdir(parents=True,exist_ok=True)

def compile_arch(target):
    out=build/('pet-'+target)
    command=[tools/'zig/ziglang/zig.exe','cc','-target',target+'-macos.14.2','-isysroot',sdk,
             '-F'+str(sdk/'System/Library/Frameworks'),'-isystem',sdk/'usr/include','-L'+str(sdk/'usr/lib'),
             '-Os','-fobjc-arc','-fblocks','-Wl,-headerpad,0x1000',*(dist/'mac'/name for name in ('Pet.m','Commands.m','Music.m','Agent.m','Organizer.m','WebResearch.m','ChatShelf.m')),
             '-framework','Cocoa','-framework','ServiceManagement','-framework','ApplicationServices',
             '-framework','CoreAudio','-framework','Security','-framework','QuartzCore','-lsqlite3','-lobjc','-o',out]
    with (build/(target+'.log')).open('w') as log:
        subprocess.run(command,stdout=log,stderr=subprocess.STDOUT,check=True)
    return out.read_bytes()

image=compile_arch('aarch64')
assert struct.unpack_from('<II',image)==(0xfeedfacf,0x0100000c)
(bin_dir/'NaiwaPet').write_bytes(image)

info=dict(CFBundleName='奶蛙桌宠',CFBundleDisplayName='奶蛙桌宠 AI 试用',CFBundleIdentifier='app.naiwa.keyboardpet.agenttrial',
          NSAppTransportSecurity={'NSAllowsLocalNetworking':True},CFBundleExecutable='NaiwaPet',CFBundlePackageType='APPL',CFBundleInfoDictionaryVersion='6.0',
          CFBundleShortVersionString='1.1.13',CFBundleVersion='15',CFBundleIconFile='Naiwa.icns',
          CFBundleDevelopmentRegion='zh_CN',LSMinimumSystemVersion='14.2',LSUIElement=True,
          LSMultipleInstancesProhibited=True,LSRequiresNativeExecution=True,NSHighResolutionCapable=True,
          NSAppleEventsUsageDescription='仅在你确认关机指令后，奶蛙才请求系统执行关机。')
(contents/'Info.plist').write_bytes(plistlib.dumps(info))
with Image.open(pet/'frog.png') as icon:
    icon.save(resources/'Naiwa.icns',format='ICNS')
for name in ('agent-catalog.json','frog.png','tap.wav','step-laugh.wav','frog-hit.bin','music-anchors.txt','command-ears.txt'):
    shutil.copyfile(pet/name,resources/name)

def put(folder,source,name):
    shutil.copyfile(pet/folder/(source+'.png'),frames/(name+'.png'))

for g in range(16):
    for b in range(6):
        if g<11:put('tiles',f'H{g}_{b}',f'H{g}_{b}')
        put('upright-heads',f'musicH{g}_{b}',f'musicH{g}_{b}')
for side in 'LR':
    put('tiles',side+'rest',side+'rest')
    for digit in range(4):
        for i in range(1,10):put('tiles',f'{side}{digit}_{i}',f'{side}{digit}_{i}')
for i in range(155):
    put('fixed-desk-laugh',f'{i:03}',f'laugh{i:03}')
    put('upright-laugh',f'{i:03}',f'musicLaugh{i:03}')
for i in range(84):put('grip-wrist-reach',f'wear{i:02}',f'wear{i:02}')
for prefix in ('cmd','cmdMusic'):
    for action,n in [('think',11),('release',15),('ok',9),('sad',38)]:
        for i in range(1,n+1):put('command-ready',f'{prefix}{action}{i}',f'{prefix}{action}{i}')
assert len(list(frames.glob('*.png')))==776
sign=next((tools/'sign').rglob('rcodesign.exe'))
subprocess.run([sign,'sign',app],check=True)
component=build/'NaiwaComponent.pkg'
subprocess.run([tools/'pkg/macospkg.exe','build',payload,component,'--identifier','app.naiwa.keyboardpet.agenttrial.pkg',
                '--version','1.1.13','--install-location','/Applications','--min-os-version','14.2',
                '--executable',r'/Contents/MacOS/NaiwaPet$'],check=True)
subprocess.run([tools/'pkg/macospkg.exe','product',package,'--package',component,
                '--host-architectures','arm64','--min-os-version','14.2',
                '--identifier','app.naiwa.keyboardpet.agenttrial.installer','--version','1.1.13','--title','奶蛙桌宠'],check=True)
print(package)
