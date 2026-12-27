'use strict';
const $=id=>document.getElementById(id), film=$('film'), panel=$('panel'), resources='../../App/Sources/Resources/';
const icon=n=>'<i aria-hidden="true" class="icon-'+n+'"></i>';
const btn=(action,label,symbol='',cls='')=>'<button class="'+cls+'" data-do="'+action+'">'+(symbol?icon(symbol):'')+label+'</button>';
const src=n=>resources+'Samples/sample-'+n+'.mp4';
let nextSource=0;
const scene=(n,photo=false)=>({source:++nextSource,n,photo,a:0,b:photo?3:5});
const demo=()=>[scene(1),{...scene(2),gone:true},scene(3),scene(4),scene(5)];
let clips=demo(), index=0,offset=0,playing=false,stamp=0,selected=false,undo=[],redo=[],guide=0,tips=true,picks=[],mode='original',strict=false,drag=-1,toastTimer,sound;
try{tips=localStorage.getItem('bokki.editor.hints')!=='off'}catch{}
function setTips(value){
 tips=value;
 try{localStorage.setItem('bokki.editor.hints',value?'on':'off')}catch{}
}
const current=()=>clips[index], length=c=>c.b-c.a, total=()=>clips.reduce((a,c)=>a+(c.gone?0:length(c)),0);
const sampleSounds={ding:['딩',1],pop:['뽁',.4],sparkle:['반짝',.77],whoosh:['휙',.55],clap:['박수',.4]};
let soundCatalog;
function loadSounds(){
 if(!soundCatalog)soundCatalog=fetch(resources+'SFX/sfx.json').then(r=>r.json()).then(data=>{
   for(const {id,ko,file,seconds} of data.effects){
     if(/^[a-z0-9-]+$/.test(id)&&file==='sfx-'+id+'.m4a'&&Number.isFinite(seconds)&&seconds>0)
       sampleSounds[id]=[ko,seconds]
   }
 }).catch(()=>{soundCatalog=null});
 return soundCatalog
}
function soundGroups(){
 const groups=new Map();
 for(const [id,[name]] of Object.entries(sampleSounds)){
   const family=id.includes('-')?name.replace(/\s+\d+$/,''):'기본';
   if(!groups.has(family))groups.set(family,[]);
   groups.get(family).push([id,name])
 }
 return groups
}
// Effect times refer to the unsplit sample. Trimming never restarts a sound.
function effectPart(c,key){
 if(!c[key])return null;
 const original=c[key+'At']??0;
 const start=Math.max(original,c.a), end=Math.min(c.b,original+(key==='sound'?sampleSounds[c.sound][1]:3));
 return end>start?{at:start-c.a,start:start-original,duration:end-start}:null
}
const inPart=(part,t)=>part&&t>=part.at&&t<part.at+part.duration;
let activeSound=null;
function updateEffects(){
 const c=current(),part=effectPart(c,'sound');
 $('decal').hidden=!inPart(effectPart(c,'decal'),offset);
 if(!playing||!inPart(part,offset)){
   if(activeSound){sound?.pause();activeSound=null}
 }else if(activeSound!==c){
   activeSound=c;
   hear(c.sound,part.start+offset-part.at)
 }
}
const clock=t=>'0'+Math.floor(t/60)+':'+String(Math.floor(t%60)).padStart(2,'0');
const originalFrame=()=>({shape:'9:16',fill:false,overrides:{}});
let framing=originalFrame();
const saved=()=>JSON.stringify({clips,index,offset,guide,selected,framing,mode});
function checkpoint(){undo.push(saved());redo=[]}
function notify(s){$('message').textContent=s;$('message').hidden=false;clearTimeout(toastTimer);toastTimer=setTimeout(()=>$('message').hidden=true,2200)}
const navs=[['editor','편집 화면','panels-top-left'],['removed','지운 장면 보기','history'],['auto','음성·자동 자막','captions'],['camera','BOKKI CAM 촬영본','camera'],['trip','여행 영상 만들기','map'],['guide','1분 따라 하기','circle-play'],['save','저장 설정','download']];
function nav(active){$('modes').innerHTML=navs.map(([a,l,i])=>btn(a,l+icon('chevron-right'),i,active===a?'active':'')).join('')}
function show(title,body,active='editor'){
 pause();nav(active);panel.innerHTML='<div class="row"><h2>'+title+'</h2>'+'<button aria-label="닫기" data-do="close">'+icon('x')+'</button>'+'</div>'+body;
 $('editor').inert=$('home').inert=true;
 if(!panel.open)panel.show();panel.scrollTop=0;
}
function closeSheet(){
 stopCaptionPreview();
 panel.querySelector('video')?.pause();sound?.pause();
 $('editor').inert=$('home').inert=false;
 panel.close();panel.innerHTML='';nav('editor')
}
document.addEventListener('keydown',e=>{if(panel.open&&e.key==='Escape'){e.preventDefault();closeSheet()}});
panel.oncancel=e=>{e.preventDefault();closeSheet()};
function home(){
 pause();$('editor').hidden=true;$('home').hidden=false;nav('');
 $('home').innerHTML='<div class="row"><b>BOKKI Editor</b>'+btn('settings','','settings')+'</div><img class="hero" src="4.jpg"><h2>영상 편집,<br>처음이어도 괜찮아요.</h2><p>지운 장면도 언제든 다시 볼 수 있어요.</p>'+btn('new','영상·사진으로 시작하기','plus','cta')+btn('guide','샘플로 1분 만에 배워보기','circle-play','item')+'<h3>이어서 편집하기</h3>'+btn('editor','<img src="'+clips[0].n+'.jpg">바다에서 보낸 하루<small>'+clock(total())+'</small>','','item')
}
function render(){
 $('editor').hidden=false;$('home').hidden=true;nav(guide?'guide':'editor');
 const c=current();film.hidden=c.photo;$('still').hidden=!c.photo;
 refreshFrame();
 film.style.filter=lookFilter(c.look);
 if(c.photo){$('still').src=thumbnail(c);$('still').alt=c.map?'제주시 지도':c.freeze?'정지 화면':'사진 '+c.n;}
 else {if(film.dataset.id!=c.n){film.dataset.id=c.n;film.poster=c.n+'.jpg';film.src=src(c.n)}film.currentTime=c.a+offset}
 $('sub').textContent=c.text||'';$('decal').innerHTML=c.decal?icon(c.decal):'';
 $('decal').style.color=c.ink||'white';
 $('decal').setAttribute('aria-label',c.stickerName||'');
 $('strip').innerHTML=clips.map((x,j)=>'<button draggable="true" data-index="'+j+'" data-do="select:'+j+'" class="cut '+(j===index?'picked ':'')+(x.gone?'gone':'')+'"><img draggable="false" src="'+thumbnail(x)+'">'+(x.gone?icon('history'):'')+'<span>'+(x.map?'지도 ':x.freeze?'정지 ':x.photo?'사진 ':'')+length(x).toFixed(1)+'초</span></button>').join('')+btn('append','','plus','cut');
 const strip=$('strip'),el=strip.children[index];
 if(el.offsetLeft-strip.scrollLeft+el.offsetWidth>strip.offsetWidth||el.offsetLeft<strip.scrollLeft)strip.scrollLeft=el.offsetLeft-120;
 $('removed').innerHTML=icon('history')+'지운 장면 '+clips.filter(x=>x.gone).length+icon('chevron-right');
 $('scrub').max=length(c);
 const hints=['장면을 누르면 자르거나 순서를 바꿀 수 있어요.','1/4  가위로 첫 장면을 둘로 나눠 보세요.','2/4  선택한 뒷부분을 지워 보세요.','3/4  지운 장면을 눌러 재생하고 복원하세요.','4/4  오른쪽 위 저장을 눌러 마무리하세요.'];
 $('hint').hidden=!tips&&!guide;$('hint').className='row '+(guide?'guided':'');
 $('hint').innerHTML=icon('lightbulb')+'<span>'+hints[guide]+'</span>'+btn('hide',guide?'건너뛰기':'','x');
 const tools=selected?[['back','뒤로','chevron-left'],['split','분할','scissors'],['delete','삭제','trash-2'],['left','앞으로','arrow-left'],['right','뒤로 이동','arrow-right'],['extra',c.photo?'길이':'복제',c.photo?'timer':'copy']]:[['add','추가','plus'],['split','자르기','scissors'],['text','자막','captions'],['auto','음성·AI','mic'],['sound','소리','music-2'],['decorate','꾸미기','sticker']];
 $('tools').innerHTML=tools.map(x=>btn(...x)).join('');
 document.querySelector('[data-do=undo]').disabled=!undo.length;document.querySelector('[data-do=redo]').disabled=!redo.length;update()
}
function update(){
 updateEffects();
 const elapsed=clips.slice(0,index).reduce((s,c)=>s+(c.gone?0:length(c)),0)+offset;
 $('stamp').innerHTML='<b>'+clock(elapsed)+'</b> / '+clock(total());$('scrub').value=offset;
 $('play').innerHTML=icon(playing?'pause':'play')
}
function pause(){playing=false;film.pause();update()}
function play(){
 if(playing)return pause();
 if(offset>=length(current())-.02){index=clips.findIndex(c=>!c.gone);offset=0;render()}
 playing=true;stamp=performance.now();if(!current().photo)film.play().catch(()=>pause());update()
}
function tick(t){
 if(playing){
 const c=current();offset=c.photo?offset+(t-stamp)/1000:Math.max(0,film.currentTime-c.a);
 if(offset>=length(c)-.012||(!c.photo&&film.ended)){
 const j=clips.findIndex((c,k)=>k>index&&!c.gone);pause();
 if(j===-1){offset=length(c)}else{index=j;offset=0;render();play()}
 }update()
 }stamp=t;requestAnimationFrame(tick)
}
$('scrub').oninput=e=>{
 const requested=+e.target.value; // pause() redraws the slider at its previous position.
 pause();offset=requested;
 if(!current().photo)film.currentTime=current().a+offset;
 update()
};
function removed(){
 show('지운 장면', '<p>여기에서만 볼 수 있어요. 저장할 영상에는 들어가지 않아요.</p>'+(clips.some(c=>c.gone)?clips.map((c,i)=>c.gone?btn('review:'+i,'<img src="'+thumbnail(c)+'">장면 '+(i+1)+' · '+length(c).toFixed(1)+'초<small>재생 및 복원</small>','circle-play','item'):'').join(''):'<p>아직 지운 장면이 없어요.</p>'),'removed')
}
function review(i){
 const c=clips[i],duration=length(c);
 const frames=Math.max(1,Math.round(duration*24));
 const media=c.photo?'<img id="review" src="'+thumbnail(c)+'">':'<video id="review" playsinline muted src="'+src(c.n)+'"></video>';
 const sliders=['from','to'].map((k,j)=>'<label class="trimRow">'+(j?'끝':'시작')+'<input type="range" id="'+k+'" min="0" step="1" max="'+frames+'" value="'+(j?frames:0)+'"><output id="'+k+'Time"></output></label>').join('');
 show('지운 장면 '+(i+1),media+btn('watch','이 구간만 재생','play','item')+
    '<div class="row"><strong id="interval"></strong><button id="middle">가운데 절반</button></div>'+sliders+
    '<p id="restoreLayers" role="status" hidden></p>'+
    btn('restore:'+i,'선택한 구간 복원','rotate-ccw','cta')+btn('all:'+i,'전체 복원','history','item'),'removed');
 const video=$('review'),from=$('from'),to=$('to'),restore=panel.querySelector('[data-do^="restore:"]');
 const seconds=frame=>Number(frame)*duration/frames;
 video.style.filter=lookFilter(c.look);
 function seek(e){
   if(+from.value>=+to.value){
     if(e?.target===from)from.value=+to.value-1;else to.value=+from.value+1
   }
   const start=seconds(from.value),end=seconds(to.value);
   from.dataset.seconds=start;to.dataset.seconds=end;
   $('fromTime').value=(c.a+start).toFixed(2)+'초';$('toTime').value=(c.a+end).toFixed(2)+'초';
   $('interval').textContent=(end-start).toFixed(2)+'초 복원';
   const part={...c,a:c.a+start,b:c.a+end};
   const layers=[effectPart(part,'decal')?'스티커':'',effectPart(part,'sound')?'효과음':'',part.text?'자막':''].filter(Boolean);
   $('restoreLayers').hidden=!layers.length;
   $('restoreLayers').textContent='이 구간을 복원하면 '+layers.join(' · ')+'도 함께 돌아와요.';
   restore.disabled=+from.value===0&&+to.value===frames;
   if(!c.photo){video.pause();video.currentTime=c.a+(e?.target===to?seconds(+to.value-1):start)}
 }
 from.oninput=to.oninput=seek;
 $('middle').disabled=frames<2;
 $('middle').onclick=()=>{from.value=Math.floor(frames/4);to.value=Math.floor(frames*3/4);seek()};
 seek();
 const watch=panel.querySelector('[data-do=watch]');
 if(c.photo)watch.hidden=true;
 else watch.onclick=()=>{
   video.currentTime=c.a+Number(from.dataset.seconds);
   const end=c.a+Number(to.dataset.seconds);
   video.play().then(()=>{
     function stopAtEnd(){
       if(video.paused||!video.isConnected)return;
       if(video.currentTime>=end){video.pause();video.currentTime=c.a+seconds(+to.value-1)}
       else requestAnimationFrame(stopAtEnd)
     }
     stopAtEnd()
   }).catch(()=>{if(video.isConnected)notify('다시 재생해 주세요.')})
 }
}
const thing=id=>$(id).value;
// The browser only knows the sample boundaries. Native export checks the actual keyframes and audio.
function copyReason(){
 if(framing.shape!=='9:16')return '저장할 화면 비율을 바꾸면 영상을 다시 인코딩해요.';
 if(mode==='small'||mode==='custom')return '출력 크기나 프레임을 바꾸면 영상 전체를 다시 만들어요.';
 const kept=clips.filter(c=>!c.gone);
 for(const [i,c] of kept.entries()){
   const prefix=(i+1)+'번째 장면';
   if(c.photo)return prefix+'의 '+(c.map?'지도':'사진')+(c.map?'를':'을')+' 영상으로 만들어 넣어요.';
   if(c.text||c.look||effectPart(c,'decal'))return prefix+'에 '+(c.text?'자막을':c.look?'색감을':'스티커를')+' 입히면 화면을 다시 만들어요.';
   if(effectPart(c,'sound'))return prefix+'의 효과음을 원래 소리와 섞어야 해요.';
   const before=kept[i-1],after=kept[i+1];
   const starts=c.a===0||(before&&!before.photo&&before.n===c.n&&before.b===c.a);
   const ends=c.b===5||(after&&!after.photo&&after.n===c.n&&after.a===c.b);
   if(!starts||!ends)return prefix+'을 자른 위치에 따라 지운 화면이 파일에 남지 않도록 일부 구간을 다시 만들 수 있어요.';
 }
 return '';
}
// Each sample has a 9:16 display frame. A map uses the generated card's own dimensions.
const frameRatio=shape=>shape==='1:1'?1:shape==='16:9'?16/9:9/16;
const frameSources=()=>[...new Map(clips.filter(c=>!c.gone).map(c=>[c.source,c])).values()];
const frameFill=(draft,c)=>draft.overrides[c.source]??draft.fill;
function framingLoss(draft,c){
 const picture=c.map?768/700:9/16, ratio=frameRatio(draft.shape);
 return {amount:Math.round(100*(1-Math.min(picture/ratio,ratio/picture))),edge:picture>ratio?'좌우':'상하'}
}
function frameSummary(draft){
 const crops=frameSources().filter(c=>frameFill(draft,c)).map(c=>framingLoss(draft,c).amount).filter(Boolean);
 return crops.length?'원본 '+crops.length+'개 · 최대 '+Math.max(...crops)+'% 잘림':'모든 원본의 가장자리를 살려요.'
}
function refreshFrame(){
 const ratio=frameRatio(framing.shape), viewer=$('viewer'), box=$('movieFrame');
 const width=Math.min(viewer.clientWidth,viewer.clientHeight*ratio);
 box.style.width=width+'px';box.style.height=width/ratio+'px';
 box.classList.toggle('fill',frameFill(framing,current()));
 $('frameChip').innerHTML=framing.shape+icon('chevron-down')
}
new ResizeObserver(refreshFrame).observe($('viewer'));
function frameSheet(fromSave=false){
 const draft=structuredClone(framing);
 show('화면 비율·크기','<div id="frameDraft"></div>');
 const editor=$('frameDraft');
 const option=(key,label,active)=>'<button data-frame="'+key+'" aria-pressed="'+active+'">'+label+'</button>';
 function draw(){
   const group=frameSources().filter(c=>framingLoss(draft,c).amount);
   const previous=editor.querySelector('.frameShots')?.scrollLeft||0;
   editor.innerHTML='<div class="frameOptions">'+['9:16','1:1','16:9'].map((s,i)=>option(s,['세로','정사각','가로'][i]+' '+s,s===draft.shape)).join('')+'</div>'+
     (group.length?'<div class="frameOptions">'+option('fit','맞춤 (여백)',!draft.fill)+option('fill','채우기 (잘라냄)',draft.fill)+'</div>':'')+
     '<p role="status">'+frameSummary(draft)+'</p><div class="frameShots">'+frameSources().map((c,j)=>{
       const loss=framingLoss(draft,c),fill=frameFill(draft,c)&&loss.amount>0;
       return '<button data-frame="'+c.source+'" '+(loss.amount?'':'disabled')+'><img alt="" src="'+thumbnail(c)+'" style="aspect-ratio:'+frameRatio(draft.shape)+';object-fit:'+(fill?'cover':'contain')+'">'+
         (j+1)+' · '+(fill?loss.edge+' −'+loss.amount+'%':'맞춤')+'</button>'
     }).join('')+'</div>'+
     (group.length?'<p>미리보기를 누르면 같은 원본에서 자른 장면이 함께 바뀌어요. 잘리는 비율은 양쪽을 합한 값이에요.</p>':'')+
     (Object.keys(draft.overrides).length?'<button data-frame="reset">개별 설정 해제</button>':'')+
     '<button class="cta" data-frame="apply">적용</button>';
   editor.querySelector('.frameShots').scrollLeft=previous
 }
 editor.onclick=e=>{
   const key=e.target.closest('[data-frame]')?.dataset.frame;
   if(!key)return;
   if(key==='apply'){
     checkpoint();framing=draft;mode=draft.shape==='9:16'?'original':'custom';
     closeSheet();render();if(fromSave)save();return
   }
   if(key.includes(':'))draft.shape=key;
   else if(key==='fit'||key==='fill')draft.fill=key==='fill';
   else if(key==='reset')draft.overrides={};
   else if(key in draft.overrides)delete draft.overrides[key];
   else draft.overrides[key]=!draft.fill;
   draw()
 };
 draw()
}
function save(){
 const reason=copyReason();
 const choices=[['original','원본 화질 우선'],['tv','호환성 좋은 MP4'],['small','작은 용량'],['custom','직접 설정']];
 const status='<div class="copyStatus" role="status"><strong>'+icon(reason?'info':'circle-check')+
   (reason?'인코딩 필요 예상':'무인코딩 가능 예상')+'</strong><p>'+
   (reason||'실제 앱에서는 자른 위치와 원본 형식을 검사하고, 저장 전 결과를 확인해요.')+'</p></div>';
 show('영상 저장하기','<p>완성 영상 '+total().toFixed(2)+'초 · 체험용 예상 결과</p>'+
   (framing.shape==='9:16'?'':btn('reviewFrame',framing.shape+' · '+frameSummary(framing),'chevron-right','item'))+
   btn('strict','무인코딩만 허용',strict?'square-check':'square','item')+status+
   choices.map(([k,l])=>btn('mode:'+k,l,mode===k?'circle-check':'circle','item')).join('')+
   (mode==='custom'?btn('reviewFrame','원본별 구도 확인하기','chevron-right','item')+'<select class="wide" aria-label="해상도와 프레임"><option>1080p · 30fps</option><option>720p · 24fps</option></select>':'')+
   (strict&&reason?btn('strict','무인코딩만 허용 끄기','','cta'):btn('finish','저장 체험하기','download','cta')),'save')
}
let replace=false,append=false;
const takes=[{n:5,at:'17:48'},{n:1,at:'09:12'},{n:3,at:'12:24'}];
const orderedTakes=()=>[...takes].sort((a,b)=>a.at.localeCompare(b.at));
let jejuCard='';
const thumbnail=c=>c.map?jejuCard:c.freeze||c.n+'.jpg';
const lookFilter=value=>value?'saturate('+(1+value*.005)+') sepia('+(value*.003)+') contrast('+(1+value*.001)+')':'none';

function travelDemo(){
 const stills=orderedTakes().map(t=>'<div class="tile"><img alt="" src="'+t.n+'.jpg"><span>'+t.at+'</span></div>').join('');
 show('제주에서 보낸 하루','<p>여행별 · 촬영 간격이 36시간 이내인 영상 3개를 시간순으로 모았어요.</p>'+
   '<div class="grid" id="tripShots">'+stills+'</div>'+
   '<label class="row tripRow" for="tripLook">CAM 색감 맞추기<output id="tripValue"></output></label>'+
   '<input id="tripLook" type="range" min="0" max="100" value="60">'+
   '<p class="tripNote">촬영 정보와 색감은 체험용 예시예요. 0%로 내리면 원본을 볼 수 있어요.</p>'+
   '<button class="item" id="tripPreview">'+icon('map-pin')+'제주시 지도 미리보기</button>'+
   '<p class="tripNote" role="status" id="tripStatus">누르면 OpenStreetMap에서 제주시 지도를 불러와요.</p>'+
   '<div id="tripMap" hidden><img alt="제주시 지도 카드"><a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">© OpenStreetMap contributors</a>'+
   '<label class="row tripRow">첫 장면에 지도 넣기<select id="tripDuration"><option value="0">생략</option><option value="2">2초</option><option value="3" selected>3초</option><option value="5">5초</option></select></label></div>'+
   btn('tripInsert','여행 영상 3개 이어붙이기','play','cta'),'trip');
 const slider=$('tripLook'),preview=$('tripPreview'),status=$('tripStatus'),map=$('tripMap');
 slider.oninput=()=>{
   $('tripValue').value=slider.value+'%';
   $('tripShots').querySelectorAll('img').forEach(img=>img.style.filter=lookFilter(+slider.value))
 };
 slider.oninput();
 preview.onclick=async()=>{
   preview.disabled=true;
   status.textContent='지도를 불러오고 있어요…';
   try{
     if(!jejuCard)jejuCard=await drawJejuCard();
     if(!map.isConnected)return;
     preview.hidden=status.hidden=true;
     map.querySelector('img').src=jejuCard;
     map.hidden=false;
     panel.scrollTop=panel.scrollHeight
   }catch{
     status.textContent='지도를 불러오지 못했어요. 다시 시도하거나 영상만 이어붙일 수 있어요.';
     preview.disabled=false
   }
 }
}

// Fixed sample at 33.50° N, 126.55° E. Only request the four tiles visible in the card.
async function drawJejuCard(){
 const canvas=document.createElement('canvas');
 canvas.width=768;canvas.height=700;
 const ctx=canvas.getContext('2d');
 ctx.scale(2,2);ctx.fillStyle='#0c111c';ctx.fillRect(0,0,384,350);
 ctx.save();ctx.beginPath();ctx.roundRect(12,54,360,244,14);ctx.clip();
 for(const y of [204,205])for(const x of [435,436]){
   const img=new Image();
   img.crossOrigin='anonymous';
   img.src='https://tile.openstreetmap.org/9/'+x+'/'+y+'.png';
   await img.decode();
   ctx.drawImage(img,197+(x-436)*256,78+(y-205)*256)
 }
 ctx.restore();ctx.fillStyle='#136ee3';ctx.strokeStyle='white';ctx.lineWidth=3;
 ctx.beginPath();ctx.arc(192,176,7,0,Math.PI*2);ctx.fill();ctx.stroke();
 ctx.fillStyle='white';ctx.textAlign='center';ctx.font='bold 21px sans-serif';ctx.fillText('제주시',192,35);
 ctx.font='12px sans-serif';ctx.fillText('© OpenStreetMap contributors · openstreetmap.org/copyright',192,322,360);
 return canvas.toDataURL()
}
function cameraDemo(ordered=false,amount=0){
 const list=ordered?orderedTakes():takes;
 const stills=list.map(t=>'<div class="tile"><img alt="" src="'+t.n+'.jpg">'+
   '<span>'+t.at+'<br>'+(t.n===3?'Filter 처리본':'CAM 원본')+'</span></div>').join('');
 show('BOKKI CAM 촬영본','<p>촬영 정보와 룩은 체험용 예시예요.</p>'+
   '<div class="grid" id="cameraShots">'+stills+'</div>'+
   '<div class="row tripRow"><strong>영상 3개</strong><span>Rec. 709 · 29.97 fps</span></div>'+
   '<label class="row tripRow" for="camAmount">Rome 색감 맞추기<output id="camStrength"></output></label>'+
   '<input id="camAmount" type="range" min="0" max="100" value="'+amount+'">'+
   '<div class="row camCompare">'+btn('camBefore','원본 보기')+btn('camAfter','촬영 룩 80%')+'</div>'+
   '<p id="cameraStatus" role="status"></p>'+
   (ordered?btn('cameraInsert','이 순서로 편집하기','play','cta')+btn('camera','선택 순서로 돌아가기','undo-2','item')
           :btn('cameraOrder','촬영 시간순으로 정리','clock','cta')+btn('cameraOriginal','선택 순서로 편집하기','play','item')),'camera');
 const input=$('camAmount');
 input.oninput=()=>{
   const value=Number(input.value);
   $('camStrength').value=value?value+'%':'원본';
   $('cameraShots').querySelectorAll('img').forEach((image,j)=>{
     image.style.filter=list[j].n===3?'none':lookFilter(value)
   });
   $('cameraStatus').textContent=value?'CAM 원본 2개에만 룩을 입혀요. Filter 처리본은 그대로 둬요. 저장 시 인코딩이 필요해요.':
     'CAM 원본 2개는 촬영 룩을 따로 기록했어요. Filter 처리본 1개는 색감 맞추기에서 제외해요.'
 };
 input.oninput();
 for(const [name,value] of [['camBefore',0],['camAfter',80]]){
   panel.querySelector('[data-do='+name+']').onclick=e=>{e.stopPropagation();input.value=value;input.oninput()}
 }
}
function insertScenes(items){
 checkpoint();
 if(replace){framing=originalFrame();mode='original';clips=items;index=0;guide=0}
 else if(append){index=clips.length;clips.push(...items)}
 else {
   const c=current(),cut=Math.max(c.a,Math.min(c.b,c.a+offset));
   const left=cut>c.a?[{...c,b:cut}]:[],right=cut<c.b?[{...c,a:cut}]:[];
   clips.splice(index,1,...left,...items,...right);index+=left.length
 }
 offset=0;selected=false
}
function freezeFrame(){
 if(film.readyState<2||film.seeking||!film.videoWidth){notify('화면을 불러오는 중이에요. 잠시 뒤 다시 눌러 주세요.');return}
 const canvas=document.createElement('canvas');
 canvas.width=film.videoWidth;canvas.height=film.videoHeight;
 const c=current(),ctx=canvas.getContext('2d');
 ctx.filter=lookFilter(c.look);ctx.drawImage(film,0,0);
 const still={...scene(c.n,true),freeze:canvas.toDataURL('image/jpeg',.93)};
 insertScenes([still]);notify('정지 화면을 3초 넣었어요. 재생하면 다음 장면이 이어져요.')
}
function picker(){
 const freeze=!replace&&!append&&!current().photo&&!picks.length?btn('freeze','현재 화면 3초 멈춤','pause','item'):'';
 const hint=replace?'누른 순서대로 이어져요.':append?'마지막 장면 뒤에 넣어요.':'현재 위치에 넣고 뒤쪽 자막과 효과도 함께 옮겨요.';
 show('영상·사진 고르기',freeze+btn('trip','여행 영상 만들기','map','item')+'<p>'+hint+' 사진은 3초씩 표시해요.</p><div class="grid">'+[1,2,3,4,5,6,1,3,5].map((n,i)=>btn('pick:'+i,'<img src="'+n+'.jpg"><span>'+(i>=6?'사진':'영상 5초')+'</span>'+(picks.includes(i)?'<b>'+(picks.indexOf(i)+1)+'</b>':''),'','tile')).join('')+'</div>'+btn('insert',picks.length+'개 추가하기','plus','cta'))
}
// Web demo: play only the selected parts of bundled samples, with real pauses for stills.
// No microphone, API key, transcription service or upload.
let captionContext,captionTimer;
function stopCaptionPreview(){
 clearInterval(captionTimer);
 if(captionContext)captionContext.close().catch(()=>{});
 captionContext=null
}
function captionDemo(mixed=false){
 const kept=clips.filter(c=>!c.gone),count=kept.filter(c=>!c.photo).length;
 const target=kept.filter(c=>!c.photo&&!c.text);
 const quiet=kept.reduce((sum,c)=>sum+(c.photo?length(c):0),0);
 show('음성·자동 자막',
  '<div class="copyStatus"><strong>'+icon('captions')+'보낼 소리 확인 · '+total().toFixed(1)+'초</strong>'+
  '<p>영상 '+count+'개 · 지운 장면 '+(clips.length-kept.length)+'개 제외'+(quiet?' · 사진 및 지도 '+quiet.toFixed(1)+'초':'')+'</p></div>'+
  btn('captionMix:'+(mixed?0:1),'추가한 효과음도 포함',mixed?'square-check':'square','item')+
  '<div class="captionListen">'+btn('captionListen', '미리 듣기','play','item')+
  '<output id="captionClock" aria-label="재생 시간">00:00 / '+clock(total())+'</output></div>'+
  '<p id="captionNote" role="status">체험에서는 샘플 소리만 재생해요. ElevenLabs에 파일을 보내지 않아요.</p>'+
  btn('captionConfirm:'+Number(mixed),'샘플 자막 만들기','captions','cta')+
  btn('voice','AI 내레이션 체험','mic','item'),'auto');
 const listen=panel.querySelector('[data-do=captionListen]');
 panel.querySelector('[data-do^=captionConfirm]').disabled=!target.length;
 panel.querySelector('[data-do^=captionMix]').setAttribute('aria-pressed',String(mixed));
 if(!target.length)$('captionNote').textContent=count?'모든 영상에 자막이 있어요. 장면별로 자막을 수정할 수 있어요.':'자막을 넣을 영상이 없어요.';
 listen.disabled=!count&&!kept.some(c=>mixed&&effectPart(c,'sound'));
 listen.onclick=async event=>{
  event.stopPropagation();
  if(captionContext){stopCaptionPreview();listen.innerHTML=icon('play')+'다시 듣기';return}
  let ctx;
  try{
   ctx=captionContext=new AudioContext();
   listen.innerHTML=icon('square')+'중지';
   await ctx.resume();
   const buffers=new Map();
   const load=url=>{
    if(!buffers.has(url))buffers.set(url,fetch(url).then(r=>r.arrayBuffer()).then(d=>ctx.decodeAudioData(d)));
    return buffers.get(url)
   };
   const cues=[];
   let at=0;
   for(const c of kept){
    if(!c.photo)cues.push({at,start:c.a,duration:length(c),buffer:load(src(c.n))});
    const part=effectPart(c,'sound');
    if(mixed&&part)cues.push({...part,at:at+part.at,buffer:load(resources+'SFX/sfx-'+c.sound+'.m4a')});
    at+=length(c)
   }
   await Promise.all(buffers.values());
   if(ctx!==captionContext)return;
   const zero=ctx.currentTime+.05;
   for(const cue of cues){
    const node=ctx.createBufferSource();
    node.buffer=await cue.buffer;node.connect(ctx.destination);
    node.start(zero+cue.at,cue.start,cue.duration)
   }
   captionTimer=setInterval(()=>{
    const elapsed=Math.min(at,Math.max(0,ctx.currentTime-zero));
    $('captionClock').textContent=clock(elapsed)+' / '+clock(at);
    if(elapsed>=at){stopCaptionPreview();listen.innerHTML=icon('play')+'다시 듣기'}
   },100)
  }catch{
   if(ctx!==captionContext)return;
   stopCaptionPreview();listen.innerHTML=icon('play')+'다시 듣기';
   $('captionNote').textContent='이 브라우저에서 샘플 소리를 읽지 못했어요. 자막 예시는 계속 볼 수 있어요.'
  }
 }
}
async function soundPicker(){
 show('소리 넣기','<div class="row stickerTools"><select id="soundGroup" aria-label="효과음 분류"><option value="">전체</option></select>'+
   '<input type="search" placeholder="효과음 찾기" aria-label="효과음 찾기" id="findSound"></div>'+
   '<p id="soundInfo" role="status">소리를 불러오고 있어요.</p><div id="soundList"></div>'+
   btn('voice','AI 내레이션 체험','mic','item'));
 const list=$('soundList'),group=$('soundGroup'),find=$('findSound');
 await loadSounds();
 if(!list.isConnected)return;
 const groups=soundGroups();
 for(const name of groups.keys())group.add(new Option(name,name));
 function refresh(){
  sound?.pause();
  const entries=group.value?groups.get(group.value):Array.from(groups.values()).flat();
  const results=entries.filter(([id,name])=>(name+' '+id).includes(find.value.toLowerCase().trim()));
  $('soundInfo').textContent=results.length?'효과음 '+results.length+'개 · 눌러서 듣고 +로 현재 위치에 넣으세요.':'다른 이름이나 분류로 찾아보세요.';
  list.replaceChildren(...results.map(([id,name])=>{
    const row=document.createElement('div');row.className='row';
    row.innerHTML=btn('hear:'+id,'','play','item')+btn('sfx:'+id,'','plus');
    row.firstChild.append(name);row.lastChild.setAttribute('aria-label',name+' 넣기');
    return row
  }))
 }
 group.onchange=find.oninput=refresh;refresh()
}
let stickers;
async function decorate(){
 const c=current();
 show('스티커와 화살표',
   '<div class="row stickerTools"><select id="stickerGroup" aria-label="스티커 분류"><option value="">전체</option></select>'+
   '<input type="search" id="stickerFind" aria-label="스티커 찾기" placeholder="하트, 화살표, 별…"></div>'+
   '<div class="row stickerTools"><select aria-label="함께 넣을 효과음" id="stickerSound"><option value="">효과음 없음</option></select>'+
   '<button id="hearSticker" aria-label="효과음 미리 듣기">'+icon('play')+'</button>'+
   '<input type="color" id="ink" aria-label="스티커 색상" value="'+(c.ink||'#ffffff')+'"></div>'+
   '<p id="stickerHint" role="status">스티커를 불러오고 있어요.</p><div id="stickers"></div>'+
   (effectPart(c,'decal')?btn('decal:','스티커 제거','trash-2','item'):''));
 const group=$('stickerGroup'),find=$('stickerFind'),list=$('stickers'),ink=$('ink'),select=$('stickerSound'),listen=$('hearSticker');
 listen.disabled=true;
 await loadSounds();
 if(!list.isConnected)return;
 for(const [name,items] of soundGroups()){
   const section=document.createElement('optgroup');section.label=name;
   for(const [id,title] of items)section.append(new Option(title,id));
   select.append(section)
 }
 select.value=c.paired&&effectPart(c,'sound')?c.sound:'';
 select.onchange=()=>{sound?.pause();listen.disabled=!select.value};
 select.onchange();
 listen.onclick=()=>hear(select.value);
 function refresh(){
   const items=stickers.filter(s=>(!group.value||s.ko===group.value)&&
     [s.nameKO,s.ko,s.id,s.en].join(' ').toLowerCase().includes(find.value.toLowerCase().trim()));
   $('stickerHint').textContent=items.length?'스티커 '+items.length+'개 · 선택하면 이 장면에 최대 3초간 표시돼요.':'다른 이름이나 분류로 찾아보세요.';
   list.style.color=ink.value;
   list.replaceChildren(...items.map(item=>{
     const el=document.createElement('button');
     el.dataset.do='decal:'+item.id;
     el.setAttribute('aria-label',item.nameKO);el.title=item.nameKO;
     const glyph=document.createElement('i');glyph.className='icon-'+item.id;el.append(glyph);
     return el
   }))
 }
 try{
   if(!stickers){
     const data=await (await fetch(resources+'stickers.json')).json();
     stickers=data.filter(s=>/^[a-z0-9-]+$/.test(s.id)&&s.nameKO);
     if(!stickers.length)throw Error()
   }
 }catch{
   stickers=['heart','star','arrow-up-right','sun','party-popper','sparkles','circle','check','camera'].map((id,j)=>
     ({id,ko:'기본',nameKO:['하트','별','화살표','태양','폭죽','반짝임','원','체크','카메라'][j]}))
 }
 if(!list.isConnected)return;
 for(const name of new Set(stickers.map(s=>s.ko)))group.add(new Option(name,name));
 group.onchange=find.oninput=refresh;
 ink.oninput=()=>list.style.color=ink.value;
 refresh()
}
function move(j){if(j<0||j>=clips.length||j===index)return;checkpoint();clips.splice(j,0,...clips.splice(index,1));index=j}
document.addEventListener('click',e=>{
 const target=e.target.closest('[data-do]');if(!target)return;
 const [a,key]=target.dataset.do.split(':'),i=Number(key),c=current();
 if(a==='watch')return;
 if(a==='tripInsert'){
   const look=Number(thing('tripLook')), seconds=Number(thing('tripDuration'));
   checkpoint();
   clips=orderedTakes().map(t=>({...scene(t.n),look}));
   if(jejuCard&&seconds)clips.unshift({...scene(1,true),map:true,b:seconds});
   index=offset=guide=0;selected=false;mode='original';framing=originalFrame();
   closeSheet();render();notify('여행 영상이 준비됐어요. 재생해 보세요.');return
 }
 if(a==='play')return play();pause();
 if(a==='expand')return $('viewer').classList.toggle('big');
 if(a==='restore'||a==='all'){
 const x=clips[i],l=a==='all'?x.a:x.a+Number($('from').dataset.seconds),r=a==='all'?x.b:x.a+Number($('to').dataset.seconds);
 checkpoint();const parts=[{...x,b:l},{...x,a:l,b:r,gone:false},{...x,a:r}].filter(q=>length(q)>.001);
 clips.splice(i,1,...parts);index=i+parts.findIndex(p=>!p.gone);offset=0;selected=false;if(guide===3)guide=4;notify('장면을 복원했어요')
 }
 if(a==='applyText'){checkpoint();c.text=thing('words')}
 if(a==='decal'){
   if(key&&offset>=length(c)){notify('장면 안으로 재생 위치를 옮겨 주세요.');return}
   checkpoint();
   c.decal=key;c.decalAt=c.a+offset;c.ink=thing('ink');
   c.stickerName=key?target.getAttribute('aria-label'):'';
   const effect=key&&thing('stickerSound');
   if(effect||c.paired){c.sound=effect;c.soundAt=c.decalAt;c.paired=!!effect}
   if(key)notify(effect?'스티커와 효과음을 함께 넣었어요.':'스티커를 넣었어요.')
 }
 const camAmount=Number($('camAmount')?.value||0);
 closeSheet();
 switch(a){
 case 'trip':return travelDemo();
 case 'camera':return cameraDemo(false,camAmount);
 case 'cameraOrder':return cameraDemo(true,camAmount);
 case 'cameraInsert':case 'cameraOriginal':
   checkpoint();clips=(a==='cameraInsert'?orderedTakes():takes).map(t=>({...scene(t.n),look:t.n===3?0:camAmount}));
   index=0;offset=0;guide=0;selected=false;mode='original';framing=originalFrame();notify('촬영본 3개를 이었어요');break;
 case 'home':return home();
 case 'settings':return show('설정',btn('tips','편집 팁 표시',tips?'square-check':'square','item')+btn('guide','따라 하기','circle-play','item'));
 case 'tips':setTips(!tips);return home();
 case 'guide':startLesson();break;
 case 'hide':if(guide)guide=0;else setTips(false);break;
 case 'new':case 'add':case 'append':picks=[];replace=a==='new';append=a==='append';return picker();
 case 'freeze':freezeFrame();break;
 case 'pick':if(picks.includes(i))picks=picks.filter(v=>v!==i);else picks.push(i);return picker();
 case 'insert':if(!picks.length)return picker();insertScenes(picks.map(j=>scene([1,2,3,4,5,6,1,3,5][j],j>=6)));break;
 case 'select':if(clips[i].gone)return review(i);selected=true;if(index!==i)offset=0;index=i;break;
 case 'removed':return removed();
 case 'review':return review(i);
 case 'back':selected=false;break;
 case 'left':case 'right':move(index+(a==='left'?-1:1));break;
 case 'split':if(length(c)<.1){notify('더 나눌 수 없는 길이예요');break}checkpoint();const mid=c.a+(offset<.04||offset>length(c)-.04?length(c)/2:offset);clips.splice(index,1,{...c,b:mid},{...c,a:mid});index++;offset=0;selected=true;if(guide===1)guide=2;break;
 case 'delete':if(clips.filter(x=>!x.gone).length===1){notify('남길 장면이 하나 필요해요');break}checkpoint();c.gone=true;index=clips.findIndex((x,j)=>!x.gone&&j>index);if(index<0)index=clips.findLastIndex(x=>!x.gone);offset=0;selected=false;if(guide===2)guide=3;break;
 case 'extra':checkpoint();if(c.photo){c.b=c.a+(length(c)>=6?1:length(c)+1);offset=0;notify(length(c)+'초')}else clips.splice(index,0,{...c});break;
 case 'undo':case 'redo':(a==='undo'?redo:undo).push(saved());({clips,index,offset,guide,selected,framing,mode}=JSON.parse((a==='undo'?undo:redo).pop()));break;
 case 'text':show('장면 자막','<textarea class="wide" id="words" maxlength="80" placeholder="장면에 넣을 글을 입력하세요"></textarea>'+btn('auto','ElevenLabs 자동 자막 체험','captions','item')+btn('applyText','적용','','cta'));$('words').value=c.text||'';return;
 case 'auto':return captionDemo();
 case 'captionMix':return captionDemo(!!i);
 case 'captionConfirm':return show('샘플 자막을 넣을까요?',
  '<p>남긴 영상 중 자막이 없는 장면에만 예시 문장을 넣어요. 실제 앱에서는 전송 전에 비용과 보낼 소리를 확인해요.</p>'+
  btn('captionApply','예시 문장 넣기','check','cta')+btn('captionMix:'+i,'취소','','item'),'auto');
 case 'captionApply':{
   const targets=clips.filter(x=>!x.gone&&!x.photo&&!x.text);
   if(!targets.length)break;
   checkpoint();const examples=['우리의 여름, 바다에서','잠시 멈춰 본 풍경','바람 소리가 들리나요?','같이 걸었던 길','노을이 질 때까지','다시 만나요'];
   targets.forEach(x=>x.text=examples[x.n-1]);
   index=clips.indexOf(targets[0]);offset=0;selected=false;
   notify('샘플 자막 '+targets.length+'개를 넣었어요');break
 }
 case 'sound':return soundPicker();
 case 'voice':return show('AI 내레이션','<p>실제 앱에서는 개인 ElevenLabs 키로 연결해요. 체험에서는 기기의 음성으로 들려드려요.</p><textarea class="wide" id="voice">바다에서 보낸 하루</textarea>'+btn('speak','미리 듣기','play','cta'));
 case 'decorate':return decorate();
 case 'sfx':checkpoint();c.sound=key;c.soundAt=c.a+offset;c.paired=false;notify('장면에 효과음을 넣었어요');break;
 case 'strict':strict=!strict;return save();
 case 'mode':mode=key;if(key!=='custom'){framing=originalFrame();refreshFrame()}return save();
 case 'frame':return frameSheet();
 case 'reviewFrame':return frameSheet(true);
 case 'save':return save();
 case 'finish':guide=0;render();return show('저장 체험 완료','<p>완성 영상 '+total().toFixed(2)+'초 · 지운 장면 '+clips.filter(x=>x.gone).length+'개 제외</p><p>체험 화면에서는 파일을 저장하지 않아요.</p>'+btn('watchResult','완성 영상 처음부터 보기','play','cta')+btn('editor','편집으로 돌아가기','','item'));
 case 'watchResult':index=clips.findIndex(x=>!x.gone);offset=0;selected=false;render();return play();
 }
 if(a==='close'&&!$('home').hidden)return home();
 render()
});
function hear(k,start=0){
 sound?.pause();
 const audio=sound=new Audio(resources+'SFX/sfx-'+k+'.m4a');
 if(start>0)audio.currentTime=start;
 audio.play().catch(err=>{if(err.name!=='AbortError'&&audio===sound)notify('소리를 재생할 수 없어요')})
}
document.addEventListener('click',e=>{
 const b=e.target.closest('[data-do]');if(!b)return;
 const [a,k]=b.dataset.do.split(':');
 if(a==='hear'){e.stopPropagation();hear(k)}
 if(a==='speak'){e.stopPropagation();const u=new SpeechSynthesisUtterance(thing('voice'));u.lang='ko-KR';speechSynthesis.cancel();speechSynthesis.speak(u)}
},true);
$('strip').ondragstart=e=>{
 const target=e.target.closest('.cut[data-index]');
 if(!target){e.preventDefault();return}
 drag=+target.dataset.index
};
$('strip').ondragover=e=>e.preventDefault();
$('strip').ondrop=e=>{e.preventDefault();const j=e.target.closest('[data-index]');if(!j||!clips[drag]||clips[drag].gone)return;pause();index=drag;offset=0;move(+j.dataset.index);render()};
function startLesson(){
 checkpoint();clips=[1,2,3,4,5,6].map(n=>scene(n));
 index=0;offset=2.5;guide=1;selected=false;mode='original';framing=originalFrame();strict=false
}
if(new URLSearchParams(location.search).has('frame')){
 clips=[1,2,3,4,5,6].map(n=>scene(n));mode='custom';
 framing={shape:'1:1',fill:true,overrides:{[clips[0].source]:false}}
}
else if(new URLSearchParams(location.search).has('speech')){
 clips=[{...scene(1),sound:'ding'},{...scene(2),gone:true},scene(3,true),scene(4)]
}
else if(new URLSearchParams(location.search).has('freeze')){
 clips=[{...scene(1),decal:'arrow-up',decalAt:2.5,stickerName:'위쪽 화살표',sound:'ding',soundAt:2.5,paired:true},scene(2)];
 offset=2.5
}
else if(new URLSearchParams(location.search).has('lesson'))startLesson();
else if(new URLSearchParams(location.search).has('mix')){
 clips=[scene(1),scene(3,true),scene(2)];index=1;strict=true;
}
render();requestAnimationFrame(tick)
if(new URLSearchParams(location.search).has('frame'))frameSheet();
else if(new URLSearchParams(location.search).has('speech'))captionDemo();
else if(new URLSearchParams(location.search).has('trip'))travelDemo();
else if(new URLSearchParams(location.search).has('cam'))cameraDemo();
else if(new URLSearchParams(location.search).has('stickers'))decorate();
else if(new URLSearchParams(location.search).has('freeze'))picker();
