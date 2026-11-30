from pathlib import Path
import re,struct
import argparse
parser=argparse.ArgumentParser(description="Build the owned animation-only FBX binary test fixture from the v4 ASCII sample.")
parser.add_argument("--source",type=Path,required=True)
parser.add_argument("--output",type=Path,required=True)
args=parser.parse_args()
s=args.source.read_text()
# Only the owned v4 fixture has the known signed-axis declaration mismatch.
assert 'Creator: "PlayForge Motion Studio ASCII FBX codec 1.0"' in s
s=s.replace('P: "FrontAxisSign", "int", "", "", -1','P: "FrontAxisSign", "int", "", "", 1')
# Test-data conversion only: this serializer is not part of the addon's export API.
token=re.compile(r'\s*(?:;[^\n]*(?:\n|$)|("(?:\\.|[^"\\])*")|([-+]?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?)|([A-Za-z_][A-Za-z_0-9|]*)|([:{}*,]))')
t=[]
for m in token.finditer(s):
 if m.group(1):
  import json;t.append(('s',json.loads(m.group(1))))
 elif m.group(2):t.append(('n',float(m.group(2)) if '.' in m.group(2) or 'e' in m.group(2).lower() else int(m.group(2))))
 elif m.group(3):t.append(('w',m.group(3)))
 elif m.group(4):t.append((m.group(4),m.group(4)))
i=0
def parse(end=False):
 global i
 nodes=[]
 while i<len(t) and t[i][0]!='}':
  name=t[i][1];i+=1
  assert t[i][0]==':';i+=1
  props=[];arr=False
  while i<len(t):
   k,v=t[i]
   if k=='*':arr=True;i+=2;continue
   if k=='{':
    i+=1;children=parse(True);assert t[i][0]=='}';i+=1;break
   if k=='}' or (k=='w' and i+1<len(t) and t[i+1][0]==':'):
    children=[];break
   if k!=',':props.append((k,v))
   i+=1
  else:children=[]
  if arr:
   assert len(children)==1 and children[0][0]=='a'
   nums=[v for k,v in children[0][1]]
   typ='l' if name=='KeyTime' else 'f' if name in ['KeyValueFloat','KeyAttrDataFloat'] else 'i'
   props=[('array',(typ,nums))];children=[]
  if name in ['Model','NodeAttribute','AnimationStack','AnimationLayer','AnimationCurveNode','AnimationCurve'] and len(props)>1 and props[1][0]=='s' and '::' in props[1][1]:
   cls,nm=props[1][1].split('::',1);props[1]=('s',nm+'\x00\x01'+cls)
  nodes.append((name,props,children))
 return nodes
nodes=parse()
def prop(k,v):
 if k=='array':
  typ,nums=v;fmt={'l':'q','f':'f','i':'i'}[typ];data=struct.pack('<'+fmt*len(nums),*nums)
  return typ.encode()+struct.pack('<III',len(nums),0,len(data))+data
 if k=='s':
  b=v.encode();return b'S'+struct.pack('<I',len(b))+b
 if k=='n':return b'L'+struct.pack('<q',v) if isinstance(v,int) else b'D'+struct.pack('<d',v)
 if k=='w':return b'C'+bytes([1 if v in ['T','true'] else 0])
 raise ValueError((k,v))
def emit(node,offset):
 name,props,children=node;name=name.encode();p=b''.join(prop(k,v) for k,v in props)
 size=13+len(name)+len(p);childbytes=b''
 for c in children:
  b=emit(c,offset+size+len(childbytes));childbytes+=b
 if children:childbytes+=bytes(13)
 end=offset+size+len(childbytes)
 return struct.pack('<IIIB',end,len(props),len(p),len(name))+name+p+childbytes
out=b'Kaydara FBX Binary  \x00\x1a\x00'+struct.pack('<I',7400)
for node in nodes:out+=emit(node,len(out))
out+=bytes(13)
p=args.output
p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(out);print(p,len(out))
