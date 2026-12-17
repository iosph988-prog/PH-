
(() => {
  const $ = id => document.getElementById(id);
  const fields = ['hair','top','bottom','shoes','mask','face','action'];
  let assets = window.__alokPackedAssets || JSON.parse($('alok-data').textContent);
  delete window.__alokPackedAssets;
  const alokAssets={...assets};delete alokAssets.characters;
  const characterAssets={alok:alokAssets};
  delete assets.characters;
  const getVersion = () => window.currentAlokVersion || 'ios-normal';
  const getVoice=()=> 'fish';
  const selection = () => Object.fromEntries(fields.map(k => [k, Number($(k).value)]));
  const picked = (field, s=selection()) => assets.itemCatalog[field][s[field]];
  let downloading = false,exportAbort;
  function addPhXiterPreview(){
    if(assets.__phXiterPreviewAdded||!assets.meshes?.['assets/meshes/top-0.json'])return;
    const texture='assets/textures/ph-xiter-top.png',mesh='assets/meshes/ph-xiter-top.json';
    assets.images[texture]='./assets/generated/ph-xiter-top-uv.png';
    const customMesh=JSON.parse(JSON.stringify(assets.meshes['assets/meshes/top-0.json']));
    customMesh.submeshes=customMesh.submeshes.map(submesh=>({...submesh,texture}));
    assets.meshes[mesh]=customMesh;
    assets.itemCatalog.top.push({id:'top-ph-xiter',name:'PH XITER',mesh,previewOnly:true});
    for(const version of Object.keys(assets.versionInventory||{})){
      const list=assets.versionInventory[version].top||[];
      if(!list.includes('top-ph-xiter'))list.push('top-ph-xiter');
    }
    assets.__phXiterPreviewAdded=true;
  }
  function reportMod(p,step){const n=Math.max(Number($('mod-progress-bar').value)||0,Math.min(100,Math.floor(p)));$('mod-progress-bar').value=n;$('mod-progress-percent').textContent=n+'%';$('mod-progress-step').textContent=step;}
  function startMod(){exportAbort=new AbortController();$('mod-progress-bar').value=0;$('mod-progress-percent').textContent='0%';$('mod-progress').hidden=false;$('mod-cancel').disabled=false;reportMod(0,'Verificando autorização do mod…');}
  function checkCancelled(){if(exportAbort.signal.aborted)throw new DOMException('Criação do arquivo cancelada','AbortError');}
  $('mod-cancel').addEventListener('click',()=>{exportAbort?.abort();window.alokCancelExport();});

  let fourDownloadUrls=[];
  window.addEventListener('beforeunload',()=>fourDownloadUrls.forEach(url=>URL.revokeObjectURL(url)));
  const storageKey = () => 'wardrobe-selection-'+assets.characterId+'-' + getVersion();
  function fileForSelection(s=selection()) {
    const top=picked('top',s);
    if(top.id==='top-ph-xiter' && fields.filter(k=>k!=='top').every(k=>picked(k,s).default)) return {static:true,url:'assets/generated/ph-xiter.3105',name:'PH XITER.3105'};

    if(top.previewOnly) return {previewOnly:true};
    if((!assets.voiceProfile?.enabled||getVoice()==='alok') && fields.every(k=>picked(k,s).default)) return assets.originals[getVersion()];
    return {dynamic:true, url:'alok-phoi-cheo-'+getVersion()+'.zip'};
  }
  function setDefaults() {
    fields.forEach(k => $(k).value = String(assets.itemCatalog[k].findIndex(i=>i.default)));
  }
  const fullSetHairIds=new Set(['hair-alien-x','hair-nguoi-nhen-full-set','hair-caption-american']);
  const headOnlyHairIds=new Set(['hair-chien-binh-tho','hair-tho-black','hair-tho-pink','hair-tho-purple','hair-tho-quay','hair-tho-red','hair-tho-thien-ha','hair-tho-white','hair-tho-yellow','hair-quai-nhan-hu-khong']);
  function applyFullSetHair(){
    const hairId=picked('hair').id;
    const clearFields=fullSetHairIds.has(hairId)?['top','bottom','shoes','mask','face']:headOnlyHairIds.has(hairId)?['mask','face']:[];
    for(const field of clearFields){
      const index=assets.itemCatalog[field].findIndex(item=>item.id===field+'-xoa');
      if(index>=0&&[...$(field).options].some(option=>option.value===String(index)))$(field).value=String(index);
    }
  }
  const noShoesBottomIds=new Set(['bottom-quai-nhan-hu-khong-black','bottom-quai-nhan-hu-khong-blue','bottom-quai-nhan-hu-khong-white']);
  function applyBottomShoes(){
    if(!noShoesBottomIds.has(picked('bottom').id))return;
    const index=assets.itemCatalog.shoes.findIndex(item=>item.id==='shoes-xoa');
    if(index>=0&&[...$('shoes').options].some(option=>option.value===String(index)))$('shoes').value=String(index);
  }
  const titanTopIds=new Set(['top-titan-tien-cong','top-titan-thiet-giap']);
  const titanMaskIds=new Set(['mask-titan-tien-cong','mask-titan-thiet-giap']);
  function applyTitanRules(source){
    const clearFields=source==='top'&&titanTopIds.has(picked('top').id)?['bottom','shoes']:source==='mask'&&titanMaskIds.has(picked('mask').id)?['face']:[];
    for(const field of clearFields){
      const index=assets.itemCatalog[field].findIndex(item=>item.id===field+'-xoa');
      if(index>=0&&[...$(field).options].some(option=>option.value===String(index)))$(field).value=String(index);
    }
  }
  function applyMordecai(source){
    if(source&&(!['hair','mask'].includes(source)||picked(source).id!==source+'-mordecai'))return;
    if(!source&&picked('hair').id!=='hair-mordecai'&&picked('mask').id!=='mask-mordecai')return;
    for(const field of ['hair','top','bottom','shoes','mask','face']){
      const id=field+'-'+(['hair','mask'].includes(field)?'mordecai':'xoa');
      const index=assets.itemCatalog[field].findIndex(item=>item.id===id);
      if(index>=0&&[...$(field).options].some(option=>option.value===String(index)))$(field).value=String(index);
    }
  }
  function populate() {
    const inv = assets.versionInventory[getVersion()];
    fields.forEach(k => {
      $(k).replaceChildren();
      assets.itemCatalog[k].map((item,index) => ({item,index})).sort((a,b) => a.item.name.localeCompare(b.item.name,'vi',{sensitivity:'base',numeric:true})).forEach(({item,index}) => {
        if(!inv[k].includes(item.id)) return;
        const option = new Option(item.name,String(index));
        option.dataset.itemId = item.id;
        $(k).add(option);
      });
    });
    setDefaults();
    let saved; try { saved=JSON.parse(localStorage.getItem(storageKey())); } catch {}
    if(saved && typeof saved==='object') fields.forEach(k => {
      const index=assets.itemCatalog[k].findIndex(i=>i.id===saved[k]);
      if([...$(k).options].some(o=>o.value===String(index))) $(k).value=String(index);
    });
    applyFullSetHair();applyTitanRules('top');applyBottomShoes();applyTitanRules('mask');applyMordecai();
  }
  function update() {
    const s=selection(), file=fileForSelection(s);
    const captions={hair:'Tóc',top:'Áo',bottom:'Quần',shoes:'Calçados',mask:'Máscara',face:'Rosto',action:assets.characterId==='ignis'?'Soco':'Ação'};
    $('selection-summary').textContent=fields.map(k=>captions[k]+': '+picked(k,s).name).join(' · ');
    if(assets.characterId==='alok')$('selection-summary').textContent+=' · Direitos autorais PH CHEATS';
    try { localStorage.setItem(storageKey(),JSON.stringify(Object.fromEntries(fields.map(k=>[k,picked(k,s).id])))); } catch {}
    $('download').disabled = downloading || !file || file.previewOnly;
    $('download-all').disabled = downloading || !file || file.previewOnly || file.static;
    $('download-all-label').textContent = downloading ? 'Preparando arquivo…' : 'Criar 2 versões iOS';
    $('download-label').textContent = downloading ? 'Preparando arquivo…' : file?.static ? 'Criar PH XITER.3105' : file?.previewOnly ? 'Prévia PH XITER — exportação em preparação' : file
      ? (file.dynamic ? 'Criar arquivo mod · '+(assets.mixEngine.bases[getVersion()].physicalSize/1048576).toFixed(2)+' MB' : (assets.characterId==='ignis'?'Baixar arquivo · ':'Baixar '+assets.characterName+' original · ')+(file.bytes/1048576).toFixed(2)+' MB')
      : 'Esta combinação não tem dados suficientes para exportação';
    $('status').classList.remove('error');
    $('status').textContent = file?.static
      ? 'PH XITER está pronto para criar o arquivo .3105 e enviar para a aba Textura.'
      : file?.previewOnly
      ? 'PH XITER está disponível no preview. A exportação .3105 será liberada após o vínculo do objeto Unity.'
      : file
      ? (fields.every(k=>picked(k,s).default) ? 'Arquivo original da versão escolhida.' : '')
      : assets.mixExportDeferred.includes(getVersion())
        ? 'A exportação para esta versão será liberada quando houver mais dados.'
        : 'Esta combinação não tem dados suficientes para exportação.';
    window.dispatchEvent(new CustomEvent('wardrobe-change',{detail:s}));
  }
  addPhXiterPreview();
  window.alokWardrobe={get assets(){return assets;},selection,getVersion,getVoice,picked,fileForSelection,ready:Promise.resolve(assets.manifest)};
  function updateCharacterLabels(){
    document.querySelector('.character-name').textContent=assets.characterName.toUpperCase();
    document.querySelector('.watermark').textContent=assets.characterName.toUpperCase();
    document.querySelector('.stage').setAttribute('aria-label','Preview do personagem '+assets.characterName);
    $('fallback').alt=assets.characterName+' usando a roupa escolhida';
    const isIgnis=assets.characterId==='ignis';
    const actionLabel=document.querySelector('label[for="action"]');
    actionLabel.lastChild.textContent=assets.characterId==='ignis'?'Soco':'Ação';
  }
  $('character').addEventListener('change',()=>{
    if(downloading){$('character').value=assets.characterId;return;}
    const next=characterAssets[$('character').value];
    assets=next;
    assets.manifest.combinations=assets.versionCombinations[getVersion()]||{};
    populate();updateCharacterLabels();update();
  });
  updateCharacterLabels();
  populate();
  fields.forEach(k=>$(k).addEventListener('change',()=>{if(k==='hair')applyFullSetHair();if(k==='bottom')applyBottomShoes();if(k==='top'||k==='mask')applyTitanRules(k);if(k==='hair'||k==='mask')applyMordecai(k);update();}));
  $('wardrobe-form').addEventListener('submit',e=>e.preventDefault());
  $('reset').addEventListener('click',()=>{setDefaults();update();});
  $('randomize').addEventListener('click',()=>{
    const before=JSON.stringify(selection());
    for(let trial=0;trial<12;trial++) {
      fields.forEach(k=>{
        const options=[...$(k).options].filter(option=>assets.itemCatalog[k][Number(option.value)].id!==k+'-xoa');
        if(options.length)$(k).value=options[Math.floor(Math.random()*options.length)].value;
      });
      if(JSON.stringify(selection())!==before) break;
    }
    applyFullSetHair();applyTitanRules('top');applyBottomShoes();applyTitanRules('mask');applyMordecai();update();
  });
  const versionLabels={'ios-normal':'iOS · Free Fire comum','ios-max':'iOS · FF MAX'};
  function updateVersionLabels(){
    $('platform-label').textContent=versionLabels[getVersion()];
    const count=$('wardrobe-intro').querySelector('.count');if(count)count.textContent=versionLabels[getVersion()];
  }
  $('version').addEventListener('change',()=>{
    if(downloading)return;
    const chosen=Object.fromEntries(fields.map(k=>[k,picked(k).id]));
    window.currentAlokVersion=$('version').value;
    try{localStorage.setItem('alok-current-version',getVersion());}catch{}
    assets.manifest.combinations=assets.versionCombinations[getVersion()]||{};
    populate();
    fields.forEach(k=>{
      const index=assets.itemCatalog[k].findIndex(item=>item.id===chosen[k]);
      if([...$(k).options].some(option=>option.value===String(index)))$(k).value=String(index);
    });
    updateVersionLabels();update();
  });
  window.addEventListener('alok-version-change',()=>{populate();updateVersionLabels();update();});
  updateVersionLabels();
  $('download').addEventListener('click',async()=>{
    const chosen=selection(), version=getVersion(), file=fileForSelection(chosen); if(!file || downloading) return;
    downloading=true; update();startMod();
    const controls=[...document.querySelectorAll('select, #randomize, #reset, #download-all')];controls.forEach(el=>el.disabled=true);
    try {
      const ticket=await window.fishCheckExport(1);
      checkCancelled();await window.alokEnsureExport(p=>reportMod(2+p*.18,'Carregando dados para exportação…'),exportAbort.signal);checkCancelled();await new Promise(resolve=>requestAnimationFrame(resolve));
      let bytes;
      if(file.static){
        const response=await fetch(file.url,{cache:'no-store'});if(!response.ok)throw Error('Arquivo PH XITER não encontrado');bytes=new Uint8Array(await response.arrayBuffer());
      }else if(file.dynamic){
        bytes=await window.alokExport(chosen,version,p=>{
          reportMod(20+p*.7,'Montando roupas…');$('download-label').textContent='Criando arquivo… '+p+'%';
          $('status').textContent='Criando o arquivo com os itens e a versão escolhidos.';
        });
      }else{
        const encoded=assets.downloads[file.url];if(!encoded)throw Error('Faltam dados do ZIP');
        const binary=atob(encoded);bytes=new Uint8Array(binary.length);
        for(let i=0;i<binary.length;i++)bytes[i]=binary.charCodeAt(i);
        if(bytes.length!==file.bytes)throw Error('Arquivo incompleto');
      }
      const packaged=file.static?{bytes,name:file.name}:await window.alokPackageDownload(bytes,version,Boolean(file.dynamic));
      checkCancelled();reportMod(95,'Finalizando arquivo…');$('mod-cancel').disabled=true;await window.fishChargeExport(ticket);
      const nativeBridge=Boolean((file.dynamic||file.static)&&window.webkit?.messageHandlers?.phVisual3105);
      if(nativeBridge){
        const bytesToBase64=value=>{let out='';for(let i=0;i<value.length;i+=0x8000)out+=String.fromCharCode(...value.subarray(i,i+0x8000));return btoa(out);};
        const encoded=bytesToBase64(packaged.bytes),chunkSize=0x30000,transferId='visual-'+Date.now()+'-'+Math.random().toString(36).slice(2),total=Math.ceil(encoded.length/chunkSize);
        for(let index=0;index<total;index++)window.webkit.messageHandlers.phVisual3105.postMessage({id:transferId,index,total,name:packaged.name,data:encoded.slice(index*chunkSize,(index+1)*chunkSize)});
      }else{
        const url=URL.createObjectURL(new Blob([packaged.bytes],{type:'application/zip'}));
        const link=document.createElement('a');link.href=url;link.download=packaged.name;
        document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
      }
      controls.forEach(el=>el.disabled=false);downloading=false;$('mod-progress').hidden=true;update();$('status').textContent=file.static?'PH XITER.3105 criado e enviado para a aba Textura.':file.dynamic?'O arquivo .3105 da combinação escolhida foi baixado.':(assets.characterId==='ignis'&&picked('top',chosen).id==='top-sasuke'?'A roupa Sasuke foi exportada com os dados IG38.':'O arquivo ZIP da combinação escolhida foi baixado.');
    } catch(err) {
      controls.forEach(el=>el.disabled=false);downloading=false;$('mod-progress').hidden=true;update();$('status').classList.add('error');$('status').textContent=err.name==='AbortError'?'Criação do arquivo cancelada.':'Não foi possível carregar o arquivo: '+err.message;
    }
  });
  $('download-all').addEventListener('click',async()=>{
    if(downloading)return;
    const chosen=selection();
    downloading=true;update();startMod();
    const controls=[...document.querySelectorAll('select, #randomize, #reset')];controls.forEach(el=>el.disabled=true);
    try{
      const ticket=await window.fishCheckExport(2);
      checkCancelled();await window.alokEnsureExport(p=>reportMod(2+p*.18,'Carregando dados para exportação…'),exportAbort.signal);checkCancelled();await new Promise(resolve=>requestAnimationFrame(resolve));
      const files=await window.alokExportAll(chosen,(p,label)=>{
        reportMod(20+p*.7,'Criando '+label+'…');$('download-all-label').textContent='Criando 2 versões iOS… '+p+'%';
        $('status').textContent='Criando '+label+' com a mesma combinação escolhida.';
      });
      fourDownloadUrls.forEach(url=>URL.revokeObjectURL(url));fourDownloadUrls=[];
      const fileVersions={'iOS_FF_THUONG.zip':'ios-normal','iOS_FF_MAX.zip':'ios-max'};
      const readyFiles=await Promise.all(Object.entries(files).map(([name,bytes])=>window.alokPackageDownload(bytes,fileVersions[name],true)));
      if(readyFiles.length!==2)throw Error('As duas versões iOS ainda não foram criadas.');
      checkCancelled();reportMod(95,'Finalizando arquivo…');$('mod-cancel').disabled=true;await window.fishChargeExport(ticket);
      for(const packaged of readyFiles){
        const url=URL.createObjectURL(new Blob([packaged.bytes],{type:'application/zip'}));fourDownloadUrls.push(url);
        const link=document.createElement('a');link.href=url;link.download=packaged.name;link.style.display='none';
        document.body.append(link);link.click();link.remove();
        await new Promise(resolve=>setTimeout(resolve,250));
      }
      controls.forEach(el=>el.disabled=false);downloading=false;$('mod-progress').hidden=true;update();
      $('status').textContent='Os dois arquivos .3105 iOS foram criados e o download começou.';
    }catch(err){
      controls.forEach(el=>el.disabled=false);downloading=false;$('mod-progress').hidden=true;update();$('status').classList.add('error');$('status').textContent=err.name==='AbortError'?'Criação do arquivo cancelada.':'Não foi possível carregar as 2 versões iOS: '+err.message;
    }
  });
  update();
})();
