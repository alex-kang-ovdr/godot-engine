varying vec3 vNormal;
varying vec3 address;
varying vec3 local;
varying vec4 paint;
varying vec2 info;
varying vec4 aspectPose;
varying vec4 surface;
varying float sky;

void vertex(){
 float camera_yaw=atan(MODELVIEW_MATRIX[2].x,MODELVIEW_MATRIX[2].z);
 // glTF TEXCOORD_2/3 carry baked directional light, 4/5 keep the centered
 // rest position independent of the skinned, ground-aligned VERTEX.
 vec3 p=CUSTOM1.xyz;
 float g=round(UV.x);
 float id=g;
 if(g==27.0||g==28.0)id=0.0;
 else if(g==13.0)id=5.0;
 else if(g==14.0||g==20.0||(g>=23.0&&g<=26.0))id=4.0;
 else if(g==22.0)id=8.0;
 else if(g>=15.0)id=1.0;
 local=vec3(p.x,0.88-p.y,p.z)*1000.0;
 address=p*1000.0;
 surface=vec4(g,0.0,0.0,0.0);
 paint=vec4(COLOR.rgb,round(UV.y));
 info=vec2(COLOR.w,id);
 aspectPose=vec4(cos(camera_yaw),-sin(camera_yaw),1.0,0.0);
 float phase=-camera_yaw-0.47;
 vec2 ph=vec2(sin(phase),cos(phase));
 vec4 weights=max(vec4(0.0),vec4(ph.y,ph.x,-ph.y,-ph.x));
 sky=dot(weights*weights,CUSTOM0);
 if(id==5.0) VERTEX.y-=0.105*p.z*smoothstep(1.435,1.62,local.y*0.001);
 mat3 rot=mat3(MODELVIEW_MATRIX);
 vNormal=normalize(rot*NORMAL);
 if(id==4.0||g==15.0||g==16.0||g==21.0){
  float lane=UV2.x;
  float encoded=UV2.y;
  vec2 octa=vec2(mod(encoded,512.0),mod(floor(encoded/512.0),512.0))/255.5-1.0;
  vec3 fibre=vec3(octa.x,abs(octa.x)+abs(octa.y)-1.0,octa.y);
  if(fibre.y>0.0)fibre.xz=(1.0-abs(fibre.zx))*sign(fibre.xz);
  aspectPose.z=max(0.28,exp2(floor(encoded/262144.0)*0.125)-1.0);
  address=rot*normalize(fibre);
  surface.yzw=vec3(mod(lane,1024.0)/1023.0,mod(floor(lane/1024.0),256.0)/255.0,floor(lane/262144.0)/64.0);
 }
 if(id==2.0){
  float side=sign(local.x+0.01);
  float axis=side<0.0?-54.0:37.0;
  vec3 socketN=normalize(vec3((local.x+8.0)/178.0+(local.x-axis)*0.009,(222.0-local.y)*0.006,1.0));
  aspectPose.z=(rot*socketN).z;
  vec2 d=vec2(local.x-axis,local.y-(222.0-(axis+11.0)*0.228));
  surface=vec4(rot*normalize(vec3(0.15*side+0.033*d.x,-0.031*d.y,1.0)),0.0);
 }
}
float bell(float x){return exp(-x*x);}
vec3 normalColor(vec3 n){return 0.5+0.5*(n.z>=0.0?n:-n);}
vec3 srgbToLinear(vec3 c){
 c=max(c,vec3(0.0));
 return mix(c/12.92,pow((c+0.055)/1.055,vec3(2.4)),step(vec3(0.04045),c));
}
float stripLight(vec3 r,vec3 axis,float size){
 float d=dot(r,normalize(axis));
 return smoothstep(0.0,0.7,r.y+0.5)*bell(d/size);
}
float pattern(vec3 p){
 return 0.5*sin(p.x+0.42*sin(p.z*1.23))*sin(p.y-0.7*p.z)
       +0.32*sin(0.67*p.x+1.5*p.z+2.3)*cos(0.92*p.y+p.z)
       +0.18*sin(0.76*p.z+1.11*p.y)*sin(p.x*1.12+p.z);
}
vec3 unit3(vec3 v){return v*inversesqrt(max(1.0e-15,dot(v,v)));}
vec4 petalHair(vec3 N, vec3 T, float shadow, float pixel) {
  float x=local.x, h=local.y, z=local.z;
  float g=surface.x, u=2.0*surface.y-1.0, v=surface.z;
  float span=aspectPose.z, seed=surface.w;
  float left=1.0-smoothstep(-36.0,22.0,x);
  float crown=1.0-smoothstep(153.0,233.0,h);
  float broad=smoothstep(1.0,8.0,span);
  float rootHeight=72.6+0.103*(x+44.0)+0.00372*(x+44.0)*(x+44.0);
  float root=1.0-smoothstep(rootHeight-2.5,rootHeight+2.6,h);
  float side=smoothstep(68.0,136.0,abs(x+12.0));
  float ao=clamp(0.74*info.x+0.26*sky,0.0,1.0);
  vec3 nc_light=unit3(vec3(-0.46,0.61,0.774));
  float direct=dot(N,nc_light);
  float roll=smoothstep(-0.45,1.0,direct);
  float lip=smoothstep(0.74,1.01,abs(u));
  float scatter=bell((dot(T,unit3(nc_light+vec3(0.0,0.0,1.0)))+0.065)/0.31);
  float tip=smoothstep(0.583,0.964,v);
  float inner=smoothstep(37.0,88.0,z);
  float warmTip=(1.0-crown)*smoothstep(223.0,420.0,h);
  float seam=0.5*(1.0-smoothstep(0.13,0.48,abs(N.z)))+0.5*lip;
  vec3 blush=vec3(0.904,0.615,0.688)+vec3(0.013,0.016,0.009)*warmTip;
  float turn=smoothstep(0.02,0.62,-aspectPose.y);
  float away=smoothstep(0.07,0.8,aspectPose.y);
  float diffuse=0.45*(roll-0.67)+0.44*(ao-0.49)+0.11*(scatter-0.50);
  float shelter=0.62*shadow+0.21*(1.0-smoothstep(0.04,0.39,ao))+0.17*seam;
  blush+=mix(vec3(0.092,0.129,0.092),vec3(0.052,0.067,0.055),crown)*diffuse;
  blush-=vec3(0.10,0.157,0.127)*shelter*(1.0-0.57*crown);
  blush+=vec3(0.017,0.024,0.019)*(seed-0.5)*broad;
  blush-=vec3(0.030,0.052,0.042)*side*(1.0-0.74*roll);
  blush-=vec3(0.073,0.110,0.095)*seam*(0.64+0.36*tip)*broad;
  blush+=vec3(0.011,0.016,0.013)*bell((u+0.2)/0.54)*broad;
  blush=mix(blush,vec3(0.648,0.371,0.455)+0.026*(roll-0.5),root*(1.0-0.49*side));
  float part=bell((x+54.0+0.76*(h-75.0))/(1.48+3.0*bell((h-72.0)/6.0)))*bell((h-77.0)/13.0);
  blush-=vec3(0.185,0.186,0.155)*part;
  float taper=bell((h-72.0)/5.8)*bell((x+55.0+0.65*(h-69.0))/8.0);
  blush-=taper*vec3(0.104,0.079,0.066);
  float AA=clamp(pixel*0.57,0.4,3.2);
  float incline=smoothstep(0.015,0.143,-aspectPose.w);
  float arc=128.07-0.305*x-0.00335*x*x-8.65*smoothstep(-26.0,17.0,x);
  arc+=turn*(-1.45+22.0*smoothstep(33.0,133.0,-x))-away*(2.4+4.1*bell((x+34.0)/36.0));
  arc+=incline*(-1.6+0.022*(x+24.0));
  arc+=turn*(8.0+0.46*(x+26.0))*bell((x+26.0)/90.0)*incline;
  float axis=x+0.14*(h-132.0)-6.8+13.0*incline-29.0*clamp(2.25*aspectPose.y,-0.69,0.46);
  float tooth=0.56+0.28*sin(0.31*axis-0.21)+0.24*sin(0.68*axis+0.35)+0.19*cos(1.26*axis+0.37);
  float d=abs(h-arc-1.34*sin(0.162*x)+0.67*cos(0.71*x));
  float width=2.29+3.68*tooth;
  float band=1.0-smoothstep(width-AA,width+1.35+AA,d);
  float flash=bell((axis+29.0)/10.1);
  float off=bell((axis-18.0)/21.5);
  float lustre=0.204+0.505*tooth+0.676*flash+0.645*off+0.13*bell((x+110.0)/17.0)+0.14*turn;
  float notch=mix(0.26+0.74*smoothstep(0.19,0.62,tooth),1.0,flash);
  float mid=abs(axis+29.0);
  float peak=4.87+2.3*min(1.0,mid*mid/27.0);
  float petal=1.0-smoothstep(peak-AA,peak+1.54+AA,abs(h-arc-0.43*cos(0.49*x)));
  float strength=mix(band*clamp(lustre,0.0,1.0)*notch,petal,1.0-smoothstep(4.3,8.0,mid));
  strength+=0.118*bell(d/9.2)*smoothstep(-78.0,-21.0,axis)*(1.0-smoothstep(12.0,51.0,axis));
  strength*=(1.0-smoothstep(39.0,68.0,x))*(0.79+0.21*scatter)*(0.88+0.12*roll);
  strength*=1.0-0.29*bell((x+96.0)/26.0);
  strength=min(1.0,1.127*strength);
  strength*=smoothstep(33.0,84.0,z)*(1.0-0.83*root)*(1.0-0.36*shadow);
  float rim=bell((x+129.0-47.0*away+0.226*(h-113.0))/(4.9+3.8*away))*bell((h-128.0)/59.0);
  rim*=1.0-0.82*turn;
  float grazing=(1.0-smoothstep(0.085,0.343,N.z))*crown*side*(0.5+0.5*left);
  blush=mix(blush,vec3(0.961,0.794,0.803),strength);
  blush=mix(blush,vec3(0.998,0.904,0.916),max(rim*0.88,0.29*grazing)*inner);
  float outerEdge=bell((u-0.73*(1.0-2.0*left))/0.17);
  float temple=g==16.0?1.0:0.0;
  float shaft=bell((h-303.0)/52.0);
  blush+=vec3(0.071,0.112,0.093)*outerEdge*temple*(0.53+0.47*scatter)*shaft;
  blush-=vec3(0.054,0.079,0.068)*temple*bell((u+0.81*(1.0-2.0*left))/0.30);
  blush-=vec3(0.042,0.068,0.060)*temple*(1.0-smoothstep(195.0,289.0,h));
  blush+=vec3(0.022,0.032,0.030)*temple*(1.0-left);
  blush-=vec3(0.014,0.022,0.016)*temple*left;
  float browHeight=bell((h-162.0)/33.0);
  float tuck=(1.0-smoothstep(0.095,0.33,abs(N.z)))*(0.58+0.42*(1.0-ao));
  float rootInk=1.0-smoothstep(168.0,303.0,h);
  float edgeInk=max(0.50*tuck,smoothstep(0.984,0.9998,abs(u))*0.31);
  float seamDark=edgeInk*(0.79+0.52*browHeight)*broad*(0.49+0.51*rootInk);
  blush-=vec3(0.145,0.126,0.123)*seamDark*(1.0-0.68*strength);
  float nip=smoothstep(0.978,0.9999,abs(u))*browHeight*rootInk;
  blush-=vec3(0.233,0.189,0.163)*nip*(1.0-0.91*strength)*broad;
  float fork=bell((h-158.0)/19.0)*smoothstep(118.0,144.0,z);
  float edgeWidth=max(0.010,0.72*AA/max(8.0,span));
  float underCut=1.0-smoothstep(0.009,0.014+edgeWidth,1.0-abs(u));
  blush-=vec3(0.21,0.18,0.16)*fork*underCut*broad;
  float alpha=1.0;
  #ifdef SOFT_LOCKS
    float key=floor(seed*64.0+0.5);
    float crest=(key==6.0||key==21.0||key==51.0)?1.0:0.0;
    float farEdge=key==6.0?u:-u;
    float inkHeight=bell((h-163.0)/21.0);
    float seamLimit=mix(0.998,0.922,inkHeight);
    float feather=1.0-smoothstep(0.0,1.2*AA/max(9.0,span),seamLimit-farEdge);
    float ink=crest*broad*feather*inkHeight;
    blush=mix(blush,vec3(0.306,0.121,0.173),0.67*ink);
    float level=h+0.224*x;
    float thin=smoothstep(101.0,246.0,level)*smoothstep(56.0,108.0,z);
    float opening=1.0-smoothstep(62.0,110.0,abs(x+5.0));
    alpha=1.0-thin*(0.168+0.332*opening-0.142*bell((x+18.0)/15.0))*(1.0-0.81*ink);
  #endif
  if(paint.a==8.0||span<1.08){
    float dark=1.0-smoothstep(0.47,0.66,paint.g);
    vec3 line=mix(paint.rgb,vec3(0.694,0.347,0.449),0.28*dark);
    float lineWeight=(0.50+0.28*dark)*(1.0-0.30*tip);
    lineWeight*=1.0-0.26*side*crown;
    blush=mix(blush,line,lineWeight);
  }
  return vec4(clamp(blush,0.0,1.0),alpha);
}
