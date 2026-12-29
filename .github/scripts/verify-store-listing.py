import os,hashlib,shutil,base64
from pathlib import Path
from PIL import Image

root=Path(os.environ['RUNNER_TEMP'])
source=root/'store-review-fixture'/'test'/'goldens'
out=root/'store-listing-assets'
out.mkdir(exist_ok=False)
names=['01-share','02-custom-theme','03-history','04-credits']
for name in names:
    p=source/f'store-{name}.png'
    with Image.open(p) as im:
        assert im.format=='PNG' and im.size==(1440,900)
        im.verify()
    assert 1024 < p.stat().st_size < 50_000_000
    shutil.copyfile(p,out/f'{name}.png')
# Original project emblem, not a generated logo or screenshot crop.
logo=Path(os.environ['GITHUB_WORKSPACE'])/'dist'/'icon-512.png'
with Image.open(logo) as original:
    assert original.size==(512,512)
    image=original.convert('RGBA')
    assert image.getchannel('A').getextrema()[0]==0
    image.resize((300,300),Image.Resampling.LANCZOS).save(out/'CassetteDrop-Store-300.png')
with Image.open(out/'CassetteDrop-Store-300.png') as im:
    assert im.size==(300,300) and im.mode=='RGBA' and im.getchannel('A').getextrema()[0]==0
(out/'README.txt').write_text('Store listing preparation. Screenshots are actual Flutter widget renders of Windows v0.1.9 Store distribution source 6af572b8d60aba851882148e051cbd4689ebb1ac with Store build flag enabled and verified, disconnected UI, 1440x900. No fabricated peers, marketing overlay, or standalone installer updater. Native Store certification/submission not done. Tile derived from exact original dist/icon-512.png (SHA256 '+ hashlib.sha256(logo.read_bytes()).hexdigest()+').\n')
files=sorted(out.glob('*.png'))
assert len(files)==5
(out/'SHA256SUMS.txt').write_text(''.join(hashlib.sha256(p.read_bytes()).hexdigest()+'  '+p.name+'\n' for p in files))
for p in files:
    data=p.read_bytes()
    print(f'STORE_ASSET {p.name} {len(data)} {hashlib.sha256(data).hexdigest()}')
    # A compact view-only copy for visual QC via action logs; artifact carries
    # original PNGs, not this JPEG.
    with Image.open(p) as im:
        from io import BytesIO
        b=BytesIO()
        im.convert('RGB').resize((min(im.width,1000),round(im.height*min(im.width,1000)/im.width)),Image.Resampling.LANCZOS).save(b,format='JPEG',quality=75)
        encoded=base64.b64encode(b.getvalue()).decode()
        for i in range(0,len(encoded),4000):
            print('STORE_PREVIEW '+p.name+' '+str(i)+' '+encoded[i:i+4000])
