import { readFileSync as read, writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
const dir = "core/internal/routerui";
const asset = (name) => read(join(dir, name), "utf8");
const img = (name, mime) => "data:image/" + mime + ";base64," + read(join(dir, name)).toString("base64");
const css = asset("panel.css")
  .replaceAll("LOGO_ART", img("icon.png", "png"))
  .replaceAll("SKY_ART", img("sky.svg", "svg+xml"));
const profiles = JSON.parse(read("core/internal/zapret2/profiles.json")).map((p) => ({
  id: p.id,
  ru: p.ru,
  en: p.en,
  tcp: !!p.tcp,
}));
const [, version, build] = read("pubspec.yaml", "utf8").match(/^version: ([0-9.]+)\+([0-9]+)$/m);
const mock = `
const now=Math.floor(Date.now()/1000);
const data={
 core:"${version}",engine:"go",activeEngine:"go",gatewayMTU:1420,activeMTU:1420,up:true,wanted:true,autoStart:true,selected:"a",activeId:"a",active:"Хельсинки",protocol:"AmneziaWG",since:now-5021,handshake:now-32,verified:now-12,wg:now-8,ping:36,
 mode:"only",routes:"10.20.30.5",check:"10.20.30.5:25565",language:"ru",theme:"dark",daily:true,
 sources:["example.org"],lists:[{name:"Игровые серверы",count:3,enabled:true,remote:false}],
 choices:[
 {id:"a",name:"Хельсинки",kind:"AmneziaWG",country:"FI",probe:36,mbps:124.6,speedAt:now-48},
 {id:"b",name:"Франкфурт",kind:"VLESS · Vision",country:"DE",probe:48},
 {id:"c",name:"Амстердам",kind:"VLESS · XHTTP",country:"NL",probe:54},
 {id:"d",name:"Варшава",kind:"AmneziaWG",country:"PL",probe:58}],
 updates:{version:"${version} (${build})",enabled:true,online:true,note:"Новых сборок нет"},
 mask:{enabled:true,auto:true,stable:false,udp:"udplen-jumbo-late",tcp:"tcp-split"},profiles: ${JSON.stringify(
   profiles
 )},
 logging:true,events:["Проверка соединения пройдена","Туннель запущен · AmneziaWG"],traffic:{down:13002342,up:1410234,rx:2512212127,tx:124241205}
};
const series=[5,7,5,8,7,4,5,4,7,6,9,13,9,11,7,8,5,8,9,8,11,17,12,16,10,7,8,5,9,6,12];
const wave=i=>[series[i%31]*1048576,(1+(i*11)%7*.24)*1048576];
let j=30;
samples=series.slice(0,30).map((_,i)=>wave(i));
el("demo").hidden=false;
el("demo").textContent="Демо · тестовые данные";
for(const k of ["url","custom","qrButton","choose","import","add","pick","forget"]){el(k).hidden=true}
const devList={kill:true,revision:"demo",clients:[
  {mac:"02:00:00:00:01:01",ip:"192.0.2.10",online:true,selected:true,current:true,name:"Планшет"},
  {mac:"02:00:00:00:01:02",ip:"192.0.2.14",online:true,selected:false,name:"Гостиная"},
  {mac:"02:00:00:00:01:03",ip:"192.0.2.15",online:true,selected:false,name:"Ноутбук"}]};
window.fetch=async(_,options)=>{
 if(_==="/devices"){const v=JSON.parse(options.body);if(v.mac)devList.clients.find(c=>c.mac===v.mac).selected=v.selected;return {ok:true,json:async()=>structuredClone(devList)}}
 const {action:a,value:v,check:c}=JSON.parse(options.body);
 const s=data;
 if(a==="on"||a==="off"){s.up=s.wanted=a==="on";s.since=s.up?now:0;s.activeId=s.up?s.selected:"";s.active="";}
 else if(a==="select"){s.selected=v;s.active=""}
 else if(a==="language"||a==="theme")s[a]=v;
 else if(a==="daily"||a==="startup"||a==="log")s[a==="startup"?"autoStart":a==="log"?"logging":a]=v==="on";
 else if(a==="speed"){const n=s.choices.find(x=>x.id===v);n.mbps=124.6;n.speedAt=Math.floor(Date.now()/1000)}
 else if(a==="clear")s.events=[];
 else if(a==="engine")s.activeEngine=s.engine=v;
 else if(a==="gateway-mtu")s.gatewayMTU=Number(v);
 else if(a==="mask")s.mask=JSON.parse(v);
 else if(a==="list-toggle"&&s.lists[v])s.lists[v].enabled=!s.lists[v].enabled;
 else if(a==="list-delete")s.lists.splice(+v,1);
 else if(a==="update-disable"||a==="update-enable")s.updates.enabled=a==="update-enable";
 else if(["only","direct","off-routes"].includes(a)){s.mode=a==="off-routes"?"off":a;s.routes=v;s.check=c}
 else if(a!=="status")notice("Демонстрация · сетевые действия отключены");
 const active=s.choices.find(n=>n.id===(s.selected||"a"));
 s.protocol=active?.kind;s.ping=s.up?active?.probe:0;
 if(s.up){[s.traffic.down,s.traffic.up]=wave(j++);s.traffic.rx+=2*s.traffic.down;s.traffic.tx+=2*s.traffic.up;s.wg=Math.floor(Date.now()/1000)-15}
 return {ok:true,headers:new Headers(),json:async()=>structuredClone(s)}
};
force=true;
send("status");
`;
mkdirSync("core/build/checks", { recursive: true });
writeFileSync(
  "core/build/checks/Caelo-Router.html",
  asset("panel.html")
    .replace("/*PANEL_CSS*/", () => css)
    .replace(
      "/*PANEL_JS*/",
      () => asset("panel.js").replace("const showDevices = lan;", "const showDevices = true;") + "\n" + mock
    )
    .replace(
      "<head>",
      `<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'none'">`
    )
);
