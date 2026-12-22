'use strict';
// Date-only ledger. Use UTC for calendar arithmetic to avoid DST and UTC offset drift.
const CalendarModel = (() => {
  const dayMS = 86400000;
  const clock = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day:'2-digit',
    hour:'2-digit', minute:'2-digit', hourCycle:'h23'
  });
  const now = (date = new Date()) => {
    const parts = Object.fromEntries(clock.formatToParts(date).map(p=>[p.type,p.value]));
    return {day:parts.year+'-'+parts.month+'-'+parts.day,time:parts.hour+':'+parts.minute};
  };
  const stamp = d => Date.parse(d+'T00:00:00Z');
  const iso = millis => new Date(millis).toISOString().slice(0,10);
  const valid = d => /^20\d\d-\d\d-\d\d$/.test(d) && Number.isFinite(stamp(d)) && iso(stamp(d))===d;
  const diff = (a,b)=>Math.round((stamp(a)-stamp(b))/dayMS);
  const shift = (d,n)=>iso(stamp(d)+n*dayMS);
  function nextMonth(d) {
    const [year,month,day]=d.split('-').map(Number);
    return iso(Date.UTC(year,month,Math.min(day,new Date(Date.UTC(year,month+1,0)).getUTCDate())));
  }
  const sorted = entries => entries.slice().sort((a,b)=>(b.day+b.time).localeCompare(a.day+a.time));
  function derive(ledger, today=now().day) {
    const entries=sorted(ledger.entries),gpt=entries.filter(e=>e.type==='gpt'),gift=entries.filter(e=>e.type==='gift');
    const estimated = !ledger.next && ledger.estimate && !!gpt.length;
    const due = ledger.next || (estimated ? nextMonth(gpt[0].day) : '');
    const check = due && ledger.channel==='apple' ? shift(due,-ledger.lead) : '';
    return {entries,gpt,gift,due,estimated,check,days:due ? diff(due,today):null,untilCheck:check?diff(check,today):null};
  }
  function total(entries,type) {
    const selected=entries.filter(e=>e.type===type);
    const sums = new Map();
    let missing=0;
    for(const e of selected) {
      if(e.cents==null) { missing++;continue; }
      sums.set(e.currency,(sums.get(e.currency)||0)+e.cents);
    }
    return {count:selected.length,sums,missing};
  }
  function money(str) {
    const s=str.trim();
    if(!s) return null;
    if(!/^\d{1,7}(?:\.\d{1,2})?$/.test(s)) throw Error('金额最多 7 位整数、2 位小数。');
    const [whole,frac='']=s.split('.');
    const cents=Number(whole)*100+Number(frac.padEnd(2,'0'));
    if(!cents) throw Error('请输入大于 0 的金额，或留空。');
    return cents;
  }
  function entryCheck(e,at=now()) {
    if(!valid(e.day)) throw Error('请选择有效日期（2000 至 2099 年）。');
    if(e.time && !/^([01]\d|2[0-3]):[0-5]\d$/.test(e.time)) throw Error('时间格式应为 24 小时制，例如 14:30。');
    if(e.day > at.day || (e.day===at.day && e.time>at.time)) throw Error('这里只记实际发生的时间。请对照收据核实日期。');
  }
  const duplicate=(a,b)=>a.id!==b.id && a.type===b.type && a.day===b.day && a.time===b.time &&
    a.cents==b.cents && (a.cents==null || a.currency===b.currency);
  const fmt = (cents,code) => code+' '+(cents/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
  return {now,valid,shift,diff,nextMonth,derive,total,money,entryCheck,duplicate,fmt};
})();
if(typeof module!=='undefined')module.exports=CalendarModel;
