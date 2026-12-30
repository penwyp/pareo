from pathlib import Path
from html import escape
P=Path(__file__).parent
W,H=1280,840
C={
'light':dict(shell='#F6F6F7',side='#F4F4F6',paper='#FCFCFD',ink='#202124',muted='#62666D',rule='#DADCE1',surface='#F1F3F5',link='#145BBB',blue='#1769D3',sel='#DDEAFE',sub='#E8E9ED'),
'warm':dict(shell='#F6F6F7',side='#F4F4F6',paper='#F5F0E5',ink='#2C2922',muted='#686050',rule='#D8CFBD',surface='#EBE3D3',link='#235B92',blue='#1769D3',sel='#DDEAFE',sub='#E8E9ED'),
'dark':dict(shell='#24262B',side='#212328',paper='#15171B',ink='#E7E9ED',muted='#A5ABB6',rule='#353A43',surface='#22262E',link='#8AB9FF',blue='#559BFF',sel='#30446A',sub='#30343A')
}
class Draw:
 def __init__(self,kind='light',w=1280,h=840):
  self.c=C[kind];self.w=w;self.h=h;self.o=[f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}" role="img">','<title>Pareo native reader concept</title>','<defs><filter id="shadow" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="6" stdDeviation="11" flood-opacity=".15"/></filter></defs>']
 def R(self,x,y,w,h,fill=None,stroke=None,rad=0,filter=None):
  self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rad}" fill="{fill or "none"}"'+(f' stroke="{stroke}" stroke-width="1"' if stroke else '')+'/>')
 def T(self,x,y,s,size=13,color=None,weight=400,anchor='start',mono=False):
  font='SFMono-Regular, Menlo, Noto Sans Mono CJK SC, monospace' if mono else '-apple-system, BlinkMacSystemFont, Noto Sans CJK SC, Arial, sans-serif'
  self.o.append(f'<text x="{x}" y="{y}" font-family="{font}" font-size="{size}" font-weight="{weight}" fill="{color or self.c["ink"]}" text-anchor="{anchor}">{escape(s)}</text>')
 def L(self,x1,y1,x2,y2,color=None,width=1,dash=None):
  self.o.append(f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color or self.c["rule"]}" stroke-width="{width}" stroke-linecap="round"'+(f' stroke-dasharray="{dash}"' if dash else '')+'/>')
 def circle(self,x,y,r,fill,stroke=None):
  self.o.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}"'+(f' stroke="{stroke}"' if stroke else '')+'/>')
 def icon(self,x,y,name,color=None):
  color=color or self.c['muted']
  p={'folder':'M2 5h6l2 2h10v12H2z','sidebar':'M2 4h18v16H2z M8 4v16','back':'M13 5l-7 7 7 7','forward':'M7 5l7 7-7 7','search':'M9 16a6 6 0 1 1 0-12 6 6 0 0 1 0 12 M14 15l6 6','doc':'M5 2h9l4 4v16H5z M14 2v5h4 M8 11h7 M8 15h7','clock':'M11 2a9 9 0 1 0 0 18 9 9 0 0 0 0-18 M11 6v6l4 2','list':'M6 5h14 M6 11h14 M6 17h14 M2 5h1 M2 11h1 M2 17h1','pin':'M8 3h8l-1 5 3 4v2H6v-2l3-4z M12 14v8','expand':'M3 9V3h6 M15 3h6v6 M21 15v6h-6 M9 21H3v-6','close':'M5 5l12 12 M17 5L5 17','dots':'M4 11h1 M10 11h1 M16 11h1','check':'M4 11l5 5 10-11','settings':'M11 2v4 M11 16v4 M2 11h4 M16 11h4 M11 6a5 5 0 1 0 0 10 5 5 0 1 0 0-10','keyboard':'M2 5h20v14H2z M5 9h2 M10 9h2 M15 9h2 M5 13h2 M10 13h7','link':'M8 14l6-6 M5 12l-2 2a4 4 0 0 0 6 6l4-4 M17 10l2-2a4 4 0 0 0-6-6l-4 4','split':'M2 4h20v16H2z M12 4v16','arrow':'M4 12h16 M15 7l5 5-5 5','reader':'M3 4h18v16H3z M6 8h12 M6 12h12 M6 16h8','plus':'M11 4v14 M4 11h14','minus':'M4 11h14','chevdown':'M5 8l6 6 6-6','alert':'M11 2L21 20H1z M11 8v5 M11 16v1','play':'M6 3l14 8-14 8z','info':'M11 1a10 10 0 1 0 0 20 10 10 0 1 0 0-20 M11 9v8 M11 5v1','copy':'M4 5h13v15H4z M8 5V2h13v15h-4','edit':'M3 17l14-14 4 4-14 14H3z M14 6l4 4','lock':'M5 9h14v12H5z M8 9V6a4 4 0 0 1 8 0v3','refresh':'M20 11a9 9 0 1 0-3 7 M20 4v7h-7','fileadd':'M6 2h9l4 4v15H6z M12 10v7 M9 13h6'}
  self.o.append(f'<path d="{p.get(name,p["doc"])}" transform="translate({x} {y}) scale(.78)" stroke="{color}" stroke-width="1.7" fill="none" stroke-linejoin="round" stroke-linecap="round"/>')
 def btn(self,x,y,w,label,active=False,icon=None):
  self.R(x,y,w,30,self.c['blue'] if active else self.c['surface'],None,6)
  if icon:self.icon(x+9,y+6,icon,'white' if active else self.c['muted'])
  self.T(x+w/2+(8 if icon else 0),y+20,label,13,'white' if active else self.c['ink'],500,'middle')
 def badge(self,x,y,w,label,fill=None,color=None):
  self.R(x,y,w,22,fill or self.c['surface'],None,5); self.T(x+w/2,y+15,label,11,color or self.c['muted'],500,'middle')

 def save(self,name,title):
  self.o[1]='<title>'+escape(title)+'</title>'
  (P/(name+'.svg')).write_text('\n'.join(self.o+['</svg>']),encoding='utf-8')
 def shadow(self,x,y,w,h,r=12):
  # restrained shadow geometry for portable vector rendering
  for i in range(9,0,-1):
   self.o.append(f'<rect x="{x-i}" y="{y+i/2}" width="{w+i*2}" height="{h+i}" rx="{r+i/2}" fill="#000000" fill-opacity="{.012+i*.001}"/>')
 def traffic(self,x=20,y=26):
  for j,col in enumerate(['#FF6059','#FFBD2E','#28C840']):self.circle(x+j*20,y,6,col)
 def shell(self,title='resource-metadata.md',path='docs / design',nav=True,edit=False,empty=False,tabs=False):
  w,h=self.w,self.h; self.R(0,0,w,h,self.c['paper']);self.R(0,0,w,53,self.c['shell']);self.L(0,53,w,53);self.traffic()
  if nav and not empty:
   self.icon(91,18,'sidebar');self.icon(125,18,'back');self.icon(154,18,'forward','#A0A3A9' if self.c==C['light'] else self.c['muted'])
  self.T(w/2,32 if not path else 22,title,13,weight=600,anchor='middle')
  if path:self.T(w/2,39,path,10,self.c['muted'],anchor='middle')
  if empty:
   self.btn(w-131,12,111,'打开…',False,'folder')
  else:
   self.icon(w-95,18,'search');self.T(w-38,32,'Aa',15,weight=600,anchor='middle')
  if edit:self.badge(w/2+115,15,74,'未保存','#FCE8C0','#745113')
  if tabs:
   self.R(0,54,w,35,self.c['shell']);self.L(0,89,w,89)
   for i,lab in enumerate(['README.md','resource-metadata.md','incidents.md']):
    x=18+i*(w-70)/3;tw=(w-70)/3
    if i==1:self.R(x+1,57,tw-2,29,self.c['paper'],self.c['rule'],5)
    self.T(x+tw/2,76,lab,12,anchor='middle',weight=600 if i==1 else 400);self.icon(x+9,64,'close',self.c['muted'])
   self.icon(w-30,64,'plus')
 def field(self,x,y,w,text='',focus=False,ico='search',height=32):
  self.R(x,y,w,height,self.c['paper'],self.c['blue'] if focus else self.c['rule'],7)
  if ico:self.icon(x+11,y+8,ico)
  self.T(x+35 if ico else x+12,y+height/2+5,text,13,self.c['ink'] if focus else self.c['muted'])
 def segmented(self,x,y,w,items,selected):
  self.R(x,y,w,30,self.c['sub'],None,7); bw=w/len(items)
  for i,label in enumerate(items):
   if i==selected:self.R(x+i*bw+2,y+2,bw-4,26,self.c['paper'],self.c['rule'],5)
   self.T(x+bw*(i+.5),y+20,label,12,weight=500,anchor='middle')
 def listrow(self,x,y,w,name,subtitle='',ico='doc',selected=False,stamp='',dim=False):
  height=53 if subtitle else 30
  if selected:self.R(x,y,w,height,self.c['sel'],None,6)
  if ico:self.icon(x+10,y+9,ico,self.c['blue'] if selected else self.c['muted'])
  left=x+34 if ico else x+10
  self.T(left,y+21,name,13,self.c['muted'] if dim else self.c['ink'],600 if selected else 400)
  if subtitle:self.T(left,y+39,subtitle,11,self.c['muted'])
  if stamp:self.T(x+w-10,y+20,stamp,11,self.c['muted'],anchor='end')
 def sidebar(self,kind='目录',width=236,top=54):
  self.R(0,top,width,self.h-top,self.c['side']);self.L(width,top,width,self.h)
  self.T(16,top+28,kind,14,weight=650);self.icon(width-29,top+13,'chevdown')
  self.L(14,top+42,width-14,top+42)
  if kind=='目录':
   self.T(18,top+66,'resource-metadata.md',11,self.c['muted'])
   for i,(lab,lev,sel) in enumerate([('资源元数据',0,False),('1 设计目标',1,False),('2 资源关系',1,True),('2.1 识别与映射',2,False),('2.2 对账流程',2,False),('3 数据契约',1,False),('4 验收',1,False)]):
    x=12+lev*14;self.listrow(x,top+80+i*31,width-x-10,lab,ico=None,selected=sel)
   self.T(16,self.h-22,'⌘J 隐藏侧栏',11,self.c['muted'])
  elif kind=='文件':
   self.field(12,top+57,width-24,'过滤文件名')
   for i,(lab,lev,ico,sel) in enumerate([('storage-aiops',0,'folder',False),('docs',1,'folder',False),('design',2,'folder',False),('resource-metadata.md',3,'doc',True),('capacity.md',3,'doc',False),('incidents',2,'folder',False),('README.md',1,'doc',False)]):
    x=10+lev*12;self.listrow(x,top+101+i*31,width-x-8,lab if len(lab)<20 else 'resource-metad…',ico=ico,selected=sel)
   self.L(14,self.h-54,width-14,self.h-54);self.icon(17,self.h-37,'plus');self.T(44,self.h-23,'添加文件夹…',12,self.c['muted'])
  else:
   self.field(12,top+57,width-24,'筛选历史')
   self.T(16,top+110,'今天',11,self.c['muted'],600)
   for i,(n,p,st) in enumerate([('resource-metadata.md','docs / design','刚刚'),('incidents.md','portal / docs','12 分钟前'),('README.md','pareo /','1 小时前')]):
    self.listrow(12,top+122+i*57,width-24,n if len(n)<20 else 'resource-metad…',p,selected=i==0,stamp=st if width>270 else '')
   self.T(16,top+316,'昨天',11,self.c['muted'],600);self.listrow(12,top+328,width-24,'server.log','logs / · 文件已移动',dim=True)
   self.T(16,self.h-22,'清除最近记录…',11,self.c['link'])
 def caption(self,x,y,lab):
  self.T(x,y,lab,11,self.c['muted'],500)
 def para(self,x,y,lines,size=16,step=26):
  for i,s in enumerate(lines):self.T(x,y+i*step,s,size)
 def route(self,x1,y1,x2,y2,c=None):
  import math
  c=c or self.c['muted'];self.L(x1,y1,x2,y2,c,1.5)
  a=math.atan2(y2-y1,x2-x1)
  for t in [a+.52,a-.52]:self.L(x2,y2,x2-8*math.cos(t),y2-8*math.sin(t),c,1.5)
 def graph2(self,x,y,w,h,active=False,selected=False,vertical=False,viewer=False):
  # graph has no idle card header: contents + accessible caption, never all buttons
  if active:self.R(x,y,w,h,self.c['paper'],self.c['blue'],7)
  elif viewer:self.R(x,y,w,h,self.c['paper'],self.c['rule'],6)
  else:self.R(x,y,w,h,self.c['paper'])
  nodefill=self.c['surface'];line=self.c['muted']
  if vertical:
   bw=min(105,(w-32)/3-6); bh=38; py=y+40; cy=y+h*.49
   for i,lab in enumerate(['控制面','集群树','Kubernetes']):
    sx=x+w/6+i*w/3;self.R(sx-bw/2,py,bw,bh,nodefill,self.c['rule'],6);self.T(sx,py+24,lab,13,weight=500,anchor='middle')
    self.route(sx,py+bh,x+w/2,cy-3)
   self.R(x+w/2-64,cy,128,38,self.c['sel'],self.c['blue'],6);self.T(x+w/2,cy+24,'Pod UID',14,weight=600,anchor='middle')
   end=y+h-70;self.route(x+w/2,cy+38,x+w/2,end-3);self.R(x+w/2-64,end,128,38,nodefill,self.c['rule'],6);self.T(x+w/2,end+24,'物理节点',14,anchor='middle')
  else:
   bw=min(148,w*.25);bh=36;src=x+w*.19;mid=x+w*.53;end=x+w*.84;cy=y+h/2;spacing=min(55,h*.25)
   for i,lab in enumerate(['控制面','集群树','Kubernetes']):
    yy=cy+(i-1)*spacing-bh/2
    self.R(src-bw/2,yy,bw,bh,nodefill,self.c['rule'],6);self.T(src,yy+23,lab,14,anchor='middle')
    self.route(src+bw/2,yy+bh/2,mid-bw/2-3,cy,self.c['blue'] if selected else line)
   self.R(mid-bw/2,cy-bh/2,bw,bh,self.c['sel'],self.c['blue'] if selected else self.c['rule'],6)
   self.T(mid,cy+5,'Pod UID',14,weight=600,anchor='middle')
   self.route(mid+bw/2,cy,end-bw/2-3,cy,self.c['blue'] if selected else line)
   self.R(end-bw/2,cy-bh/2,bw,bh,nodefill,self.c['rule'],6);self.T(end,cy+5,'物理节点',14,anchor='middle')
  if active:
   # anchored overlay; no change in document geometry
   xx=x+w-170;self.shadow(xx,y+8,160,34,7);self.R(xx,y+8,160,34,self.c['shell'],self.c['rule'],7)
   for k,ico in enumerate(['pin','expand','copy','dots']):self.icon(xx+13+k*37,y+16,ico)
 def reading(self,left=0,right=None,top=102,wide=820,graph='idle',small=False,search=False):
  right=right or self.w; w=min(wide,right-left-(40 if small else 64));x=left+(right-left-w)/2
  self.T(x,top,'资源元数据',30 if not small else 26,weight=650)
  self.caption(x,top+30,'设计文档  /  资源管理')
  if small:
   self.para(x,top+68,['统一记录逻辑资源、物理承载与引用关系。','证据基于稳定身份，不依赖显示名。'])
   self.T(x,top+143,'2  资源关系',23,weight=650);self.para(x,top+175,['三路来源核对同一个 Pod UID。'])
   gh=240; self.graph2(x,top+194,w,gh,active=graph=='hover',vertical=True)
   self.caption(x,top+194+gh+18,'图 1 · 三路来源汇入同一身份')
  else:
   self.para(x,top+75,['统一记录逻辑资源、物理承载与引用关系。元数据并非为了生成更多列表，','而是让每一次查询、排障和变更都能指向可信的对象。'])
   self.T(x,top+155,'2  资源关系',23,weight=650)
   self.para(x,top+193,['关系必须带稳定身份与时间范围。以下示例将三个独立来源归并到同一个 Pod UID，','再核对它实际运行的物理节点。'])
   self.graph2(x,top+235,w,198,active=graph=='hover')
   self.caption(x,top+454,'图 1  ·  三路来源的身份核验')
   self.T(x,top+496,'2.1  识别与映射',19,weight=650)
   self.para(x,top+527,['引用保留实际命名空间、资源标识与代次；名称相同不等于同一个对象。'])
   if top+560<self.h:
    self.R(x,top+550,w,99,self.c['surface'],None,6)
    self.T(x+14,top+569,'YAML',10,self.c['muted'],600)
    self.T(x+14,top+593,'kind: ResourceRef',14,self.c['link'],mono=True);self.T(x+14,top+615,'namespace: storage',14,self.c['link'],mono=True);self.T(x+14,top+637,'identity: pod-uid',14,self.c['link'],mono=True)
  return x,w
 def after(self,name,title):self.save(name,title)
 def overlay(self,x,y,w,h,kind='panel',rad=12):
  self.shadow(x,y,w,h,rad);self.R(x,y,w,h,self.c['paper'],self.c['rule'],rad)
 def group(self,x,y,w,title,rows):
  self.T(x,y,title,13,weight=650);h=len(rows)*47
  self.R(x,y+13,w,h,self.c['paper'],self.c['rule'],7)
  for i,(lab,sub,val) in enumerate(rows):
   yy=y+13+i*47
   if i:self.L(x+14,yy,x+w-14,yy)
   self.T(x+15,yy+21,lab,13,weight=500)
   if sub:self.T(x+15,yy+37,sub,11,self.c['muted'])
   if val:self.T(x+w-15,yy+28,val,13,self.c['link'] if val.endswith('▾') else self.c['muted'],anchor='end')
  return y+h+49

def normal(kind='light',sidebar=None,**kw):
 d=Draw(kind);d.shell(**kw);left=0
 if sidebar:d.sidebar(sidebar);left=236
 d.reading(left=left)
 return d

def settings(title,active):
 d=normal()
 d.shadow(282,80,716,680);d.R(282,80,716,680,'#FCFCFD','#DADCE1',11);d.R(283,81,714,87,'#F4F4F6',None,10);d.traffic(302,99);d.T(640,104,'Pareo 设置',14,weight=650,anchor='middle')
 for i,(lab,ico) in enumerate([('通用','settings'),('阅读','reader'),('图形','split'),('编辑','edit'),('快捷键','keyboard'),('存储','folder')]):
  x=410+i*82
  if lab==active:d.R(x-27,118,70,46,'#DDEAFE',None,6)
  d.icon(x,125,ico,'#1769D3' if lab==active else d.c['muted']);d.T(x+7,156,lab,11,anchor='middle',weight=500)
 d.L(283,168,997,168);d.T(310,210,title,23,weight=650);return d

# 01 first start: no logo, open panel is the interaction, not a dashboard
d=Draw();d.shell('Pareo','',empty=True);d.T(640,315,'打开一份文档',26,weight=650,anchor='middle');d.T(640,349,'Markdown、文本、日志与 Mermaid。文件保持在原处。',15,d.c['muted'],anchor='middle');d.btn(533,380,214,'打开文档…  ⌘O',True,'folder');d.T(640,440,'打开文件夹…',13,d.c['link'],500,'middle');d.T(640,478,'或直接拖入文件',12,d.c['muted'],anchor='middle');d.after('01-first-open','首次打开，极简空态')
# 02 resume launcher
d=Draw();d.shell('Pareo','',empty=True);d.T(358,134,'继续阅读',30,weight=650);d.T(358,164,'上次打开的文档',13,d.c['muted'])
d.overlay(352,181,576,94,'panel',9);d.icon(373,202,'doc',d.c['blue']);d.T(405,213,'resource-metadata.md',17,weight=650);d.T(405,238,'storage-aiops / docs / design · 2. 资源关系',12,d.c['muted']);d.btn(800,211,108,'继续',True)
d.T(358,323,'最近打开',13,weight=650)
for i,(n,p,ts) in enumerate([('incidents.md','portal / docs / feature-map','12 分钟前'),('README.md','pareo /','1 小时前'),('server.log','workspace / logs','昨天')]):d.listrow(352,337+i*59,576,n,p,stamp=ts)
d.L(352,524,928,524);d.T(358,555,'打开其他文档…  ⌘O',13,d.c['link']);d.T(922,555,'所有历史…',13,d.c['link'],anchor='end');d.after('02-resume','继续上次阅读，无管理首页')
# 03 system open panel schematic
d=normal();d.o.append('<rect width="1280" height="840" fill="#30343A" fill-opacity=".20"/>');d.overlay(218,110,844,610,'panel',10);d.R(219,111,842,55,d.c['shell'],None,9);d.T(640,142,'打开',15,weight=650,anchor='middle')
d.R(219,166,185,494,d.c['side']);d.L(404,166,404,660);d.T(235,195,'位置',11,d.c['muted'],600)
for i,lab in enumerate(['桌面','文稿','下载','storage-aiops','iCloud Drive']):d.listrow(230,209+i*36,162,lab,ico='folder',selected=lab=='storage-aiops')
d.btn(424,178,190,'docs / design ▾');d.field(805,178,235,'搜索')
for i,(n,p) in enumerate([('capacity.md','今天'),('resource-metadata.md','今天'),('incidents.md','昨天'),('service-delivery.md','昨天')]):d.listrow(416,230+i*54,625,n,'Markdown 文档',stamp=p,selected=i==1)
d.L(218,660,1062,660);d.T(236,694,'支持 Markdown、纯文本与 Mermaid',12,d.c['muted']);d.btn(852,674,91,'取消');d.btn(951,674,91,'打开',True);d.after('03-system-open','系统文件选择器，示意非替代')
# 04 default reading, no chrome except 5 actions, no footer
d=normal();d.after('04-reading','默认阅读：单画布')
# 05 outline, view submenu disclosure
d=normal(sidebar='目录');d.after('05-outline','目录侧栏与当前位置')
# 06 file navigation
d=normal(sidebar='文件');d.after('06-files','文件夹导航：真实文件系统')
# 07 history and context menu
d=normal(sidebar='历史');d.overlay(212,395,207,130,'panel',8)
for i,t in enumerate(['重新定位文件…','在 Finder 中显示','从最近记录移除']):d.T(226,423+i*36,t,13)
d.after('07-history','最近记录与失联文件')
# 08 quick open, retains canvas
d=normal(sidebar='目录');d.overlay(315,120,650,373,'panel',12);d.field(331,133,618,'meta',True,height=44)
d.T(340,202,'文件名匹配  ·  当前文件夹 + 最近打开',11,d.c['muted'])
for i,(n,p,t) in enumerate([('resource-metadata.md','storage-aiops / docs / design','↩ 打开'),('metadata.md','storhub / book / contracts',''),('metadata-sync.md','storage-aiops / docs / operations','')]):d.listrow(329,215+i*58,622,n,p,selected=i==0,stamp=t)
d.L(331,399,949,399);d.T(340,426,'↑↓ 选择   ↩ 打开   ⌘↩ 新标签页',12,d.c['muted']);d.T(940,426,'Esc 取消',12,d.c['muted'],anchor='end');d.T(340,466,'只搜索已打开的位置，不扫描整台 Mac。',11,d.c['muted']);d.after('08-quick-open','Quick Open，跨最近与当前目录')
# 09 native tabs
d=Draw();d.shell(tabs=True);d.reading(top=134);d.after('09-tabs','原生标签与文档位置')
# 10 find, floating banner not layout push
d=normal();d.overlay(665,65,585,47,'panel',8);d.field(677,72,356,'资源',True);d.T(1018,93,'3 / 7',12,d.c['muted'],anchor='end');d.btn(1043,73,34,'↑');d.btn(1081,73,34,'↓');d.btn(1121,73,66,'完成');d.icon(1217,80,'close');d.R(230,76,60,37,'#FFDC8C',None,3);d.T(230,102,'资源元数据',30,weight=650)
d.after('10-find','文档内查找，保持锚点')
# 11 no match
d=normal();d.overlay(665,65,585,47,'panel',8);d.field(677,72,356,'unmatched',True);d.T(1019,93,'0 个匹配',12,d.c['muted'],anchor='end');d.btn(1043,73,34,'↑');d.btn(1081,73,34,'↓');d.T(1060,94,'↑',13,'#B5B8BD',anchor='middle');d.T(1098,94,'↓',13,'#B5B8BD',anchor='middle');d.btn(1121,73,66,'完成');d.icon(1217,80,'close');d.after('11-find-empty','零搜索结果，不清除正文')
# 12 appearance in warm paper, menu minimal
d=normal('warm');d.c=C['light'];d.overlay(940,58,326,300,'panel',10);d.T(959,88,'阅读外观',17,weight=650)
for i,(lab,col,ink) in enumerate([('自动','#FCFCFD','#202124'),('素白','#FCFCFD','#202124'),('暖纸','#F5F0E5','#2C2922'),('夜读','#15171B','#E7E9ED')]):
 x=958+i*75;d.R(x,106,67,53,col,'#1769D3' if lab=='暖纸' else '#DADCE1',5);d.T(x+33,139,'Aa',21,ink,600,'middle');d.T(x+33,178,lab,11,d.c['muted'],anchor='middle')
d.L(959,193,1248,193);d.T(959,216,'正文大小',12,weight=600);d.btn(959,230,64,'A−');d.T(1105,250,'16 pt',16,weight=600,anchor='middle');d.btn(1184,230,64,'A+');d.T(959,287,'阅读栏宽',12,weight=600);d.segmented(959,297,289,['阅读','技术','全宽'],0);d.T(959,344,'恢复默认',11,d.c['link']);d.T(1248,344,'仅当前文档',11,d.c['muted'],anchor='end');d.after('12-appearance','Aa 外观与字号即时修改')
# 13 zoom/technical width
d=Draw();d.shell();x=140;w=1000;d.T(x,112,'资源元数据',37,weight=650);d.caption(x,145,'设计文档 / 资源管理');d.para(x,189,['统一记录逻辑资源、物理承载与引用关系。元数据并非为了生成更多列表，','而是让每一次查询、排障和变更都能指向可信的对象。'],20,32);d.T(x,280,'2  资源关系',28,weight=650);d.para(x,322,['关系必须带稳定身份与时间范围。以下示例核对三个独立来源。'],20,32);d.graph2(x,352,w,225);d.caption(x,599,'图 1 · 三路来源的身份核验');d.T(x,653,'2.1  识别与映射',24,weight=650);d.para(x,691,['引用保留实际命名空间、资源标识与代次；名称相同不等于同一个对象。'],20,32);d.overlay(552,742,176,42,'panel',9);d.T(640,769,'正文  20 pt  ·  ⌘0',13,weight=600,anchor='middle');d.after('13-text-zoom','技术宽度和缩放反馈')
# 14 plain/log visible original lines
d=Draw();d.shell('worker.log','logs / 纯文本');d.T(32,82,'UTF-8   ·   10 MiB   ·   软换行关闭',11,d.c['muted']);d.L(0,96,1280,96);d.R(0,97,72,743,d.c['surface'])
logs=['19:00:01.041 INFO   leader elected    resource=shard-03 term=284','19:00:01.084 INFO   snapshot started  job=sync-179 generation=42','19:00:01.332 WARN   slow response     latency_ms=225 client=reader','19:00:02.146 INFO   readback complete samples=20 valid=20','19:00:03.421 INFO   checkpoint committed version=1849']
for i in range(28):
 y=124+i*24
 if i==2:d.R(73,y-17,1207,24,'#FFF2CD')
 d.T(60,y,str(18020+i),12,d.c['muted'],anchor='end',mono=True);d.T(88,y,logs[i%5],13,'#92621F' if i==2 else d.c['ink'],mono=True)
d.after('14-plain-log','大文本 / 日志阅读，不强制 Markdown')
# 15 complex block/table/code; actual local horizontal scroll
d=Draw();d.shell('quota-analysis.md','docs / capacity');x=230;w=820;d.T(x,103,'容量交付与验证',30,weight=650);d.para(x,153,['在实际交付前，保持申请、配额、落位与业务可用量的边界一致。'])
d.T(x,213,'1  分区资源占用',23,weight=650);d.R(x,233,w,169,d.c['paper'],d.c['rule'],6)
headers=['Account','地域','容量','P99','覆盖 / 状态'];cols=[16,250,400,530,660]
for c,t in zip(cols,headers):d.T(x+c,260,t,12,weight=650)
for i,(a,b,c,e,f) in enumerate([('search-prod','广州','12 TiB','18 ms','15/18  待复检'),('media-archive','上海','40 TiB','21 ms','20/20  已验'),('feature-store','北京','8 TiB','46 ms','19/20  缺证')]):
 yy=271+i*42
 if i%2==0:d.R(x+1,yy,w-2,42,d.c['surface'])
 for col,t in zip(cols,[a,b,c,e,f]):d.T(x+col,yy+26,t,13)
d.R(x+210,405,400,4,'#AAB0BA',None,2)
d.T(x,452,'2  执行记录',23,weight=650);d.R(x,473,w,157,d.c['surface'],None,6);d.caption(x+16,497,'YAML');d.icon(x+w-32,481,'copy')
for i,line in enumerate(['operation: expand','resource: account/prod-us-east/collection/12','evidence: https://example.invalid/resource/very-long-identifier-readback','state: verifying']):d.T(x+16,525+i*23,line,14,d.c['link'],mono=True)
d.R(x+210,617,320,4,'#AAB0BA',None,2);d.L(x,662,x,717,d.c['link'],3);d.para(x+14,680,['先核对同一目标的业务读回；作业成功不等于交付。'],16)
d.after('15-rich-blocks','复杂表格、代码、引用，外边界统一')
# 16 hover diagram (exact same main geometry)
d=Draw();d.shell();d.reading(graph='hover');d.after('16-diagram-hover','图形聚焦时才出现局部工具')
# 17 separate diagram: independent window over same reader
d=normal();d.overlay(115,86,1050,666,'panel',10);d.R(116,87,1048,51,d.c['shell'],None,9);d.traffic(136,112);d.T(640,116,'图 1  ·  资源的身份核验',14,weight=650,anchor='middle');d.icon(1127,103,'expand')
d.R(116,138,1048,41,d.c['shell']);d.L(116,179,1164,179);d.btn(143,143,38,'−');d.T(208,163,'100%',13,anchor='middle');d.btn(238,143,38,'+');d.btn(288,143,75,'适宽');d.T(384,163,'作者方向 ▾',12,d.c['muted']);d.icon(1011,148,'pin');d.btn(1041,143,102,'查看源码')
d.R(154,195,970,466,d.c['paper'],d.c['rule'],6)
for i,lab in enumerate(['控制面','集群树','Kubernetes']):
 yy=285+i*100;d.R(216,yy,205,60,d.c['surface'],d.c['rule'],7);d.T(318,yy+37,lab,18,weight=500,anchor='middle');d.route(421,yy+30,537,415,d.c['blue'])
d.R(540,385,205,60,d.c['sel'],d.c['blue'],7);d.T(642,422,'Pod UID',18,weight=650,anchor='middle');d.route(745,415,845,415,d.c['blue']);d.R(848,385,205,60,d.c['surface'],d.c['rule'],7);d.T(950,422,'物理节点',18,weight=500,anchor='middle');d.T(154,696,'已选 Pod UID  ·  3 个上游 / 1 个下游',13,d.c['muted']);d.T(1122,696,'滚动平移 · 双指缩放',12,d.c['muted'],anchor='end');d.after('17-diagram-window','独立矢量查看窗口与节点关系')
# 18 pin wide, widths 760+500 without side
d=Draw('dark');d.shell();d.reading(left=0,right=842,wide=778,small=False);d.R(842,54,438,786,d.c['side']);d.L(842,54,842,840);d.T(862,84,'固定图形',15,weight=650);d.icon(1244,68,'close');d.segmented(861,101,400,['适宽','100%','源码'],0);d.graph2(861,148,400,404,vertical=True,viewer=True,selected=True)
d.T(862,583,'Pod UID',18,weight=650);d.T(862,609,'3 个上游 · 1 个下游',12,d.c['muted']);d.L(862,625,1261,625);d.T(862,652,'上游',11,d.c['muted'],600)
for i,s in enumerate(['控制面','集群树','Kubernetes']):d.T(862,677+i*23,s,13)
d.T(862,764,'下游 · 物理节点',13);d.after('18-pin-inspector','固定图形对照：暗色原生画布')
# 19 graph failed: local explanation
d=Draw();d.shell();x=230;w=820;d.T(x,112,'资源元数据',30,weight=650);d.para(x,159,['如果某张图无法完整布局，保留原始内容及明确的诊断。','其他段落仍能连续阅读，不因单图失败导致白屏。'])
d.T(x,236,'2  资源关系',23,weight=650)
d.R(x,259,w,237,d.c['surface'],d.c['rule'],7);d.icon(x+17,275,'alert','#91621E');d.T(x+47,290,'这张图暂时无法完整显示',14,weight=650);d.T(x+47,313,'无法确认节点引用的边界，已保留 Mermaid 原文。',12,d.c['muted'])
d.L(x+14,329,x+w-14,329);d.T(x+16,353,'flowchart LR',14,d.c['link'],mono=True);d.T(x+16,378,'  A --> 未确认的节点',14,d.c['ink'],mono=True);d.btn(x+16,417,105,'复制源码',False,'copy');d.btn(x+130,417,100,'重新绘制');d.T(x,552,'2.1  识别与映射',19,weight=650);d.para(x,588,['连续阅读仍然可用；图形诊断只属于这个块。']);d.after('19-diagram-fallback','图形诊断不阻断阅读')
# 20 async: placeholder reserves expected height; status top right
d=Draw();d.shell();x=230;d.T(x,102,'资源元数据',30,weight=650);d.para(x,174,['正文已就绪，正在生成靠近当前视口的一张图。']);d.T(x,235,'2  资源关系',23,weight=650);d.R(x,259,820,222,d.c['surface'],None,6);d.circle(640,350,11,d.c['rule']);d.o.append('<path d="M640 339 A11 11 0 0 1 651 350" stroke="#1769D3" stroke-width="3" fill="none" stroke-linecap="round"/>');d.T(640,388,'正在绘制 Mermaid…',13,d.c['muted'],anchor='middle');d.caption(x,503,'图 1 · 渲染未完成');d.T(x,552,'2.1  识别与映射',19,weight=650);d.para(x,586,['后续内容可立即阅读，未完成的图不会反复推开正文。']);d.after('20-diagram-loading','图形加载：保留视觉锚点')
# 21 error opening: keep old content
d=normal();d.overlay(790,64,467,104,'panel',10);d.icon(808,79,'alert','#91621E');d.T(838,94,'无法打开 capacity.md',14,weight=650);d.T(838,117,'文件已移动或无权限。当前文档保持不变。',12,d.c['muted']);d.T(838,148,'重新选择…',13,d.c['link']);d.T(1241,148,'关闭',13,d.c['muted'],anchor='end');d.after('21-open-error','打开失败保留当前文档')
# 22 watcher notification no layout changes
d=normal();d.overlay(923,64,333,51,'panel',8);d.icon(938,81,'check','#337A49');d.T(968,95,'外部修改已重新读取',13,weight=600);d.T(1243,95,'查看更改',12,d.c['link'],anchor='end');d.after('22-reload','原地重读与阅读位置保留')
# 23 source read-only
d=Draw();d.shell();d.R(0,54,1280,38,d.c['shell']);d.L(0,92,1280,92);d.T(20,78,'源文',13,weight=650);d.icon(75,61,'lock');d.T(96,78,'只读',12,d.c['muted']);d.btn(1081,58,92,'开始编辑',False,'edit');d.btn(1180,58,82,'返回阅读')
d.R(0,93,70,747,d.c['surface'])
src=['# 资源元数据','','统一记录逻辑资源、物理承载与引用关系。','','## 2 资源关系','','关系必须带稳定身份与时间范围。','','```mermaid','flowchart LR','  A[控制面] --> D[Pod UID]','  B[集群树] --> D','  C[Kubernetes] --> D','  D --> E[物理节点]','```','','### 2.1 识别与映射','','```yaml','kind: ResourceRef','namespace: storage','identity: pod-uid','```']
for i,s in enumerate(src):
 yy=122+i*27;d.T(57,yy,str(i+1),11,d.c['muted'],anchor='end',mono=True);d.T(90,yy,s,15,d.c['link'] if s.startswith(('#','```')) else d.c['ink'],mono=True)
d.after('23-source','只读源文，无编辑副作用')
# 24 edit split; reading modes now contextual not global
d=Draw();d.shell(edit=True);d.R(0,54,1280,43,d.c['shell']);d.L(0,97,1280,97);d.L(620,97,620,840);d.T(18,79,'源文 · 编辑',13,weight=650);d.badge(125,64,86,'未保存','#FCE8C0','#745113');d.btn(500,60,104,'保存 ⌘S',True);d.T(644,79,'实时原生预览',13,weight=650);d.segmented(1069,60,193,['同步','独立滚动'],0)
d.R(0,98,54,742,d.c['surface'])
for i,s in enumerate(src):
 yy=124+i*27
 if i==11:d.R(55,yy-20,565,26,d.c['sel'])
 d.T(43,yy,str(i+1),11,d.c['muted'],anchor='end',mono=True);d.T(68,yy,s,14,d.c['link'] if s.startswith(('#','```')) else d.c['ink'],mono=True)
d.T(654,143,'资源元数据',30,weight=650);d.para(654,192,['统一记录逻辑资源、物理承载与引用关系。']);d.T(654,250,'2 资源关系',23,weight=650);d.T(654,285,'关系必须带稳定身份与时间范围。',15);d.graph2(654,313,592,198);d.caption(654,532,'图 1 · 三路来源的身份核验');d.T(654,585,'2.1 识别与映射',19,weight=650);d.R(654,610,592,106,d.c['surface'],None,6);d.T(668,636,'YAML',11,d.c['muted']);d.T(668,666,'kind: ResourceRef',14,d.c['link'],mono=True);d.T(668,690,'namespace: storage',14,d.c['link'],mono=True)
d.R(0,814,1280,26,d.c['shell']);d.L(0,814,1280,814);d.T(14,831,'行 12 · 列 21 · UTF-8 · LF',11,d.c['muted']);d.T(1262,831,'预览当前编辑版本',11,d.c['muted'],anchor='end');d.after('24-edit-split','编辑与预览映射，同一文档版本')
# 25 external edit conflict (system sheet)
d=Draw();d.shell(edit=True);d.R(0,54,1280,43,d.c['shell']);d.T(18,79,'源文 · 编辑',13,weight=650);d.R(0,97,70,743,d.c['surface'])
for i,s in enumerate(src):d.T(57,124+i*27,str(i+1),11,d.c['muted'],anchor='end',mono=True);d.T(90,124+i*27,s,15,d.c['ink'],mono=True)
d.o.append('<rect width="1280" height="840" fill="#30343A" fill-opacity=".24"/>');d.overlay(390,54,500,247,'panel',11);d.icon(416,80,'alert','#91621E');d.T(449,95,'磁盘上的文档已被其他程序修改',17,weight=650);d.para(416,135,['你的未保存修改仍保留。重新读取会放弃当前编辑，','另存副本不会覆盖原文件。'],13,22);d.btn(416,195,145,'放弃并重新读取');d.btn(570,195,114,'另存副本…');d.btn(694,195,169,'继续编辑',True);d.T(416,258,'在明确选择前不写入。',11,d.c['muted']);d.after('25-edit-conflict','外部编辑冲突：保留当前草稿')
# 26 close unsaved
d=Draw();d.shell(edit=True);d.reading();d.o.append('<rect width="1280" height="840" fill="#30343A" fill-opacity=".24"/>');d.overlay(397,54,486,221,'panel',11);d.icon(424,82,'doc');d.T(454,98,'保存对文档的更改？',18,weight=650);d.para(423,137,['resource-metadata.md 有未保存的修改。','关闭前请选择如何处理。'],13,22);d.btn(423,196,122,'不保存');d.btn(627,196,105,'取消');d.btn(742,196,114,'保存',True);d.after('26-save-sheet','未保存关闭：系统保存确认')
# 27 compact 560x420 real geometry
d=Draw(w=560,h=420);d.shell('resource-metadata.md','',nav=True);d.reading(top=99,wide=820,small=True);d.R(550,94,4,101,'#B7BAC1',None,2);d.after('27-narrow-reading','560×420 最小窗口阅读')
# 28 narrower than side-by-side, pinned lower pane explicit
d=Draw(w=840,h=640);d.shell('resource-metadata.md','');d.T(32,103,'资源元数据',26,weight=650);d.para(32,146,['统一记录逻辑资源、物理承载与引用关系。']);d.T(32,206,'2 资源关系',23,weight=650);d.para(32,239,['三路来源核对同一个 Pod UID。']);d.L(0,309,840,309,d.c['rule']);d.R(0,310,840,330,d.c['side']);d.T(20,336,'固定图形 · 上下对照',14,weight=650);d.icon(798,320,'close');d.graph2(20,351,800,234,viewer=True,selected=True);d.T(20,613,'适宽  ·  100%  ·  独立查看',12,d.c['muted']);d.after('28-narrow-pin','窄窗图形固定：上下对照')
# 29 focus
d=Draw('dark');d.R(0,0,1280,840,d.c['paper']);d.reading(top=94);d.T(1255,817,'Esc 退出专注',11,d.c['muted'],anchor='end');d.after('29-focus','专注阅读，不显示常驻工具栏')
# 30 settings general
d=settings('通用','通用');y=249
y=d.group(310,y,660,'启动与窗口',[('启动行为','有历史则恢复阅读，无历史直接打开','恢复上一会话 ▾'),('打开同一文件','复用已打开文档，不创建重复标签','复用 ▾'),('多文件打开','使用系统窗口或原生标签页','标签页 ▾')])
y=d.group(310,y,660,'导航',[('默认侧栏','阅读优先，默认隐藏','隐藏 ▾'),('最近文件','按路径和稳定身份去重','100 项 ▾')]);d.after('30-settings-general','设置 / 通用')
# 31 settings reading
d=settings('阅读','阅读');y=249
y=d.group(310,y,660,'排版',[('默认页面主题','跟随系统或固定纸色','跟随系统 ▾'),('正文字体','系统中文 fallback','系统 Sans ▾'),('字号 / 行高','以 16pt / 25pt 为基准','16 pt · 1.55'),('默认栏宽','阅读 820 / 技术 1000 / 全宽','阅读 ▾')])
d.T(310,y,'实时样本',13,weight=650);d.R(310,y+14,660,98,'#F5F0E5','#D8CFBD',7);d.T(328,y+46,'资源元数据',23,'#2C2922',650);d.T(328,y+79,'样本正文、链接与中文行距在同一画布中预览。',16,'#2C2922');d.after('31-settings-reading','设置 / 阅读排版与样本')
# 32 settings diagrams
d=settings('图形','图形');y=249
y=d.group(310,y,660,'显示',[('默认配色','和阅读纸色分别设置','跟随页面 ▾'),('默认布局','仅可证明语义一致时调整','自动阅读 ▾'),('自动适宽','低于可读阈值优先允许平移','保护标签 ▾'),('独立窗口','状态与当前文档绑定','保留位置 ▾')])
y=d.group(310,y,660,'性能',[('图形缓存','按内容、主题、布局和版本命中','32 MiB 内存')]);d.after('32-settings-diagrams','设置 / 图形')
# 33 settings edit
d=settings('编辑（P1）','编辑');y=249
y=d.group(310,y,660,'原文编辑',[('允许显式编辑','默认阅读始终只读','开启 ▾'),('保存方式','不自动覆盖磁盘新版本','手动保存 ▾'),('缩进','仅作用于源文新输入','2 空格 ▾'),('源文件软换行','不修改原文件换行符','开启 ▾')])
y=d.group(310,y,660,'实时预览',[('源文 / 预览同步滚动','按源行与块映射，不按百分比','开启 ▾')]);d.after('33-settings-edit','设置 / 编辑与源文')
# 34 shortcuts, conflict inline 
d=settings('键盘快捷键','快捷键');d.field(310,229,660,'搜索动作 / 键位');d.R(310,275,660,326,d.c['paper'],d.c['rule'],7)
d.T(325,299,'动作',11,d.c['muted'],600);d.T(756,299,'当前快捷键',11,d.c['muted'],600)
for i,(t,key) in enumerate([('打开文档…','⌘O'),('快速打开','⌘K'),('显示或隐藏侧栏','⌘J'),('查找本文档','⌘F'),('阅读模式','⌘1'),('放大正文','⌘+'),('图形独立查看','⌘Return')]):
 yy=312+i*38
 if i==1:d.R(311,yy,658,38,d.c['sel'])
 d.T(325,yy+24,t,13,weight=500 if i==1 else 400);d.R(748,yy+6,128,25,d.c['surface'],d.c['rule'],5);d.T(812,yy+23,key,12,weight=600,anchor='middle')
 if i==1:d.T(952,yy+24,'录制…',12,d.c['link'],anchor='end')
d.R(310,615,660,58,'#FFF3DB',None,6);d.icon(325,630,'alert','#886320');d.T(354,637,'⌘F 已被「查找本文档」使用，不会静默覆盖。',12,'#6E501B',500);d.T(354,655,'取消录制 / 更改另一个组合键',11,'#6E501B')
d.btn(310,695,152,'恢复全部默认');d.T(970,716,'系统保留键不可覆盖',11,d.c['muted'],anchor='end');d.after('34-settings-shortcuts','设置 / 快捷键录制与冲突')
# 35 storage
d=settings('存储与隐私','存储');y=249
y=d.group(310,y,660,'本地数据',[('图形缓存','包含图中文字；只保存在本机','18.4 MiB'),('最近打开','保存路径、位置和打开时间，不保存全文','26 项'),('远程资源','默认不主动加载远程图片或文档','关闭')]);d.btn(310,y,158,'清除图形缓存…');d.btn(480,y,158,'清除最近记录…');d.T(310,y+66,'两项清理互相独立，不删除原始文件。',12,d.c['muted']);d.after('35-settings-storage','设置 / 存储与隐私')
# 36 menu system: shortcut access, no mode bar in reading
d=Draw(w=1280,h=867);d.o.append('<g transform="translate(0 27)">');d.shell();d.reading();d.o.append('</g>');d.R(0,0,1280,27,d.c['shell']);d.L(0,27,1280,27);d.T(20,19,'Pareo',13,weight=650)
for x,s in [(88,'文件'),(145,'编辑'),(202,'显示'),(259,'前往'),(316,'图形'),(373,'窗口'),(430,'帮助')]:d.T(x,19,s,13)
d.R(193,4,50,21,d.c['sel'],None,4);d.T(202,19,'显示',13)
d.overlay(191,27,310,365,'panel',6)
for i,(t,key) in enumerate([('显示侧栏','⌘J'),('阅读模式','⌘1'),('源文模式','⌘2'),('分栏预览','⌘3'),('放大正文','⌘+'),('缩小正文','⌘−'),('实际大小','⌘0'),('阅读外观…',''),('专注阅读','⇧⌘↩'),('进入全屏','⌃⌘F')]):
 y=50+i*32
 if i==1:d.icon(204,y-13,'check',d.c['blue'])
 d.T(228,y,t,13);d.T(484,y,key,12,d.c['muted'],anchor='end')
d.after('36-view-menu','系统菜单：完整命令可发现')
# 37 drag target: actual drop highlight non-layout, documents only
d=normal();d.R(8,61,1264,770,None,d.c['blue'],9);d.o.append('<rect x="8" y="61" width="1264" height="770" rx="9" fill="#1769D3" fill-opacity=".06"/>');d.overlay(461,350,358,124,'panel',12);d.icon(626,367,'fileadd',d.c['blue']);d.T(640,410,'松开以打开 2 份文档',18,weight=650,anchor='middle');d.T(640,442,'在新标签页打开，保留当前文档',12,d.c['muted'],anchor='middle');d.after('37-drop-open','拖入文件，保留当前阅读页')
# 38 empty quick-open query results, panel only
d=normal(sidebar='目录');d.overlay(315,120,650,265,'panel',12);d.field(331,133,618,'resource-not-found',True,height=44);d.T(640,241,'没有匹配的文档',17,weight=650,anchor='middle');d.T(640,269,'检查文件名，或用「打开文档」选择其他位置。',13,d.c['muted'],anchor='middle');d.L(331,306,949,306);d.T(340,340,'打开文档…  ⌘O',12,d.c['link']);d.T(940,340,'Esc 取消',12,d.c['muted'],anchor='end');d.after('38-quick-no-results','Quick Open 无匹配状态')
# 39 folder search scoped and cancellable, one sidebar
d=normal(sidebar='文件');d.R(0,54,236,786,d.c['side']);d.L(236,54,236,840);d.T(16,82,'文件夹查找',14,weight=650);d.icon(207,67,'chevdown');d.field(12,105,212,'ResourceRef',True);d.T(16,157,'storage-aiops / docs',11,d.c['muted']);d.T(16,184,'4 个匹配 · 3 份文件',11,d.c['muted'],600)
for i,(n,p) in enumerate([('resource-metadata.md','2.1 · kind: ResourceRef'),('resource-metadata.md','3 · ResourceRef scope'),('capacity.md','21 · ResourceRef'),('incidents.md','6 · ResourceRef')]):d.listrow(12,201+i*57,212,n if len(n)<20 else 'resource-metad…',p,selected=i==0)
d.T(16,815,'清除搜索',11,d.c['link']);d.R(411,681,99,19,'#FFE6A1',None,2);d.T(362,695,'kind: ResourceRef',14,d.c['link'],mono=True);d.after('39-folder-find','范围内文件夹全文查找，与本文查找分开')
# 40 sidebar source switch, selection doesn't alter doc
d=normal(sidebar='目录');d.overlay(12,94,200,133,'panel',8)
for i,(n,ico) in enumerate([('目录','list'),('文件','folder'),('历史','clock')]):
 yy=105+i*38
 if i==0:d.R(20,yy,184,31,d.c['sel'],None,5)
 d.icon(28,yy+7,ico);d.T(55,yy+21,n,13,weight=500)
 if i==0:d.icon(177,yy+7,'check',d.c['blue'])
d.after('40-sidebar-sources','侧栏来源选择，不重复三个常驻入口')
