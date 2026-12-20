import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
W,H=5244,2950
root='/home/claude/localsend/docs/offgrid/'
bg=Image.new('RGB',(W,H))
# diagonal gradient, drawn small then scaled
g=Image.new('RGB',(262,148)); px=g.load()
a=(8,20,26); b=(0,96,74)
for y in range(148):
    for x in range(262):
        t=min(1,max(0,(x/262*0.75+y/148*0.25)))
        px[x,y]=tuple(int(a[i]+(b[i]-a[i])*t) for i in range(3))
bg=g.resize((W,H),Image.BICUBIC)
d=ImageDraw.Draw(bg)
F='/usr/share/fonts/opentype/inter/'
bold=ImageFont.truetype(F+'Inter-Bold.otf',300)
semi=ImageFont.truetype(F+'Inter-SemiBold.otf',150)
reg=ImageFont.truetype(F+'Inter-Regular.otf',96)
# safe area for header (21:9) and search (3:2) crops
sx0,sy0,sx1,sy1=(W-4425)//2,(H-2247)//2,(W+4425)//2,(H+2247)//2
icon=Image.open(root+'offgrid-icon-512.png').convert('RGBA').resize((360,360),Image.LANCZOS)
m=Image.new('L',icon.size,0); ImageDraw.Draw(m).rounded_rectangle((0,0,359,359),radius=80,fill=255)
x0=sx0+180; y=sy0+330
bg.paste(icon,(x0,y),m)
d.text((x0,y+430),'Offgrid',font=bold,fill='white')
d.text((x0,y+800),'Chat without internet',font=semi,fill=(37,211,102))
for i,l in enumerate(['Private messaging over local Wi-Fi','or a phone hotspot.','No accounts. No servers. Encrypted.']):
    d.text((x0,y+1060+i*140),l,font=reg,fill=(225,235,232))
def phone(path,h):
    s=Image.open(path).convert('RGB'); w=int(s.width*h/s.height); s=s.resize((w,h),Image.LANCZOS)
    pad=34; r=150
    body=Image.new('RGBA',(w+2*pad,h+2*pad),(0,0,0,0))
    ImageDraw.Draw(body).rounded_rectangle((0,0,w+2*pad-1,h+2*pad-1),radius=r+pad,fill=(18,18,20,255))
    mk=Image.new('L',(w,h),0); ImageDraw.Draw(mk).rounded_rectangle((0,0,w-1,h-1),radius=r,fill=255)
    body.paste(s,(pad,pad),mk)
    return body
shots=root+'screenshots/raw/ios_6.9in_1320x2868/'
p2=phone(shots+'02_chat.png',1900); p1=phone(shots+'01_chats.png',2050)
def shadow(img,pos):
    sh=Image.new('L',bg.size,0); sh.paste(img.split()[3],pos)
    sh=sh.resize((W//4,H//4)).filter(ImageFilter.GaussianBlur(18)).resize((W,H))
    bg.paste(Image.new('RGB',bg.size,(0,0,0)),(0,0),sh.point(lambda v:int(v*0.55)))
    bg.paste(img,pos,img)
cx=sx1-260
pos2=(cx-p2.width, (H-p2.height)//2+70)
pos1=(pos2[0]-p1.width+330, (H-p1.height)//2-40)
shadow(p2,pos2); shadow(p1,pos1)
bg.save(sys.argv[1])
