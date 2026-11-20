#!/usr/bin/env python3
from pathlib import Path
from fractions import Fraction as F
import importlib.util,sys,json,hashlib,time
sys.dont_write_bytecode=True
root=Path(__file__).resolve().parents[2]
source=root/'magma/scripts/certified-volume.py'
spec=importlib.util.spec_from_file_location('volume_under_review',source)
v=importlib.util.module_from_spec(spec);spec.loader.exec_module(v)
sha=hashlib.sha256(source.read_bytes()).hexdigest()
def atan_interval(x,n=140):
 assert 0<x<1
 a=sum(((-1)**k*x**(2*k+1)/F(2*k+1) for k in range(n)),F(0))
 b=a+(-1)**n*x**(2*n+1)/F(2*n+1)
 return min(a,b),max(a,b)
a,b=atan_interval(F(1,5));c,d=atan_interval(F(1,239));pi=(16*a-4*d,16*b-4*c)
a,b=atan_interval(F(4,5));compact=(pi[0]/2-2*b,pi[1]/2-2*a)
mixed=atan_interval(F(3,4));square=(4*compact[0],4*compact[1])
I=[[1,0],[0,1]];tri=[[0,0],['3/5',0],[0,'3/5']]
cases=[
 ('compact-right-isosceles',I,tri,'1/20',compact),
 ('compact-diamond-with-redundant-points',I,[['3/5',0],[0,'3/5'],['-3/5',0],[0,'-3/5'],[0,0],['3/10','3/10']],'1/10',square),
 ('mixed-right',I,[[0,0],[1,0],[0,'3/5']],'1/4',mixed),
 ('non-diagonal-weighted',[[4,2],[2,2]],[[0,0],['3/10',0],['-3/10','3/5']],'1/20',compact),
 ('ideal-triangle',I,[[1,0],[-1,0],[0,1]],'1/2',pi),
]
results=[]
for name,D,V,tol,exact in cases:
 t=time.monotonic();r=v.certified_volume(D,V,tol,max_boxes=100000)
 assert r['lower']<=exact[0]<=exact[1]<=r['upper'],(name,r['lower'],exact,r['upper'])
 assert r['width']<=F(tol)
 results.append({'name':name,'pass':True,'lower':str(r['lower']),'upper':str(r['upper']),'boxes':r['boxes_evaluated'],'seconds':time.monotonic()-t,'independent_area_formula':{'compact-right-isosceles':'pi/2-2atan(4/5)','compact-diamond-with-redundant-points':'2pi-8atan(4/5)','mixed-right':'atan(3/4)','non-diagonal-weighted':'pi/2-2atan(4/5)','ideal-triangle':'pi'}[name]})
 print(name,'PASS',r['boxes_evaluated'],time.monotonic()-t,flush=True)
reject=[('indefinite',[[1,0],[0,-1]],tri,'1'),('nonsymmetric',[[1,1],[0,1]],tri,'1'),('degenerate',[[1,0],[0,0]],tri,'1'),('outside',I,[[0,0],[2,0],[0,1]],'1'),('flat-hull',I,[[0,0],['1/2',0],[1,0]],'1'),('dimension-one',[[1]],[[0],[1]],'1'),('float-input',I,[[0,0],[0.5,0],[0,'1/2']],'1'),('boolean-input',I,[[False,0],['1/2',0],[0,'1/2']],'1'),('nonpositive-tolerance',I,tri,'0')]
for name,D,V,tol in reject:
 try:v.certified_volume(D,V,tol,max_boxes=10)
 except ValueError:results.append({'name':name,'rejected':True})
 else:raise AssertionError(name)
try:v.certified_volume(I,tri,'1/1000',max_boxes=1)
except RuntimeError as e:assert 'Incomplete' in str(e);results.append({'name':'resource-stop','incomplete':True})
else:raise AssertionError('resource stop did not fire')
assert v.from_rays([[2,2,0],[3,-3,0],[5,0,5]])==[(F(1),F(0)),(F(-1),F(0)),(F(0),F(1))]
for bad in [[[0,1,0]],[[-1,1,0]]]:
 try:v.from_rays(bad)
 except ValueError:pass
 else:raise AssertionError('bad future ray')
# A coarse 3D certificate: independent four-tetrahedron formula is4Catalan.
cat=sum((F((-1)**k,(2*k+1)**2) for k in range(400)),F(0));catnext=cat+F(1,801**2)
V3=[[int(j==i)*sg for j in range(3)] for i in range(3) for sg in [-1,1]]
t=time.monotonic()
try:
 r=v.certified_volume([[1,0,0],[0,1,0],[0,0,1]],V3,'16',max_boxes=10000)
 assert r['lower']<=4*cat<=4*catnext<=r['upper'];assert r['width']<=16
 results.append({'name':'ideal-octahedron','pass':True,'boxes':r['boxes_evaluated'],'seconds':time.monotonic()-t,'independent_area_formula':'4 Catalan via4ideal tetrahedra'})
 print('octahedron PASS',r['boxes_evaluated'],flush=True)
except RuntimeError:
 results.append({'name':'ideal-octahedron','resource_incomplete':True,'seconds':time.monotonic()-t})
 print('octahedron resource incomplete',flush=True)
assert hashlib.sha256(source.read_bytes()).hexdigest()==sha
assert not any(x.get('resource_incomplete', False) for x in results)
print('ALL COMPLETED CHECKS PASS',sha,flush=True)
