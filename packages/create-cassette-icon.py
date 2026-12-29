from PIL import Image,ImageDraw
from math import sin,cos,pi
S=4
im=Image.new('RGBA',(512*S,512*S),(0,0,0,0))
d=ImageDraw.Draw(im)
def rr(b,r,fill,outline=None,w=1):d.rounded_rectangle(tuple(round(x*S) for x in b),radius=r*S,fill=fill,outline=outline,width=w*S)
def rect(b,fill):d.rectangle(tuple(round(x*S) for x in b),fill=fill)
def ellipse(b,fill,outline=None,w=1):d.ellipse(tuple(round(x*S) for x in b),fill=fill,outline=outline,width=w*S)
def poly(points,fill):d.polygon([(round(x*S),round(y*S)) for x,y in points],fill=fill)
def line(points,fill,w):d.line([(round(x*S),round(y*S)) for x,y in points],fill=fill,width=w*S,joint='curve')
# unmistakable compact cassette silhouette. No graphics outside its case.
rr((35,102,477,410),35,'#122237','#c2eddc',9)
rr((52,118,460,394),23,'#213a4b')
rr((63,135,450,302),17,'#85ddce')
rect((65,152,448,162),'#d5f7e9')
rect((65,174,448,180),'#1e5e65')
rr((98,191,414,283),18,'#122237','#d5f7e9',5)
rr((200,210,313,265),9,'#1b303d')
# two spools with spoke cutouts and tape window.
for x in (156,356):
    ellipse((x-39,198,x+39,276),'#d7e4cb')
    ellipse((x-27,210,x+27,264),'#263747')
    for i in range(6):
        a=i*pi/3
        poly([(x+cos(a-0.17)*17,237+sin(a-0.17)*17),(x+cos(a-0.11)*30,237+sin(a-0.11)*30),(x+cos(a+0.11)*30,237+sin(a+0.11)*30),(x+cos(a+0.17)*17,237+sin(a+0.17)*17)],'#d7e4cb')
    ellipse((x-12,225,x+12,249),'#b4d7c2')
rr((205,220,307,255),8,'#5d3c49')
line([(208,237),(304,237)],'#aa7a6f',5)
# Classic trapezoidal tape head opening and screw holes inside shell.
poly([(135,390),(162,315),(350,315),(377,390)],'#0c1b2a')
poly([(163,324),(349,324),(367,384),(145,384)],'#355a61')
rr((197,344,315,357),6,'#122237')
for x in (78,434):
    for y in (126,379):
        ellipse((x-6,y-6,x+6,y+6),'#a8b9b2')
        line([(x-3,y),(x+3,y)],'#213a4b',2)
im=im.resize((512,512),Image.Resampling.LANCZOS)
im.save('icon-512.png')
im.resize((192,192),Image.Resampling.LANCZOS).save('icon-192.png')
im.save('CassetteDrop.ico',sizes=[(16,16),(32,32),(48,48),(64,64),(128,128),(256,256)])
