(async()=>{
  const details=[];
  const assert=(ok,s)=>{if(!ok)throw Error(s);details.push(s)};
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  async function shot(name){await pause(160);await native('capture',{name})}
  async function save(){
    const revision=ledger.revision;
    $('save').click();
    for(let i=0;i<70&&$('editor').open&&$('formError').hidden;i++)await pause(30);
    if($('editor').open)throw Error('Failed to save: '+$('formError').textContent);
    if(ledger.revision!==revision+1)throw Error('revision not incremented');
    show('toast',false);await pause(35);
  }
  try{
    await ready;
    assert(ledger && !ledger.entries.length,'empty test ledger');
    assert(!document.querySelector('script[src], img[src^="http"]'),'offline UI');
    assert($('device').textContent.length>0,'quota snapshot or fallback');
    const backup=watchData;
    const simulated={reading:{renewal:D.shift(D.now().day,25),price:{sign:'$',cents:2400},balance:{sign:'$',cents:7235},verified:Math.floor(Date.now()/1000)},
      notifications:'authorized',auth:true,login:true,error:null,nextTry:Math.floor(Date.now()/1000)+43200};
    watchData=simulated;drawWatch();$('book').open=false;
    assert($('lastGift').textContent==='$72.35' && $('giftInfo').textContent.includes('$48.35'),'sufficient balance');
    assert($('rule').textContent.includes(dateLabel(D.shift(D.now().day,22))) && $('watchState').textContent==='自动检查中','3-day automatic rule');
    drawSharing({available:true,enabled:false,consent:false});
    assert(!$('shareCard').hidden && $('toggleSharing').textContent==='加密共享给管理员' && $('shareBadge').textContent==='本机可见','local by default');
    await shot('empty');
    drawSharing({available:true,enabled:true,consent:true,issue:42,recipient:'sample',sender:'sample'});
    assert($('shareInfo').textContent.includes('#42') && $('toggleSharing').textContent==='停止共享','visible sharing controls');
    drawSharing({available:true,enabled:false,consent:true});
    assert($('shareInfo').textContent.includes('已暂停共享'),'invalid consent warning');
    drawSharing({available:true,enabled:false,consent:false});
    watchData={...simulated,auth:false,notifications:'denied',login:false,error:'access'};drawWatch();
    assert(!$('watchError').hidden && $('giftTag').textContent==='上次读数' && !$('permission').disabled,'no false live badge');
    await shot('plan');
    watchData={...simulated,error:'subscription',partial:true,observedBalance:{sign:'$',cents:7001},balanceAt:Math.floor(Date.now()/1000),attempt:Math.floor(Date.now()/1000)-1};drawWatch();
    assert($('lastGift').textContent==='$70.01' && $('giftInfo').textContent.includes('暂不判断') && $('watchState').textContent==='等待更新','partial data is never sufficient or insufficient');
    watchData={...simulated,reading:{...simulated.reading,renewal:D.shift(D.now().day,1),balance:{sign:'$',cents:2399}}};drawWatch();
    assert($('giftTag').textContent==='余额不足' && $('giftInfo').textContent.includes('$0.01'),'low balance UI');
    await shot('full');
    watchData=backup;document.body.classList.remove('auto');show('watchBox',false);$('book').open=true;render();
    $('planBtn').click();$('channel').value='apple';$('day').value=D.shift(D.now().day,25);context();
    await save();
    assert($('dueTag').textContent==='25 天后','due date countdown');
    assert($('giftInfo').textContent.includes(short(D.shift(D.now().day,22))),'balance reminder');
    $('giftBtn').click();$('day').value=D.shift(D.now().day,-5);$('time').value='17:25';$('amount').value='20.50';
    await shot('form');await save();
    assert($('historyRows').textContent.includes('17:25'),'gift time');
    $('new').click();$('day').value=D.shift(D.now().day,1);
    $('save').click();await pause(50);
    assert(!$('formError').hidden && ledger.entries.length===1,'reject future receipt');
    $('day').value=D.shift(D.now().day,-4);$('day').dispatchEvent(new Event('input',{bubbles:true}));
    await save();
    assert(ledger.entries.length===2 && $('summary').textContent.includes('20.50'),'amount optional');
    $('new').click();$('day').value=D.shift(D.now().day,-4);$('save').click();await pause(40);
    assert($('save').textContent==='仍然保存','duplicate prompt');$('editor').close();await pause(40);
    $('giftBtn').click();$('day').value=D.shift(D.now().day,-42);$('amount').value='100';$('currency').value='HKD';await save();
    assert($('summary').textContent.includes('HKD 100.00')&&$('summary').textContent.includes('USD 20.50'),'currencies separate');
    await shot('history');
    $('giftHistory').click();assert($('count').textContent==='2 笔','filter gift');
    $('month').value=D.shift(D.now().day,-5).slice(0,7);$('month').dispatchEvent(new Event('change'));
    assert($('count').textContent==='1 笔','filter month');
    document.querySelector('.record .icon').click();$('amount').value='12.45';await save();
    assert((await native('load')).entries.some(e=>e.cents===1245),'edit persisted');
    document.querySelector('.record .icon').click();$('remove').click();
    assert($('remove').textContent==='确认删除','delete prompt');
    $('remove').click();await pause(300);
    assert((await native('load')).entries.length===2,'delete persisted');
    watchData=simulated;drawWatch();$('book').open=false;show('toast',false);await native('narrow');await pause(350);await shot('narrow');
    assert(document.documentElement.scrollWidth<=innerWidth,'compact viewport');
    assert($('danger').hidden,'no storage error');
    await native('finish',{pass:true,summary:details.join(', ')});
  }catch(e){await native('finish',{pass:false,summary:details.join(', ')+' FAILED '+String(e)+' '+e.stack})}
})();
