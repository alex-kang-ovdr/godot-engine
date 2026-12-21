// Render catalog previews locally, without loading third-party code or URLs.
const fs=require('node:fs'), path=require('node:path'), cp=require('node:child_process'), crypto=require('node:crypto')
const root=path.resolve(__dirname,'../../..'),work=path.join(root,'results/npr_web')
const {chromium}=require(require.resolve('playwright-core',{paths:[__dirname,work]}))
const out=path.join(work,'previews');fs.mkdirSync(out,{recursive:true})
const rows=JSON.parse(cp.execFileSync('python',['-X','utf8','-c','from server import read_catalog;import json;print(json.dumps(read_catalog()))'],{cwd:__dirname,encoding:'utf8',maxBuffer:4e6}))
const actual={
 Chameleon:'port_17_npr',TS_PostProcess:'port_18_npr',
 ModularRPGHeroesPolyart:'port_19_compare',StylizedModularChar:'port_20_compare',
 CartoonWaterShader:'port_13_npr',AdvancedCelShader:'port_14_npr',
 CartoonFairyKingdom:'port_15_npr',Cartoon_house:'port_16_npr',
 _StylizedLowPolyEnvironment:'port_10_npr',HandPaintedEnvironment:'port_11_npr',
 StylizedMaterials:'port_12_npr',AmplifyLUTPack:'port_amplify',
 CiciToonCharacterShaderPak:'local_9_2',Cartoon_Owl_Animated_3D_Model:'local_8_0',Colorama:'local_lut',Advanced_Char_Lighting:'local_7_0'}
const url=file=>'data:image/'+(file.endsWith('.png')?'png':'jpeg')+';base64,'+fs.readFileSync(file).toString('base64')
async function run(){
 const browser=await chromium.launch({executablePath:process.env.CHROME_PATH||'C:/Program Files/Google/Chrome/Application/chrome.exe',headless:true})
 const manifest={},seen=new Set()
 try{
  const page=await browser.newPage({viewport:{width:960,height:540}})
  await page.setContent('<body style="margin:0"><canvas width="960" height="540" style="display:block"></canvas></body>')
  await page.addScriptTag({path:path.join(__dirname,'poc.js')})
  for(const a of rows){
   const source=path.join(work,'source',a.id)
   const files=fs.existsSync(source)?Object.keys(JSON.parse(fs.readFileSync(path.join(source,'sources.json'),'utf8'))).filter(f=>/^\d+\.(png|jpe?g)$/i.test(f)).filter(f=>fs.statSync(path.join(source,f)).size<4000000).sort().slice(0,6).map(f=>path.join(source,f)):[]
   const shot=actual[a.name]&&path.join(root,'results',actual[a.name]+'.png')
   const type=shot&&fs.existsSync(shot)?'godot':files.length?'gallery':a.route==='관리 폴더'?'admin':'poc'
   const images=type==='godot'?[url(shot)]:files.map(url)
   const result=await page.evaluate(async({a,type,images})=>{
    const canvas=document.querySelector('canvas'),c=canvas.getContext('2d');canvas.width=960
    const pic=(await Promise.all(images.map(async src=>{const im=new Image();im.src=src;try{await im.decode();return im}catch{return null}}))).filter(Boolean)
    if(type==='gallery'){
     const probe=document.createElement('canvas');probe.width=probe.height=32
     const g=probe.getContext('2d',{willReadFrequently:true})
     for(let i=pic.length-1;i>=0;i--){
      const image=pic[i];g.clearRect(0,0,32,32);g.drawImage(image,0,0,32,32)
      const v=g.getImageData(0,0,32,32).data
      let bright=0,dark=0
      for(let j=0;j<v.length;j+=4){
       if(v[j+3]<70)continue
       if(Math.max(v[j],v[j+1],v[j+2])>85)bright++
       if(Math.min(v[j],v[j+1],v[j+2])<180)dark++
      }
      if(bright<50||dark<50||Math.max(image.width/image.height,image.height/image.width)>5)pic.splice(i,1)
     }
     if(!pic.length)type='poc'
    }
    const grad=c.createLinearGradient(0,0,960,540);grad.addColorStop(0,'#10243b');grad.addColorStop(1,'#162f37');c.fillStyle=grad;c.fillRect(0,0,960,540)
    function box(x,y,w,h,r,bg){c.fillStyle=bg;c.beginPath();c.roundRect(x,y,w,h,r);c.fill()}
    function text(str,x,y,size,col,weight=600,max=880){c.fillStyle=col;c.font=weight+' '+size+'px "Malgun Gothic",sans-serif';c.fillText(str,x,y,max)}
    if(type==='godot')c.drawImage(pic[0],0,0,960,540)
    else if(type==='gallery'){
     text('UNREAL    /    ASSET PREVIEW',40,48,16,'#7bd5c1')
     text(a.name.replaceAll('_',' '),40,91,30,'#ffffff')
     const cols=pic.length<4?pic.length:3,nrows=Math.ceil(pic.length/cols)
     const w=880/cols,h=385/nrows
     pic.forEach((im,i)=>{
      const x=40+i%cols*w,y=112+Math.floor(i/cols)*h
      box(x+4,y+4,w-8,h-8,14,'#0a1625')
      const scale=Math.min((w-20)/im.width,(h-20)/im.height)
      c.drawImage(im,x+(w-im.width*scale)/2,y+(h-im.height*scale)/2,im.width*scale,im.height*scale)
     })
     text('UE '+a.ue+'     /     '+a.uasset+' assets     /     '+a.umap+' maps',40,521,14,'#aac2ce')
    }else if(type==='admin'){
     text('WORLD   /   CONTENT STRUCTURE',50,63,17,'#85d5c2')
     text(a.name,50,119,39,'white')
     const nodes=({__ExternalActors__:['Level','Actor','Mesh'],__ExternalObjects__:['World','Object','Reference'],Developers:['Workspace','Review','Shared'],Collections:['Assets','Tags','Collection']})[a.name]||['Content','Review','Export']
     nodes.forEach((n,i)=>{const x=45+308*i;box(x,200,245,150,18,['#275479','#1c726a','#64599d'][i]);text('0'+(i+1),x+18,238,17,'#addce4');text(n,x+18,306,30,'white');if(i<2)text('→',x+257,287,32,'white')})
     text('UE '+a.ue+'    /    '+a.uasset+' assets    /    '+a.umap+' maps',50,466,22,'#b2d1df')
    }else{
     c.save();window.drawPoc(c,a,1.4+parseInt(a.id.slice(0,4),16)/65535);c.restore()
     c.setTransform(1,0,0,1,0,0);c.globalAlpha=1;c.globalCompositeOperation='source-over'
     box(20,475,Math.min(920,158+a.name.length*12),47,10,'rgba(8,19,30,0.83)')
     text('PoC  /  '+a.name.replaceAll('_',' '),36,506,20,'white',600,Math.min(880,125+a.name.length*12))
    }
    const pixels=c.getImageData(0,0,960,460).data,colors=new Set()
    for(let i=0;i<pixels.length;i+=256)colors.add((pixels[i]<<16)|(pixels[i+1]<<8)|pixels[i+2])
    const small=document.createElement('canvas');small.width=160;small.height=90;small.getContext('2d').drawImage(canvas,0,0,160,90)
    return {type,count:pic.length,colors:colors.size,small:small.toDataURL('image/jpeg',0.86).split(',')[1]}
   },{a,type,images})
   if(result.colors<8)throw Error('Low detail: '+a.name+' '+result.colors)
   const buffer=await page.screenshot({type:'jpeg',quality:89})
   const hash=crypto.createHash('sha256').update(buffer).digest('hex')
   if(seen.has(hash))throw Error('Duplicate screenshot: '+a.name)
   seen.add(hash)
   fs.writeFileSync(path.join(out,a.id+'.jpg'),buffer)
   fs.writeFileSync(path.join(out,a.id+'-sm.jpg'),Buffer.from(result.small,'base64'))
   manifest[a.id]={type:result.type,count:result.count,hash}
  }
  fs.writeFileSync(path.join(out,'manifest.json'),JSON.stringify(manifest,null,2))
  console.log('Captured',seen.size,Object.values(manifest).reduce((o,m)=>{o[m.type]=(o[m.type]||0)+1;return o},{}))
 }finally{await browser.close()}
}
run().catch(e=>{console.error(e);process.exitCode=1})
