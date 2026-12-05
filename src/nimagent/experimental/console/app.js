"use strict";
const $=id=>document.getElementById(id);
let token="", endpoints=[], selected=null, hello=null, after=0, nextRequest=0;
let traceId="", traceAfter=0, active=0, pendingUpdate=false, pendingApproval=null, busy=false, timer=null, displayRecords=[];
const status=s=>$("status").textContent=s;
const notice=s=>$("notice").textContent=s;
function show(id,value){$(id).hidden=!value;}
function resetDisplay(){
  $("eventList").replaceChildren(); displayRecords=[]; $("response").textContent="";
  $("receipt").textContent=""; $("approvalInfo").textContent=""; pendingApproval=null;
}
function appendRecord(record,trace=false){
  const item=document.createElement("li"), heading=document.createElement("strong"), body=document.createElement("pre");
  heading.textContent=(trace?"Trace · ":"Control · ")+String(record.seq??record.sequence??"")+" · "+String(record.kind??record.event?.kind??"record");
  body.textContent=JSON.stringify(record,null,2); item.append(heading,body);
  $("eventList").append(item); item.traceRecord=trace?record:null;
  while($("eventList").children.length>100)$("eventList").firstChild.remove();
  displayRecords=Array.from($("eventList").children).filter(el=>el.traceRecord!==null).map(el=>el.traceRecord);
}
async function api(action,payload={},endpoint=selected?.id){
  const body=action==="catalog"?{action}:{action,endpoint,payload};
  const res=await fetch("/api",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+token},
    body:JSON.stringify(body),cache:"no-store",credentials:"omit",redirect:"error",signal:AbortSignal.timeout(8000)});
  if(!res.ok)throw new Error("Request refused ("+res.status+")");
  return await res.json();
}
function buttons(){
  const c=hello?.capabilities??{};
  $("turn").disabled=busy||!c.turn||!!active||pendingUpdate;
  $("cancel").disabled=busy||!c.cancel||!active;
  $("intervene").disabled=busy||!c.intervention||!active||pendingUpdate||!!pendingApproval;
  $("continue").disabled=busy||!c.intervention||!!active||!pendingUpdate;
  $("discard").disabled=busy||!!active||!pendingUpdate;
  $("invoke").disabled=busy||!!active||pendingUpdate||!$("command").value;
  $("approve").disabled=busy||!pendingApproval;
  $("deny").disabled=busy||!pendingApproval;
  $("endpoint").disabled=busy; $("traceSelect").disabled=busy; $("disconnectBtn").disabled=busy;
  show("approval",!!pendingApproval);
}
function loseConnection(e){
  clearTimeout(timer); timer=null; hello=null; active=0; pendingApproval=null; token="";
  $("instruction").value=""; $("argument").value=""; resetDisplay();
  status("Disconnected"); notice(""); $("token").value=""; show("workspace",false); show("login",true);
  $("login").querySelector("p").textContent="Connection lost or refused. Re-enter the token to reconnect. No command was replayed; inspect the last receipt.";
}
function schedule(){
  clearTimeout(timer);
  if(token&&selected)timer=setTimeout(poll,500);
}
async function exclusive(fn){
  if(busy||!token)return;
  clearTimeout(timer); busy=true; buttons();
  try{await fn();}catch(e){loseConnection(e);}
  finally{busy=false;buttons();schedule();}
}
function refreshArgument(){
  const entry=hello?.capabilities?.controls?.find(c=>c.id===$("command").value);
  $("argument").placeholder=entry?.parameter??"";
  $("argument").disabled=!entry||entry.parameter.length===0;
  $("commandHelp").textContent=entry?entry.description+(entry.choices?.length?" · Choices: "+entry.choices.join(", "):""):"";
}
function displayReceipt(receipt){
  if(receipt)$("receipt").textContent=JSON.stringify(receipt,null,2);
}
async function chooseEndpoint(){
  if(hello&&selected?.kind==="control")await api("disconnect",{connection:hello.connection});
  selected=endpoints.find(e=>e.id===$("endpoint").value);
  hello=null; after=0; nextRequest=0; active=0;pendingUpdate=false;traceId="";traceAfter=0;resetDisplay();
  notice(""); show("control",selected.kind==="control");show("download",selected.kind==="trace");
  $("eventTitle").textContent=selected.kind==="trace"?"Trace feed":"Control events";
  show("traceCompanion",false);
  if(selected.kind==="control"){
    hello=await api("connect"); nextRequest=hello.nextRequest;after=hello.latestSeq;active=hello.activeRequest;
    displayReceipt(hello.lastReceipt);
    const c=hello.capabilities;show("turnBox",!!(c.turn||c.cancel||c.intervention));
    $("command").replaceChildren();
    for(const entry of c.controls){const opt=document.createElement("option");opt.value=entry.id;opt.textContent=entry.id+" · "+entry.parameter;$("command").append(opt);}
    show("commands",c.controls.length>0);refreshArgument();
    $("traceSelect").replaceChildren();
    const none=document.createElement("option");none.value="";none.textContent="No trace feed";$("traceSelect").append(none);
    for(const entry of endpoints.filter(e=>e.kind==="trace")){const opt=document.createElement("option");opt.value=entry.id;opt.textContent=entry.label;$("traceSelect").append(opt);}
    show("traceCompanion",endpoints.some(e=>e.kind==="trace"));
  }
  status(selected.label+" · "+selected.kind);
}
async function poll(){
  await exclusive(async()=>{
    if(!selected)return;
    const data=selected.kind==="trace"?await api("read",{after}):
      await api("poll",{connection:hello.connection,after});
    if(data.gap)notice("Some events were lost from the bounded buffer. Review the current receipt; no request is replayed.");
    for(const ev of data.records??data.events??[]){
      appendRecord(ev,selected.kind==="trace");after=ev.sequence??ev.seq;
      if(ev.kind==="text"){
        $("response").textContent=($("response").textContent+String(ev.data.text)).slice(-65536);
      }
    }
    if(selected.kind==="control"){
      active=data.activeRequest;pendingUpdate=data.interventionPending;
      pendingApproval=data.pendingApproval??null;
      $("approvalInfo").textContent=pendingApproval?JSON.stringify(pendingApproval,null,2):"";
      $("runState").textContent=active?"Active request "+active:"Idle";
      displayReceipt(data.lastReceipt);
      if(traceId){
        try{
          const trace=await api("read",{after:traceAfter},traceId);
          if(trace.gap)notice("Trace buffer gap; some records are no longer available.");
          for(const ev of trace.records){appendRecord(ev,true);traceAfter=ev.sequence;}
        }catch(e){
          traceId="";$("traceSelect").value="";show("download",false);
          notice("Companion trace unavailable. Control remains connected; reselect the trace to retry.");
        }
      }
    }
  });
}
async function command(kind,extra={}){
  await exclusive(async()=>{
    if(!hello||selected.kind!=="control")return;
    const frame={version:1,session:hello.session,connection:hello.connection,request:nextRequest,kind,...extra};
    const ack=await api("submit",{connection:hello.connection,frame});
    // A transport failure never triggers replay. Reconnect for the next sequence.
    if(["request_sequence","stale_connection_or_session"].includes(ack.code))throw new Error("Reconcile connection");
    nextRequest++;notice(ack.kind+": "+ack.code);appendRecord({kind:"ack",...ack});
    if(ack.kind==="ack"&&["turn","continue","control"].includes(kind)){active=frame.request;$("response").textContent="";$("instruction").value="";}
    if(ack.kind==="ack"&&kind==="intervene"){$("instruction").value="";}
    if(kind==="approval"&&ack.kind==="ack")pendingApproval=null;
  });
}
$("loginBtn").addEventListener("click",async()=>{
  if(busy)return;token=$("token").value.trim();$("token").value="";
  if(!token)return;
  await exclusive(async()=>{
    const result=await api("catalog");endpoints=result.endpoints;
    $("endpoint").replaceChildren();
    for(const e of endpoints){const o=document.createElement("option");o.value=e.id;o.textContent=e.label+" · "+e.kind;$("endpoint").append(o);}
    selected=null;hello=null;show("login",false);show("workspace",true);await chooseEndpoint();
  });
});
$("endpoint").addEventListener("change",()=>exclusive(chooseEndpoint));
$("traceSelect").addEventListener("change",()=>exclusive(async()=>{
  traceId=$("traceSelect").value;traceAfter=0;show("download",!!traceId);
  $("eventList").replaceChildren();displayRecords=[];
}));
$("disconnectBtn").addEventListener("click",()=>exclusive(async()=>{
  if(hello)await api("disconnect",{connection:hello.connection});
  loseConnection();
}));
$("turn").addEventListener("click",()=>command("turn",{text:$("instruction").value}));
$("intervene").addEventListener("click",()=>command("intervene",{target:active,text:$("instruction").value}));
$("cancel").addEventListener("click",()=>command("cancel",{target:active}));
$("continue").addEventListener("click",()=>command("continue"));
$("discard").addEventListener("click",()=>command("discard-intervention"));
$("command").addEventListener("change",()=>{$("argument").value="";refreshArgument();});
$("invoke").addEventListener("click",()=>command("control",{control:$("command").value,text:$("argument").disabled?"":$("argument").value}));
$("approve").addEventListener("click",()=>{if(pendingApproval)command("approval",{...pendingApproval,approved:true});});
$("deny").addEventListener("click",()=>{if(pendingApproval)command("approval",{...pendingApproval,approved:false});});
$("clear").addEventListener("click",()=>{$("eventList").replaceChildren();displayRecords=[];$("response").textContent="";});
$("download").addEventListener("click",()=>{
  if(selected?.kind!=="trace"&&!traceId)return;
  const url=URL.createObjectURL(new Blob([JSON.stringify(displayRecords,null,2)],{type:"application/json"}));
  const a=document.createElement("a");a.href=url;a.download="nimagent-displayed-trace.json";a.click();URL.revokeObjectURL(url);
});
window.addEventListener("pagehide",()=>{
  // Best effort only; the server's control lease handles abrupt tab loss.
  if(token&&hello)fetch("/api",{method:"POST",headers:{"Content-Type":"application/json","Authorization":"Bearer "+token},
    body:JSON.stringify({action:"disconnect",endpoint:selected.id,payload:{connection:hello.connection}}),keepalive:true,credentials:"omit"}).catch(()=>{});
});
