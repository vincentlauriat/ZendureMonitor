import json,os,math,random
LA,LO=42.6886,2.87; ky=110574.0; kx=111320*math.cos(math.radians(LA))
g=lambda e,n:dict(lat=LA+n/ky,lon=LO+e/kx)
random.seed(7); B=[];R=[]
def rot(e,n,a,pts):
    c,s=math.cos(math.radians(a)),math.sin(math.radians(a)); return [g(e+x*c-y*s,n+x*s+y*c) for x,y in pts]
def box(e,n,w,d,h,a=0): 
    p=rot(e,n,a,[(-w/2,-d/2),(w/2,-d/2),(w/2,d/2),(-w/2,d/2),(-w/2,-d/2)]); B.append(dict(points=p,height=h))
def ell(e,n,w,d,h,a=0):
    p=rot(e,n,a,[(-w/2,-d/2),(w/2,-d/2),(w/2,0),(0,0),(0,d/2),(-w/2,d/2),(-w/2,-d/2)]); B.append(dict(points=p,height=h))
box(0,0,13,9,6.0)                       # the house
box(-33,-24,24,12,15.0,8)               # small block, south-west
used=[(0,0,13),(-33,-24,22)]
# streets: curve they follow
main=[(x,17+4*math.sin(x/45)) for x in range(-170,171,10)]
south=[(x,-50-5*math.sin(x/60)) for x in range(-170,171,10)]
cross=[(62+6*math.sin(y/50),y) for y in range(-160,161,10)]
west=[(-78-4*math.sin(y/40),y) for y in range(-160,161,10)]
lane=[(62,-100),(20,-104),(-30,-98),(-78,-102)]
def road(p,w,f=False): R.append(dict(points=[g(*q) for q in p],width=w,footpath=f))
road(main,6);road(south,5);road(cross,5);road(west,5);road(lane,3.5);road([(22,15),(24,-8),(20,-30),(22,-50)],1.8,True)
def near(e,n,ps): return min(math.dist((e,n),q) for q in ps)
roads=[main,south,cross,west,lane]
for row,(ps,off) in enumerate([(main,14),(main,-17),(south,14),(south,-14),(lane,-14),(lane,15)]):
    for x in range(-115,116,21):
        base=min(ps,key=lambda q:abs(q[0]-x))[1]; e=x+random.uniform(-3,3); n=base+off+random.uniform(-2,2)
        if math.hypot(e,n)>118 or any(math.dist((e,n),u[:2])<u[2]+5 for u in used) or any(near(e,n,r)<9.5 for r in roads): continue
        w,d=random.uniform(9,14),random.uniform(8,10); h=random.choice([3.5,5.5,6,6,6.5,8]); (ell if random.random()<.35 else box)(e,n,w,d if d else 9,h,random.uniform(-6,6)); used.append((e,n,11))
        if random.random()<.35: box(e+w/2+4,n-5,4,5,2.6)
d=os.path.expanduser('~/Library/Application Support/ZendurePreview/sunroad/'); os.makedirs(d,exist_ok=True)
for f in os.listdir(d): os.remove(d+f)
json.dump(dict(buildings=B,roads=R),open(d+'%.4f_%.4f_v2.json'%(LA,LO),'w')); print(len(B),len(R))
