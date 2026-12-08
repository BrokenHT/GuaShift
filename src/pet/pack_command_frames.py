"""Build raw DEFLATE frames in WPF's premultiplied BGRA layout."""
from pathlib import Path
import hashlib
import json
import os
import zlib
import numpy as np
from PIL import Image

root=Path(__file__).resolve().parent
target=root/'command-packed'
target.mkdir(exist_ok=True)
def frames():
    for i in range(155):
        for folder,prefix in [('fixed-desk-laugh','laugh'),('upright-laugh','musicLaugh')]:
            yield root/folder/f'{i:03}.png', f'{prefix}{i:03}'
    for i in range(84):
        name=f'wear{i:02}'
        yield root/'grip-wrist-reach'/(name+'.png'),name
    for prefix in ('cmd','cmdMusic'):
        for kind,last in [('think',11),('ok',9),('sad',38),('release',15)]:
            for i in range(1,last+1):
                name=f'{prefix}{kind}{i}'
                yield root/'command-ready'/(name+'.png'),name

manifest=target/'sources.json'
previous=json.loads(manifest.read_text()) if manifest.exists() else {}
digests={}
for source,name in frames():
    out=target/(name+'.frame')
    digests[name]=hashlib.sha256(source.read_bytes()).hexdigest()
    if previous.get(name)==digests[name] and out.exists() and out.stat().st_mtime_ns>=Path(__file__).stat().st_mtime_ns:continue
    with Image.open(source) as im:
        if im.size!=(400,440) or im.mode!='RGBA':raise ValueError(source)
        rgba=np.asarray(im,dtype=np.uint16)
    data=rgba[:,:,[2,1,0,3]].copy()
    data[:,:,:3]=(data[:,:,:3]*data[:,:,3:]+127)//255
    raw=data.astype(np.uint8).tobytes()
    codec=zlib.compressobj(4,wbits=-15)
    tmp=out.with_suffix('.tmp')
    tmp.write_bytes(codec.compress(raw)+codec.flush())
    os.replace(tmp,out)
tmp=manifest.with_suffix('.tmp')
tmp.write_text(json.dumps(digests,sort_keys=True))
os.replace(tmp,manifest)

# Locate the near earcup in the paired renders so music notes follow each command pose.
anchors=[]
for kind,last in [('think',11),('ok',9),('sad',38),('release',15)]:
    for i in range(1,last+1):
        pose=kind+str(i)
        with Image.open(root/'command-ready'/('cmdMusic'+pose+'.png')) as worn, Image.open(root/'command-ready'/('cmd'+pose+'.png')) as bare:
            a=np.asarray(worn,dtype=np.int16)[:200];b=np.asarray(bare,dtype=np.int16)[:200]
            y,x=np.where((a[:,:,3]>220)&(a[:,:,:3].max(axis=2)<110)&(b[:,:,0]-a[:,:,0]>70))
            near=x>=np.quantile(x,.77)
            anchors.append(f'{pose} {int(np.median(x[near]))} {int(np.median(y[near]))}')
(root/'command-ears.txt').write_text('\n'.join(anchors),encoding='ascii')
