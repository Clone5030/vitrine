#import <Foundation/Foundation.h>

// A single local WebKit document per track. Only the renderer runs script,
// in an isolated content world. Packages supply CSS and inert markup.
static NSString *const SGCardDocument =
    @"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width,initial-scale=1'>"
    "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none';style-src 'unsafe-inline';"
    "font-src data:;img-src data:;base-uri 'none';form-action 'none'\">"
    "<style>*{box-sizing:border-box;margin:0}html,body,.card{width:100%;height:100%;overflow:hidden}"
    "body{container-type:inline-size;background:#161622;color:white;font:4cqw system-ui;"
    "--safe-top:10cqw;--safe-bottom:24cqw;--accent:#f5bc78;--c1:#27253d;--c2:#92587a;--c3:#ffc088;--c4:#fff}"
    ".card{position:relative;isolation:isolate;overflow-wrap:anywhere}.bg{position:absolute;inset:0;"
    "background:var(--cover) center/cover;z-index:0}.meta,.prev,.line,.tr,.next{position:relative;z-index:2}"
    "</style><style id=theme></style><body></body>";

static NSString *const SGCardTemplate =
    @"<div class=\"card\" data-kind=\"{{kind}}\" data-index=\"{{index}}\" data-count=\"{{count}}\" lang=\"{{lang}}\" dir=\"{{dir}}\">"
    "<div class=\"bg\"></div><div class=\"meta\"><span class=\"title\">{{title}}</span><span class=\"artist\">{{artist}}</span></div>"
    "{{#prev}}<div class=\"prev\" data-time=\"{{prevTime}}\">{{prev}}</div>{{/prev}}"
    "<div class=\"line\" data-time=\"{{time}}\" data-text=\"{{line}}\">{{#words}}<span class=\"w\" style=\"--i:{{i}}\">{{word}}</span> {{/words}}</div>"
    "{{#translation}}<div class=\"tr\">{{translation}}</div>{{/translation}}"
    "{{#next}}<div class=\"next\" data-time=\"{{nextTime}}\">{{next}}</div>{{/next}}</div>";

static NSString *const SGCardDraw =
    @"const body=document.body;"
    "if(setup){document.getElementById('theme').textContent=setup.css;"
    "globalThis.cardTemplate=setup.template;"
    "if(setup.cover){const img=new Image();img.src='data:image/jpeg;base64,'+setup.cover;await img.decode();"
    "body.style.setProperty('--cover','url('+img.src+')');"
    "const c=document.createElement('canvas');c.width=c.height=2;const ctx=c.getContext('2d');ctx.drawImage(img,0,0,2,2);"
    "for(let i=0;i<4;i++){const rgb=ctx.getImageData(i%2,i>>1,1,1).data.slice(0,3);"
    "body.style.setProperty('--c'+(i+1),'rgb('+rgb.join(',')+')');}body.style.setProperty('--accent','var(--c3)');"
    "}else body.style.setProperty('--cover','linear-gradient(135deg,var(--c1),var(--c2))');}"
    "const words=d.line.trim().split(/\\s+/).filter(Boolean).slice(0,128);"
    "const now=new Date();Object.assign(d,{clock:now.toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'}),"
    "day:now.getDate(),month:now.toLocaleString('default',{month:'short'}),year:now.getFullYear()});"
    "for(const [k,v] of Object.entries({index:d.index,count:d.count,progress:d.index/Math.max(1,d.count),"
    "words:words.length,chars:d.line.length,fit:Math.max(.5,Math.min(1,Math.sqrt(40/Math.max(1,d.line.length))))}))"
    "body.style.setProperty('--'+k,v);"
    "const escape=s=>String(s ?? '').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')"
    ".replaceAll('\"','&quot;').replaceAll(\"'\",'&#39;');"
    "const fill=(s,data)=>s.replace(/{{(\\w+)}}/g,(_,k)=>escape(data[k]));"
    "let html=globalThis.cardTemplate;for(let depth=0;depth<8&&/{{[#^]/.test(html);depth++){"
    "html=html.replace(/{{([#^])(\\w+)}}((?:(?!{{[#^/])[\\s\\S])*?){{\\/\\2}}/g,(_,op,k,part)=>{"
    "const yes=k==='words'?words.length:d[k];"
    "if(op==='^')return yes?'':part;if(!yes)return '';"
    "return k==='words'?words.map((word,i)=>part.replace(/{{(word|i)}}/g,(_,key)=>key==='i'?i:escape(word).replaceAll('{','&#123;'))).join(''):part;});"
    "if(html.length>524288)throw Error('Card too large');}if(/{{[#^/]/.test(html))throw Error('Invalid sections');"
    "const t=document.createElement('template');t.innerHTML=fill(html,d);"
    "for(const el of t.content.querySelectorAll('*')){"
    "if(!/^(div|span|i|b|s|small|h[1-6]|p|main|header|figure|figcaption|br|strong|em)$/.test(el.localName))throw Error('Invalid element');"
    "for(const a of [...el.attributes])if(!/^(class|style|lang|dir|data-[\\w-]+)$/.test(a.name))el.removeAttribute(a.name);}"
    "body.replaceChildren(t.content);const card=body.querySelector('.card');if(!card||!card.offsetWidth)throw Error('Missing card');"
    "await document.fonts.ready;return card.offsetHeight;";
