import puppeteer from 'puppeteer-core';
import fs from 'fs'; import path from 'path';
// usage: node render.mjs <dir> stills t1 t2 ... | node render.mjs <dir> all <seconds>
const [dir, mode, ...rest] = process.argv.slice(2);
const browser = await puppeteer.launch({executablePath:'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless:true, args:['--allow-file-access-from-files','--hide-scrollbars']});
const page = await browser.newPage();
await page.setViewport({width:1920,height:1080,deviceScaleFactor:1});
await page.goto('file://'+path.resolve(dir,'index.html'),{waitUntil:'load'});
await page.evaluate(async()=>{await document.fonts.ready;await Promise.all([...document.images].map(i=>i.decode()))});
const shoot=async(t,file)=>{await page.evaluate(t=>render(t),t);await page.screenshot({path:file,type:'jpeg',quality:93});};
if(mode==='stills'){fs.mkdirSync(path.join(dir,'stills'),{recursive:true});for(const t of rest)await shoot(+t,path.join(dir,`stills/t${(+t).toFixed(2)}.jpg`));}
else{fs.mkdirSync(path.join(dir,'frames'),{recursive:true});const N=Math.round(+rest[0]*30);
  for(let i=0;i<N;i++){await shoot(i/30,path.join(dir,`frames/f${String(i).padStart(4,'0')}.jpg`));}}
await Promise.race([browser.close(), new Promise(r => setTimeout(r, 3000))]);
process.exit(0);
