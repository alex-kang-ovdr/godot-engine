/* Standalone concept renderer for catalog entries without a source preview.
 * API: window.drawPoc(ctx, item, tSeconds) on a 960x540 canvas.
 */
(() => {
  'use strict';
  const W = 960, H = 540;
  const clamp = (v, a, b) => Math.max(a, Math.min(b, v));
  const mix = (a, b, t) => a + (b - a) * t;
  const hash = s => { let h = 2166136261; for (let i=0;i<s.length;i++) h = Math.imul(h ^ s.charCodeAt(i), 16777619); return h >>> 0; };
  const rand = seed => { let x = seed >>> 0; return () => { x += 0x6D2B79F5; let z=x; z=Math.imul(z ^ z>>>15,z|1); z^=z+Math.imul(z ^ z>>>7,z|61); return ((z ^ z>>>14)>>>0)/4294967296; }; };
  const path = (c, points, close=true) => { c.beginPath(); c.moveTo(points[0][0],points[0][1]); for(let i=1;i<points.length;i++) c.lineTo(points[i][0],points[i][1]); if(close)c.closePath(); };
  const poly = (c,p,fill,stroke=null,w=1) => { path(c,p); if(fill){c.fillStyle=fill;c.fill()} if(stroke){c.lineWidth=w;c.strokeStyle=stroke;c.stroke()} };
  const line = (c,pts,color,width=1) => { path(c,pts,false); c.strokeStyle=color;c.lineWidth=width;c.lineCap='round';c.lineJoin='round';c.stroke() };
  const ellipse = (c,x,y,rx,ry,fill,stroke=null,w=1,rot=0) => { c.beginPath();c.ellipse(x,y,rx,ry,rot,0,Math.PI*2);if(fill){c.fillStyle=fill;c.fill()}if(stroke){c.strokeStyle=stroke;c.lineWidth=w;c.stroke()} };
  const rr = (c,x,y,w,h,r,fill,stroke=null,lw=1) => { c.beginPath();c.roundRect(x,y,w,h,r);if(fill){c.fillStyle=fill;c.fill()}if(stroke){c.strokeStyle=stroke;c.lineWidth=lw;c.stroke()} };
  const gradient=(c,x0,y0,x1,y1,stops)=>{const g=c.createLinearGradient(x0,y0,x1,y1);for(const s of stops)g.addColorStop(s[0],s[1]);return g};
  function backdrop(c, seed, t, colors) {
    c.fillStyle=gradient(c,0,0,0,H,[[0,colors[0]],[.62,colors[1]],[1,colors[2]]]);c.fillRect(0,0,W,H);
    c.save();c.globalAlpha=.12;c.strokeStyle='#a9e9e1';c.lineWidth=1;
    for(let x=22;x<W;x+=48){c.beginPath();c.moveTo(x,0);c.lineTo(x,400);c.stroke()}
    for(let y=26;y<420;y+=48){c.beginPath();c.moveTo(0,y);c.lineTo(W,y);c.stroke()}
    c.restore();
    const r=rand(seed); for(let i=0;i<70;i++){let x=r()*W,y=r()*380;ellipse(c,x,y,.7+r()*1.5,.7+r()*1.5,`rgba(210,255,245,${.12+r()*.27})`)}
    // A subtle moving light gives every illustration depth without obscuring it.
    const x=160+((t*22)%800);const glow=c.createRadialGradient(x,95,5,x,95,190);glow.addColorStop(0,'rgba(99,239,207,.09)');glow.addColorStop(1,'rgba(99,239,207,0)');c.fillStyle=glow;c.fillRect(0,0,W,360);
  }
  function landscape(c,s,t) {
    const r=rand(s); const far=[],near=[];
    for(let i=0;i<=12;i++){const x=i*82;far.push([x,300-r()*73])} far.push([W,430],[0,430]);
    poly(c,far,'#1b5960');
    for(let i=0;i<=15;i++){const x=i*66;near.push([x,385-r()*90])}near.push([W,500],[0,500]);poly(c,near,'#123e4c');
    // A tiny stylized town gives the scene readable scale.
    for(let i=0;i<16;i++){const x=15+i*63, h=25+r()*80,w=24+r()*28,y=388-h;rr(c,x,y,w,h,3,['#276c70','#245862','#30766e'][i%3]);for(let wy=y+10;wy<388;wy+=15)for(let wx=x+7;wx<x+w-5;wx+=13)rr(c,wx,wy,4,6,1,'rgba(238,218,151,.55)')}
    c.fillStyle=gradient(c,0,405,0,540,[[0,'#123e48'],[1,'#09232f']]);c.fillRect(0,405,W,135);
    for(let i=0;i<7;i++){const yy=421+i*17, drift=(t*12+i*49)%100;line(c,[[35+drift,yy],[190+drift,yy-3],[300+drift,yy]],'rgba(106,222,209,.17)',1.4)}
    return r;
  }
  function drawAudio(c,s,t) {
    backdrop(c,s,t,['#111a35','#162c48','#10192c']);
    // Synth desk and meters.
    rr(c,58,76,844,389,22,'#18293c','#4a6c82',2);rr(c,78,94,804,73,12,'#0d1c2c','#315166');
    for(let i=0;i<22;i++){const x=96+i*35,h=12+Math.abs(Math.sin(t*3+i*(.2+(s%17)*.05)))*38;rr(c,x,145-h,10,h,4,gradient(c,x,145-h,x,145,[[0,'#f4c66a'],[1,'#35d6bd']]))}
    const cx=480,cy=298;ellipse(c,cx,cy,148,112,'#101b2c','#4b7187',2);
    // A spinning record/synth dial with concentric rings.
    c.save();c.translate(cx,cy);c.rotate(t*.3);for(let i=0;i<9;i++){c.beginPath();c.arc(0,0,35+i*11,0,Math.PI*1.78);c.strokeStyle=`hsla(${165+i*9},75%,${52+i*2}%,${.4+i*.045})`;c.lineWidth=3;c.stroke()}c.restore();ellipse(c,cx,cy,24,24,'#d4f4d8','#ffffff',2);ellipse(c,cx,cy,6,6,'#173c4a');
    // Generated waveform and spectrum, both time-varying from deterministic oscillators.
    for(let channel=0;channel<2;channel++){const y0=212+channel*92;line(c,[[92,y0-27],[868,y0-27]],'rgba(125,179,200,.12)');const pts=[];for(let i=0;i<=220;i++){const x=92+i*3.52, u=i/220* Math.PI*13 + t*2.1, env=.35+.65*Math.pow(Math.sin(i/220*Math.PI),.65);let y=y0+Math.sin(u*(1+channel*.37)+Math.sin(t+i*.04))*26*env+Math.sin(u*2.3+t*1.2)*7*env;pts.push([x,y])}line(c,pts,channel?'#8ed9ff':'#53f0c2',2.2)}
    for(let i=0;i<44;i++){const x=105+i*17,h=12+Math.abs(Math.sin(t*2.7+i*.51)*Math.cos(i*.17+t))*61;rr(c,x,418-h,9,h,4,gradient(c,x,418-h,x,418,[[0,'#efb05f'],[1,'#39d6bd']]))}
    for(let i=0;i<5;i++){ellipse(c,116+i*46,121,13,13,'#233f52','#6a9aaa',1.5);ellipse(c,116+i*46,121,4,4,'#58e1c4')}
    line(c,[[93,441],[867,441]],'#294658');
  }
  function drawCharacter(c,s,t) {
    const r=rand(s);backdrop(c,s,t,['#1a2440','#4a5b78','#172537']);landscape(c,s+24,t);
    // Shadow, neck, torso and layered outfit.
    ellipse(c,488,452,120,22,'rgba(3,16,25,.48)');
    poly(c,[[374,450],[389,356],[421,328],[471,316],[524,321],[574,352],[596,450]],'#365c75','#8db5bd',2);
    poly(c,[[432,338],[478,381],[520,336],[538,449],[411,449]],'#e9bd72','#fff0bd',2);
    poly(c,[[477,365],[495,378],[488,425],[472,379]],'#b6544d');
    rr(c,456,278,64,65,20,'#b97761');
    // Face is deliberately expressive, with shadow planes, blush and directional light.
    ellipse(c,488,227,84,103,'#e6aa8b','#392d3b',3);
    poly(c,[[488,127],[535,140],[565,180],[555,263],[535,288],[530,207],[496,185]],'#a45e54');
    poly(c,[[414,214],[422,163],[451,133],[493,120],[533,138],[504,151],[470,145],[449,176],[437,244]],'#282b42','#171d32',2);
    poly(c,[[424,196],[440,176],[465,162],[448,195],[437,222]],'#353953');
    // Eye gaze variation is fixed per asset and lightly animated blink.
    const blink=(Math.sin(t*1.3+s%17)>0.985)?2:9, gaze=(r()-.5)*3;
    for(const x of [458,516]){ellipse(c,x,218,12,blink,'#fff4dc');ellipse(c,x+gaze,220,4,Math.max(2,blink-1),'#293448');ellipse(c,x+gaze+1,219,1.5,2,'#fff')}
    line(c,[[447,202],[460,198],[470,201]],'#573940',3);line(c,[[506,200],[518,197],[529,201]],'#573940',3);
    line(c,[[485,220],[480,241],[490,245]],'#a46158',2);line(c,[[469,261],[485,267],[502,260]],'#873f4a',2.5);
    ellipse(c,450,245,9,5,'rgba(242,116,111,.23)');ellipse(c,524,245,9,5,'rgba(242,116,111,.2)');
    // Hair ribbons shift as the character moves.
    for(let i=0;i<5;i++){const x=431+i*15, sway=Math.sin(t*1.3+i*.8)*5;line(c,[[x,147],[x-9+sway,191],[x+4+sway,215]],['#20253a','#31344c','#4b4356'][i%3],5)}
    // Soft rim light and a few atmosphere motes.
    c.save();c.globalAlpha=.3;ellipse(c,488,228,87,105,null,'#77e4d0',2);c.restore();
    for(let i=0;i<14;i++){const x=(s%960+i*113+t*8)%960,y=100+((i*79+t*13)%320);ellipse(c,x,y,1.5,1.5,'rgba(236,219,158,.7)')}
  }
  function drawWater(c,s,t) {
    backdrop(c,s,t,['#123a50','#167681','#0b3146']);
    const r=landscape(c,s+7,t);poly(c,[[0,350],[152,280],[263,302],[376,246],[496,300],[605,263],[744,310],[858,272],[960,318],[960,401],[0,401]],'#194f60');
    // Broad luminous surface with animated contour ribbons and reflecting moon.
    c.fillStyle=gradient(c,0,342,0,540,[[0,'#39c9bb'],[.35,'#167e91'],[1,'#102d4a']]);c.fillRect(0,342,W,198);
    ellipse(c,708,214,50,50,'rgba(255,226,154,.94)');ellipse(c,708,214,73,73,'rgba(255,226,154,.12)');
    for(let row=0;row<11;row++){const y=355+row*17, pts=[];for(let i=0;i<=90;i++){const x=i*11;const wave=Math.sin(x*.021+t*1.2+row*.67)*5+Math.sin(x*.047-t*.72)*2;pts.push([x,y+wave])}line(c,pts,`rgba(${row<3?'206,255,226':'70,207,212'},${.32-row*.018})`,row<3?2:1.2)}
    for(let i=0;i<12;i++){let x=(i*97+t*29)%1000,y=372+(i*31)%145;ellipse(c,x,y,3+(i%4)*2,1,'rgba(224,255,228,.42)')}
    // Reeds and rocks frame the shore.
    for(let i=0;i<18;i++){const x=i*57+8, base=386+(i%4)*7;line(c,[[x,base],[x-5,base-35-(i%5)*6]],'#66b984',2);line(c,[[x,base-18],[x+11,base-30]],'#9ad77f',2)}
  }
  function drawParticles(c,s,t) {
    backdrop(c,s,t,['#1a1637','#29234c','#11172d']);
    // Portal volume with a luminous core and true moving particle field.
    const g=c.createRadialGradient(490,275,12,490,275,250);g.addColorStop(0,'rgba(255,218,140,.94)');g.addColorStop(.12,'rgba(255,132,100,.7)');g.addColorStop(.4,'rgba(182,78,216,.24)');g.addColorStop(1,'rgba(46,174,222,0)');c.fillStyle=g;c.fillRect(190,20,600,500);
    for(let ring=0;ring<5;ring++){c.beginPath();c.ellipse(490,270,80+ring*43,40+ring*24,-.32+t*.08,0,Math.PI*2);c.strokeStyle=`rgba(${ring%2?'97,229,226':'250,171,119'},${.45-ring*.06})`;c.lineWidth=2; c.stroke()}
    const r=rand(s);for(let i=0;i<220;i++){const phase=(t*(.12+(i%5)*.018)+r())%1, angle=r()*Math.PI*2+phase*5, radius=45+r()*190;const x=490+Math.cos(angle)*radius,y=273+Math.sin(angle)*radius*.58-phase*30;const size=.8+r()*3.5;ellipse(c,x,y,size,size,`hsla(${180+r()*130},88%,${62+r()*20}%,${.22+r()*.72})`)}
    // Foreground wisps / directional streaks imply a live spell effect.
    for(let i=0;i<16;i++){const y=140+i*19, drift=(t*42+i*69)%210;line(c,[[80+drift,y],[145+drift,y-5],[220+drift,y-2]],`rgba(121,214,239,${.22+(i%4)*.08})`,1.3)}
  }
  function drawShader(c,s,t) {
    backdrop(c,s,t,['#101d39','#192e50','#0a1828']);
    // Three soft-lit material balls; their bands encode NPR ramps, rim and halftone response.
    const r=rand(s), colors=[['#f6b86b','#d56d60','#633c66'],['#7de3c4','#328a9b','#243b68'],['#e7e0a0','#a5b866','#446452']];
    for(let k=0;k<3;k++){const x=238+k*243,y=280,rad=105;const [a,b,d]=colors[(k+s)%3];
      const lx=x-38+Math.sin(t*.6+k)*12,ly=y-49;
      const grd=c.createRadialGradient(lx,ly,4,x+25,y+18,rad*1.25);grd.addColorStop(0,'#fff4d0');grd.addColorStop(.12,a);grd.addColorStop(.48,b);grd.addColorStop(.78,d);grd.addColorStop(1,'#121e38');
      ellipse(c,x,y,rad,rad,grd,'rgba(191,237,226,.6)',1.4);
      c.save();c.beginPath();c.arc(x,y,rad-4,0,Math.PI*2);c.clip();
      // Stylized cel bands and print-like dot patch.
      poly(c,[[x-110,y+45],[x-45,y-4],[x+23,y+9],[x+112,y+60],[x+104,y+120],[x-120,y+120]],'rgba(10,28,52,.4)');
      for(let yy=y-24;yy<y+53;yy+=8)for(let xx=x+38;xx<x+111;xx+=8)ellipse(c,xx,yy,1.3,1.3,'rgba(12,27,46,.4)');
      c.restore();
      // Orbiting highlight for the moving light rig.
      const ang=t*.62+k*2.1;ellipse(c,x+Math.cos(ang)*rad*.83,y+Math.sin(ang)*rad*.5,6,6,'#fff4ce');
    }
    for(let i=0;i<6;i++){const x=115+i*145;line(c,[[x,424],[x+27,424],[x+36,415]],'rgba(107,225,207,.55)',2);ellipse(c,x,424,3,3,'#8fead2')}
  }
  function drawUI(c,s,t) {
    backdrop(c,s,t,['#0c2636','#173f4d','#0b202f']);
    // A polished miniature editor/toolkit interface as an actual working scene.
    rr(c,74,60,812,420,18,'#101f2d','#507486',2);rr(c,74,60,812,42,17,'#203849');rr(c,74,84,812,18,0,'#203849');
    for(let i=0;i<3;i++)ellipse(c,96+i*18,81,4.5,4.5,['#f18c74','#ecc56a','#65d6b3'][i]);
    rr(c,142,72,215,18,8,'#152a39');for(let i=0;i<5;i++)rr(c,381+i*72,74,51,13,5,i===1?'#1b7e79':'#294657');
    rr(c,91,115,171,339,9,'#172b3b');for(let i=0;i<11;i++){const y=135+i*27;rr(c,106,y,7,7,2,i===3?'#57d7ba':'#557383');rr(c,121,y,93+(i%3)*9,6,3,'#355164');if(i<7)rr(c,232,y,15,6,3,'#263f52')}
    rr(c,278,115,391,248,10,'#102331');
    // Canvas preview of a scene under editing.
    const sky=gradient(c,278,115,278,363,[[0,'#315878'],[.6,'#4b9e9b'],[1,'#e6b675']]);rr(c,288,125,371,228,7,sky);
    ellipse(c,572,171,28,28,'rgba(255,229,163,.9)');poly(c,[[288,291],[365,216],[425,276],[495,202],[659,306],[659,353],[288,353]],'#24586a');poly(c,[[288,318],[384,269],[470,315],[541,251],[659,321],[659,353],[288,353]],'#194450');
    // Selection handles and a smooth animated path.
    c.save();c.setLineDash([5,4]);c.strokeStyle='#d8f9df';c.lineWidth=1.5;c.strokeRect(408,213,94,79);c.restore();for(const [x,y] of [[408,213],[502,213],[408,292],[502,292]])rr(c,x-4,y-4,8,8,2,'#a1f2d1','#163c49');
    const px=448+Math.sin(t*1.5)*22,py=263+Math.cos(t*1.1)*12;ellipse(c,px,py,9,9,'#ffe099','#fff',2);
    rr(c,685,115,184,248,10,'#172c3b');for(let i=0;i<8;i++){const y=135+i*27;rr(c,701,y,61,6,3,'#527084');rr(c,775,y-4,73,14,5,i===2?'#216f72':'#233f51');if(i===2)rr(c,796,y-2,25,10,4,'#55d6b8')}
    rr(c,278,374,591,80,9,'#132633');for(let i=0;i<25;i++){const h=12+Math.abs(Math.sin(t*2+i*.61))*30;rr(c,293+i*22,441-h,11,h,3,`hsla(${165+i*3},58%,58%,.85)`)}
    line(c,[[278,432],[869,432]],'rgba(124,176,191,.27)');
  }
  function drawIcon(c,s,t) {
    backdrop(c,s,t,['#142641','#24445e','#101f32']);const r=rand(s), hue=s%360;
    // A bespoke badge/prop assembled from a coherent silhouette, bevel and inlaid details.
    const cx=480,cy=270,rot=Math.sin(t*.7)*.035;c.save();c.translate(cx,cy);c.rotate(rot);
    const outer=[];for(let i=0;i<12;i++){const a=-Math.PI/2+i*Math.PI/6,rad=i%2?173:196;outer.push([Math.cos(a)*rad,Math.sin(a)*rad])}
    poly(c,outer,'#112d42','#a9e5d0',3);const mid=outer.map(([x,y])=>[x*.88,y*.88]);poly(c,mid,`hsl(${hue},44%,39%)`,'rgba(243,224,158,.8)',2);
    const inner=[];for(let i=0;i<8;i++){const a=-Math.PI/2+i*Math.PI/4;inner.push([Math.cos(a)*108,Math.sin(a)*108])}poly(c,inner,gradient(c,-80,-100,90,120,[[0,`hsl(${hue+34},78%,73%)`],[.54,`hsl(${hue},65%,48%)`],[1,`hsl(${hue-30},54%,28%)`]]),'rgba(255,244,198,.85)',3);
    // Center glyph chosen among gear, leaf, star, flame-like marks.
    if(s%4===0){ellipse(c,0,0,42,42,null,'#fff1c2',10);for(let i=0;i<8;i++){c.save();c.rotate(i*Math.PI/4);rr(c,-8,-57,16,25,5,'#fff1c2');c.restore()}ellipse(c,0,0,13,13,'#16394a')}
    else if(s%4===1){poly(c,[[-4,-65],[21,-14],[56,-3],[18,9],[5,57],[-9,15],[-51,-2],[-13,-14]],'#fff0b0','#fff',2);ellipse(c,0,0,10,10,'#d36a52')}
    else if(s%4===2){poly(c,[[-8,53],[-36,15],[-30,-19],[-11,-44],[2,-16],[28,-32],[35,4],[20,34]],'#fff0b0','#fff',2);line(c,[[-7,39],[2,2],[24,-22]],'#b6534e',4)}
    else{ellipse(c,0,0,46,46,'#f6d989','#fff2c2',2);ellipse(c,0,0,26,26,'#3a7480','#fff2c2',2);ellipse(c,0,0,9,9,'#fff2c2')}
    c.restore();
    for(let i=0;i<16;i++){const a=i*Math.PI/8+t*.12,x=480+Math.cos(a)*220,y=270+Math.sin(a)*190;ellipse(c,x,y,2,2,'rgba(218,243,200,.65)')}
  }
  function drawEnvironment(c,s,t) {
    backdrop(c,s,t,['#142847','#375a71','#141f34']);const r=landscape(c,s,t);
    // Strong art-directed establishing view: layered mountains, a river path and a hero structure.
    poly(c,[[0,334],[85,219],[143,273],[248,158],[345,275],[425,198],[526,308],[624,201],[735,294],[842,183],[960,315],[960,423],[0,423]],'#365b69');
    poly(c,[[0,355],[133,276],[258,327],[385,247],[514,345],[663,262],[799,344],[905,264],[960,310],[960,430],[0,430]],'#244a59');
    // A graceful lit road or stream converges on the focal building.
    poly(c,[[423,540],[511,540],[508,368],[491,316],[472,368]],'rgba(50,151,146,.45)');line(c,[[466,540],[476,385],[480,330]],'rgba(162,234,196,.48)',2);
    // Central observatory / shrine silhouette.
    poly(c,[[380,365],[480,244],[580,365]],'#172d3f','#9ab8a8',2);rr(c,409,365,142,76,5,'#183446','#789d99',2);poly(c,[[393,326],[480,272],[567,326]],'#506b69','#c8d3a2',2);
    for(let i=0;i<3;i++){const x=433+i*44;rr(c,x,347,17,36,8,'#f0d399');rr(c,x+4,351,9,32,5,'#d6a975')}
    ellipse(c,480,291,8,8,'#fff1b2');
    for(let i=0;i<15;i++){const x=(i*79+s%31)%960,y=210+(i*43)%190;ellipse(c,x,y,1.5,1.5,'rgba(250,223,151,.75)')}
  }
  function drawGeneric(c,s,t,item) {
    backdrop(c,s,t,['#13263a','#22495b','#101e31']);const r=rand(s);
    // A material lab: an animated centerpiece plus small authored supporting examples.
    const cx=480,cy=273;ellipse(c,cx,cy+115,234,30,'rgba(2,14,24,.4)');
    // Pedestal
    poly(c,[[358,367],[602,367],[561,427],[399,427]],'#294858','#7ca9a6',2);poly(c,[[399,427],[561,427],[580,449],[380,449]],'#152c3d');
    const g=c.createRadialGradient(433,218,7,cx,cy,133);g.addColorStop(0,'#fff3c4');g.addColorStop(.18,`hsl(${s%360},76%,69%)`);g.addColorStop(.58,`hsl(${(s+37)%360},58%,44%)`);g.addColorStop(1,'#17253e');ellipse(c,cx,cy,108,108,g,'rgba(211,249,226,.78)',2);
    // Faceted shading planes, rim and a directional highlight.
    poly(c,[[480,166],[546,204],[561,263],[516,330],[477,273]],'rgba(7,27,46,.22)');poly(c,[[480,166],[438,202],[416,257],[447,314],[477,273]],'rgba(255,226,168,.2)');
    c.save();c.beginPath();c.arc(cx,cy,105,0,Math.PI*2);c.clip();for(let i=0;i<9;i++){const y=cy-75+i*18;line(c,[[cx-90,y+Math.sin(t+i)*4],[cx+93,y+Math.cos(t*.8+i)*4]],`rgba(220,250,221,${.05+i*.008})`,1)}c.restore();
    ellipse(c,447+Math.sin(t*.7)*43,228,17,9,'rgba(255,255,231,.68)',null,1,-.45);
    for(let i=0;i<3;i++){const x=181+i*299,y=256+(i%2)*38;rr(c,x-54,y-50,108,104,14,'rgba(14,35,49,.68)','#466b78',1.3);if(i===0){poly(c,[[x-29,y+21],[x-15,y-7],[x,y+9],[x+18,y-24],[x+32,y+21]],null,'#7de5c8',3);line(c,[[x-31,y+28],[x+31,y+28]],'#7de5c8',1)}else if(i===1){for(let j=0;j<6;j++){const h=15+Math.abs(Math.sin(t+j*.7))*34;rr(c,x-37+j*13,y+27-h,8,h,3,`hsl(${160+j*13},66%,64%)`)}}else{ellipse(c,x,y,31,31,null,'#efcb85',3);ellipse(c,x,y,18+Math.sin(t)*3,18,null,'#7fe2cb',2);ellipse(c,x,y,5,5,'#efcb85')}}
    // Subtle rays tie the secondary examples into the hero object.
    for(let i=0;i<12;i++){const a=i*Math.PI/6+t*.1;line(c,[[480+Math.cos(a)*119,273+Math.sin(a)*119],[480+Math.cos(a)*154,273+Math.sin(a)*154]],'rgba(121,221,201,.3)',1.5)}
  }
  function drawAnimal(c,s,t,name){
    backdrop(c,s,t,['#96d3cf','#deeac8','#8cc192']);
    const frog=/frog/i.test(name),roo=/kangaroo/i.test(name),horn=/goat/i.test(name);
    const fur=frog?'#79b950':roo?'#d68c50':horn?'#ece1c9':'#f4ca9f',ink='#392d40';
    for(let i=0;i<6;i++)ellipse(c,100+i*175,445,195,70+i%3*20,'#71ac82');
    ellipse(c,480,447,198,24,'#437861');
    c.save();c.translate(480,300+Math.sin(t*3)*8);
    for(const side of [-1,1]){
      if(!frog){
        c.save();c.translate(side*96,-95);c.rotate(side*(roo?.34:1.08));ellipse(c,0,-45,35,roo?99:59,fur,ink,6);ellipse(c,0,-50,18,roo?73:39,'#cc745d');c.restore();
        if(horn)poly(c,[[side*66,-133],[side*96,-211],[side*111,-115]],'#dba960',ink,5);
      }
      ellipse(c,side*92,102,70,37,fur,ink,6)
    }
    ellipse(c,0,48,116,87,fur,ink,6);ellipse(c,0,60,80,58,'#ffe4b1')
    ellipse(c,0,-48,frog?173:135,111,fur,ink,6)
    for(const side of [-1,1]){
      const x=side*(frog?86:65),y=frog?-130:-58;
      if(frog)ellipse(c,x,y,61,60,fur,ink,6)
      ellipse(c,x,y,35,39,'#fff6df',ink,4);ellipse(c,x+Math.sin(t)*6,y,22,29,ink);ellipse(c,x+9,y-11,8,9,'white')
    }
    if(!frog){ellipse(c,0,1,58,39,'#ffdfb1');ellipse(c,0,-15,19,11,ink)}
    line(c,[[-36,4],[0,17],[36,4]],ink,5);c.restore()
  }
  function kind(item) {
    const text=[item?.name,item?.project,item?.route,item?.source,item?.decision].join(' ').toLowerCase();
    if(/frog|kangaroo|farmanimal|goatsheep/.test(text))return 'animal';
    if(/house|foggradients|palace|cities|location|town/.test(text))return 'environment';
    if(/truck|icecool|footstep/.test(text))return 'shader';
    if(/sfx|ambisonic|ppsamb|_8bit|orchestral|voice|ambient(?!furniture)|audio|music|sound|synth|spectrum|waveform/.test(text))return 'audio';
    if(/sky|city|diner|winter|cave|adventure|furniture|town|isolation|wire.fence/.test(text))return 'environment';
    if(/aura|vfx|effects?|bitfx|blood|warp|blink|spell|timeandspace/.test(text))return 'particles';
    if(/slider|picker|carousel|paint|save|dialog|assetstool|billboard|interaction|editor/.test(text))return 'ui';
    if(/icons?|gem|loot|pickup|ores|decal|coin|destruct|runes/.test(text))return 'icon';
    if(/water|ocean|river|lake/.test(text))return 'water';
    if(/texture|light|shader|material|glass|fur|beard/.test(text))return 'shader';
    if(/mocap|skeleton|ragdoll|bungee|character|toon|anime|face|hair|owl|human|skin|creature/.test(text))return 'character';
    if(/water|ocean|sea|river|lake|fluid|wave/.test(text))return 'water';
    if(/particle|vfx|effect|fire|smoke|magic|niagara|explosion/.test(text))return 'particles';
    if(/shader|cel|toon|lighting|light|material|post.?process|chameleon|colorama|lut|glass|outline|hatch/.test(text))return 'shader';
    if(/ui|widget|toolkit|editor|interface|menu|hud|blueprint|utility/.test(text))return 'ui';
    if(/icon|logo|badge|symbol|emblem|prop|item/.test(text))return 'icon';
    if(/city|environment|landscape|scenery|forest|village|level|world|map|building|architecture/.test(text))return 'environment';
    return 'generic';
  }
  function drawPoc(ctx,item,t=0) {
    if(!ctx) return;
    const a=item||{}, name=String(a.name||'unnamed'), seed=hash(name+'|'+String(a.project||'')+'|'+String(a.source||''));
    const time=Number.isFinite(+t)?+t:0, style=kind(a);
    ctx.save();ctx.setTransform(1,0,0,1,0,0);ctx.clearRect(0,0,W,H);ctx.lineJoin='round';ctx.lineCap='round';ctx.lineWidth=1;
    // Allow capture canvases of different CSS/backing sizes while keeping fixed 960×540 composition.
    const cw=ctx.canvas?.width||W,ch=ctx.canvas?.height||H;ctx.scale(cw/W,ch/H);
    if(style==='animal')drawAnimal(ctx,seed,time,name);
    else if(style==='audio')drawAudio(ctx,seed,time);
    else if(style==='character')drawCharacter(ctx,seed,time);
    else if(style==='water')drawWater(ctx,seed,time);
    else if(style==='particles')drawParticles(ctx,seed,time);
    else if(style==='shader')drawShader(ctx,seed,time);
    else if(style==='ui')drawUI(ctx,seed,time);
    else if(style==='icon')drawIcon(ctx,seed,time);
    else if(style==='environment')drawEnvironment(ctx,seed,time);
    else drawGeneric(ctx,seed,time,a);
    // A fine inset frame helps the concept art feel finished without acting as a text card.
    ctx.strokeStyle='rgba(190,237,221,.24)';ctx.lineWidth=1;ctx.strokeRect(8,8,W-16,H-16);
    ctx.restore();
  }
  window.drawPoc=drawPoc;
})();
