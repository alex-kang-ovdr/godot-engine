shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;
#include "res://addons/playforge_material_mmd/shaders/nocturne_shared.gdshaderinc"
vec4 combedHair(vec3 N,vec3 path,float uvWidth,float blockedLight,float pixel){
 float span=clamp(aspectPose.z,0.28,142.0);
 float g=surface.x;
 float u=surface.y*2.0-1.0,t=surface.z,seed=surface.w;
 vec3 T=unit3(path-N*dot(path,N));
 if(g==15.0||g==16.0||(g==21.0&&local.z>=71.0))return petalHair(N,T,blockedLight,pixel);
 float x=local.x,y=local.y,z=local.z,ax=abs(x);
 float w=1.0-smoothstep(1.3,4.5,uvWidth*2.0*span);
 float edge=smoothstep(0.57,1.0,abs(u));
 float end=smoothstep(0.63,0.997,t);
 float tip=1.0-smoothstep(0.7,3.3,span);
 float cap=1.0-smoothstep(191.0,405.0,y);
 float skirt=smoothstep(555.0,852.0,y);
 float front=smoothstep(0.04,0.68,aspectPose.x);
 float side=smoothstep(78.0,208.0,ax);
 float skyFill=0.75*info.x+0.25*sky;
 float wrap=smoothstep(-0.72,0.82,dot(N,unit3(vec3(-0.45,0.68,0.77))));
 float fibre=sin(u*span*0.63+seed*17.0+1.13*sin(4.3*t+seed*13.0));
 float wave=0.62*fibre+0.38*sin(u*span*0.34+seed*32.0+1.2*fibre);
 float lip=bell((u-0.35*sin(seed*7.0+1.79*t))/0.62);
 float coat=bell((dot(T,unit3(vec3(-0.21,0.39,0.92)))+0.02+0.056*u)/0.165);
 float shade=1.0-smoothstep(0.05,0.69,skyFill);
 float contour=1.0-smoothstep(0.07,0.43,abs(N.z));
 float tone=0.30*wrap+0.22*skyFill+0.18*(1.0-edge)+0.14*lip+0.16*coat;
 float sheen=0.0048*wave*w*(1.0-0.89*end);
 float deep=smoothstep(12.0,94.0,-z)*(1.0-smoothstep(89.0,150.0,ax));
 float neck=front*(1.0-smoothstep(103.0,165.0,ax))*smoothstep(110.0,280.0,y)*(1.0-smoothstep(400.0,568.0,y));
 float shoulder=front*smoothstep(206.0,324.0,y)*(1.0-smoothstep(402.0,703.0,y));
 float tint=smoothstep(0.34,0.625,paint.g);
 vec3 dye=vec3(0.928,0.643,0.707)+vec3(0.115,0.143,0.121)*(tone-0.56)+sheen;
 dye-=vec3(0.028,0.042,0.038)*skirt;
 dye-=vec3(0.074,0.086,0.059)*((1.0-tint)*0.52+0.59*shade+0.61*blockedLight);
 dye+=vec3(0.019,0.028,0.020)*(seed-0.5);
 dye+=vec3(0.022,0.025,0.021)*end;
 dye-=vec3(0.032,0.040,0.036)*contour;
 float cleft=smoothstep(0.78,0.998,abs(u))*smoothstep(5.0,13.0,span);
 dye-=vec3(0.036,0.057,0.047)*cleft*(0.34+0.66*shade);
 float trough=smoothstep(0.29,0.78,shade)*smoothstep(0.04,0.81,1.0-skyFill);
 dye-=vec3(0.042,0.063,0.049)*trough;
 dye-=vec3(0.156,0.175,0.128)*max(0.0,aspectPose.w)*(0.94-0.68*skirt);
 float darkLock=1.0-smoothstep(0.39,0.611,paint.g);
 dye+=vec3(0.006,0.01,0.006)*cap*(1.0-darkLock);
 dye+=vec3(0.007,0.012,0.011)*skirt;
 float overlap=smoothstep(0.34,0.85,shade)*smoothstep(415.0,680.0,y);
 dye-=vec3(0.035,0.042,0.031)*overlap;
 float dense=smoothstep(276.0,513.0,y)*(1.0-0.75*skirt);
 dye-=vec3(0.012,0.019,0.015)*dense*(1.0-0.79*front);
 dye+=vec3(0.041,0.064,0.051)*coat*lip*(1.0-0.81*cap);
 dye+=vec3(0.026,0.033,0.032)*side*shoulder;
 vec2 rad=vec2(x+2.0,z+10.0);
 vec2 dir=rad*inversesqrt(max(1.0,dot(rad,rad)));
 float brim=126.0-55.0*dir.y+14.0*dir.x;
 float root=(1.0-smoothstep(brim-12.0,brim+42.0,y))*cap;
 dye=mix(dye,vec3(0.676,0.382,0.489)+0.073*tone,0.73*root);
 dye-=vec3(0.061,0.069,0.035)*front*deep;
 vec3 lining=vec3(0.678,0.431,0.513)+vec3(0.075,0.093,0.080)*(tone-0.55);
 dye=mix(dye,lining,0.88*neck*(1.0-smoothstep(37.0,99.0,z)));
 if(paint.a==8.0||tip>0.1){
    float dark=1.0-smoothstep(0.34,0.65,paint.g);
    vec3 line=mix(vec3(0.623,0.312,0.427),vec3(0.992,0.799,0.852),1.0-dark);
    dye=mix(dye,line,(0.17+0.20*dark)*(0.77-0.29*end));
 }
 if(g==20.0){
   float pin=bell((t-0.52)/0.094)*(1.0-edge);
   dye=mix(dye,vec3(0.988,0.914,0.924),0.9*pin);
   if(paint.a==8.0)dye=mix(dye,vec3(0.596,0.298,0.396),0.54);
 }
 float between=smoothstep(357.0,511.0,y)*smoothstep(0.38,0.86,shade);
 float gap=(0.69*between+0.31*cleft)*(0.8+0.2*seed);
 if(g==4.0||g==14.0||g==23.0||g==25.0||g==26.0){
    float inner=g==4.0?1.0:g==25.0?0.33:g==14.0?0.24:0.0;
    float roll=smoothstep(0.79,1.0,abs(u));
    float soft=bell((u+0.14-0.19*sin(4.6*t+seed*6.0))/0.57);
    float spar=smoothstep(0.2,0.54,t)*(1.0-smoothstep(0.82,0.985,t));
    float lightFall=smoothstep(217.0,440.0,y);
    dye-=vec3(0.052,0.090,0.067)*lightFall*(inner*0.82+0.38*shade+0.14*edge);
    dye+=vec3(0.019,0.023,0.025)*soft*lightFall*(0.48+0.54*wrap);
    dye-=vec3(0.014,0.027,0.021)*roll*lightFall*(1.0-0.63*end);
    float ridge=u-0.22-0.28*sin(4.1*t+seed*16.0);
    float edgeAA=smoothstep(0.012,0.083,uvWidth);
    float ribbonLight=bell(ridge/0.095)+0.28*bell((ridge-0.145)/0.039);
    float line=bell((ridge+0.23+0.17*sin(5.0*t+1.4))/0.055);
    dye+=(vec3(0.075,0.112,0.091)*ribbonLight*(0.34+0.66*wrap)-vec3(0.028,0.047,0.036)*line)*spar*(1.0-edgeAA);
    dye+=vec3(0.009,0.013,0.009)*wave*spar;
    dye-=vec3(0.041,0.061,0.048)*contour*(1.0-0.50*end);
    dye+=vec3(0.020,0.034,0.024)*(1.0-smoothstep(5.0,16.0,span))*spar*(1.0-blockedLight);
 }
 dye-=vec3(0.055,0.072,0.053)*gap*(1.0-0.73*front);
 if(g!=20.0 && y<513.0){
   float nearCap=1.0-smoothstep(282.0,513.0,y);
   float band=nearCap*(1.0-smoothstep(43.0,93.0,z))*(1.0-0.90*front);
   float arc=atan(x,18.0-z)*146.0+4.3*sin(0.0116*y+0.017*x)+0.026*y;
   float phase=0.211*arc+0.66*sin(0.076*arc)+0.41*cos(0.147*arc);
   float seam=smoothstep(0.863,1.0,sin(phase))*(0.69+0.31*sin(0.105*arc+1.8));
   vec3 panel=vec3(0.925,0.638,0.704)+vec3(0.018,0.028,0.025)*sin(0.080*arc+0.5);
   panel-=vec3(0.055,0.064,0.049)*seam;
   panel-=vec3(0.145,0.166,0.112)*max(0.0,aspectPose.w);
   panel=mix(panel,vec3(0.703,0.418,0.526),0.84*root);
   dye=mix(dye,panel,0.85*band);
 }
 if(g==21.0&&local.z>19.0){
   float blend=smoothstep(19.0,71.0,local.z);
   dye=mix(dye,petalHair(N,T,blockedLight,pixel).rgb,blend);
 }
 return vec4(clamp(dye,0.0,1.0),1.0);
}
void artTint(inout vec3 color, float id, float mat,
             vec3 c, vec3 arg_local, float ao, float arg_sky) {
    if (id==0.0 && mat==0.0 && c.r>0.81) {
        float ruff=(1.0-smoothstep(51.0,77.0,abs(arg_local.x-11.0)))*
            smoothstep(305.0,324.0,arg_local.y)*(1.0-smoothstep(353.0,378.0,arg_local.y));
        color+=vec3(0.046,0.058,0.056)*ruff*(2.0*smoothstep(-27.0,48.0,arg_local.x)-1.0);
    }
    if ((id==11.0||id==6.0) && mat==4.0) {
        color+=mix(vec3(0.014,0.009,0.006),vec3(0.05,0.041,0.04),arg_sky*ao);
    }
    if (id==6.0 && mat==0.0) {
        float back=smoothstep(100.0,226.0,-arg_local.z)*smoothstep(1115.0,1180.0,arg_local.y);
        float ground=(1.0-smoothstep(0.004,0.015,abs(c.g-0.914)))*smoothstep(0.968,0.995,c.r);
        float thread=smoothstep(0.926,0.937,c.g);
        color-=back*ground*vec3(0.05,0.045,0.065);
        color+=back*thread*vec3(0.068,0.075,0.075)*(1.0-0.5*smoothstep(0.18,0.91,aspectPose.x));
        float thread2=(1.0-smoothstep(0.006,0.019,abs(c.g-0.814)))*
            (1.0-smoothstep(0.003,0.010,abs(c.r-0.900)));
        float front=smoothstep(70.0,192.0,arg_local.z)*smoothstep(793.0,943.0,arg_local.y);
        color+=thread2*front*vec3(0.013,0.047,0.042);
    }
}
void clothBounce(inout vec3 color,float id,float mat,vec3 base,vec3 rest){
 if(mat!=0.0 || (id!=0.0&&id!=6.0))return;
 float coat=smoothstep(0.58,0.93,aspectPose.x);
 if(coat==0.0)return;
 float L=255.0*dot(color,vec3(0.30,0.59,0.11));
 if(id==6.0){
   if(rest.y<=694.0||rest.y>=1225.0)return;
   float theta=abs(atan(rest.x,rest.z));
   if(base.r<0.48&&base.b>base.g){
     float f=smoothstep(0.58,0.90,theta)*(1.0-smoothstep(1.82,2.39,theta))*
       smoothstep(694.0,791.0,rest.y)*(1.0-smoothstep(985.0,1115.0,rest.y));
     float g=(4.0+14.5*smoothstep(65.0,95.0,L)+step(0.0,rest.x)*(2.0+5.0*smoothstep(66.0,95.0,L)))/255.0;
     color+=vec3(1.06,0.93,1.11)*f*g*coat;
   }else if(base.r>0.83&&base.g>0.71){
     float f=(1.0-smoothstep(1.33,1.72,theta))*smoothstep(774.0,867.0,rest.y)*(1.0-smoothstep(1153.0,1225.0,rest.y));
     float g=(6.0+9.0*smoothstep(977.0,1052.0,rest.y))*smoothstep(124.0,182.0,L)*(1.0-smoothstep(210.0,230.0,L))/255.0;
     color+=vec3(1.06,1.0,0.89)*g*f*coat;
     float knee=smoothstep(981.0,1054.0,rest.y)*(1.0-smoothstep(1116.0,1194.0,rest.y));
     float thread=1.0-smoothstep(0.9,2.1,length(255.0*base-vec3(229.0,208.0,204.0)));
     float bobbin=1.0-smoothstep(0.9,2.1,length(255.0*base-vec3(230.0,207.0,206.0)));
     float shine=clamp(thread+bobbin,0.0,1.0);
     float strength=f*coat*smoothstep(-42.0,135.0,rest.z);
     color+=strength*(0.46+0.61*knee)*shine*vec3(0.047,0.062,0.052);
     color-=strength*(0.25+0.75*knee)*(1.0-shine)*vec3(0.013,0.016,0.015);
   }
 }else if(base.r>0.89&&base.g>0.80){
   float wrap=max(smoothstep(43.0,87.0,abs(rest.x)),smoothstep(123.0,165.0,rest.z));
   float f=smoothstep(505.0,575.0,rest.y)*(1.0-smoothstep(672.0,705.0,rest.y))*wrap;
   float gain=(14.0-12.9*smoothstep(200.0,232.0,L))*smoothstep(-56.0,-14.0,rest.x)
      +(7.0-14.2*smoothstep(177.0,222.0,L))*(1.0-smoothstep(-122.0,-70.0,rest.x));
   color+=vec3(1.0,1.0,1.05)*gain*f*coat/255.0;
   float ruffle=bell((rest.y-605.0)/39.0)*bell((rest.x-3.0)/38.0)*smoothstep(126.0,168.0,rest.z);
   color+=vec3(0.033,0.037,0.031)*ruffle*coat*smoothstep(144.0,207.0,L)*(1.0-smoothstep(221.0,242.0,L));
 }
}
vec3 headLight(float panel, float material, vec3 dye, vec3 N, float ao, float arg_sky){
  vec3 delta=vec3(0.0);
  float x=local.x, y=local.y, c=aspectPose.x, s=aspectPose.y;
  float key=arg_sky-0.5;
  float fill=ao-0.6;
  float side=N.x, top=N.y, facing=N.z-0.6;
  float ring=side*side;
  if(panel==12.0 && material==5.0){
    vec3 blue=vec3(-3.0,-3.0,1.0) + vec3(13.0,13.0,17.0)*side
      -vec3(2.0,12.0,26.0)*top-vec3(23.0,20.0,10.0)*facing
      +vec3(17.0,14.0,7.0)*key+vec3(29.0,25.0,18.0)*fill
      +vec3(13.0,13.0,10.0)*s+vec3(7.0,8.0,7.0)*c+vec3(7.0,5.0,2.0)*top*top
      -vec3(15.0,12.0,10.0)*(dye.r-0.5)-vec3(17.0,14.0,11.0)*(dye.g-0.5)-vec3(15.0,13.0,10.0)*(dye.b-0.5);
    vec3 gold=vec3(3.0,1.0,12.0) + vec3(14.0,19.0,22.0)*side
      -vec3(26.0,29.0,9.0)*top-vec3(0.0,6.0,14.0)*facing
      +vec3(-10.0,-4.0,1.0)*key+vec3(16.0,21.0,19.0)*fill
      +vec3(1.0,4.0,10.0)*s+vec3(8.0,6.0,2.0)*c+vec3(4.0,9.0,8.0)*(2.0*c*c-1.0)
      +vec3(6.0,5.0,10.0)*ring-vec3(6.0,10.0,6.0)*top*top
      -vec3(10.0,14.0,10.0)*(dye.r-0.5)-vec3(12.0,17.0,15.0)*(dye.g-0.5)-vec3(10.0,13.0,14.0)*(dye.b-0.5);
    return clamp(0.84*(dye.b>dye.r?blue:gold),-41.0,36.0)/255.0;
  }else if(panel==11.0 && material==7.0){
    if(dye.r<0.67){
      delta+=vec3(4.0,6.0,4.0)-vec3(5.0,3.0,4.0)*top-vec3(9.0,6.0,8.0)*facing;
      delta+=vec3(-6.0*s-6.55*c+3.5*ring+2.4*top*top);
      delta-=vec3(9.0,8.0,5.0)*(dye.r-0.5)+vec3(5.0,5.0,3.0)*(dye.g-0.5)+vec3(4.0,4.0,3.0)*(dye.b-0.5);
    }else if(dye.r>0.78){
      delta+=vec3(-3.2,-3.0,-0.92)-vec3(14.6,14.0,13.5)*top-vec3(9.0,10.0,7.0)*facing
            -vec3(15.0,14.0,13.0)*key+vec3(1.8,0.0,3.0)*fill-vec3(6.0,7.0,9.0)*s
            +vec3(6.5,4.6,4.8)*top*top;
      delta+=vec3(4.0,3.0,4.0)*(dye.r-0.5)+vec3(10.0,8.0,8.0)*(dye.g-0.5)+vec3(9.0,8.0,7.0)*(dye.b-0.5);
    }
  }else if(panel==0.0 && material==2.0){
    float cheek=smoothstep(24.0,70.0,abs(x));
    float eye=bell((y-205.0)/32.0);
    float lit=smoothstep(30.0,112.0,local.z);
    delta=lit*(vec3(-1.0,-3.0,-2.0)*(1.0-c)+vec3(-1.0,-3.8,-3.6)*cheek
       +vec3(-0.7,-3.0,-2.7)*eye+vec3(-1.8*top-2.8*facing));
  }
  return clamp(delta,-21.0,25.0)/255.0;
}
float eyeDye(vec3 pigment,vec3 dye){
 vec3 d=pigment*255.0-dye;
 return 1.0-smoothstep(0.32,0.82,dot(d,d));
}
vec2 eyeBasis(vec3 p){
 vec2 t=p.xy-vec2(-11.0,222.0);
 return mat2(vec2(0.9741204,0.2260297),vec2(-0.2260297,0.9741204))*t;
}
vec3 eyeSurface(vec3 base,float mat,vec3 dye,vec3 rest,vec3 geometric,vec4 lens,float footprint){
 vec2 q=eyeBasis(rest);
 float left=1.0-step(0.0,q.x);
 float side=1.0-2.0*left;
 float x=abs(q.x), v=q.y;
 float u=q.x-side*mix(48.12,44.94,left);
 float corner=(x-46.0)/28.0;
 float closed=7.44-3.01*corner*corner;
 float arch=mix(-12.1+10.9*corner*corner+2.3*corner,closed,lens.w);
 float low=mix(17.75-16.0*corner*corner+2.4*corner,closed,lens.w);
 float below=v-arch;
 float margin=low-v;
 float aw=max(0.13,0.40*footprint);
 float penumbra=1.0-smoothstep(-1.0-aw,10.0+aw,below);
 float lid=exp(-max(below,0.0)*0.23);
 float open=1.0-smoothstep(0.34,0.95,lens.w);
 vec3 D=unit3(lens.xyz);
 float Fresnel=pow(max(0.0,1.0-abs(D.z)),3.0);
 vec3 soft=normalize(vec3(-0.16,0.29,0.97));
 float lamp=pow(max(0.0,dot(D,soft)),19.0);
 float facing=smoothstep(-0.15,0.62,D.z);
 if(mat==12.0){
   float t=clamp((v+15.8)/33.1,0.0,1.0);
   float w=15.06-3.6*pow(max(0.0,1.0-2.55*t),1.6)-7.5*pow(max(0.0,(t-0.49)*1.961),2.25);
   float a=u-side*(0.43*sin(t*3.14159265)-0.26*left);
   float edgeDist=w-abs(a);
   float rim=1.0-smoothstep(0.85-aw,2.76+aw,edgeDist);
   vec2 pup=vec2(u-mix(-0.77,1.14,left),v-mix(1.81,2.43,left));
   float falloff=length(pup/vec2(3.88,6.09));
   float pupil=eyeDye(dye,vec3(102.0,71.0,92.0))+eyeDye(dye,vec3(97.0,72.0,95.0))
              +eyeDye(dye,vec3(99.0,74.0,97.0))+eyeDye(dye,vec3(147.0,104.0,132.0));
   vec3 c;
   if(pupil>0.5){
     vec3 deep=mix(vec3(0.176,0.114,0.217),vec3(0.301,0.177,0.333),smoothstep(-3.8,4.0,pup.y));
     deep-=vec3(0.07,0.040,0.05)*smoothstep(0.72,1.08,falloff);
     float reflected=bell((pup.y-2.2-0.51*left)/2.66)*bell(pup.x/1.67);
     c=mix(deep,vec3(0.761,0.428,0.61),0.84*reflected*(1.0-0.44*left));
     c+=0.019*lamp+0.022*geometric.y;
     c-=vec3(0.021,0.006,0.013)*left*smoothstep(-0.6,2.0,pup.y);
     c+=vec3(0.048,0.039,0.060)*bell((pup.x+1.2)/0.76)*bell((pup.y-1.0)/2.7);
   }else{
     vec2 p=vec2(a/w,(v-0.62)/16.82);
     float r=length(vec2(a*0.066,(v-0.72)*0.059));
     float theta=atan(p.y,p.x+0.000001);
     float upper=smoothstep(-10.0,0.0,v);
     float fade=smoothstep(-0.19,5.41,v+0.76*p.x*p.x-0.66*left);
     vec3 ink=mix(vec3(0.359,0.229,0.409),vec3(0.361,0.318,0.526),smoothstep(-14.0,-4.0,v));
     ink-=vec3(0.025,0.046,0.061)*left*upper;
     ink+=vec3(0.099,0.087,0.089)*bell((v+9.27-1.15*p.x*p.x)/2.13);
     vec3 lapis=mix(vec3(0.435,0.501,0.787),vec3(0.509,0.733,0.949),smoothstep(4.2,13.9,v));
     c=mix(ink,lapis,fade);
     float grain=theta+0.04*sin(5.0*theta+1.4*r)+0.031*cos(8.0*theta-2.8*r)+0.085*r*r;
     float veins=sin(27.0*grain+0.7*sin(35.0*grain))+0.64*cos(18.0*grain+1.3*r);
     veins+=0.34*sin(61.0*grain-3.2*r)*(1.0-smoothstep(0.23,0.82,footprint));
     float resolved=1.0-smoothstep(0.56,2.1,footprint);
     float radial=smoothstep(1.0,1.71,falloff)*(1.0-smoothstep(0.7,1.0,r));
     c+=radial*resolved*vec3(0.016,0.021,0.034)*veins;
     float tuft=0.049*sin(17.0*grain+0.76*sin(4.0*grain))+0.016*sin(47.0*grain-0.26*r);
     float field=r-0.423-tuft*0.741-0.049*p.y;
     float fibres=sin(71.0*grain+0.86*sin(19.0*grain))*sin(29.0*grain-0.61*r);
     float resolvedThread=1.0-smoothstep(0.23,0.77,footprint);
     c-=vec3(0.067,0.053,0.064)*bell(field/(0.043+0.029*aw))*radial;
     c+=vec3(0.058,0.063,0.107)*bell((field-0.077)/0.046)*resolved*radial;
     c+=vec3(0.023,0.034,0.049)*fibres*radial*resolvedThread;
     c+=vec3(0.056,0.029,0.086)*bell((v-1.41-0.021*u*u)/1.84)*bell((a-5.0*side)/5.4);
     c-=vec3(0.026,0.034,0.022)*smoothstep(0.66,0.95,r);
     float wet=smoothstep(3.0,7.2,v)*(1.0-smoothstep(12.0,15.0,v));
     c-=vec3(0.022,0.023,0.019)*wet;
     c+=vec3(0.025,0.022,0.031)*bell((v-4.4)/2.4)*left;
     float pressure=bell((falloff-1.19)/0.32);
     c-=vec3(0.052,0.053,0.047)*pressure;
     c+=vec3(0.023,0.022,0.042)*bell((falloff-1.54)/0.245)*fade;
     float archLight=v-0.105*u*u+0.81*p.x*side+0.49*sin(3.0*grain+0.31);
     float bounce=smoothstep(5.17,13.95,archLight)*(1.0-smoothstep(4.7,8.6,abs(u)));
     c=mix(c,vec3(1.0,0.695,0.739+0.022*left),bounce*(0.788-0.043*left));
     c+=vec3(0.005,0.009,0.007)*bell((archLight-12.8)/2.1)*bell(u/5.5);
     c+=vec3(0.048,0.031,0.018)*bell((archLight-7.3)/2.5)*bell(u/4.5);
     float secondary=bell((abs(a)-10.8)/3.4);
     float shell=r-0.802-0.013*p.x+0.024*p.y;
     float silver=bell(shell/(0.029+0.011*aw))*bell((v-7.04-0.153*a)/4.01);
     float halo=bell((r-0.785)/0.098)*secondary*wet;
     c+=silver*vec3(0.23,0.28,0.306)*(0.64+0.36*lamp)+vec3(0.074,0.086,0.109)*halo;
     float glacial=bell((v-10.41+0.049*u*u)/3.23)*smoothstep(3.0,7.0,abs(a));
     c=mix(c,vec3(0.336,0.878,0.999),0.269*glacial);
     c+=vec3(0.143,0.092,0.146)*bell((v-3.4-0.037*a*a)/1.57)*bell(a/9.0);
     c+=vec3(0.073,0.052,0.065)*bell((archLight-10.88)/1.391)*bell(a/4.2);
     float water=bell((r-0.833+0.011*cos(13.0*grain))/(0.028+0.017*aw));
     float arc=water*bell((v-10.73+0.016*u*u)/3.645);
     c+=vec3(0.223,0.308,0.297)*arc*open;
     c+=vec3(0.146,0.139,0.126)*bell((v-13.82+0.064*u*u)/1.03)*bell((u+1.5)/4.21);
     c-=vec3(0.044,0.036,0.039)*bell((margin-0.42)/1.56);
     vec3 edgeColor=mix(vec3(0.241,0.145,0.31),vec3(0.254,0.202,0.383),smoothstep(-10.0,5.0,v));
     edgeColor=mix(edgeColor,vec3(0.675,0.487,0.537),smoothstep(10.3,17.8,v));
     c=mix(c,edgeColor-vec3(0.019,0.016,0.018),rim*0.972);
     float glimmer=bell((edgeDist-2.61)/(0.61+aw)) * smoothstep(2.0,7.2,v)*(1.0-smoothstep(10.0,15.0,v));
     c+=vec3(0.108,0.134,0.142)*glimmer;
   }
   c*=1.0-0.094*penumbra-0.135*lid-0.09*lens.w;
   c+=vec3(0.069,0.083,0.14)*lamp*open*(1.0-0.69*pupil);
   float window=bell((D.y-0.22+0.073*D.x)/0.036)*bell((D.x+0.088)/0.36);
   c+=vec3(0.097,0.124,0.153)*window*open;
   vec3 R=reflect(vec3(0.0,0.0,-1.0),D);
   float shine=bell((R.x+0.529+0.25*R.y)/0.065)*bell((R.y+0.24)/0.238);
   float second=bell((R.x-0.187-0.23*R.y)/0.097)*bell((R.y-0.518)/0.123);
   c+=(vec3(0.141,0.163,0.197)*shine+vec3(0.192,0.219,0.232)*second)*open;
   float beadA=bell((u+9.01+0.61*left)/(0.63+0.196*aw))*bell((v-7.806-0.46*left)/0.893);
   float beadB=bell((u-10.12)/0.479)*bell((v-6.26)/0.518);
   c+=vec3(0.418,0.396,0.372)*(beadA+0.816*beadB)*open*facing;
   float mark=0.5+0.5*side;
   vec2 exterior=(vec2(u,v)-mix(vec2(-13.09,-5.35),vec2(11.0,-5.38),mark));
   float aura=bell(exterior.y/1.56)*bell(exterior.x/2.21);
   c+=vec3(0.228,0.251,0.32)*aura*open*facing;
   float mist=bell((pup.y+3.25)/1.47)*bell((pup.x-0.72)/1.42);
   c+=vec3(0.056,0.052,0.054)*mist*open*(1.0-0.69*left);
   vec2 direct=pup-vec2(mix(0.03,0.95,mark),mix(-2.88,-3.68,mark));
   c+=vec3(0.091,0.102,0.145)*bell(length(direct)/2.12)*open;
   c+=vec3(0.02,0.017,0.026)*Fresnel*(1.0-rim);
   float edgeLight=bell((v+5.8-0.018*u*u)/1.31)*smoothstep(5.6,12.0,abs(u));
   c+=vec3(0.082,0.077,0.083)*edgeLight*open*(0.35+0.65*lamp);
   if(dye.r>0.86&&dye.b>0.88){
      float core=eyeDye(dye,vec3(237.0,222.0,229.0));
      float inner=eyeDye(dye,vec3(234.0,223.0,234.0));
      vec2 center=mix(vec2(11.0,-5.38),vec2(9.28,-5.76),left);
      center=mix(center,mix(vec2(-12.87,-7.32),vec2(-12.7,-5.15),left),inner);
      center=mix(center,mix(vec2(0.18,-1.86),vec2(1.17,-0.44),left),core);
      float size=mix(mix(1.60,1.78,left),mix(1.31,1.74,left),inner);
      size=mix(size,mix(1.26,1.155,left),core);
      float echo=eyeDye(dye,vec3(227.0,215.0,233.0));
      size*=1.0+inner*0.098*left+0.135*(1.0-left)*(1.0-inner)-0.076*(1.0-inner)*(1.0-core)*left;
      vec2 delta=vec2(u,v)-center;
      float rr=length(vec2(delta.x+0.198*delta.y,delta.y)/vec2(size*1.04,0.805*size));
      float bead=1.0-smoothstep(0.41,1.095,rr);
      bead=mix(bead,1.0,0.33*smoothstep(0.24,0.79,footprint));
      vec3 white=vec3(0.973,0.953,0.98)-0.026*inner+0.036*smoothstep(0.39,0.994,footprint);
      white=mix(white,vec3(0.992,0.901,0.909)+0.032*smoothstep(0.39,0.994,footprint),core);
      vec3 nc_light=mix(vec3(0.512,0.455,0.551),white,bead);
      nc_light=mix(nc_light,vec3(0.724,0.647,0.74),echo*left*0.716);
      c=mix(c,nc_light,(0.71+0.23*bead)*(0.76+0.24*facing)*(1.0-0.32*lens.w));
   }
   return clamp(c,0.0,1.0);
 }
 if(mat==8.0&&dye.r>0.72){
   float lip=eyeDye(dye,vec3(189.0,142.0,151.0))+eyeDye(dye,vec3(183.0,126.0,132.0));
   if(lip>0.5)return mix(base,vec3(0.726,0.465,0.482),0.43);
   vec3 shadow=mix(vec3(0.86,0.644,0.663),vec3(0.968,0.843,0.834),smoothstep(-3.2,7.7,below));
   vec3 c=mix(shadow,vec3(0.987,0.934,0.928),smoothstep(-0.6,11.2,v+0.06*(x-46.0)));
   c-=vec3(0.019,0.044,0.038)*smoothstep(0.72,1.01,abs(corner))*smoothstep(5.0,14.0,margin);
   c+=vec3(0.015,0.025,0.028)*bell((margin-2.08)/1.22)*open;
   c=mix(c,vec3(0.968,0.832,0.814),1.0-smoothstep(-0.7,1.01,margin));
   c+=vec3(0.017,0.021,0.022)*(lamp-0.35);
   return c;
 }
 if(mat==9.0&&dye.r<0.76){
   float swath=bell((v+14.0+2.4*corner)/1.54)*bell((x-39.0)/17.0);
   vec3 ink=mix(base,vec3(0.283,0.144,0.233),0.51);
   ink+=vec3(0.035,0.041,0.033)*(1.0-left)*open;
   ink-=vec3(0.036,0.024,0.028)*bell((below+0.58)/1.41);
   ink+=vec3(0.076,0.052,0.057)*swath*open;
   ink+=vec3(0.042,0.024,0.015)*smoothstep(65.0,80.0,x);
   ink-=vec3(0.043,0.023,0.02)*smoothstep(52.0,67.0,x);
   ink+=vec3(0.079,0.046,0.04)*bell((x-40.0)/11.0)*open;
   ink+=vec3(0.046,0.018,0.028)*bell((x-46.0)/18.0)*lens.w;
   return ink;
 }
 return base;
}
bool dyeIs(vec3 c,vec3 swatch){
 vec3 t=255.0*c-swatch;
 return dot(t,t)<0.28;
}
float weave(vec3 rest,float mm){
 if(mm>=1.01)return 0.0;
 vec3 d=rest+vec3(0.34*rest.y,-0.41*rest.z,0.56*rest.x);
 float bias=dot(d,vec3(0.73,0.17,-0.38));
 float shuttles=sin(2.16*bias+0.26*sin(d.y*0.92))*cos(2.48*d.y+0.11*bias);
 return shuttles*(1.0-smoothstep(0.43,1.01,mm));
}
float litFold(float x,float w){
 return smoothstep(0.45-w,0.45+w,x);
}
vec3 cottonTone(float tone){
 vec3 shade=vec3(0.592,0.440,0.486);
 vec3 halfTone=vec3(0.858,0.734,0.735);
 vec3 clear=vec3(0.991,0.908,0.877);
 return mix(mix(shade,halfTone,smoothstep(0.02,0.55,tone)),clear,smoothstep(0.44,0.955,tone));
}
vec3 sleeveMaterial(vec3 base,vec3 c,vec3 N,vec4 frame,float ao,float vis,float mm){
 float t=frame.y;
 float lift=dot(N,normalize(vec3(-0.36,0.67,0.75)));
 float wrap=smoothstep(-0.57,0.71,lift);
 float tucked=smoothstep(0.38,1.66,frame.z);
 float rolled=smoothstep(0.30,1.32,frame.w);
 float crease=smoothstep(0.51,0.911,frame.z+0.246*(1.0-wrap)-0.12*frame.w);
 float left=1.0-smoothstep(27.1,27.9,frame.x);
 float crest=0.53*litFold(lift+0.19*frame.w,0.137)+0.47*wrap;
 float fold=litFold(0.41+0.26*frame.w-0.28*frame.z+0.21*lift,0.15);
 float above=smoothstep(0.40,0.81,t);
 float wrist=smoothstep(0.863,0.991,t);
 float elbow=bell((t-0.58)/0.142);
 float shade=1.0-smoothstep(58.0,186.0,local.z);
 float bottom=1.0-smoothstep(0.25,0.85,vis);
 float tone=0.569+0.225*(ao-0.76)+0.069*(vis-0.64)+0.047*(wrap-0.59);
 tone+=0.054*(fold-0.6)+0.047*(crest-0.46);
 tone-=0.055*left+0.025*wrist+0.007*bottom*elbow;
 tone-=0.121*shade*(1.0-0.26*left)+0.133*(1.0-smoothstep(0.31,0.58,t));
 tone+=0.069*rolled+0.023*frame.w*crest;
 tone-=0.035*tucked+0.111*crease+0.018*frame.z;
 tone+=0.035*elbow*(0.73+0.27*wrap)-0.026*(1.0-smoothstep(-0.63,-0.14,lift));
 float seat=bell((t-0.512)/0.129)*smoothstep(0.0,0.58,N.y)*(1.0-above);
 tone-=0.069*seat*(0.48+0.52*bottom);
 float lint=pow(1.0-abs(N.z),2.0)*smoothstep(0.18,0.79,N.y+0.42*N.x);
 tone+=0.036*lint;
 tone-=0.019*elbow*bottom;
 vec3 result=mix(vec3(0.645,0.485,0.524),vec3(0.884,0.769,0.773),smoothstep(0.119,0.592,tone));
 result=mix(result,vec3(0.961,0.88,0.858),smoothstep(0.493,0.841,tone));
 result-=vec3(0.029,0.039,0.034)*(1.0-smoothstep(0.38,0.63,tone));
 float flange=litFold(0.019+0.312*frame.w+0.081*lift-0.084*frame.z,0.064);
 result+=vec3(0.036,0.044,0.053)*flange*smoothstep(0.61,0.824,t)*(0.54+0.46*crest);
 result+=vec3(-0.01,-0.016,-0.008)*elbow;
 result+=vec3(0.002,0.003,0.001)*smoothstep(0.38,0.62,vis)*(1.0-left);
 float window=smoothstep(0.895,0.983,result.r);
 result-=vec3(0.018,0.022,0.017)*window*(1.0-left)*(1.0-0.72*flange);
 result+=vec3(0.013,0.027,0.021)*litFold(crest-0.071,0.097)*smoothstep(0.42,0.78,t)*(1.0-left)*(1.0-smoothstep(0.673,0.96,t));
 result-=vec3(0.019,0.023,0.021)*litFold(lift-0.32,0.12)*(1.0-left);
 result+=vec3(0.018,0.034,0.031)*smoothstep(0.83,0.996,crest)*rolled*left;
 result+=vec3(0.003,0.004,0.005)*weave(local,mm);
 if(c.g<0.88)result-=vec3(0.048,0.062,0.058)*(0.43+0.57*(1.0-fold));
 if(c.b>0.904&&c.g>0.922&&c.r>0.998&&c.b<0.919)result+=vec3(0.029,0.032,0.034);
 return mix(result,base,0.063);
}
vec3 ivoryLinens(vec3 color,vec3 dye,vec3 N,float ao,float vis,float mm){
 float nc_light=dot(N,normalize(vec3(-0.36,0.65,0.68)));
 float cel=litFold(nc_light,0.12);
 float neck=1.0-smoothstep(374.0,410.0,local.y);
 float cuff=smoothstep(135.0,166.0,local.z)*smoothstep(457.0,510.0,local.y);
 float shade=0.48*ao+0.21*vis+0.12*cel+0.19*max(0.0,nc_light);
 vec3 bright=cottonTone(0.115+0.81*shade);
 float stitch=smoothstep(0.936,0.99,dye.g);
 float inset=1.0-smoothstep(0.68,0.89,dye.g);
 bright+=vec3(0.045,0.033,0.032)*stitch*(0.7+0.3*cel);
 bright-=vec3(0.034,0.043,0.043)*inset;
 bright+=vec3(0.004)*weave(local,mm);
 vec3 combined=mix(color,bright,0.21+0.29*cuff+0.14*neck);
 float amount=0.33+0.12*neck+0.13*cuff;
 combined+=(shade-0.57)*vec3(0.36,0.39,0.36)*amount;
 combined-=vec3(0.031,0.046,0.04)*(1.0-shade)*cuff;
 combined-=neck*(1.0-smoothstep(0.35,0.82,shade))*vec3(0.065,0.088,0.091);
 return combined;
}
vec3 laceMaterial(vec3 old,vec3 dye,vec3 N,vec3 pos,float ao,float vis,float mm){
 bool cord=dyeIs(dye,vec3(229.0,208.0,204.0))||dyeIs(dye,vec3(230.0,207.0,206.0))||dyeIs(dye,vec3(226.0,206.0,201.0));
 bool bobbin=dyeIs(dye,vec3(227.0,197.0,194.0))||dyeIs(dye,vec3(223.0,195.0,194.0));
 bool underside=dyeIs(dye,vec3(248.0,218.0,213.0));
 bool baseLayer=dyeIs(dye,vec3(255.0,233.0,237.0))||dyeIs(dye,vec3(255.0,233.0,236.0));
 bool lattice=dyeIs(dye,vec3(255.0,249.0,243.0))||dyeIs(dye,vec3(255.0,239.0,234.0));
 float l=dot(N,normalize(vec3(-0.43,0.68,0.72)));
 float direct=litFold(l,0.105);
 float grazing=1.0-abs(N.z);
 float warm=0.35+0.65*max(0.0,l);
 float shade=0.404*ao+0.281*vis+0.176*warm+0.139*direct;
 float back=smoothstep(1045.0,1181.0,pos.y)*(1.0-smoothstep(-208.0,-3.0,pos.z));
 float tone=0.084+0.79*shade;
 float tension=atan(pos.x,pos.z);
 float pleat=sin(tension*39.0+0.0095*pos.y+1.52*sin(10.0*tension));
 float moss=sin(26.0*tension+0.012*pos.y+0.28*cos(33.0*tension));
 float darts=smoothstep(0.43,0.90,0.81*pleat+0.49*moss);
 tone+=0.041*pleat-0.066*darts;
 tone+=0.105*(litFold(shade,0.09)-0.5);
 vec3 color=cottonTone(tone);
 color+=vec3(0.017,0.017,0.024);
 if(cord||bobbin){
   float weight=0.22+0.46*ao+0.18*vis+0.096*warm;
   color=cottonTone(weight);
   color+=vec3(0.036,0.042,0.041)*(cord?1.0:0.42);
   color+=vec3(0.02,0.023,0.03)*bell((l-0.79)/0.084)*vis;
   color-=vec3(0.024,0.024,0.019)*grazing;
   color=mix(vec3(0.81,0.66,0.666),color,0.90);
 }else if(underside){
   color=cottonTone(0.141+0.416*shade)-vec3(0.003,0.015,0.007);
 }else if(dyeIs(dye,vec3(235.0,211.0,208.0))){
   color-=vec3(0.03,0.044,0.038);
 }else if(dyeIs(dye,vec3(220.0,189.0,185.0))||dyeIs(dye,vec3(203.0,173.0,179.0))){
   color-=vec3(0.051,0.064,0.063);
 }
 if(baseLayer||lattice){
   vec3 lining=mix(vec3(0.509,0.378,0.469),vec3(0.822,0.699,0.717),0.218+0.646*shade);
   lining+=vec3(0.032,0.055,0.043)*smoothstep(1156.0,1292.0,pos.y);
   lining+=0.021*moss+0.028*litFold(l,0.17)-0.027;
   lining-=vec3(0.048,0.067,0.051)*(1.0-smoothstep(1079.0,1195.0,pos.y));
   if(lattice)lining+=vec3(0.13,0.132,0.123);
   color=mix(color,lining,0.966);
 }
 float lobe=bell((pos.y-1182.0)/165.0);
 if(!baseLayer&&!lattice){
   float depth=1.0-smoothstep(-214.0,-24.0,pos.z);
   color-=vec3(0.105,0.123,0.102)*depth*(0.42+0.58*lobe)*(1.0-0.46*vis);
   float shadow=smoothstep(946.0,1087.0,pos.y);
   if(!(cord||bobbin))color-=vec3(0.054,0.06,0.05)*shadow*(0.63+0.37*(1.0-vis));
   color+=vec3(0.019,0.014,0.025)*back;
 }
 color+=0.004*weave(pos,mm);
 return mix(color,old,cord||bobbin?0.093:0.13);
}
vec3 needleLace(vec3 old,vec3 dye,vec3 N,float role,float ao,float vis,float mm){
 float h=local.y;
 float toward=dot(N,unit3(vec3(-0.41,0.66,0.82)));
 float key=smoothstep(-0.45,0.861,toward);
 float skyLight=smoothstep(0.16,0.832,vis);
 float nc_light=0.361*ao+0.261*key+0.179*skyLight+0.128*max(0.0,N.z)+0.071*max(0.0,N.y);
 float under=1.0-smoothstep(-114.0,108.0,local.z);
 float shadow=1.0-smoothstep(0.261,0.589,nc_light);
 float veil=smoothstep(0.79,1.67,mm);
 float rim=smoothstep(0.56,0.897,N.y-0.19*N.x);
 float turn=bell((N.x+0.264*N.y+0.155)/0.282)*smoothstep(0.29,0.936,N.z);
 float drop=smoothstep(931.0,1124.0,h);
 float wave=pattern(local*0.038)+0.21*pattern(local*0.081);
 vec3 rose=vec3(0.588,0.39,0.442),chalk=vec3(0.915,0.765,0.736);
 vec3 silk=mix(rose,chalk,smoothstep(-0.18,0.963,nc_light));
 silk+=vec3(0.028,0.039,0.042)*litFold(toward,0.16);
 silk+=vec3(0.037,0.041,0.055)*turn*vis;
 silk+=vec3(0.018,0.014,0.016)*wave;
 silk-=vec3(0.03,0.039,0.034)*drop;
 vec3 floss=mix(vec3(0.733,0.55,0.551),vec3(1.0,0.945,0.882),smoothstep(-0.095,1.04,nc_light));
 floss+=vec3(0.036,0.033,0.045)*turn*vis;
 float strands=weave(local,mm);
 floss+=0.011*strands;
 float amount=0.43;
 float tint=0.0;
 if(role==1.0){amount=0.93;tint=0.025;}
 else if(role==2.0){amount=0.711;tint=0.012;}
 else if(role==3.0){amount=0.89;tint=0.012;}
 else if(role==4.0){amount=0.466;tint=0.012;}
 else if(role==5.0){amount=0.62;tint=0.012;}
 else if(role==6.0){amount=0.558;tint=0.005;}
 else if(role==7.0){amount=0.71;tint=0.024;}
 else if(role==8.0){amount=0.795;tint=0.026;}
 else if(role==9.0){amount=0.36;tint=-0.004;}
 else if(role==10.0){amount=0.536;tint=0.024;}
 else if(role==11.0){amount=0.08;tint=0.001;}
 else if(role==12.0){amount=0.204;tint=-0.015;}
 else if(role==13.0){amount=0.071;tint=-0.007;}
 else if(role==14.0){amount=0.0;tint=-0.014;}
 if(role==11.0||role==13.0){
    float gloss=0.51*vis+0.35*ao+0.14*max(0.0,N.z);
    vec3 backed=mix(vec3(0.716,0.522,0.555),vec3(0.933,0.826,0.803),smoothstep(-0.127,0.899,gloss));
    silk=mix(silk,backed,0.84);
 }
 vec3 c=mix(silk,floss,amount);
 c+=tint*vec3(0.951,1.0,1.063);
 c+=vec3(0.017,0.017,0.026)*rim;
 c-=vec3(0.011,0.019,0.021)*shadow;
 c-=vec3(0.081,0.086,0.09)*under;
 float thin=1.0-smoothstep(0.13,0.73,amount);
 c=mix(c,vec3(0.904,0.775,0.773)-0.048*under,thin*veil*0.163);
 float odd=(role==11.0||role==13.0)?1.0:0.0;
 c+=vec3(0.010,0.006,0.003)*strands;
 float eyelet=bell((N.x-0.18)/0.11)*bell((N.y-0.32)/0.5);
 c+=vec3(0.057,0.055,0.063)*eyelet*amount*amount;
 vec3 base=mix(old,c,0.916+0.081*odd);
 vec3 roll=vec3(0.878,0.797,0.788);
 vec3 peak=vec3(0.129,0.157,0.147);
 vec3 shoulder=max(base-roll,vec3(0.0));
 return min(base,roll)+peak*(1.0-exp(-shoulder/peak));
}
vec3 clothSurface(vec3 color,float id,float mat,vec3 dye,vec3 N,vec4 frame,float ao,float vis,float mm){
 if(mat==0.0){
    if(id==0.0&&(frame.x==27.0||frame.x==28.0))return sleeveMaterial(color,dye,N,frame,ao,vis,mm);
    if(id==0.0&&dye.r>0.811&&dye.g>0.656)return ivoryLinens(color,dye,N,ao,vis,mm);
    if(id==6.0&&frame.z>0.5)return needleLace(color,dye,N,floor(frame.z+0.5),ao,vis,mm);
    if(id==6.0&&dye.r>0.78&&dye.g>0.65&&dye.r-dye.g<0.161)return laceMaterial(color,dye,N,local,ao,vis,mm);
 }
 return color;
}
float pileGlint(vec3 N, vec3 L, float fuzz){
 vec3 V=vec3(0.0,0.0,1.0);
 vec3 H=unit3(L+V);
 float a=max(0.0,dot(N,H));
 float b=clamp(1.0-a*a,0.0,1.0);
 return pow(b,fuzz)*(0.38+0.62*max(0.0,dot(N,L)));
}
vec3 deepPile(vec3 old,vec3 tint,vec3 N,float id,float ao,float vis,float mm){
 bool cape=id==11.0;
 float t=local.y;
 float z=local.z;
 float angle=atan((cape?0.83:0.86)*local.x,local.z);
 float fold=cape?(12.0*abs(angle)+0.96*clamp((t-348.0)/283.0,0.0,1.0)):
                  14.0*angle+0.51*sin(7.0*angle+0.1)+(t-670.0)*0.00144+0.90;
 float ridge=sin(fold+0.26*sin(fold*2.0));
 if(cape)ridge*=0.63;
 float fine=(0.74*sin(2.0*fold+0.55)+0.34*cos(3.0*fold+0.12*sin(fold)))*(cape?0.31:1.0);
 vec3 key=normalize(vec3(-0.46,0.67,0.74));
 vec3 bounce=normalize(vec3(0.78,0.30,0.39));
 float nc_light=dot(N,key), fill=dot(N,bounce);
 float facing=max(0.0,N.z);
 float diffuse=0.38*ao+0.28*vis+0.22*smoothstep(-0.34,0.90,nc_light)+0.12*max(0.0,fill);
 float velvet=pileGlint(N,key,2.35)+0.68*pileGlint(N,bounce,3.5);
 float shaved=nc_light+0.118*ridge+0.038*fine-0.175*(1.0-ao);
 float lit=litFold(shaved,0.12);
 float soft=smoothstep(0.68,0.906,shaved);
 float seat=smoothstep(0.318,0.608,diffuse);
 float valley=1.0-smoothstep(-0.45,0.40,ridge+0.21*fine);
 float top=cape?1.0-smoothstep(388.0,445.0,t):1.0-smoothstep(699.0,826.0,t);
 float flow=smoothstep(cape?368.0:715.0,cape?449.0:848.0,t);
 float edge=pow(max(0.0,1.0-facing),2.72);
 float shear=bell((N.x+0.30*N.y+0.14*cos(fold))/ 0.17);
 vec3 fabric=tint*vec3(0.948,0.984,1.016);
 float level=0.575+0.365*diffuse+0.095*lit+0.032*soft;
 vec3 result=fabric*level;
 result+=vec3(0.012,0.009,0.013)*seat;
 result+=vec3(0.074,0.071,0.087)*velvet*(0.36+0.64*vis);
 result+=vec3(0.024,0.025,0.033)*shear*(0.22+0.78*soft)*flow*(cape?0.35:1.0);
 result+=vec3(0.043,0.043,0.063)*edge*(0.39+0.61*vis);
 result+=vec3(0.02,0.017,0.022)*smoothstep(0.06,0.52,-N.y);
 result-=vec3(0.025,0.023,0.029)*valley*flow*(1.0-0.60*vis);
 result+=vec3(0.02,0.023,0.036)*(soft-0.53)*flow;
 result+=vec3(0.018,0.014,0.021)*(0.44*ridge+0.56*fine)*flow;
 float glint=bell((N.x-0.156+0.2*N.y)/0.128);
 result+=vec3(0.014,0.019,0.03)*glint*smoothstep(0.14,0.70,nc_light)*flow*(cape?0.33:1.0);
 result+=vec3(0.008,0.006,0.007)*weave(local,mm);
 result+=0.0045*pattern(local*0.084);
 if(cape){
    float shoulder=smoothstep(372.0,408.0,t)*(1.0-smoothstep(407.0,477.0,t));
    float neck=1.0-smoothstep(54.0,131.0,abs(local.x));
    float glancing=smoothstep(0.17,0.62,N.y+0.25*N.x);
    result+=vec3(0.054,0.062,0.073)*shoulder*glancing*vis;
    result-=vec3(0.032,0.034,0.039)*neck*(0.7+0.30*top);
    result-=vec3(0.047,0.042,0.054)*smoothstep(0.15,0.69,1.0-vis)*smoothstep(0.28,0.74,1.0-ao);
    result+=vec3(0.013,0.009,0.002)+vec3(0.021,0.018,0.026)*smoothstep(0.706,0.956,max(0.0,fill))*smoothstep(0.28,0.75,vis);
    float underarm=smoothstep(111.0,197.0,abs(local.x))*(1.0-smoothstep(62.0,172.0,z))*flow;
    result-=vec3(0.014,0.018,0.022)*underarm;
    float breast=bell((abs(local.x)-128.0)/59.0)*smoothstep(41.0,121.0,z);
    float longFold=bell((nc_light+0.19*fill+0.12*ridge-0.28)/0.102)*flow;
    result-=vec3(0.031,0.028,0.03)*longFold*breast;
    result+=vec3(0.023,0.022,0.032)*glancing*shoulder*(0.53+vis*0.47);
    result-=vec3(0.013,0.014,0.018)*smoothstep(0.33,0.71,flow)*soft;
    if(dyeIs(tint,vec3(79.0,69.0,89.0)))result-=vec3(0.019,0.018,0.025);
    result+=vec3(0.018,0.017,0.016)+vec3(0.011,0.015,0.009)*breast;
    float creaseDown=bell((t-541.0+0.10*abs(local.x))/90.0)*smoothstep(65.0,126.0,z);
    result-=vec3(0.044,0.036,0.047)*creaseDown*bell((abs(local.x)-81.0-0.113*(t-449.0))/13.0);
    result+=vec3(0.047,0.053,0.054)*breast*glancing*bell((t-414.0)/29.0);
    float rod=bell((cos(fold*0.51)+0.12*sin(0.062*t)-0.713)/0.129);
    result+=vec3(0.016,0.018,0.026)*rod*glancing*flow*vis;
    result-=vec3(0.031,0.029,0.034)*smoothstep(0.28,0.62,valley+0.12*cos(0.021*z))*(1.0-glancing)*flow;
    result+=vec3(0.023,0.021,0.027)*soft*(1.0-neck)*vis;
    if(tint.r>0.30)result+=vec3(0.009,0.004,0.014)*(0.33+0.67*soft);
 }else{
    float shadow=1.0-smoothstep(730.0,850.0,t);
    float elbow=smoothstep(16.0,117.0,local.z)*shadow;
    float tower=bell((t-965.0)/185.0)*smoothstep(138.0,247.0,abs(local.x));
    result-=vec3(0.060,0.057,0.048)*shadow*(1.0-0.52*vis);
    result+=vec3(0.054,0.053,0.066)*tower*(0.16+0.84*soft);
    result+=vec3(0.013,0.012,0.017)*bell((t-943.0)/96.0)*glint;
    result+=vec3(0.020,0.024,0.023)*smoothstep(956.0,1117.0,t)*max(0.0,nc_light);
    if(dyeIs(tint,vec3(75.0,61.0,80.0)))result=mix(vec3(0.183,0.144,0.208),result,0.42);
 }
 return mix(old,result,cape?0.84:0.72);
}
vec3 laidThread(vec3 old,vec3 dye,vec3 N,float id,float mat,float ao,float vis,float mm){
  vec3 w=unit3(vec3(-0.37,0.69,0.80)),e=unit3(vec3(0.88,0.18,0.64));
  float nc_light=clamp(dot(N,w),0.0,1.0);
  float side=clamp(dot(N,e),0.0,1.0);
  float key=smoothstep(0.19,0.96,nc_light);
  float l=0.285*key+0.282*vis+0.21*ao+0.163*side+0.06*N.z;
  float base=dot(dye,vec3(0.30,0.62,0.08));
  float value=smoothstep(0.33,0.866,base);
  float weight=0.296*value+0.504*l+0.072;
  float u=dot(local,vec3(0.027,0.0087,-0.013))+0.33*sin(0.031*local.y+0.024*local.x);
  float stroke=0.5+0.5*cos(u);
  float fine=weave(local,mm);
  float under=1.0-smoothstep(0.40,0.66,base);
  float soft=0.22+0.78*smoothstep(0.05,0.76,vis);
  float foil=smoothstep(0.74,0.999,stroke)*(0.26+0.74*key);
  float sweep=bell((N.x+0.32*N.y-0.174)/0.235)*smoothstep(0.1,0.92,N.z);
  float returnLight=bell((N.y-0.55)/0.261)*smoothstep(0.1,0.84,N.z);
  vec3 color=mix(vec3(0.399,0.255,0.266),vec3(0.831,0.679,0.539),smoothstep(0.096,0.82,weight));
  color=mix(color,dye*vec3(1.04,1.015,0.994),0.23);
  color+=vec3(0.089,0.092,0.102)*(0.36*stroke+0.33*sweep+0.31*key)*soft;
  color+=vec3(0.124,0.125,0.137)*foil*(0.65+0.35*soft);
  color+=vec3(0.078,0.066,0.079)*returnLight*vis;
  color+=vec3(0.033,0.030,0.026)*smoothstep(0.54,0.86,value);
  color+=vec3(0.022,0.021,0.018)*fine;
  color-=vec3(0.052,0.038,0.028)*under;
  color-=vec3(0.066,0.067,0.063)*(1.0-ao);
  float material=mat==4.0?1.0:0.47;
  if(id==11.0){
    float badge=bell((local.x-143.0)/49.0)*bell((local.y-514.0)/48.0);
    color=mix(color,vec3(0.769,0.608,0.482),0.52*badge);
    color+=vec3(0.011,0.018,0.028)*badge*key;
  }
  color+=material*0.014*vis;
  color=mix(color,vec3(0.89,0.747,0.627),0.10*max(0.0,N.y));
  if(id==6.0){
     float lower=(dyeIs(dye,vec3(189.0,148.0,121.0))||dyeIs(dye,vec3(181.0,140.0,121.0))||dyeIs(dye,vec3(163.0,122.0,112.0)))?1.0:0.0;
     float high=bell((N.x+0.193)/0.086)*smoothstep(0.33,0.91,N.z);
     color+=high*lower*vec3(0.131,0.131,0.144)*soft;
     color-=vec3(0.062,0.046,0.038)*smoothstep(0.09,0.49,under);
     float laid=dyeIs(dye,vec3(243.0,208.0,171.0))||dyeIs(dye,vec3(226.0,181.0,145.0))?1.0:0.0;
     color-=laid*vec3(0.029,0.029,0.039);
     old-=laid*vec3(0.083,0.071,0.055);
  }
  if(id==11.0){
     float leaf=dyeIs(dye,vec3(206.0,170.0,148.0))?1.0:0.0;
     float seal=bell((local.x-143.0)/47.0)*bell((local.y-514.0)/46.0);
     float rim=smoothstep(524.0,559.0,local.y);
     float pile=0.35*ao+0.4*vis+0.25*key;
     vec3 silk=mix(vec3(0.426,0.277,0.267),vec3(0.822,0.715,0.628),smoothstep(0.037,0.90,pile+0.032*stroke));
     silk+=vec3(0.076,0.061,0.049)*stroke*sweep;
     silk+=vec3(0.106,0.121,0.13)*foil*(1.0-0.71*leaf)*vis;
     silk-=vec3(0.096,0.105,0.083)*leaf*rim;
     silk-=vec3(0.046,0.039,0.025)*rim*(1.0-leaf);
     silk+=vec3(0.083,0.061,0.059)*bell((stroke-0.913)/0.14)*key*rim;
     silk-=vec3(0.043,0.033,0.017)*leaf*(1.0-0.61*rim);
     silk-=vec3(0.027,0.029,0.017)*smoothstep(1.0,2.4,mm);
     silk=mix(silk,vec3(0.728,0.556,0.449),0.39*seal);
     float mixThread=0.64+0.103*rim;
     color=mix(color,silk,mixThread);
     old=mix(old,silk,0.53+0.22*leaf);
  }
  float cover=smoothstep(0.82,2.8,mm);
  float behind=1.0-smoothstep(0.09,0.53,N.z);
  color=mix(color,vec3(0.481,0.384,0.349),0.22*behind+0.18*cover);
  return clamp(mix(old,color,0.68),0.0,0.968);
}
vec3 cravatSilk(vec3 old,vec3 dye,vec3 N,float ao,float vis,float mm){
 bool mainLoop=dyeIs(dye,vec3(138.0,77.0,94.0));
 bool face=dyeIs(dye,vec3(113.0,63.0,81.0));
 bool reverse=dyeIs(dye,vec3(74.0,38.0,57.0));
 bool gold=dyeIs(dye,vec3(211.0,148.0,138.0))||dyeIs(dye,vec3(235.0,179.0,160.0));
 float x=local.x-11.0,span=abs(x);
 float y=local.y-392.0-span*0.134;
 float right=smoothstep(-13.0,13.0,x);
 float height=smoothstep(425.0,509.0,local.y);
 float exposure=dot(N,unit3(vec3(-0.34,0.62,0.9)));
 float indirect=dot(N,unit3(vec3(0.68,0.39,0.58)));
 float tone=0.314*ao+0.242*vis+0.238*smoothstep(0.13,0.92,exposure)
  +0.158*smoothstep(-0.079,0.92,indirect)+0.048*N.z;
 float dart=bell((span-26.0)/15.8)*bell((y+1.61+0.012*(span-23.0)*(span-23.0))/7.16);
 float rim=smoothstep(46.0,71.0,span);
 float glancing=pow(max(0.0,1.0-N.z),2.0)*(0.22+0.78*vis);
 float slope=dot(N,unit3(vec3(0.51-0.28*right,0.43,0.816)));
 float side=bell((N.x-0.25*N.y-0.191)/0.186);
 float crown=bell((span-64.0+3.0*N.y)/7.41);
 float key=bell((N.y+0.22*N.x-0.407)/0.153)*smoothstep(0.31,0.92,N.z);
 float fill=pow(max(0.0,slope),10.0);
 float roll=bell((y+7.0)/11.5)*bell((span-60.0)/22.0);
 vec3 c;
 if(gold){
   c=mix(vec3(0.529,0.315,0.294),vec3(0.984,0.813,0.73),tone);
   c+=vec3(0.123,0.105,0.105)*(key+0.86*side)*(0.4+0.6*vis);
   c+=0.125*crown*max(0.0,exposure);
   c-=vec3(0.076,0.083,0.066)*(1.0-ao);
 }else if(mainLoop){
   c=mix(vec3(0.257,0.131,0.179),vec3(0.489,0.327,0.379),smoothstep(0.08,0.962,tone));
   c-=vec3(0.126,0.101,0.098)*dart;
   c-=vec3(0.036,0.026,0.037)*bell((y-13.0)/7.0)*(1.0-0.83*rim);
   c+=vec3(0.062,0.041,0.044)*fill;
   c+=vec3(0.043,0.034,0.041)*side*max(0.0,exposure);
   c+=vec3(0.114,0.107,0.114)*glancing;
   float reflection=roll*(0.39+0.61*right)+crown*rim*(0.125+0.53*right);
   c+=vec3(0.146,0.112,0.124)*reflection*(0.24+0.48*key+0.28*indirect);
   c+=vec3(0.092,0.077,0.083)*key*(0.24+0.76*rim)*vis;
 }else if(reverse){
   c=mix(vec3(0.237,0.132,0.182),vec3(0.396,0.246,0.293),tone);
   c-=vec3(0.031,0.033,0.029)*dart;
   c+=vec3(0.076,0.055,0.069)*glancing+0.034*key;
   c+=vec3(0.028,0.012,0.011)*height;
 }else{
   float crease=bell((span-(17.0+0.277*(local.y-410.0)))/8.0);
   c=mix(vec3(0.349,0.202,0.236),vec3(0.493,0.302,0.361),tone);
   if(!face)c-=vec3(0.037,0.035,0.041);
   c+=vec3(0.017,0.014,0.01)*height;
   c+=vec3(0.079,0.064,0.061)*bell((span-42.0-0.144*(local.y-492.0))/4.13)*height*max(0.1,N.z);
   c+=vec3(0.046,0.03,0.039)*side*exposure;
   c-=vec3(0.093,0.068,0.061)*crease*(1.0-0.91*height);
   c+=vec3(0.046,0.029,0.041)*bell((N.x+0.31)/0.131)*max(0.0,N.z)*height;
   c+=vec3(0.034,0.034,0.031)*max(0.0,indirect)*right;
   c+=vec3(0.042,0.027,0.032)*glancing;
 }
 c+=vec3(0.007,0.006,0.007)*weave(local,mm);
 return mix(old,c,mainLoop?0.869:0.84);
}
vec3 ribbonDye(vec3 old,vec3 dye,vec3 N,float id,float ao,float vis,float mm){
  bool neck=id==0.0;
  if(neck&&local.y<552.0)return cravatSilk(old,dye,N,ao,vis,mm);
  bool bonnet=id==1.0;
  bool streaming=id==8.0||id==9.0;
  float base=dot(dye,vec3(0.26,0.61,0.13));
  float side=local.x<0.0?-1.0:1.0;
  vec3 halfLight=unit3(vec3(-0.28,0.51,0.83));
  float l=dot(N,halfLight);
  float wrap=clamp(0.24+0.76*l,0.0,1.0);
  float halfTone=0.26*ao+0.22*vis+0.22*wrap+0.14*litFold(l,0.137)+0.16*N.z;
  float seam=pow(1.0-abs(N.z),2.1);
  float edge=bell((N.x-0.287*N.y-0.31)/0.119);
  float strip=bell((N.y+0.114*N.x-0.491)/0.095);
  float silky=pow(max(0.0,l),12.0);
  float diffuse=0.50+0.533*halfTone;
  float tall=streaming?smoothstep(972.0,1337.0,local.y):0.0;
  float fold=bell((N.x+0.48*N.y+0.53)/0.23);
  vec3 baseDye=dye*vec3(1.002,0.976,0.966);
  vec3 outC=baseDye*diffuse;
  outC+=vec3(0.019,0.018,0.024)*(1.0-ao);
  outC-=vec3(0.069,0.052,0.061)*smoothstep(0.32,0.94,1.0-halfTone);
  outC+=vec3(0.19,0.13,0.123)*silky*(0.38+0.62*vis);
  outC+=vec3(0.117,0.098,0.098)*seam*vis;
  outC+=vec3(0.075,0.053,0.067)*edge*(0.44+0.56*vis);
  outC+=vec3(0.154,0.116,0.126)*strip*pow(max(0.0,N.z),2.0)*vis;
  outC+=vec3(0.039,0.026,0.029)*fold;
  if(streaming){
    float ribbonSheen=bell((N.x+0.16)/0.33)*smoothstep(0.27,0.76,N.z);
    outC+=vec3(0.087,0.045,0.051)*(0.35+0.65*tall);
    float bank=smoothstep(0.45,0.897,N.z)*bell((N.x-0.124)/0.42);
    outC+=vec3(0.108,0.080,0.081)*bank*(0.4+0.6*vis);
    outC+=vec3(0.123,0.105,0.104)*bell((N.x+0.265*N.y-0.368)/0.088)*(0.47+0.53*vis);
    outC+=vec3(0.106,0.055,0.062)*ribbonSheen*(0.33+0.67*vis);
    outC+=0.012*pattern(local*0.047);
  }else if(neck||bonnet){
    outC+=vec3(0.011,0.005,0.005)*wrap;
    if(neck){
      float span=abs(local.x-11.0);
      float dart=smoothstep(12.0,45.0,span)*(1.0-smoothstep(63.0,86.0,span));
      float upper=1.0-smoothstep(419.0,458.0,local.y);
      float edgeRoll=bell((N.x+0.42*N.y-0.18)/0.193);
      outC-=vec3(0.068,0.055,0.057)*(1.0-0.75*dart);
      outC-=0.029*(1.0-vis);
      outC+=upper*dart*vec3(0.193,0.13,0.151)*edgeRoll*wrap;
    }else{
      outC+=vec3(0.034,0.027,0.023)*smoothstep(0.39,0.96,vis);
      outC+=vec3(0.161,0.112,0.101)*bell((N.y+0.19*N.x-0.49)/0.087);
    }
    outC+=vec3(0.083,0.05,0.064)*smoothstep(0.84,0.973,base);
  }else{
    outC+=vec3(0.207,0.158,0.168)*bell((l-0.84)/0.11)*vis;
    outC+=vec3(0.09,0.053,0.055)*strip*vis;
    outC+=vec3(0.032,0.019,0.024)*side;
  }
  if(id==7.0){
    vec3 b=local-vec3(263.0*side+5.0,side<0.0?987.0:974.0,190.0);
    float u=abs(0.73168887*b.x-0.68163876*side*b.z);
    float panel=1.0-smoothstep(51.0,78.0,u);
    float gather=bell((u-19.0)/10.7)*bell((b.y-1.0)/14.0);
    float valley=bell((b.y+0.109*u+1.0)/(2.94+0.09*u));
    float lip=bell((u-53.0)/4.2)*smoothstep(0.2,0.71,N.z);
    float sweep=bell((N.y+0.162*N.x-0.417)/0.152)*smoothstep(0.31,0.94,N.z)*vis;
    float knot=1.0-smoothstep(13.0,25.0,u);
    outC-=vec3(0.121,0.069,0.083)*gather;
    outC-=vec3(0.074,0.039,0.051)*panel*valley;
    outC+=vec3(0.067,0.034,0.048)*lip*wrap;
    outC+=vec3(0.149,0.107,0.127)*sweep;
    outC*=1.0-0.236*knot;
  }
  outC+=vec3(0.009,0.006,0.006)*weave(local,mm);
  return mix(old,outC,id==7.0?0.773:0.64);
}
vec3 brocade(vec3 old,float id,float mat,vec3 dye,vec3 N,float group,float ao,float vis,float mm){
 if(id==6.0||id==11.0){
   if(id==11.0&&mat==0.0&&dye.r>0.42&&local.y>469.0){
     float lining=dot(dye,vec3(0.26,0.58,0.16));
     float key=clamp(dot(N,normalize(vec3(-0.55,0.46,0.72))),0.0,1.0);
     float glow=smoothstep(0.76,0.93,key)*vis;
     float nc_light=0.34*ao+0.23*vis+0.22*key+0.14*N.y+0.07*N.z;
     vec3 liningColor=mix(vec3(0.183,0.134,0.184),vec3(0.449,0.335,0.403),smoothstep(-0.11,0.98,nc_light));
     liningColor+=vec3(0.057,0.054,0.058)*glow+0.04*lining;
     liningColor+=vec3(0.026,0.012,0.009)*bell((local.y-650.0)/28.0);
     return mix(old,liningColor,0.681);
   }
   if(mat==4.0||(id==6.0&&mat==0.0&&dye.r-dye.g>0.084&&dye.b<dye.g+0.012&&dye.r<0.87)){
     return laidThread(old,dye,N,id,mat,ao,vis,mm);
   }
   if(mat==0.0&&dye.r<0.355&&dye.b>dye.g+0.045){
     if(dye.r<0.217)return old;
     return deepPile(old,dye,N,id,ao,vis,mm);
   }
   if(id==6.0&&mat==7.0){
     vec3 fabric=deepPile(old,vec3(0.417,0.365,0.455),N,id,ao,vis,mm);
     float halo=bell((N.x-0.24)/0.23)*smoothstep(0.18,0.68,N.z);
     fabric+=vec3(0.08,0.081,0.096)*halo*vis;
     return mix(old,fabric,0.67);
   }
 }
 if((id==0.0||id==1.0||id==7.0||id==8.0||id==9.0)&&mat==7.0&&dye.r-dye.g>0.1&&dye.r<(id==0.0?0.962:0.865)){
   return ribbonDye(old,dye,N,id,ao,vis,mm);
 }
 if((id==7.0||id==8.0||id==9.0)&&mat==4.0&&dye.r-dye.g>0.18&&dye.g>0.45){
    vec3 selvedge=laidThread(old,dye,N,id,mat,ao,vis,mm);
    return mix(old,selvedge,0.44);
 }
 return old;
}
mat2 jewelAngle(float a){float c=cos(a),s=sin(a);return mat2(vec2(c,s),vec2(-s,c));}
vec3 unmount(vec3 d,vec3 axis){
 d.xy=jewelAngle(-axis.z)*d.xy;
 d.xz=jewelAngle(axis.y)*d.xz;
 d.yz=jewelAngle(-axis.x)*d.yz;
 return d;
}
vec3 domeOfPin(vec3 q,float arg_yaw){
  vec2 t=q.xy/vec2(13.3,18.3);
  float h=sqrt(max(0.043,1.0-dot(t,t)));
  vec3 m=unit3(vec3(t*vec2(0.564,0.41),h));
  m.yz=jewelAngle(-0.08)*m.yz;
  m.xz=jewelAngle(-0.13)*m.xz;
  m.xy=jewelAngle(0.12)*m.xy;
  m.y=-m.y;
  m.xz=jewelAngle(arg_yaw)*m.xz;
  return m;
}
vec3 blueGlass(vec3 pigment,vec3 N,vec2 lens,float ao,float vis,float mm,vec2 angles,bool pin){
 float radius=length(lens);
 vec3 I=vec3(0.0,0.0,-1.0);
 vec3 R=reflect(I,N);
 vec3 T=refract(I,N,0.595);
 T.xz=jewelAngle(-angles.x)*T.xz;
 T.yz=jewelAngle(-angles.y)*T.yz;
 T.y=-T.y;
 if(pin)T=unmount(T,vec3(-0.08,0.13,0.12));
 float dome=sqrt(max(0.013,1.0-dot(lens,lens)));
 vec2 P=lens+T.xy*vec2(0.563,0.41)*(0.59+dome)/max(0.423,-T.z);
 float turn=atan(P.y,P.x+0.00001);
 float a=floor(turn*1.909859+0.5)*0.5235988;
 float wind=turn-a;
 float rise=clamp(length(P)*cos(wind),0.0,1.0);
 vec3 pavilion=unit3(vec3(0.73*cos(a),0.57*sin(a),-0.77));
 vec3 ray=reflect(T,pavilion);
 float flare=pow(max(0.0,dot(ray,unit3(vec3(0.29,-0.76,0.65)))),5.0);
 float facet=sin(7.0*a+0.51)*0.32+0.68*flare;
 float blur=1.0-smoothstep(0.34,1.631,mm);
 float nc_light=smoothstep(-0.4,0.982,0.754*lens.y+0.21*lens.x+0.311*P.y);
 vec3 c=mix(vec3(0.064,0.042,0.145),vec3(0.073,0.244,0.553),0.13+0.87*nc_light);
 c+=vec3(0.104,0.089,0.19)*bell((lens.y+0.21)/0.50)*bell((lens.x+0.325)/0.46);
 c+=vec3(0.058,0.165,0.191)*smoothstep(0.32,0.76,nc_light)*bell((radius-0.61)/0.26);
 c+=vec3(0.074,0.115,0.141)*facet*blur*smoothstep(0.14,0.82,rise);
 float waist=bell((radius-0.825)/0.099);
 float rim=bell((radius-0.936)/0.061);
 float band=bell((lens.y-0.704+0.31*lens.x*lens.x)/0.125)*bell((lens.x+0.029)/0.63);
 c+=vec3(0.117,0.282,0.341)*band;
 c+=vec3(0.151,0.223,0.31)*waist*(0.21+0.79*nc_light);
 c-=vec3(0.047,0.095,0.133)*rim;
 c=mix(c,vec3(0.051,0.031,0.105),0.48*smoothstep(0.863,1.03,radius));
 float edge=pow(1.0-abs(N.z),3.0);
 float box=pow(max(0.0,dot(R,unit3(vec3(-0.51,0.67,0.55)))),11.0);
 float skyPanel=pow(max(0.0,dot(R,unit3(vec3(0.37,0.48,0.87)))),25.0);
 c+=vec3(0.192,0.241,0.32)*box+vec3(0.083,0.112,0.14)*skyPanel;
 float line=bell((R.x+0.72-0.12*R.y)/(0.058+0.041*mm))*bell((R.y-0.252)/0.53);
 float opposite=bell((R.x-0.77-0.16*R.y)/(0.038+0.031*mm))*bell((R.y+0.279)/0.39);
 c+=vec3(0.283,0.401,0.53)*line+vec3(0.24,0.163,0.12)*opposite;
 c+=vec3(0.134,0.163,0.214)*edge;
 if(pin){
   float body=dyeIs(pigment,vec3(55.0,53.0,81.0))?1.0:0.0;
   float glint=dyeIs(pigment,vec3(183.0,210.0,239.0))?1.0:0.0;
   float arc=dyeIs(pigment,vec3(159.0,174.0,204.0))?1.0:0.0;
   float stepped=(1.0-body)*(1.0-glint)*(1.0-arc)*(1.0-step(0.91,pigment.r));
   c+=(pigment-vec3(0.431,0.491,0.599))*vec3(0.421,0.701,0.768)*stepped;
   c+=vec3(0.083,0.138,0.16)*glint+0.179*arc*vec3(1.0,1.21,1.38);
   c+=vec3(0.024,0.045,0.066)*stepped*flare;
   c+=vec3(0.252,0.271,0.339)*bell((lens.x-0.27)/0.19)*bell((lens.y+0.52)/0.293);
 }else{
   float gleam=bell((N.x+0.374+0.039*N.y)/0.133)*bell((N.y-0.34)/0.216);
   c+=vec3(0.567,0.54,0.491)*gleam;
 }
 c*=0.88+0.08*ao+0.04*vis;
 if(pigment.r>0.928){
   float sheen=smoothstep(0.19,0.929,N.z+0.51*N.y);
   c=mix(c,mix(vec3(0.67,0.768,0.929),vec3(1.0,0.999,0.982),sheen),0.741+0.256*sheen);
 }
 return clamp(c,0.0,1.0);
}
vec3 giltMount(vec3 original,vec3 dye,vec3 N,float ao,float vis,float mm,float group){
 float thin=smoothstep(0.65,1.85,mm);
 float sheen=pow(1.0-abs(N.z),3.0);
 float reflection=dot(N,normalize(vec3(-0.42,0.51,0.775)));
 float polishing=dot(N,normalize(vec3(0.46,-0.31,0.79)));
 float brown=dot(dye,vec3(0.33,0.60,0.07));
 float ambient=0.43*ao+0.21*vis+0.21*max(0.0,N.y)+0.15*max(0.0,reflection);
 float s=clamp((brown-0.249)*0.893+0.43*ambient+0.02,0.0,1.0);
 vec3 low=vec3(0.28,0.16,0.175);
 vec3 honey=vec3(0.742,0.526,0.403);
 vec3 clear=vec3(0.997,0.869,0.673);
 vec3 c=mix(low,honey,smoothstep(0.078,0.725,s));
 c=mix(c,clear,0.61*smoothstep(0.62,1.0,s));
 c=mix(c,dye*vec3(0.903,0.822,0.844),0.19);
 vec3 env=reflect(vec3(0.0,0.0,-1.0),N);
 float dark=bell((env.y+0.16-0.34*env.x)/0.42);
 float strip=stripLight(env,vec3(0.967,-0.183,0.331),0.18+0.06*thin);
 float box=stripLight(env,vec3(-0.29,0.83,-0.31),0.137+0.08*thin);
 float key=pow(max(0.0,reflection),mix(36.0,13.0,thin));
 float lamp=pow(max(0.0,polishing),21.0)*0.71;
 float glint=pow(max(0.0,reflection),mix(122.0,34.0,thin));
 c*=1.0-0.34*dark;
 float cavity=1.0-smoothstep(0.239,0.731,ao);
 c-=vec3(0.074,0.067,0.051)*cavity;
 c+=vec3(0.136,0.104,0.062)*sheen+0.106*pow(max(0.0,reflection),7.0);
 c+=vec3(0.338,0.285,0.237)*(strip*0.55+0.47*box+0.53*lamp);
 c+=vec3(0.52,0.503,0.482)*(key*0.54+0.65*glint)*(1.0-0.37*thin);
 c+=vec3(0.049,0.031,0.029)*smoothstep(0.27,0.82,brown);
 c-=vec3(0.127,0.087,0.065)*(1.0-ao)*(0.45+0.55*(1.0-vis));
 c=mix(c,vec3(0.985,0.876,0.759),0.56*smoothstep(0.76,0.953,brown));
 if(group==10.0)c=mix(c,vec3(dot(c,vec3(0.24,0.59,0.17)))*vec3(0.919,0.832,0.888),0.74);
 return min(vec3(1.0),mix(original,c,0.56+0.28*smoothstep(0.0,0.78,vis)));
}
vec3 enamelFace(vec3 old,vec3 c,vec3 N,vec3 rest,float vis,float ao){
  vec3 q=unmount(rest-vec3(91.0,825.0,219.0),vec3(0.53,0.34,0.036));
  vec2 p=q.xy/vec2(27.9,33.3);
  float ring=length(p);
  float glaze=bell((p.y-0.34)/0.68)*bell((p.x+0.29)/0.76);
  vec3 body=mix(vec3(0.764,0.564,0.493),vec3(0.983,0.88,0.819),smoothstep(0.97,0.18+1.0,1.795-ring));
  vec3 shade=mix(vec3(0.574,0.393,0.352),vec3(0.903,0.795,0.765),smoothstep(-0.3,0.87,0.12+0.68*ao+0.23*vis));
  body=mix(body,shade,0.43)+glaze*vec3(0.042,0.062,0.069);
  body-=vec3(0.09,0.065,0.053)*bell((ring-0.812)/0.06);
  float inner=bell((ring-0.694)/0.026);
  body+=vec3(0.036,0.029,0.025)*inner;
  float arctic=bell((N.x+0.29)/0.542)*bell((N.y-0.31)/0.58);
  float stripe=bell((N.x+0.302*N.y-0.115)/0.15);
  body+=vec3(0.049,0.048,0.057)*arctic+0.041*stripe;
  body*=vec3(0.937,0.939,0.937);
  body+=vec3(0.054,0.064,0.071)*bell((ring-0.624)/0.013);
  body-=vec3(0.066,0.065,0.062)*bell((ring-0.584)/0.014);
  body+=vec3(0.049,0.028,0.048)*bell((p.y+0.396)/0.491);
  body+=vec3(0.039,0.066,0.089)*bell((p.x+0.114)/0.574)*bell((p.y-0.386)/0.577);
  if(c.r>0.94){
     float coverage=dyeIs(c,vec3(255.0,245.0,235.0))?0.316:0.671;
     body=mix(body,vec3(1.0,0.991,0.961),coverage*(0.66+0.34*max(0.0,N.z)));
   }
  return mix(old,body,0.9);
}
vec3 quartz(vec3 old,vec3 dye,vec3 N,float vis,float ao,float mm){
 float s=sign(local.x);
 vec3 b=local-vec3(263.0*s+5.0,s<0.0?987.0:974.0,190.0);
 float u=0.73168887*b.x-0.68163876*s*b.z;
 vec2 p=vec2(u/10.0,(b.y+3.0)/13.2);
 float r=length(p);
 float bevel=bell((r-0.88)/0.081);
 float edge=pow(max(0.0,1.0-N.z),2.7);
 vec3 ray=reflect(vec3(0.0,0.0,-1.0),N);
 float cloud=pow(max(0.0,dot(ray,unit3(vec3(-0.64,0.62,0.64)))),5.0);
 float flash=pow(max(0.0,dot(ray,unit3(vec3(0.44,0.53,0.81)))),21.0);
 float strip=bell((ray.x-0.37*ray.y-0.165)/(0.061+0.024*mm))*smoothstep(-0.43,0.71,N.z);
 float depth=smoothstep(-0.41,0.82,p.y);
 vec3 c;
 if(dyeIs(dye,vec3(197.0,172.0,170.0))){
   vec3 rose=mix(vec3(0.348,0.168,0.27),vec3(0.906,0.586,0.439),depth);
   float milk=smoothstep(0.18,0.881,0.58+0.23*p.x-0.55*p.y+0.22*cloud);
   rose=mix(rose,vec3(0.607,0.476,0.618),0.49*milk);
   rose+=vec3(0.213,0.214,0.241)*bell((p.y+0.21*p.x+0.146)/0.432);
   float arch=bell((p.y-0.53+0.33*p.x*p.x)/0.157)*bell((p.x-0.131)/0.76);
   float lees=bell((p.y-0.67)/0.43)*bell((p.x-0.194)/0.58);
   c=rose+vec3(0.196,0.27,0.357)*arch+0.193*lees;
   c+=vec3(0.115,0.132,0.173)*bevel;
   c-=vec3(0.103,0.117,0.107)*smoothstep(0.91,1.02,r);
 }else if(dyeIs(dye,vec3(232.0,211.0,191.0))){
    c=mix(vec3(0.383,0.196,0.221),vec3(0.956,0.79,0.677),0.39+0.61*N.z);
 }else{
   float value=dot(dye,vec3(0.238,0.640,0.122));
   float l=0.18*vis+0.26*ao+0.26*N.z+0.3*max(0.0,N.y);
   c=mix(vec3(0.291,0.109,0.191),vec3(0.987,0.836,0.724),smoothstep(0.406,0.974,0.64*value+0.36*l));
   c+=vec3(0.149,0.137,0.116)*depth;
 }
 c+=vec3(0.131,0.152,0.202)*cloud+vec3(0.285,0.244,0.208)*flash;
 c+=vec3(0.22,0.174,0.143)*strip+0.124*edge;
 return clamp(mix(old,c,0.869),0.0,1.0);
}
vec3 cabochon(vec3 old,vec3 dye,vec3 N,float skyLight,float mm){
 bool blue=dye.b>dye.r;
 vec3 center=blue?vec3(-157.7,127.8,26.0):vec3(-164.9,174.85,29.8);
 vec3 d=local-center;
 float yaw=blue?0.382:0.135;
 vec2 p=jewelAngle(-yaw)*(d.xy-vec2(0.083*d.z,0.0))/vec2(22.5,22.85);
 float q=length(p);
 float radius=pow(dot(p*p,p*p),0.25);
 vec3 R=reflect(vec3(0.0,0.0,-1.0),N);
 float roll=bell((R.x+0.34-0.13*R.y)/0.227);
 float window=bell((R.x+0.581+0.25*R.y)/(0.034+0.033*mm))*bell((R.y-0.287)/0.478);
 float bevel=bell((radius-0.697)/(0.055+0.008*mm));
 float flash=bell((p.x+0.408-0.25*p.y)/0.166)*bell((p.y+0.516)/0.27);
 float tint=smoothstep(-0.712,0.795,p.y+0.14*p.x);
 vec3 dark=blue?vec3(0.117,0.126,0.341):vec3(0.521,0.253,0.095);
 vec3 middle=blue?vec3(0.248,0.415,0.703):vec3(0.917,0.539,0.147);
 vec3 spark=blue?vec3(0.423,0.842,1.0):vec3(1.0,0.936,0.609);
 vec3 c=mix(dark,middle,0.19+0.54*tint+0.25*skyLight);
 float stage=bell((p.y-0.42+0.073*p.x)/0.186)*bell(p.x/0.688);
 float lens=bell((p.x+0.186)/0.62)*bell((p.y+0.096)/0.556);
 c=mix(c,spark,0.43*stage+0.15*lens);
 float facet=smoothstep(0.698,0.766,radius);
 float side=abs(abs(p.y)-abs(p.x));
 float attention=clamp(0.5-0.22*R.x+0.23*R.y+0.184*tint,0.0,1.0);
 c=mix(c,mix(middle,spark,attention),0.66*facet);
 c+=vec3(0.075,0.095,0.128)*roll+0.128*flash;
 c+=vec3(0.232,0.217,0.225)*window;
 c+=vec3(0.067,0.066,0.059)*bevel;
 c-=vec3(0.069,0.051,0.043)*facet*bell(side/0.071);
 c+=0.031*bell((q-0.41)/0.142);
 return clamp(mix(old,c,0.667),0.0,1.0);
}
vec3 setJewel(vec3 color,float id,float mat,vec3 c,vec3 unitN,vec3 bent,float group,float ao,float vis,float mm){
  vec3 N=unit3(mix(unitN,bent,0.46*smoothstep(-0.12,0.49,dot(unitN,bent))));
  if(mat==5.0){
    if(group==19.0)return cabochon(color,c,N,vis,mm);
    if(id==0.0 && local.y<423.0){
      vec3 q=unmount(local-vec3(11.0,392.0,137.0),vec3(-0.08,0.13,0.12));
      vec3 optical=domeOfPin(q,surface.y);
      float edge=smoothstep(0.932,1.06,length(q.xy/vec2(13.3,18.3)));
      float bead=smoothstep(0.91,0.97,c.r);
      vec3 G=unit3(mix(optical,N,max(0.065*edge,0.91*bead)));
      return blueGlass(c,G,q.xy/vec2(13.3,18.3),0.73,0.79,mm,vec2(surface.y,0.0),true);
    }
    if(id==5.0)return blueGlass(c,N,vec2(local.x-sign(local.x)*44.0,local.y-1506.0)/vec2(11.0,16.0),ao,vis,mm,surface.yz,false);
    if(id==0.0 && local.y>739.0)return enamelFace(color,c,N,local,vis,ao);
    if(id==0.0 && local.y<518.0){
      vec3 sub=mix(color,c,0.39);
      float pool=bell((N.y+0.47)/0.345);
      sub+=vec3(0.115,0.126,0.157)*pool;
      sub-=vec3(0.059,0.039,0.026)*smoothstep(0.18,0.78,N.x);
      return sub;
    }
    if(id==7.0)return quartz(color,c,N,vis,ao,mm);
  }
  if(mat==4.0 && (id==0.0||group==17.0||group==5.0||group==13.0||group==7.0||group==10.0)){
    if(group==17.0&&dyeIs(c,vec3(215.0,194.0,188.0))){
      float shell=bell((N.x-0.27*N.y+0.39)/0.22);
      vec3 pearl=mix(vec3(0.547,0.368,0.376),vec3(0.987,0.889,0.799),0.31+0.44*N.z+0.185*N.y);
      pearl+=vec3(0.149,0.141,0.169)*shell+0.049*pow(1.0-N.z,3.0);
      vec3 R=reflect(vec3(0.0,0.0,-1.0),N);
      float film=bell((R.y+0.36)/0.467);
      pearl+=vec3(0.039,0.073,0.109)*film;
      pearl-=vec3(0.048,0.023,0.044)*smoothstep(0.13,0.75,-N.y);
      pearl+=vec3(0.081,0.064,0.042)*bell((R.x+0.44)/0.217);
      return mix(color,pearl,0.72);
    }
    if(id==7.0&&c.r-c.g>0.18&&c.g>0.45)return color;
    float softer=id==0.0&&local.y>740.0?0.61:1.0;
    if(id==0.0&&local.y>632.0&&local.y<800.0&&local.z>83.0){
       float catchLight=pow(max(0.0,dot(N,normalize(vec3(-0.27,0.38,0.85)))),6.0);
       vec3 chain=mix(vec3(0.34,0.214,0.191),vec3(0.95,0.738,0.548),0.18+0.54*catchLight+0.18*ao+0.10*vis);
       return mix(chain,giltMount(color,c,N,ao,vis,mm,id),0.59);
    }
    if(id==0.0&&local.y>867.0&&local.x>40.0&&local.z>132.0){
       vec3 q=unmount(local-vec3(91.0,825.0,219.0),vec3(0.53,0.34,0.036));
       float nap=sin(9.0*atan(q.x+2.21,q.z-3.4));
       vec3 fringe=mix(vec3(0.548,0.319,0.225),vec3(0.963,0.769,0.55),0.35+0.22*N.y+0.23*N.z+0.08*nap);
       fringe-=vec3(0.112,0.073,0.043)*smoothstep(86.0,96.0,q.y);
       float bright=bell((q.x+0.34*q.z-0.94)/1.88);
       fringe+=vec3(0.133,0.131,0.121)*bright*vis;
       return mix(color,fringe,0.57);
    }
    vec3 inlay=giltMount(color,c,N,ao,vis,mm,id);
    if((id==0.0&&local.y<414.0)||id==5.0){
       float dark=(1.0-smoothstep(0.52,0.9,N.y*0.31+N.z*0.69))*smoothstep(0.23,0.62,c.r);
       inlay-=vec3(0.084,0.069,0.056)*dark;
       inlay-=vec3(0.05,0.044,0.042)*(1.0-vis);
    }
    return mix(color,inlay,softer);
  }
  return color;
}
vec3 wristCoordinates(vec3 p,bool left){
 vec3 a=left?normalize(vec3(0.43,-0.88,0.21)):normalize(vec3(-0.88,-0.39,0.19));
 vec3 center=left?vec3(-110.0,546.0,174.0):vec3(9.0,605.0,184.0);
 vec3 x=unit3(cross(a,vec3(0.0,0.0,1.0))),z=cross(x,a);
 p-=center;
 return vec3(dot(x,p),dot(a,p),dot(z,p));
}
vec3 cuffsAndSkin(vec3 old,vec3 dye,float mat,vec3 N,float ao,float vis,float mm){
 bool left=local.x< -58.0;
 vec3 p=wristCoordinates(local,left);
 float r=length(p.xz);
 float h=p.y;
 if(mat==1.0){
   if(dye.r<0.74)return mix(old,vec3(0.813,0.554,0.525),0.65);
   float wrist=(1.0-smoothstep(31.0,48.0,h))*smoothstep(-22.0,8.0,h)*(1.0-smoothstep(21.0,34.0,r));
   float under=(1.0-smoothstep(25.0,38.0,h))*(1.0-smoothstep(24.0,28.0,r))*smoothstep(1.0,13.0,h);
   vec3 color=old;
   color-=vec3(0.092,0.128,0.121)*wrist+vec3(0.049,0.071,0.06)*under;
   color-=vec3(0.031,0.054,0.05)*smoothstep(0.33,0.83,1.0-ao)*(0.38+0.62*(1.0-vis));
   float edge=pow(max(0.0,1.0-N.z),3.0);
   color+=vec3(0.021,0.006,0.008)*edge;
   return color;
 }
 if(r>51.0||h< -17.0||h>42.0)return old;
 float a=atan(p.x,p.z+0.00001);
 float lit=clamp(dot(N,normalize(vec3(-0.46,0.55,0.72))),0.0,1.0);
 float fold=sin(6.0*a+0.43+0.0256*h+0.23*sin(a*4.0-h*0.032));
 float scallop=bell((cos(6.0*a+0.24)-0.42)/0.52);
 float cover=smoothstep(-11.0,20.0,h);
 float exposure=0.36*ao+0.19*vis+0.23*lit+0.15*litFold(lit,0.09)+0.07*max(0.0,N.z);
 vec3 ivory=cottonTone(0.197+0.635*exposure+0.12*cover*fold);
 ivory+=vec3(0.027,0.018,0.021)*cover*lit;
 ivory-=vec3(0.049,0.047,0.027)*smoothstep(17.0,35.0,h)*(1.0-smoothstep(15.0,35.0,r));
 ivory+=vec3(0.041,0.054,0.049)*scallop*cover;
 float crest=litFold(0.13+0.42*cover+0.21*fold+0.19*lit,0.14);
 ivory+=vec3(0.018,0.022,0.028)*crest;
 ivory-=vec3(0.077,0.107,0.103)*smoothstep(1.0,9.0,h)*(1.0-smoothstep(13.0,24.0,h))*(1.0-crest);
 ivory+=vec3(0.017,0.029,0.026)*bell((h-30.0)/9.1);
 float join=bell((h+6.0)/3.21);
 ivory-=join*vec3(0.031,0.058,0.047);
 if(dyeIs(dye,vec3(232.0,196.0,196.0))||dyeIs(dye,vec3(215.0,175.0,175.0)))
    ivory-=vec3(0.039,0.052,0.043)*(0.53+0.47*(1.0-lit));
 float pearl=bell((sin(a*6.0+0.66)-0.67)/0.46)*bell((h-19.0)/8.0);
 float lily=smoothstep(0.14,0.52,fold-0.26*sin(a*3.0-0.2)+0.012*(h-19.0));
 vec3 petal=mix(vec3(0.823,0.683,0.684),vec3(0.992,0.919,0.893),lily);
 if(dye.r>0.98&&dye.g>0.94)ivory+=0.025+0.006*weave(local,mm);
 ivory=mix(ivory,petal,0.19+0.24*smoothstep(8.0,21.0,h));
 ivory+=vec3(0.036,0.037,0.049)*pearl;
 return mix(old,ivory,0.833);
}
vec3 pressedContact(vec3 old,float id,float mat,vec3 dye,vec3 N,float group,float ao,float vis,float mm){
 if(id==0.0 && group==0.0 && (mat==1.0 || (mat==0.0 && dye.r>0.802)) &&
    local.z>104.0&&local.y>409.0&&local.y<672.0)return cuffsAndSkin(old,dye,mat,N,ao,vis,mm);
 if(id==0.0&&mat==0.0&&dye.r>0.755&&local.y<393.0){
   float ruff=bell((local.y-350.0)/27.0)*(1.0-smoothstep(62.0,102.0,abs(local.x-8.0)));
   float band=bell((local.y-362.0+0.0023*local.x*local.x)/2.7);
   float rim=bell((local.y-359.0+0.0023*local.x*local.x)/1.69);
   float shadow=bell((local.y-363.0)/15.0)*bell((local.x-7.0)/59.0);
   float seam=ruff*(rim-band);
   old+=vec3(0.056,0.062,0.059)*seam;
   old-=vec3(0.052,0.063,0.057)*shadow;
   old+=vec3(0.016,0.011,0.014)*ruff*max(0.0,N.y);
 }
 if(id==0.0&&mat==6.0&&local.y<644.0&&local.z>117.0){
   float top=bell((local.y-462.0)/42.0)*bell((local.x+63.0)/29.0);
   float lower=bell((local.y-546.0)/38.0)*bell((local.x+61.0)/31.0);
   old*=1.0-0.25*min(1.0,top+lower);
 }
 if(id==6.0&&local.z>49.0&&local.y<956.0){
   vec3 q=unmount(local-vec3(91.0,825.0,219.0),vec3(0.53,0.34,0.036));
   if(abs(q.z)>=149.0)return old;
   float spread=length((q.xy-vec2(2.3,4.5))/vec2(35.0,43.0));
   float dial=1.0-smoothstep(0.72,1.27,spread);
   float contact=bell((spread-0.973)/0.126);
   float rim=bell((q.x-0.04*q.y)/11.0)*bell((q.y-64.0)/23.0);
   float waist=bell((local.y-725.0)/41.0)*bell((local.x-68.0)/114.0);
   float anchor=bell((local.x-77.0)/17.0)*bell((local.y-759.0)/36.0);
   float weight=(0.3*dial+0.141*contact+0.163*rim+0.12*anchor+0.127*waist)*(1.0-smoothstep(88.0,149.0,abs(q.z)));
   old*=1.0-vec3(0.91,1.0,0.85)*weight;
 }
 return old;
}
vec3 concertLight(vec3 c,float id,float mat,vec3 pigment,vec3 n,vec3 bent,float vis,float ao,float group,float mm){
 vec3 N=unit3(mix(n,bent,0.29*smoothstep(0.2,0.76,dot(n,bent))));
 float key=max(0.0,dot(N,unit3(vec3(-0.47,0.67,0.64))));
 float fill=dot(N,unit3(vec3(0.74,0.495,0.49)));
 float back=dot(N,unit3(vec3(0.86,0.405,-0.218)));
 float fire=dot(N,unit3(vec3(-0.83,0.15,-0.45)));
 float cool=smoothstep(0.53,0.91,back);
 float rim=smoothstep(0.493,0.82,fire);
 float soft=smoothstep(0.43,0.947,fill);
 float slope=max(0.0,1.0-abs(N.z));
 float edge=slope*slope;
 float nc_light=0.34*key+0.33*vis+0.22*ao+0.11*soft;
 float dark=smoothstep(0.18,0.66,1.0-nc_light);
 float lum=dot(c,vec3(0.24,0.63,0.13));
 float below=smoothstep(365.0,985.0,local.y);
 float shadow=1.0-smoothstep(0.043,0.832,vis);
 vec3 moon=vec3(0.31,0.42,0.71)*cool;
 vec3 lamp=vec3(0.72,0.383,0.271)*rim;
 vec3 halo=moon+lamp;
 if(id==1.0&&mat==11.0){
   float locks=smoothstep(218.0,407.0,local.y);
   float root=1.0-smoothstep(178.0,318.0,local.y);
   float rear=1.0-smoothstep(-121.0,38.0,local.z);
   float reflected=smoothstep(0.54,0.99,nc_light);
   float darkRose=clamp(0.22+0.48*dark+0.3*rear,0.0,1.0);
   c=(c-vec3(0.783,0.55,0.603))*vec3(1.099,1.156,1.131)+vec3(0.799,0.527,0.609);
   c+=vec3(0.014,0.023,0.031)*key*vis;
   c-=vec3(0.058,0.061,0.038)*darkRose*(0.72+0.28*root);
   c-=vec3(0.051,0.078,0.044)*shadow*locks;
   c+=vec3(0.024,0.017,0.044)*soft;
   c+=vec3(0.049,0.078,0.054)*smoothstep(557.0,828.0,local.y)*(0.34+0.66*reflected);
   c+=(halo*vec3(0.29,0.239,0.145)+vec3(0.041,0.036,0.042)*edge)*(0.4+0.60*ao);
   float glancing=smoothstep(0.775,0.96,fill)*smoothstep(0.28,0.95,vis);
   c+=glancing*vec3(0.074,0.084,0.083)*(0.48+0.51*locks);
   c+=vec3(0.056,0.031,0.014)*smoothstep(0.31,0.89,-N.y)*locks;
   c+=vec3(0.037,0.024,0.017)*smoothstep(0.716,0.878,lum)*reflected;
 }else if((id==1.0||id==0.0)&&(mat==1.0||mat==2.0)){
   c+=vec3(0.034,0.018,0.013)*key*vis;
   c-=vec3(0.01,0.024,0.022)*shadow*(0.63+0.37*dark);
   c+=vec3(0.171,0.067,0.063)*edge+vec3(0.075,0.111,0.114)*cool;
 }else if((id==11.0||id==6.0||id==1.0||id==0.0)&&
      ((mat==0.0&&pigment.r<0.4&&pigment.b>pigment.g+0.031)||(id==6.0&&mat==7.0))){
   float crown=1.0-smoothstep(0.33,0.71,lum);
   float low=smoothstep(0.048,0.36,lum);
   vec3 ground=vec3(0.196,0.182,0.292);
   c=ground+(c-vec3(0.293,0.262,0.334))*vec3(1.21,1.19,1.335);
   c=mix(c,vec3(0.091,0.055,0.145),0.15*dark*crown);
   c+=vec3(0.045,0.035,0.04)*low;
   c+=vec3(0.062,0.056,0.025)*smoothstep(0.76,0.98,key)*vis;
   c+=vec3(0.037,0.044,0.077)*soft*vis;
   c+=halo*vec3(0.24,0.207,0.211)*(0.48+0.52*ao);
   c+=vec3(0.068,0.052,0.068)*edge*vis;
   c=max(c,vec3(0.06,0.038,0.088));
 }else if(mat==7.0&&pigment.r-pigment.g>0.089&&pigment.r<0.8){
   c=(c-vec3(0.34,0.21,0.264))*1.124+vec3(0.397,0.187,0.253);
   c-=vec3(0.063,0.041,0.024)*dark;
   c+=vec3(0.073,0.035,0.025)*soft*vis;
   c+=vec3(0.094,0.108,0.099)*smoothstep(0.412,0.691,lum);
   c+=halo*vec3(0.30,0.21,0.218)+vec3(0.113,0.023,0.029)*edge;
   c=max(c,vec3(0.133,0.032,0.104));
 }else if(mat==4.0){
   float glint=smoothstep(0.431,0.876,lum);
   c*=vec3(1.095,1.037,0.923);
   c+=vec3(0.097,0.099,0.135)*glint;
   c-=vec3(0.023,0.041,0.046)*(1.0-glint);
   c+=vec3(0.09,0.125,0.17)*soft*edge;
   float unresolved=smoothstep(0.68,2.27,mm);
   if(id==11.0||id==6.0)c=mix(c,c*vec3(0.899,0.884,0.894),unresolved*0.92);
   else c=mix(c,c*vec3(0.924,0.909,0.928),unresolved*0.78);
 }else if(mat==0.0&&pigment.r>0.775&&pigment.b>0.65){
   c+=vec3(0.015,0.012,0.024)*smoothstep(0.45,0.88,nc_light);
   c-=vec3(0.043,0.052,0.025)*dark;
   c+=halo*vec3(0.175,0.18,0.211)*(0.52+0.48*ao);
   c+=vec3(0.014,0.02,0.027)*soft;
   float cotton=(group==27.0||group==28.0)?1.0:id==6.0?0.77:0.23;
   c-=vec3(0.021,0.025,0.027)*cotton*smoothstep(0.673,0.943,lum);
   if(id==6.0)c-=vec3(0.013,0.017,0.014)*smoothstep(0.681,0.924,lum);
 }else if(mat==6.0||id==10.0){
   c=(c-vec3(0.23,0.194,0.209))*1.12+vec3(0.21,0.16,0.183);
   c+=halo*vec3(0.163,0.178,0.208)*(0.37+0.63*ao);
 }
 return clamp(c,0.0,1.0);
}
float caseAxis(float h){return 192.0-0.15*h-31.0*bell((h-481.0)/175.0);}
vec3 workedGold(vec3 old,float role,vec2 delta,vec3 n,float skyLight,float mm,bool hard){
  vec3 v=unit3(vec3(-0.4,0.52,0.92));
  vec3 R=reflect(vec3(0.0,0.0,-1.0),n);
  float key=clamp(dot(n,v),0.0,1.0);
  float warm=smoothstep(-0.44,0.93,R.y-0.49*R.x);
  float side=smoothstep(-0.17,0.76,R.x+0.34*R.y);
  float grazing=pow(max(0.0,1.0-n.z),2.4);
  float filament=bell((R.y+0.14*R.x-0.36)/0.2);
  vec3 bronze=vec3(0.371,0.198,0.152);
  vec3 sun=vec3(0.91,0.687,0.423);
  vec3 straw=vec3(1.0,0.914,0.737);
  float rake=0.21*skyLight+0.24*key+0.094*side+0.15*filament+0.41*warm;
  vec3 c=mix(bronze,sun,smoothstep(0.14,0.85,rake));
  c=mix(c,straw,0.69*smoothstep(0.608,0.94,rake));
  float silk=1.0-smoothstep(0.395,0.889,mm);
  if(role==3.0){
    float s=smoothstep(-0.42,0.42,delta.x);
    float phase=4.71*(delta.y+0.367*abs(delta.x)-0.021*delta.x*delta.x);
    float thread=sin(phase)+0.25*cos(phase*2.0);
    float gear=bell((delta.y-0.4*delta.x-14.0)/6.0);
    float across=bell((delta.x+4.12-0.161*delta.y)/4.3);
    float polish=bell((delta.x-4.9+0.192*delta.y)/1.98);
    float centre=bell((delta.x+0.12)/0.4)*smoothstep(3.2,7.0,abs(delta.y));
    float well=bell((length((delta-vec2(0.2,1.0))/vec2(1.0,1.07))-3.32)/0.99);
    float edgeLine=bell((length((delta-vec2(0.2,1.0))/vec2(1.0,1.07))-4.42)/0.38);
    float pattern=0.356+0.27*across+0.13*gear+0.13*s+0.09*key+0.109*polish;
    vec3 floss=mix(vec3(0.511,0.264,0.159),vec3(0.997,0.838,0.536),pattern);
    floss-=vec3(0.176,0.146,0.099)*well;
    floss+=vec3(0.181,0.163,0.119)*edgeLine;
    floss+=vec3(0.123,0.118,0.102)*centre;
    floss+=vec3(0.039,0.038,0.026)*thread*silk;
    c=mix(floss,c,hard?0.315:0.137);
  }else if(role==4.0){
    return mix(vec3(0.081,0.049,0.093),vec3(0.22,0.104,0.094),key);
  }else if(role==5.0){
    c*=0.73;
    c+=vec3(0.031,0.026,0.013)*warm;
    if(delta.y>10.0)c*=0.71;
  }else if(role>=6.0){
    c=mix(c,old,0.226);
    float gleam=bell((R.x+0.076*R.y+0.36)/0.088)*smoothstep(0.13,0.62,R.z);
    c*=role==6.0?0.674:0.901;
    c+=vec3(0.24,0.227,0.19)*gleam;
  }else{
    float wax=sin(5.57*(delta.y+0.512*delta.x))*silk;
    float twist=0.5+0.5*cos(0.29*delta.x+0.132*delta.y);
    c+=vec3(0.053,0.039,0.026)*wax;
    c+=vec3(0.054,0.043,0.035)*twist;
    c*=role==1.0?0.774:0.978;
    c=mix(c,sun,(hard?0.138:0.29)*(1.0-silk*0.53));
  }
  c+=vec3(0.172,0.183,0.169)*grazing;
  return clamp(mix(old,c,hard?0.867:0.827),0.016,0.997);
}
float pebble(vec3 p,float mm){
 float fine=1.0-smoothstep(0.23,0.686,mm);
 float wave=pattern(p*0.514+vec3(0.23,0.13,0.47));
 if(fine==0.0)return 0.61*wave;
 float tooth=pattern(p*1.677+wave*0.41);
 return 0.61*wave+0.51*(tooth+0.42*sin(4.6*tooth))*fine;
}
vec3 caseLeather(vec3 original,vec3 dye,vec3 N,float ao,float vis,float mm,float mat){
 float h=local.y,u=local.x-caseAxis(h);
 bool lid=dyeIs(dye,vec3(60.0,51.0,61.0));
 bool edge=dyeIs(dye,vec3(62.0,53.0,64.0));
 float key=max(0.0,dot(N,unit3(vec3(-0.346,0.612,0.832))));
 vec3 refl=reflect(vec3(0.0,0.0,-1.0),N);
 float rim=pow(max(0.0,1.0-N.z),2.0);
 float roll=bell((refl.x-0.18*refl.y+0.562)/0.282);
 float thin=bell((refl.x-0.11*refl.y+0.499)/0.082);
 float top=bell((refl.y-0.39+0.283*refl.x)/0.118);
 float soft=smoothstep(-0.073,0.483,refl.y+0.047*refl.x);
 if(mat==4.0){
   float energy=0.318*key+0.21*vis+0.17*ao+0.15*top+0.22*roll;
   vec3 hardware=mix(vec3(0.243,0.203,0.237),vec3(0.806,0.767,0.749),smoothstep(0.22,0.934,energy));
   hardware+=vec3(0.206,0.217,0.241)*thin+0.106*top+0.068*rim;
   hardware*=mix(0.78,1.05,smoothstep(0.19,0.79,dye.r));
   return mix(original,hardware,0.92);
 }
 float pores=pebble(local,mm);
 float base=dot(dye,vec3(0.24,0.63,0.13));
 vec3 color=mix(vec3(0.153,0.122,0.147),vec3(0.331,0.298,0.311),0.22*ao+0.16*vis+0.33*key+0.13*roll+0.16*soft);
 color+=vec3(0.096,0.093,0.124)*rim;
 color+=vec3(0.046,0.042,0.066)*roll+vec3(0.043,0.032,0.039)*top;
 color+=vec3(0.005,0.006,0.008)*pores+0.010*pattern(local*0.066);
 if(lid){
    float hilt=smoothstep(350.0,644.0,h);
    float spec=bell((u+54.0-0.063*(h-532.0)+34.0*(refl.x-0.26))/66.0);
    float bounced=bell((u-103.0-0.083*(h-584.0))/52.0)*hilt;
    float width=bell((h-365.0)/278.0);
    float lower=bell((h-788.0)/105.0);
    color+=vec3(0.059,0.055,0.078)*spec*(0.53+0.47*width);
    color+=vec3(0.072,0.046,0.04)*bounced*(0.49+0.51*lower);
    color-=vec3(0.022,0.021,0.027)*hilt;
    color-=vec3(0.025,0.028,0.039)*bell((h-550.0)/86.0);
    color+=vec3(0.017,0.013,0.016)*pattern(local*0.024);
 }else if(edge){
    color+=vec3(0.051,0.047,0.057)*thin+0.02*soft;
    color+=vec3(0.038,0.038,0.057)*smoothstep(0.0,0.73,N.y);
    color-=vec3(0.017,0.011,0.014);
 }else if(dyeIs(dye,vec3(128.0,107.0,114.0))){
    float t=299.0*atan(surface.w,surface.z+0.00001);
    float pick=smoothstep(-0.46,0.08,cos(t));
    vec3 thread=mix(vec3(0.244,0.189,0.213),vec3(0.554,0.459,0.466),0.19+0.378*vis+0.277*key+0.153*roll);
    return mix(color,thread,mix(0.49,0.86*pick,1.0-smoothstep(1.13,2.03,mm)));
 }else if(base>0.317){
    color+=vec3(0.14,0.082,0.049)*(0.6+0.32*key);
    color+=vec3(0.087,0.08,0.09)*thin;
 }else{
    color*=0.68;
    color+=vec3(0.088,0.067,0.075)*thin;
 }
 return mix(original,color,0.849);
}
vec3 footwear(vec3 old, vec3 dye, vec3 normal, float mat, float ao,float vis,float mm){
 vec3 N=normal;
 float h=local.y,z=local.z;
 float heel=smoothstep(1480.0,1611.0,h);
 N.yz=jewelAngle(0.1046*heel)*N.yz;
 if(N.z<0.0)N=-N;
 vec3 R=reflect(vec3(0.0,0.0,-1.0),N);
 float fresnel=pow(max(0.0,1.0-N.z),3.0);
 float diffuse=clamp(0.31*ao+0.231*vis+0.246*max(0.0,dot(N,unit3(vec3(-0.43,0.55,0.73))))+
    0.104*max(0.0,N.z)+0.109*max(0.0,dot(N,unit3(vec3(0.78,0.35,0.47)))),0.0,1.0);
 float edge=pow(1.0-abs(N.z),1.72);
 float polish=bell((R.x+0.23*R.y-0.37)/0.215)*smoothstep(0.13,0.74,N.z);
 float narrow=bell((R.x-0.21*R.y-0.421)/(0.092+0.014*mm));
 float sidelight=bell((R.x+0.736+0.056*R.y)/0.185);
 float sheen=smoothstep(-0.82,0.213,R.y);
 if(mat==0.0){
   float knee=bell((h-1172.0)/83.0);
   float rib=bell((N.x-0.21)/0.384);
   float throat=smoothstep(1374.0,1462.0,h);
   float cover=1.0-smoothstep(1099.0,1269.0,h);
   vec3 silk=mix(vec3(0.204,0.15,0.195),vec3(0.388,0.286,0.326),0.73*diffuse+0.27*rib);
   silk+=vec3(0.069,0.056,0.073)*edge*(0.42+0.58*vis);
   silk+=vec3(0.077,0.037,0.038)*knee*smoothstep(0.34,0.98,N.z);
   silk+=vec3(0.046,0.033,0.029)*bell((h-1283.0)/91.0)*rib;
   silk-=vec3(0.057,0.041,0.037)*throat+vec3(0.097,0.076,0.061)*cover;
   silk+=vec3(0.013,0.011,0.014)*weave(local,mm);
   return mix(old,silk,0.75);
 }
 if(mat==7.0){
   float roll=smoothstep(0.338,0.9,N.z)*bell((N.y+0.27*N.x-0.26)/0.208);
   float crest=bell((R.y-0.58+0.08*R.x)/0.128);
   vec3 bow=mix(vec3(0.125,0.045,0.115),vec3(0.419,0.174,0.259),0.62*diffuse+0.38*roll);
   bow+=vec3(0.138,0.079,0.097)*crest*vis+vec3(0.047,0.034,0.033)*polish;
   bow+=vec3(0.026,0.014,0.01)*weave(local,mm);
   return mix(old,bow,0.657);
 }
 if(mat!=6.0)return old;
 bool upper=dyeIs(dye,vec3(89.0,70.0,79.0));
 bool stack=dyeIs(dye,vec3(80.0,58.0,66.0))||dyeIs(dye,vec3(68.0,49.0,58.0));
 bool cord=dyeIs(dye,vec3(46.0,32.0,42.0))||dyeIs(dye,vec3(50.0,34.0,44.0));
 bool placket=dyeIs(dye,vec3(65.0,47.0,57.0));
 if(upper||stack||placket){
   float toe=smoothstep(1612.0,1671.0,h)*smoothstep(28.0,91.0,z);
   float apron=bell((h-1662.0)/39.0)*smoothstep(48.0,97.0,z);
   float foot=smoothstep(1522.0,1663.0,h);
   vec3 shell=mix(vec3(0.151,0.083,0.14),vec3(0.362,0.273,0.315),smoothstep(0.062,0.97,diffuse));
   shell+=vec3(0.018,0.01,0.009)*foot+0.009*pebble(local,mm);
   shell*=1.0-0.168*bell((h-1511.0)/27.0);
   if(stack)shell*=vec3(0.72,0.758,0.84);
   if(placket)shell*=vec3(0.67,0.65,0.769);
   float flare=bell((R.x+0.17*R.y-0.482)/0.148)*bell((R.y-0.755)/0.31);
   float bend=bell((R.y-0.843+0.177*R.x)/0.074)*bell((R.x-0.257)/0.34);
   float window=bell((R.x-0.227-0.17*R.y)/0.105)*bell((R.z+0.52)/0.165);
   float key=bell((N.x-0.119-0.041*N.y)/0.054)*bell((N.y-0.82)/0.036);
   float under=bell((R.x+0.612)/0.171)*bell((R.y-0.035)/0.36);
   float weight=stack?0.462:placket?0.526:0.865;
   float shine=0.158*flare+0.069*polish+0.103*narrow*sheen+0.089*sidelight;
   shine+=(0.428*bend+0.169*window+0.571*key)*(0.18+0.82*toe)+0.146*apron*flare;
   shine*=weight*(0.62+0.38*ao);
   shell+=vec3(1.0,0.912,0.891)*shine;
   float turn=bell((R.y-0.964+0.294*R.x)/0.075)*bell((R.x-0.339)/0.162);
   shell+=vec3(0.193,0.167,0.164)*turn*toe;
   float crease=bell((h-1663.0-2.34*sin(z*0.21))/3.82)*smoothstep(67.0,113.0,z);
   shell-=vec3(0.031,0.022,0.019)*crease*(0.78+0.22*key);
   shell+=vec3(0.122,0.137,0.192)*under*weight+0.063*fresnel;
   shell+=vec3(0.078,0.051,0.042)*edge*vis;
   if(stack)shell-=vec3(0.049,0.046,0.056)*smoothstep(1711.0,1731.0,h);
   shell-=vec3(0.043,0.042,0.067)*bell((R.y+0.25)/0.27)*smoothstep(0.42,0.91,N.z);
   return mix(old,shell,upper?0.886:0.757);
 }
 if(cord){
   float cordLight=bell((R.y-0.641+0.162*R.x)/0.237);
   vec3 wax=mix(vec3(0.086,0.048,0.087),vec3(0.199,0.123,0.148),diffuse);
   wax+=vec3(0.099,0.086,0.084)*cordLight+0.006*weave(local,mm);
   return mix(old,wax,0.746);
 }
 if(dyeIs(dye,vec3(131.0,99.0,103.0))||dyeIs(dye,vec3(129.0,96.0,99.0)))return old*vec3(1.15,1.092,1.007);
 return 0.95*old;
}
vec3 watchFinish(vec3 old,vec3 N,vec3 dye,float role,float t,float mm,float ao,float vis){
  vec3 d=unmount(local-vec3(91.0,825.0,219.0),vec3(0.53,0.34,0.036));
  float key=max(0.0,dot(N,unit3(vec3(-0.28,0.49,0.862))));
  float box=bell((N.x+0.25*N.y+0.163)/0.137)*smoothstep(0.23,0.941,N.z);
  float fire=pow(max(0.0,dot(N,unit3(vec3(0.29,0.59,0.78)))),17.0);
  if(role==16.0)return mix(old,vec3(0.39,0.179,0.151)+vec3(0.32,0.24,0.19)*key,0.74);
  if(role==17.0){
    float thread=step(0.823,dye.r);
    vec3 glaze=mix(vec3(0.721,0.462,0.269),vec3(0.905,0.727,0.513),0.58*key+0.23*vis+0.19*ao);
    glaze+=vec3(0.083,0.087,0.115)*box;
    glaze+=vec3(0.14,0.119,0.163)*thread;
    return mix(old,glaze,0.84);
  }
  if(role==18.0)return mix(old,vec3(0.979,0.698,0.419)+vec3(0.133,0.282,0.298)*box,0.75);
  if(role==23.0)return mix(old,vec3(0.411,0.207,0.117)+vec3(0.55,0.46,0.353)*smoothstep(0.18,0.86,key)+0.125*fire,0.72);
  if(role==19.0)return vec3(0.069,0.049,0.123)+vec3(0.103,0.094,0.195)*key+vec3(0.114,0.123,0.103)*fire;
  if(role>20.5&&role<22.5){
     float phi=atan(d.x+2.7*t,d.z-5.0*t+0.001);
     float top=1.0-smoothstep(0.05,0.22,t);
     float twist=9.0*phi+0.7*pow(t,2.0);
     float bank=0.5+0.5*cos(twist-0.09);
     float silk=1.0-smoothstep(0.45,1.07,mm);
     float cord=0.34*sin(51.0*phi-0.002*d.y)+0.63*cos(34.0*phi+0.89*t);
     float high=bell((N.x-0.48*N.z+0.06)/0.14);
     float sheen=0.19+0.37*bank+0.17*key+0.177*high+0.111*box;
     vec3 strands=mix(vec3(0.416,0.205,0.132),vec3(0.982,0.778,0.447),sheen);
     strands+=vec3(0.141,0.117,0.119)*cord*silk;
     strands+=vec3(0.196,0.165,0.178)*fire+0.098*vis*box;
     if(role==22.0)strands+=dye.r>0.74?vec3(0.178,0.163,0.147):vec3(-0.109,-0.074,-0.034);
     strands+=vec3(0.112,0.108,0.107)*bell((t-0.654-0.071*bank)/0.078)*key;
     strands-=vec3(0.15,0.117,0.075)*bell((t-0.218)/0.126);
     return mix(strands,old,0.185+0.71*top);
  }
  return old;
}
vec3 jacquard(vec3 color,vec3 N,float id,float mm,float ao,float vis){
 bool cape=id==11.0;
 float h=local.y;
 float fade=smoothstep(0.031,0.331,abs(N.z))*(1.0-smoothstep(1.12,2.8,mm));
 float zone=cape?smoothstep(382.0,448.0,h)*(1.0-smoothstep(514.0,602.0,h)):
           smoothstep(675.0,837.0,h)*(1.0-smoothstep(1264.0,1425.0,h));
 if(fade==0.0||zone==0.0)return color;
 float theta=atan(local.x,local.z);
 float r=length(local.xz);
 float pitch=cape?75.0:93.0;
 float width=cape?17.0:31.0;
 float u=theta*(width/6.28318531);
 float v=(h+(cape?0.146:0.304)*r)/pitch;
 u+=0.036*sin(v*2.26+theta*5.0);
 v+=0.045*sin(11.0*theta+v*0.78);
 vec2 p=vec2(fract(u+0.5*mod(floor(v+0.5),2.0)+0.5),fract(v+0.5))-0.5;
 p.x*=0.862;
 float aa=min(0.036,0.0035+0.009*mm);
 vec2 b=abs(p);
 float slope=b.y*0.73;
 float run=abs(b.x+slope-0.317-0.023*sin(14.0*b.y));
 float turn=abs(b.x-slope-0.104-0.025*cos(17.0*b.y));
 float x=sin(6.28318531*u);
 float edge=1.0-smoothstep(0.004,0.013+aa,run);
 float curl=(1.0-smoothstep(0.003,0.011+aa,turn))*bell((b.y-0.123)/0.096);
 float t=(b.y-0.056)/0.259;
 float t1=clamp(t,0.0,1.0);
 float cone=smoothstep(-0.053,0.054,t)*(1.0-smoothstep(0.942,1.05,t));
 float leaf=sin(t1*3.14159265);
 float arch=b.x-(0.029+0.157*t1+0.038*leaf);
 float petal=(1.0-smoothstep(-aa,aa,abs(arch)-0.051*leaf))*cone;
 float spine=bell(b.x/(0.012+aa))*bell((b.y-0.203)/0.12);
 float bud=bell(length(vec2(b.x/0.046,b.y/0.074)));
 float stem=bell((b.y-0.335)/0.025)*bell(b.x/0.044);
 float bloom=clamp(0.93*petal+0.58*spine+0.997*bud+0.69*stem,0.0,1.0);
 float thread=0.34*edge*smoothstep(0.021,0.087,b.y)+0.526*curl;
 float shift=cos(theta*14.0+v*0.72);
 vec3 tangent=unit3(vec3(N.z,0.0,-N.x)+vec3(0.001,0.0,0.0));
 vec3 weft=unit3(cross(N,tangent));
 vec3 L=unit3(vec3(-0.37,0.46,0.821));
 float scatter=dot(N,L);
 float tension=0.63*dot(weft,L)+0.42*dot(tangent,L);
 float gloss=bell((tension+0.14)/0.34)*smoothstep(0.05,0.91,scatter);
 float roll=smoothstep(-0.251,0.76,scatter+shift*0.21);
 float shine=0.36*vis+0.17*ao+0.42*gloss+0.12*roll;
 float ribs=bell(arch/(0.008+aa))*petal;
 float nc_light=bloom*(0.92*shine-0.162)+thread*(0.81*shine+0.27*roll);
 float incision=petal*(0.32-0.31*sign(arch))+ribs*0.51+0.29*curl;
 float facing=cape?bell((abs(theta)-1.18)/0.48):0.67+0.33*smoothstep(0.24,0.94,abs(theta));
 float weight=fade*zone*(0.33+0.67*facing)*(cape?0.654:1.0);
 vec3 violet=mix(vec3(0.047,0.033,0.087),vec3(0.091,0.084,0.137),gloss);
 vec3 response=violet*nc_light-vec3(0.026,0.024,0.039)*incision;
 response+=vec3(0.084,0.068,0.037)*bud*gloss*vis;
 response+=vec3(0.023,0.016,0.021)*ribs*max(0.0,x)*vis;
 return color+weight*response;
}
vec3 skinJoin(vec3 color,vec3 N,bool neckSkin,float shadow){
 float v=neckSkin?surface.y:0.0;
 float face=neckSkin?surface.z:surface.w;
 float blend=neckSkin?1.0:surface.z;
 float throat=neckSkin?(880.0-address.y):local.y;
 float opening=smoothstep(0.29,0.98,v);
 float fore=smoothstep(-0.22,0.89,face);
 float d=dot(N,unit3(vec3(-0.469,0.59,0.721)));
 float side=dot(N,unit3(vec3(0.64,0.322,0.762)));
 float view=smoothstep(0.018,0.319,abs(N.z));
 float roll=mix(0.48,smoothstep(-0.85,0.703,d),view);
 float rim=(1.0-view)*0.28+smoothstep(0.27,0.92,side)*0.72;
 float nc_light=0.624*roll+0.376*rim;
 vec3 contact=mix(vec3(0.921,0.702,0.683),vec3(0.988,0.805,0.774),nc_light);
 contact+=vec3(0.027,0.032,0.039)*smoothstep(0.16,0.85,face);
 float bounce=smoothstep(309.0,353.0,throat);
 float width=5.2+4.4*bounce;
 float occluded=neckSkin?1.0-smoothstep(-width,width,surface.w):1.0;
 float lit=(1.0-occluded)*smoothstep(0.14,0.84,face);
 float cavity=bell((throat-319.0)/34.0);
 vec3 core=mix(vec3(0.735,0.473,0.482),vec3(0.867,0.677,0.647),0.21+0.79*nc_light);
 core+=vec3(0.046,0.052,0.044)*(1.0-fore)+vec3(0.009,0.014,0.017)*bounce;
 vec3 clear=mix(vec3(0.93,0.735,0.721),vec3(1.0,0.889,0.846),0.22+0.62*nc_light+0.16*rim);
 vec3 neckColor=mix(core,clear,lit);
 neckColor+=vec3(0.018,0.012,0.009)*rim*(0.64-0.4*cavity);
 vec3 result=mix(contact,neckColor,opening);
 result-=vec3(0.013,0.022,0.018)*shadow*(0.53+0.47*roll);
 return mix(color,result,blend);
}
vec3 beauty(){ vec3 bent=normalize(vNormal);
 float laneFilter=fwidth(surface.y);
 float footprintMM=max(length(dFdx(local)),length(dFdy(local)));
 float id=floor(info.y+0.5);
 vec3 n=normalize(vNormal);
 if(n.z<0.0)n=-n;
 if(bent.z<0.0)bent=-bent;
 if((id==4.0||surface.x==15.0||surface.x==16.0||surface.x==21.0)&&(paint.a==3.0||paint.a==8.0)){
    float blocked=0.0;
    vec3 outward=dot(n,bent)<0.0?-n:n;
    float steer=0.06+0.32*smoothstep(240.0,663.0,local.y);
    vec3 hairN=unit3(mix(outward,bent,steer));
    vec4 hairTone=combedHair(hairN,address,laneFilter,blocked,footprintMM);
return hairTone.rgb;
}
 float transferred=(id==0.0||id==11.0)?0.68:id==6.0?0.46:id==8.0?0.80:id==7.0?0.716:0.0;
 n=unit3(mix(n,bent,transferred*smoothstep(-0.21,0.35,dot(n,bent))));
 vec3 c=paint.rgb;
 float mat=floor(paint.w+0.5);
 float ao=info.x;
 bool tissue=id==2.0&&mat==9.0&&c.r>0.967;
 if(tissue){
   id=1.0;mat=2.0;c=vec3(255.0,242.0,236.0)/255.0;
   vec3 lidN=unit3(surface.xyz);
   if(lidN.z<0.0)lidN=-lidN;
   n=lidN;bent=lidN;
 }
 float l=dot(n,normalize(vec3(-0.37,0.68,0.72)));
 float fill=clamp(l,0.0,1.0);
 float key=smoothstep(0.18,0.36,l);
 float h=max(dot(n,normalize(vec3(-0.27,0.46,0.85))),0.0);
 float edge=1.0-smoothstep(0.018,0.285,n.z);
 float transmission=smoothstep(0.1,0.76,sky);
 float diff=0.766+0.126*fill+0.061*key+0.128*transmission;
 float occlusion=1.0-sky;
 vec3 r=reflect(vec3(0.0,0.0,-1.0),n);
 float box=stripLight(r,vec3(0.98,-0.20,0.37),0.13);
 float bar=stripLight(r,vec3(-0.18,0.85,-0.37),0.063);
 float frost=pow(1.0-n.z,3.0)*smoothstep(-0.2,0.8,n.y+0.36*n.x);
 vec3 shade=mix(vec3(0.705,0.625,0.715),vec3(1.0),ao);
 vec3 lit=c*shade*diff;
 float spec=0.036*pow(h,14.0);
 if(mat==1.0){
   lit=c*mix(vec3(0.87,0.72,0.76),vec3(1.0,0.98,0.97), 0.32*ao+0.2*key+0.25*fill+0.23*sky);
   spec=0.01;
 }else if(mat==2.0){
   float r=local.y+local.x*0.228;
   float blush=bell((abs(local.x+6.0)-49.0)/34.0)*bell((r-255.0)/20.0);
   lit=c*mix(vec3(0.954,0.856,0.874),vec3(0.978,0.948,0.949),smoothstep(176.0,258.0,r));
   lit+=blush*vec3(-0.008,-0.106,-0.082);
   lit+=0.008*(sky-0.5)+0.009*(fill-0.55);
   float front=smoothstep(15.0,93.0,local.z);
   float L=dot(bent,normalize(vec3(-0.25,0.64,0.73)));
   float socket=bell((abs(local.x+9.0)-46.0)/32.0)*bell((r-195.0)/24.0);
   float wing=bell((local.x+4.0)/19.0)*bell((r-263.0)/14.0);
   float jaw=bell((r-291.0)/32.0);
   lit+=front*(vec3(0.027,0.045,0.048)*(L-0.43)-vec3(0.018,0.039,0.038)*socket*(1.0-sky)
        +vec3(0.015,0.025,0.021)*wing*L+vec3(0.007,0.012,0.011)*jaw);
   lit+=vec3(0.012,0.002,-0.006)*blush;
   float forehead=(1.0-smoothstep(159.0,212.0,r))*front;
   lit+=vec3(0.024,0.059,0.048)*forehead+front*vec3(0.0042,-0.002,-0.003);
   lit-=front*vec3(0.004,0.012,0.009)*(1.0-L)*smoothstep(256.0,330.0,r);
   edge*=0.12*smoothstep(21.0,55.0,abs(local.x));
   spec=0.0;
 }else if(mat==4.0){
   lit*=0.90+0.1*fill;
   spec=0.135*pow(h,14.0)+0.21*pow(h,74.0)+0.061*edge+0.076*box+0.057*bar;
   lit*=0.98+0.063*sin(r.y*8.0+r.x*3.2);
   lit+=vec3(0.045,0.028,0.014)*frost;
 }else if(mat==5.0){
   lit+=vec3(0.09,0.12,0.13)*max(0.0,-n.y);
   spec=0.31*pow(h,18.0)+0.65*pow(h,125.0)+0.1*edge+0.14*box+0.20*bar;
   lit*=0.94+0.145*smoothstep(0.74,0.77,fract(atan(n.x,n.y)*1.59155+0.1*n.z));
   lit+=vec3(0.12,0.15,0.21)*pow(max(0.0,dot(n,normalize(vec3(0.18,-0.65,0.82)))),23.0);
   if(id==1.0&&local.x< -110.0){
       float blue=step(c.r,c.b);
       vec3 G=bent;
       float softbox=pow(max(0.0,dot(G,normalize(vec3(-0.47,0.44,0.79)))),12.0);
       float gleam=pow(max(0.0,dot(G,normalize(vec3(-0.40,0.49,0.76)))),63.0);
       float sideReflection=pow(max(0.0,dot(G,normalize(vec3(0.32,0.12,0.96)))),17.0);
       float skyLight=smoothstep(-0.57,0.70,G.y-0.58*G.x);
       lit=mix(lit,c*mix(vec3(0.875,0.791,0.742),vec3(1.12,1.058,1.07),skyLight),0.68);
       lit+=vec3(0.008,0.014,0.022)*blue;
       spec=(0.232-0.071*blue)*softbox+0.237*gleam+0.07*sideReflection*blue+0.102*frost+0.041*edge;
       edge*=0.73;
     }
 }else if(mat==6.0){
   spec=0.075*pow(h,25.0)+0.085*pow(h,95.0)+0.025*edge;
   if(id==5.0){
     float strip=bell((n.x+0.2)/0.084)*smoothstep(0.55,0.98,n.z);
     spec+=strip*(0.041+0.235*bell((local.y-1682.0)/6.0)+0.093*bell((local.y-1583.0)/24.0));
     spec+=0.36*pow(max(0.0,dot(n,normalize(vec3(0.145,0.28,0.95)))),210.0);
     float shine=bell((n.x-0.213)/0.056)*smoothstep(0.53,0.89,n.z);
     spec+=0.14*shine+0.065*box+0.064*bar;
     spec+=0.27*bell((n.x-0.22)/0.11)*bell((n.y-0.22)/0.098);
     lit+=0.018;
   }
 }else if(mat==7.0){
   spec=0.082*pow(h,15.0)+0.029*edge+0.031*box+0.025*bar;
   if(id==7.0||id==8.0||id==9.0||c.r-c.g>0.115){
     spec+=0.065*bell((n.x+0.29*n.y-0.29)/0.069)*smoothstep(0.34,0.93,n.z);
     lit*=0.98+0.063*pattern(local*0.074);
   }
 }else if(mat==11.0){
   lit=c*mix(vec3(0.9,0.835,0.88),vec3(1.03,1.02,1.04),0.18+0.6*fill+0.22*sky);
   edge*=0.24;
   spec=0.017*key;
 }else if(mat>=8.0){lit=c;spec=0.0;edge=0.0;}
 if(id==5.0&&local.y<1440.0){
   float kneeLight=bell((local.y-1154.0)/23.0)*0.038+bell((local.y-1280.0)/102.0)*0.032;
   lit*=0.69+0.31*smoothstep(1080.0,1200.0,local.y);
   lit+=kneeLight*vec3(1.0,0.75,0.64)*smoothstep(0.4,0.98,n.z);
 }
 if(id==0.0&&mat==0.0&&c.r>0.84){
   vec3 warm=c*mix(vec3(0.806,0.71,0.724),vec3(1.035,0.989,0.98),0.2*ao+0.38*smoothstep(0.48,0.59,l)+0.27*sky+0.15*fill);
   lit=mix(lit,warm,0.72);
   spec+=0.029*smoothstep(0.85,0.95,h)*smoothstep(0.87,0.97,ao);
 }
 if(id==10.0){
    lit+=0.015+0.017*pattern(local*0.026)+0.0035*pattern(local*0.47);
    spec+=0.041*box+0.015*bar;
    if(mat==6.0){
      float leatherBand=bell((n.x-0.26*n.z)/0.19);
      spec+=0.039*leatherBand*smoothstep(0.03,0.20,abs(n.x))+0.045*smoothstep(0.21,0.92,n.y);
      lit+=0.015*vec3(0.8,0.65,0.66)*(1.0-smoothstep(24.0,134.0,local.y));
    }
    spec+=0.04*pow(1.0-n.z,2.0);
 }
 if(mat==0.0){
    float textureScale=pattern(local*0.071)+0.32*pattern(local*0.29);
    lit+=textureScale*0.013;
    if(c.r<0.52){
      lit*=0.946+0.087*key;
      spec+=0.067*frost+0.034*box+0.024*bar;
    }else{
      spec+=0.019*fill*fill+0.034*frost;
    }
 }
 if(id==6.0&&mat==0.0&&c.r>0.7){
   lit=mix(lit,c*vec3(0.929,0.888,0.91),0.22);
   lit+=vec3(0.038,0.023,0.021)*(1.0-sky);
   spec*=0.73;
 }
 if(id==6.0&&local.z<0.0&&mat==0.0&&c.r>0.7){
   float fabric=smoothstep(970.0,1310.0,local.y);
   lit+=fabric*vec3(0.077,0.056,0.069)*smoothstep(10.0,30.0,abs(local.z));
 }
 if((id==6.0||id==11.0)&&mat==0.0){
   float hem=smoothstep(0.75,1.0,n.z);
   spec+=0.032*(1.0-hem)*smoothstep(0.15,0.68,n.y);
 }
 if(mat<8.0&&mat!=2.0){
   float amount=mat==4.0?0.112:mat==0.0?0.087:0.052;
   lit*=1.0-amount*occlusion;
   spec*=0.72+0.28*transmission;
 }
 vec3 color=lit*(1.0-0.20*edge)+spec*vec3(1.0,0.918,0.917);
 float lum=dot(color,vec3(0.25,0.65,0.10));
 color=mix(vec3(lum),color,0.905)+vec3(0.024,0.023,0.022)*(1.0-smoothstep(0.07,0.42,lum));
 if(id==5.0){
    color+=mix(vec3(0.044,0.053,0.043),vec3(0.03,0.032,0.023),smoothstep(1400.0,1452.0,local.y))*smoothstep(0.09,0.29,lum);
 }
 if(id==6.0){
    float exposed=smoothstep(1154.0,1330.0,local.y)*smoothstep(108.0,243.0,-local.z)*smoothstep(0.18,0.92,aspectPose.x);
    float lining=mat==0.0?smoothstep(0.74,0.89,c.r):0.0;
    color+=exposed*vec3(0.207,0.189,0.203)*(1.0-0.872*lining);
    if(mat==0.0 && c.r>0.81){
       float shadow=smoothstep(0.35,0.90,-aspectPose.x)*smoothstep(115.0,210.0,-local.z)*(1.0-smoothstep(52.0,135.0,abs(local.x)))*(1.0-smoothstep(995.0,1085.0,local.y))*smoothstep(873.0,939.0,local.y);
       color-=vec3(0.223,0.214,0.227)*shadow;
    }
    if(mat==0.0 && c.r<0.48){
       float belt=smoothstep(78.0,150.0,local.z)*smoothstep(693.0,748.0,local.y)*(1.0-smoothstep(900.0,960.0,local.y));
       color-=vec3(0.055,0.044,0.042)*belt;
    }
    if((mat==0.0 || mat==4.0) && c.r-c.g>0.11 && 0.59<c.r && c.r<0.86)
      color+=vec3(0.03,0.04,0.058)*smoothstep(61.0,154.0,local.z)*smoothstep(808.0,880.0,local.y);
    if(mat==0.0&&c.r<0.48)color+=vec3(0.012,0.01,-0.004);
    if(local.z<0.0&&c.r>0.66&&mat==0.0)color-=vec3(0.019,0.017,0.025)*smoothstep(1040.0,1194.0,local.y);
 }
 if(id==1.0 && mat==0.0){
   float velvet=(1.0-smoothstep(0.11,0.63,bent.z))*(0.78+0.22*smoothstep(-0.66,0.29,bent.y));
   float dark=1.0-smoothstep(0.173,0.255,dot(color,vec3(0.299,0.587,0.114)));
   color+=vec3(0.165,0.153,0.169)*velvet-vec3(0.043,0.039,0.035)*smoothstep(0.36,0.92,bent.z)*smoothstep(-0.15,0.42,bent.y)+0.027*dark;
 }
 if(id==1.0 && mat==7.0 && c.r<0.48 && local.y<170.0 && local.x<78.0)color+=vec3(0.027,0.029,0.036);
 if(id==1.0 && mat==7.0 && c.r>0.81){
   vec3 axis=normalize(vec3(0.693,0.112,0.713));
   vec3 p=local-vec3(110.1,93.1,85.7);
   float lift=dot(p,axis);
   float throat=length(p-axis*lift);
   float halo=(1.0-smoothstep(4.5,21.0,throat))*smoothstep(6.0,11.0,lift)*(1.0-smoothstep(34.0,48.0,lift));
   color=mix(color,vec3(0.792,0.633,0.505),0.54*halo);
 }
 if(id==1.0&&mat==7.0&&c.r>c.g+0.112)
   color+=vec3(0.024,0.042,0.034);
 if(id==8.0)color+=vec3(0.035,0.031,0.026);
 if(id==1.0&&mat==7.0&&local.x < -128.0){
   color=mix(color,c*vec3(0.968,0.942,0.984),0.34);
   color-=0.033*smoothstep(0.03,0.61,-aspectPose.y);
 }
 if((id==2.0||id==3.0)&&mat>=8.0){
    float dark=smoothstep(0.20,0.35,lum)*(1.0-smoothstep(0.49,0.68,lum));
    color+=vec3(0.013,0.014,0.019)*dark;
    color+=vec3(0.029,0.019,0.019)*smoothstep(0.48,0.68,lum);
 }
 if(mat==2.0 && local.y<226.0 && local.z<8.0){
    float hairCap=(1.0-smoothstep(178.0,226.0,local.y))*(1.0-smoothstep(-10.0,8.0,local.z));
    #ifdef ANALYZE
     if(analysis.y>0.5)hairCap=0.0;
    #endif
    color=mix(color,vec3(0.849,0.492,0.606),hairCap);
 }
 if(id==6.0){
   if(mat==4.0)color=color*vec3(0.943,0.973,1.013);
   if(mat==0.0&&c.r<0.51){
     color+=vec3(0.054,0.046,0.051)*smoothstep(0.70,0.93,sky)*(0.52*key+0.48*fill);
     color*=0.913+0.072*smoothstep(0.175,0.48,lum);
   }
 }
 if(id==10.0){
   color+=vec3(0.011,0.010,0.008)+frost*0.046;
   if(mat==6.0)color+=vec3(0.009,0.008,0.010)*pattern(local*0.041);
 }
 if(id==0.0&&mat==0.0&&c.r>0.84){
    vec3 softWhite=vec3(0.932,0.855,0.858);
    color-=max(vec3(0.0),color-softWhite)*vec3(0.39,0.52,0.49);
 }
 artTint(color,id,mat,c,local,ao,sky);
 clothBounce(color,id,mat,c,local);
 if(id==2.0){
    float left=1.0-step(0.0,local.x);
    float blue=smoothstep(0.03,0.12,c.b-c.r);
    float row=(local.y+0.228*(local.x+11.0)-222.0);
    color=mix(color,vec3(0.79,0.555,0.622),blue*left*0.08);
    color-=0.022*smoothstep(0.88,0.982,c.g);
 }
 if(id==1.0 && mat==8.0 && local.y<210.0 && local.y>136.0 && c.g<0.68){
    color-=vec3(0.023,0.036,0.027);
 }
 if(id==0.0 && mat==0.0 && c.r>0.8){
    float pleat=(1.0-smoothstep(321.0,388.0,local.y))*(1.0-smoothstep(53.0,87.0,abs(local.x-8.0)));
    color=mix(color,vec3(0.941,0.867,0.848)+0.028*n.y,0.41*pleat);
    color+=vec3(0.031,0.032,0.031)*pleat*sky;
    float fan=pleat*smoothstep(42.0,84.0,local.z);
    float cheekShadow=(1.0-smoothstep(-19.0,35.0,local.x))*smoothstep(0.19,0.95,aspectPose.x);
    float jawShade=bell((local.y-324.0)/34.0)*bell((local.x+6.0)/36.0);
    color-=fan*(vec3(0.043,0.048,0.041)+cheekShadow*vec3(0.047,0.073,0.068)+jawShade*vec3(0.021,0.028,0.027));
    color-=pleat*(1.0-smoothstep(17.0,57.0,local.x))*0.046*smoothstep(0.41,0.97,aspectPose.x);
 }
 if(id==1.0&&mat==1.0){
    float rim=smoothstep(0.64,0.95,c.r)*smoothstep(78.0,105.0,abs(local.x));
    float lightness=0.29*ao+0.31*sky+0.40*clamp(dot(bent,normalize(vec3(-0.3,0.72,0.64))),0.0,1.0);
    color=mix(color,c*vec3(1.022,0.988,0.965),rim*0.43);
    color+=vec3(0.10,0.134,0.122)*(lightness-0.25);
    color+=vec3(0.007,0.013,0.009)*smoothstep(0.90,0.98,c.r);
    float shade=smoothstep(0.27,0.67,aspectPose.x);
    color-=vec3(0.023,0.078,0.054)*shade*(0.37+0.63*rim);
    color-=vec3(0.009,0.022,0.017)*smoothstep(0.19,0.86,aspectPose.x);
 }
 if(id==1.0&&mat==8.0&&local.z>120.0&&local.y>245.0&&local.y<268.0&&c.r>0.98&&c.g>0.94){
    float facing=smoothstep(0.10,0.68,aspectPose.x);
    color=mix(vec3(0.974,0.885,0.875),color,facing);
 }
 if(id==1.0&&mat==2.0&&local.y>198.0){
    float v=(local.y-222.0)*0.974+(local.x+11.0)*0.226;
    float x=(local.x+11.0)*0.974-(local.y-222.0)*0.226;
    float hatching=pow(0.5+0.5*cos(1.48*x-0.346*v),6.0)*bell((v-29.0)/4.4)*bell((abs(x)-49.0)/10.0);
    color-=vec3(0.034,0.065,0.044)*hatching*smoothstep(64.0,112.0,local.z);
 }
 if(local.y < 252.0 && mat==11.0 && id==1.0){
   vec2 p=vec2(local.x+2.0,local.z+10.0);
   vec2 a=p*inversesqrt(max(dot(p,p),1.0));
   float brim=131.0-56.7*a.y+17.4*a.x+4.0*a.x*a.x;
   float t=local.y-brim;
   float occluded=(1.0-smoothstep(-0.20,0.19,a.y))*smoothstep(74.0,96.0,length(p));
   float amount=1.0-smoothstep(1.0,17.0,t);
   color-=vec3(0.175,0.228,0.192)*amount*occluded;
 }
 if(id==1.0 && mat==8.0 && local.x< -35.0 && local.z>65.0 && c.r<0.88 && c.g<0.51 && c.b>c.g+0.05){
   float scatter=smoothstep(211.0,259.0,local.y)*smoothstep(35.0,82.0,-local.x);
   color=mix(color,vec3(0.863,0.515,0.622),0.39*scatter);
 }
 if(id==1.0){
   float panel=floor((address.z*255.0-52.0)/12.0+0.5);
   color+=headLight(panel,mat,c,bent,ao,sky);
 }
 if(id==0.0||id==6.0||id==7.0||id==8.0||id==9.0||id==11.0)color=clothSurface(color,id,mat,c,n,surface,ao,sky,footprintMM);
 if(id!=6.0||surface.z<0.5)color=brocade(color,id,mat,c,n,surface.x,ao,sky,footprintMM);
 if(mat==4.0||mat==5.0)color=setJewel(color,id,mat,c,n,bent,surface.x,ao,sky,footprintMM);
 if(id==0.0||id==6.0)color=pressedContact(color,id,mat,c,n,surface.x,ao,sky,footprintMM);
 if(id==2.0)color=eyeSurface(color,mat,c,local,bent,surface,footprintMM);
 if(tissue){
   float band=bell((address.x-0.966)/0.106);
   float shell=smoothstep(0.0,0.54,address.x)*(1.0-smoothstep(0.74,0.993,address.x));
   float openRim=address.y*band;
   float lit=max(0.0,dot(bent,unit3(vec3(-0.29,0.57,0.79))));
   float span=abs(eyeBasis(local).x)-46.0;
   float fade=1.0-smoothstep(12.0,24.0,abs(span));
   float rimline=(1.0-address.y)*bell((address.x-0.984)/0.064)*fade;
   float crease=address.y*bell((address.x-0.327)/0.15);
   float rimlit=(1.0-address.y)*bell((address.x-0.858)/0.089)*fade;
   color-=vec3(0.031,0.055,0.051)*openRim;
   color+=vec3(0.003,0.008,0.013)*shell*lit;
   color-=vec3(0.012,0.023,0.021)*crease;
   color+=vec3(0.022,0.021,0.018)*rimlit;
   color-=vec3(0.094,0.164,0.155)*rimline;
 }
 color=concertLight(color,id,mat,c,n,bent,sky,ao,surface.x,footprintMM);
 if(mat==11.0) {
   float lip=smoothstep(268.0,384.0,local.y);
   float shade=0.114*sky+0.064*max(0.0,bent.z);
   color=mix(color,vec3(0.488,0.184,0.323)+vec3(1.0,0.89,0.86)*shade,0.86*lip);
 }
 if(mat==0.0&&((id==6.0&&dyeIs(c,vec3(75.0,65.0,88.0)))||(id==11.0&&dyeIs(c,vec3(70.0,62.0,79.0)))))color=jacquard(color,n,id,footprintMM,ao,sky);
 if(id==0.0&&mat==4.0&&surface.w>15.5)color=watchFinish(color,bent,c,surface.w,surface.z,footprintMM,ao,sky);
 if(id==5.0)color=footwear(color,c,n,mat,ao,sky,footprintMM);
 if(id==10.0)color=caseLeather(color,c,n,ao,sky,footprintMM,mat);
 if(id==11.0&&surface.w>0.5)color=workedGold(color,surface.w,local.xy-vec2(143.0,518.3),n,sky,footprintMM,false);
 float shadowAmount=0.0;
 bool throatSkin=id==0.0&&mat==1.0&&abs(255.0*c.r-249.0)<0.5;
 if(throatSkin||(id==1.0&&paint.a==2.0&&surface.z>0.0001))
    color=skinJoin(color,bent,throatSkin,shadowAmount);
return color;
}
void fragment(){
 if(info.y==2.0 && aspectPose.z<=0.0)discard;
 vec3 beauty_color=clamp(beauty(),vec3(0.0),vec3(1.0));
 ALBEDO=OUTPUT_IS_SRGB?beauty_color:srgbToLinear(beauty_color);
}
