'use strict';
const $ = id=>document.getElementById(id);
const D = CalendarModel;
const native = (op,options={})=>window.webkit.messageHandlers.local.postMessage({op,...options});
const show = (id,yes)=>$(id).hidden=!yes;
const text = (id,val)=>$(id).textContent=val;
const create = (tag,cls='',value='')=>{
  const el=document.createElement(tag);
  el.className=cls;el.textContent=value;return el;
};
function icon(id) {
  const ns='http://www.w3.org/2000/svg',svg=document.createElementNS(ns,'svg');
  const use=document.createElementNS(ns,'use');use.setAttribute('href','#'+id);
  svg.append(use);svg.setAttribute('aria-hidden','true');return svg;
}
let ledger,filter='all',limit=30,toastTimer,mode,editID,working=false,confirmAction='',lastDay,scanNo=0;
const dateLabel = day=>day.replace(/^(\d+)-(\d+)-(\d+)$/,'$1年$2月$3日');
const short = day=>Number(day.slice(5,7))+'月'+Number(day.slice(8))+'日';
const relative = days=>days===0?'今天':Math.abs(days)+(days>0?' 天后':' 天前');
const actual = e=>e.day+(e.time?' '+e.time:'');
const msg = e=>String(e.message||e).replace(/^Error: /,'');
function toast(message) {
  clearTimeout(toastTimer);text('toast',message);show('toast',true);
  toastTimer=setTimeout(()=>show('toast',false),2700);
}
function badge(id,value,warn=false) {
  text(id,value);$(id).className=warn?'tag warn':'tag';show(id,!!value);
}
function tabState(id,type) {
  for(const b of $(id).querySelectorAll('button')) b.setAttribute('aria-pressed',String(b.dataset.type===type));
}
async function refreshQuota(feedback=false) {
  try {
    const {snapshot,ok}=await native('quota');
    $('meters').replaceChildren();
    if(!snapshot){text('device','本机额度');text('sync','暂未读取到额度快照');if(feedback)toast('未找到额度快照，账本可照常使用');return}
    const {published:p,lastReport:t}=snapshot;
    const report=D.now(new Date(t*1000)),age=Date.now()/1000-t;
    text('device',p.name+ (p.plan?' · '+p.plan.charAt(0).toUpperCase()+p.plan.slice(1):''));
    const state=ok===false?'上次检查失败':age>7200?'快照已过期':'上次上报';
    text('sync',state+'  '+(report.day===D.now().day?'':short(report.day)+' ')+report.time);
    $('sync').classList.toggle('warn',ok===false||age>7200);
    const meters=$('meters');
    meters.classList.toggle('multi',p.windows.length>1);
    for(const w of p.windows.slice(0,2)) {
      const card=create('div','meter'),left=create('div');
      const cycle=({10080:'本周',300:'5 小时'})[w.minutes]||w.minutes+' 分钟';
      const val=Math.max(0,Math.min(100,w.remaining));
      const bar=create('i');bar.style.setProperty('--percent',val+'%');
      if(val<=20)card.style.setProperty('--green','#b74934');
      else if(val<=50)card.style.setProperty('--green','#ad6810');
      left.append(create('span','',cycle+'剩余  '),create('b','',val+'%'),bar);
      const reset=w.resetsAt?D.now(new Date(w.resetsAt*1000)):null;
      card.append(left,create('small','',reset?'额度刷新  '+short(reset.day)+' '+reset.time:'额度刷新时间待确认'));
      meters.append(card);
    }
    if(!p.windows.length)meters.append(create('span','muted','暂无额度数据'));
    if(feedback)toast('已重读本机快照 · 不触发公开上报');
  }catch(e){text('sync','读取额度失败，账本可照常使用')}
}
function render() {
  if(!ledger)return;
  const today=D.now().day; lastDay=today;
  const r=D.derive(ledger,today),last=r.gift[0];
  text('today',dateLabel(today)+' · 北京时间');
  text('channelBadge',({web:'官网',apple:'App Store'})[ledger.channel]||'');
  show('channelBadge',ledger.channel!=='unknown');
  text('due',r.due||'未设置续费日');
  $('due').classList.toggle('filled',!!r.due);
  const dueTag=r.due?(r.estimated?'预计 · ':'')+(r.days<0?'已过 '+(-r.days)+' 天，待核对':relative(r.days)):'';
  badge('dueTag',dueTag,r.due&&r.days<=3);
  text('lastGPT',r.gpt.length?'上次续费  '+actual(r.gpt[0]):r.due?(r.estimated?'按最近一次续费推算':'按订阅页日期 · 暂无扣费记录'):'按订阅页显示的日期设置');
  text('planBtn',ledger.next?'调整续费日':'设置续费日');
  text('lastGift',last?last.day:'暂无充值记录');
  $('lastGift').classList.toggle('filled',!!last);
  badge('giftTag',last?relative(D.diff(last.day,today)):'');
  let info=last?'最近到账'+(last.time?' '+last.time:'')+(last.cents?' · '+D.fmt(last.cents,last.currency):' · 共 '+r.gift.length+' 笔'):'记录礼品卡兑换到账的时间';
  if(r.check && r.days>=0) {
    const cue=r.untilCheck<=0?'请核对 Apple 余额':short(r.check)+' 核对余额';
    info=(last?'上次充值'+(last.time?' '+last.time:'')+' · ':'')+(r.estimated?'预计 ':'')+cue;
  }
  text('giftInfo',info);
  $('giftInfo').classList.toggle('attention',!!r.check && r.days>=0 && r.untilCheck<=0);
  const selected=$('month').value,months=[...new Set([today.slice(0,7),...r.entries.map(e=>e.day.slice(0,7))])].sort().reverse();
  $('month').replaceChildren(new Option('所有月份',''),...months.map(m=>new Option(m.replace('-',' 年 ')+' 月',m)));
  if(months.includes(selected))$('month').value=selected;
  renderRows();
  drawWatch();
}
function renderRows() {
  if(!ledger)return;
  const month=$('month').value,rows=$('historyRows'),summary=$('summary');
  const entries=D.derive(ledger).entries.filter(e=>e.day.startsWith(month)&&(filter==='all'||filter===e.type));
  rows.replaceChildren();summary.replaceChildren();
  tabState('filter',filter);
  text('count',entries.length+' 笔');text('historyCount',ledger.entries.length+' 笔');
  show('more',entries.length>limit);
  if(!entries.length){
    const box=create('div','empty'),has=ledger.entries.length>0;
    box.append(icon('history'),create('strong','',has?'没有符合条件的记录':'还没有时间记录'));
    if(has){
      const clear=create('button','link','显示全部记录');
      clear.onclick=()=>setFilter('all',true);box.append(clear);
    }else box.append(create('span','', '自动检查无需记账。可在这里单独保存收据和充值记录。'));
    rows.append(box);return;
  }
  for(const type of ['gpt','gift']){
    const {count,sums,missing}=D.total(entries,type);
    if(!count)continue;
    const item=create('div');
    item.append(create('b','',(type==='gpt'?'续费 ':'充值 ')+count+' 笔'));
    for(const [code,sum] of sums)item.append(document.createTextNode(' · '+D.fmt(sum,code)));
    if(missing && sums.size)item.append(document.createTextNode('（'+missing+' 笔未填金额）'));
    summary.append(item);
  }
  for(const entry of entries.slice(0,limit)) {
    const isGift=entry.type==='gift',row=create('div','record'),label=create('div','row'),picture=create('div','screen'+(isGift?' purple':''));
    picture.append(icon(isGift?'gift':'calendar'));
    const name=isGift?'Apple 礼品卡充值':'ChatGPT 续费';
    label.append(picture,create('span','',name));
    const edit=create('button','icon');edit.append(icon('edit'));edit.title='编辑或删除 '+entry.day+' '+name;
    edit.setAttribute('aria-label',edit.title);edit.onclick=()=>openEditor(entry.type,entry);
    row.append(label,create('span','muted',actual(entry)),create('span','price',entry.cents?D.fmt(entry.cents,entry.currency):'—'),edit);
    rows.append(row);
  }
}
function setFilter(type,reset=false){
  filter=type;limit=30;if(reset)$('month').value='';renderRows();
}
function clearAlert(){
  confirmAction='';show('formError',false);text('remove','删除记录');text('save','保存');
}
function alertForm(message){text('formError',message);show('formError',true)}
function context(){
  const isPlan=mode==='plan',gift=mode==='gift',apple=$('channel').value==='apple';
  show('leadField',apple);
  show('clearDate',!!$('day').value);
  show('clearOldLine',mode==='gpt' && !editID && ledger.next && D.valid($('day').value) && Math.abs(D.diff(ledger.next,$('day').value))<=3);
  if($('clearOldLine').hidden)$('clearOld').checked=false;
  const desc=isPlan?(apple?'Apple 可能提前 24 小时扣费。看板会标出核对余额的日期，不会自动充值或推送通知。':'请按订阅页填写。推算日期仅供参考，到期后会保留待核对状态，不会自动记为已扣费。'):
  (gift?'按礼品卡兑换到账时间记录，买卡时间可能不同。不需要卡号或兑换码。':'只记录实际发生的扣费。此处记录不影响自动检查。');
  text('context',desc);
}
function switchMode(kind){
  mode=kind;clearAlert();
  const plan=kind==='plan';
  tabState('kinds',kind);
  text('editorTitle',plan?'设置续费日':editID?'编辑记录':'记一笔');
  text('dateLabel',plan?'下次续费日':kind==='gpt'?'实际扣费日期':'兑换到账日期');
  for(const id of ['recordFields','timeField','moneyFields'])show(id,!plan);
  for(const id of ['channelField','schedule'])show(id,plan);
  show('remove',!!editID);
  $('day').max=plan?'2099-12-31':D.now().day;
  context();
}
function openEditor(kind,entry=null) {
  if(!ledger||document.querySelector('dialog[open]'))return;
  $('entryForm').reset();editID=entry?.id||null;
  $('channel').value=ledger.channel;$('lead').value=ledger.lead;$('estimate').checked=ledger.estimate;
  $('day').value=kind==='plan'?ledger.next:entry?.day||D.now().day;
  $('time').value=entry?.time||'';
  $('amount').value=entry?.cents?(entry.cents/100).toFixed(2):'';
  $('currency').value=entry?.currency||D.derive(ledger).entries[0]?.currency||'USD';
  $('candidates').replaceChildren();show('candidates',false);$('scanBtn').disabled=false;$('save').disabled=false;
  switchMode(kind);$('editor').showModal();
}
async function commit(next,message) {
  if(working)return;
  working=true;$('save').disabled=true;$('remove').disabled=true;
  try{
    ledger=await native('save',{ledger:next});
    $('editor').close();setFilter('all',true);render();toast(message);
  }catch(e){alertForm(msg(e))}
  finally{working=false;$('save').disabled=false;$('remove').disabled=false}
}
async function submit(e){
  e.preventDefault();
  if(working||$('scanBtn').disabled)return;
  try{
    const next={...ledger},day=$('day').value;
    if($('day').validity.badInput) throw Error('请填写完整日期。');
    if(mode==='plan'){
      if(day && !D.valid(day))throw Error('请选择有效日期（2000 至 2099 年）。');
      next.next=day;next.channel=$('channel').value;next.estimate=$('estimate').checked;
      if(next.channel==='apple'){
        next.lead=Number($('lead').value);
        if(!Number.isInteger(next.lead)||next.lead<1||next.lead>30)throw Error('请设置提前 1 到 30 天核对余额。');
      }
      await commit(next,'续费设置已保存在本机');return;
    }
    if($('time').validity.badInput)throw Error('请填写完整时间，或者清空时间。');
    const item={type:mode,day,time:$('time').value,cents:D.money($('amount').value),currency:$('currency').value,id:editID};
    D.entryCheck(item);
    if(ledger.entries.some(e=>D.duplicate(e,item))&&confirmAction!=='duplicate'){
      clearAlert();confirmAction='duplicate';text('save','仍然保存');alertForm('已有相同记录，请确认这是另一笔。');return;
    }
    if(!$('clearOldLine').hidden&&$('clearOld').checked)next.next='';
    if(editID)next.entries=ledger.entries.map(e=>e.id===editID?item:e);
    else {
      working=true;$('save').disabled=true;
      try { item.id=await native('uuid') } finally {working=false;$('save').disabled=false}
      if(!$('editor').open)return;
      next.entries=[item,...ledger.entries];
    }
    await commit(next,'已保存到本机账本');
  }catch(error){alertForm(msg(error))}
}
async function removeRecord(){
  if(!editID||working)return;
  if(confirmAction!=='delete'){
    clearAlert();confirmAction='delete';text('remove','确认删除');alertForm('删除后将重新统计，确定要删除这一笔吗？');return;
  }
  await commit({...ledger,entries:ledger.entries.filter(e=>e.id!==editID)},'已删除这一笔');
}
async function scan() {
  const token=++scanNo;
  clearAlert();$('scanBtn').disabled=true;show('candidates',true);text('candidates','正在本机识别日期，首次运行可能需要约半分钟…');$('save').disabled=true;
  try {
    const results=await native('scan');
    if(token!==scanNo)return;
    if(!results){show('candidates',false);return}
    if(!results.length){text('candidates','未读到完整年月日，请选择更清晰的图片或手动填写。');return}
    text('candidates','请核对含义和月日顺序，点选正确的日期。');
    $('candidates').append(document.createElement('br'));
    for(const day of results){
      const button=create('button','',day);button.type='button';
      button.onclick=()=>{clearAlert();$('day').value=day;show('candidates',false);context()};
      $('candidates').append(button);
    }
  }catch(e){if(token===scanNo)text('candidates',msg(e))}
  finally{if(token===scanNo){$('scanBtn').disabled=false;$('save').disabled=false}}
}
window.refreshQuota=refreshQuota;
let watchData=null;
const errors={
 access:'需要在系统设置中允许「额度与续费」使用辅助功能。授权后会自动读取。',
 app:'App Store 暂时无法打开，稍后会重试。',busy:'App Store 正在使用或已有弹窗，稍后自动重试。',
 signIn:'App Store 尚未登录。请在 App Store 完成登录，程序不会索取密码。',
 account:'无法确认已登录的账户和余额，稍后重试。', subscription:'无法打开订阅列表，请检查 App Store 登录状态。',
 layout:'订阅页面格式无法识别，本次不发送余额提醒。', ambiguous:'有多个候选金额或日期，本次不发送余额提醒。',
 currency:'余额与标价的币种标记不同，无法直接比较。',unavailable:'没有读到 ChatGPT 自动续订信息，稍后重试。',
 storage:'无法保存到本机，请检查磁盘空间。',session:'Mac 已锁屏或暂时休眠，解锁后会自动补查。',
 inactive:'订阅页显示 ChatGPT 已停止续订或已到期。',timeout:'App Store 读取超时，稍后重试。'
};
const amountText=m=>m.sign+(m.sign.length===3&&!m.sign.endsWith('$')?' ':'')+(m.cents/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
function drawWatch(){
  const w=watchData;
  if(!w)return;
  document.body.classList.add('auto');
  show('watchBox',true);
  const r=w.reading, current=D.now(),live=!!r && w.auth && !w.error && !w.original && !w.partial && Date.now()/1000-r.verified>=0 && Date.now()/1000-r.verified<13*3600;
  const ok=w.notifications==='authorized'&&!w.notifyError;
  const balanceFresh=w.auth && w.observedBalance && w.balanceAt && w.balanceAt>=w.attempt && Date.now()/1000-w.balanceAt>=0 && Date.now()/1000-w.balanceAt<13*3600;
  const currentBalance=w.observedBalance||r?.balance;
  const due=w.latestDate||r?.renewal, days=due?D.diff(due,current.day):null;
  text('channelBadge','App Store');show('channelBadge',true);
  text('giftTitle','Apple 账户余额');
  text('due',due||'等待读取');
  $('due').classList.toggle('filled',!!r);
  const past=days!=null&&days<0;
  badge('dueTag',due?(past?'待更新':relative(days)):'',days<=3);
  text('lastGPT',r?'订阅标价  '+amountText(r.price)+(live?'':' · 上次读数'):'直接从订阅页读取续期日与价格');
  text('lastGift',currentBalance?amountText(currentBalance):'等待读取');$('lastGift').classList.toggle('filled',!!currentBalance);
  const gap=r?r.price.cents-r.balance.cents:null;
  badge('giftTag',r?(live&&!past?(gap>0?'余额不足':'可覆盖标价'):'上次读数'):'',live&&gap>0&&!past);
  text('giftInfo',r?(live?'按标价计算，':'上次按标价计算，')+(gap>0?'还差 ':gap<0?'可余 ':'刚好足够')+(gap!==0?amountText({...r.price,cents:Math.abs(gap)}):''):'自动核对当前余额与续费标价');
  if(w.partial&&currentBalance){
    badge('giftTag',balanceFresh?'已读取':'上次读数');
    text('giftInfo',balanceFresh?'订阅待核实，暂不判断余额是否足够':'余额待核实，暂不比较标价');
  }
  if(w.latestDate&&w.latestPrice&&!live)text('lastGPT','订阅标价  '+amountText(w.latestPrice)+(w.planAt>=w.attempt?' · 已读取':' · 上次读数'));
  $('giftInfo').classList.toggle('attention',live&&gap>0);
  const ready=w.auth&&ok&&live&&!past;
  badge('watchState',w.busy?'正在读取':!w.auth?'等待授权':!ok?'通知未就绪':!live||past?'等待更新':'自动检查中',!ready&&!w.busy);
  const check=due?D.shift(due,-3):'';
  const trigger=check&&(current.day>check||(current.day===check&&current.time>='09:00'));
  const when=!check||past?'续费前 3 天 09:00 起':trigger?'已进入本期提醒时间':dateLabel(check)+' 09:00 起';
  text('rule',when+' · '+(due&&w.alerted===due?'本期已发出提醒':'余额不足时提醒一次'));
  const stamp=sec=>{const d=D.now(new Date(sec*1000));return short(d.day)+' '+d.time};
  text('sourceNote',(r?'上次读取 '+stamp(r.verified):'尚未读取 Apple 数据')+(w.nextTry&&w.auth&&!w.busy?'　下次检查 '+stamp(w.nextTry):'')+'　·　北京时间');
  if(w.partial)text('sourceNote',(w.balanceAt||r?.verified?'上次读取余额 '+stamp(w.balanceAt||r.verified):'尚未读到余额')+(w.planAt||r?.verified?'　上次读取订阅 '+stamp(w.planAt||r.verified):'')+'　·　北京时间');
  const issue=w.busy?'正在从 App Store 读取，请稍候。':w.error?(errors[w.error]||'暂时无法确认订阅，稍后重试。'):!ok?'请允许系统通知，才能收到余额不足提醒。':!w.login?'当前仅在本次登录期间运行。请启用登录时启动。':'';
  show('watchError',!!issue);text('watchError',issue);
  for(const [id,active,yes,no] of [['permission',w.auth,'辅助功能已允许','允许辅助功能'],['notify',ok,'通知已允许','允许通知'],['login',w.login,'登录时启动已开启','开启登录时启动']]){
    $(id).disabled=active;$(id).classList.toggle('on',active);text(id,active?yes:no);
  }
  text('checkLabel',w.busy?'正在读取':!w.auth?'打开授权设置':'立即读取');
  $('checkApple').disabled=w.busy;
}
window.loadWatch=async()=>{try{const result=await native('watch');if(result){watchData=result;drawWatch()}else{$('book').open=true}}catch(e){show('danger',true);text('danger','本机自动检查服务暂不可用。')}};
for(const op of ['permission','notify','login','checkApple'])$(op).onclick=async()=>{try{await native(op);await window.loadWatch()}catch(e){toast(msg(e))}};

window.addRecord=()=>openEditor('gpt');
$('new').onclick=$('gptBtn').onclick=window.addRecord;
$('giftBtn').onclick=()=>openEditor('gift');
$('planBtn').onclick=()=>openEditor('plan');
$('reload').onclick=()=>refreshQuota(true);
$('appleOpen').onclick=async()=>{try{await native('apple');}catch(e){$('appleOpen').textContent='未能打开，请按上方步骤查看'}};
$('guideBtn').onclick=()=>$('guide').showModal();
$('giftHistory').onclick=()=>{setFilter('gift',true);$('historyRows').scrollIntoView({block:'nearest'})};
$('filter').onclick=e=>{if(e.target.dataset.type)setFilter(e.target.dataset.type)};
$('month').onchange=()=>setFilter(filter);
$('more').onclick=()=>{limit+=30;renderRows()};
$('kinds').onclick=e=>{if(e.target.dataset.type)switchMode(e.target.dataset.type)};
$('entryForm').oninput=()=>{clearAlert();context()};
$('clearDate').onclick=()=>{$('day').value='';clearAlert();context()};
$('entryForm').onsubmit=submit;
$('remove').onclick=removeRecord;
$('scanBtn').onclick=scan;
$('editor').onclose=()=>{scanNo++};
$('editor').oncancel=e=>{if(working)e.preventDefault()};
document.querySelectorAll('.close').forEach(b=>b.onclick=()=>{if(!working)b.closest('dialog').close()});
function drawSharing(s) {
  show('shareCard',s.available||s.consent);
  show('openBoard',s.available);
  text('shareBadge',s.enabled?'已加密共享':'本机可见');
  text('privacyText',s.enabled?'仅共享加密的余额和续费读数，账本留在本机':'余额、订阅和账本仅保存在本机');
  $('toggleSharing').classList.toggle('stop',s.consent);
  text('toggleSharing',s.consent?'停止共享':'加密共享给管理员');
  let label='默认只有本机能查看。开启后，管理员 Mac 可查看余额、币种、续费标价、日期和读取时间。';
  if(s.enabled)label='随本机 Issue #'+s.issue+' 每小时更新密文。接收方指纹 '+s.recipient+'　设备指纹 '+s.sender+'（均为前 16 位）';
  else if(s.consent)label='设备绑定、接收公钥或本机组件发生变化，已暂停共享。请先停止共享，再重新确认。';
  text('shareInfo',label);
}
async function loadSharing(){try{drawSharing(await native('sharing'))}catch{show('shareCard',false)}}
$('toggleSharing').onclick=async()=>{
  $('toggleSharing').disabled=true;
  try{
    const old=await native('sharing'),s=await native('toggleSharing');
    drawSharing(s);
    if(old.consent&&!s.consent)toast('已停止共享。下次成功上报将移除当前密文，历史记录仍可能保留。');
    if(!old.consent&&s.enabled)toast('已允许共享，下次成功上报时发送加密读数。');
  }catch(e){toast(msg(e))}
  finally{$('toggleSharing').disabled=false}
};
$('openBoard').onclick=async()=>{try{await native('openBoard')}catch{toast('请重新安装续费看板组件。')}};
const ready=(async()=>{
  await loadSharing();
  await refreshQuota();await window.loadWatch();
  try{ledger=await native('load');render()}
  catch(e){
    show('danger',true);text('danger',msg(e));
    for(const id of ['new','planBtn','gptBtn','giftBtn','giftHistory'])$(id).disabled=true;
  }
})();
setInterval(()=>{refreshQuota();window.loadWatch();loadSharing();if(lastDay!==D.now().day)render()},60000);
document.onvisibilitychange=()=>{if(!document.hidden){refreshQuota();render()}};
