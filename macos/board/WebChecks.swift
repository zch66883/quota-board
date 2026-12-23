// Offline WebKit fixtures for the exact public page and the private table.
// None of the rows below come from a real computer, account or network.
import Cocoa
import WebKit

let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let html = try String(contentsOf: base.appendingPathComponent("../../index.html"), encoding: .utf8)
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let samples: [(String, CGFloat, CGFloat)] = [
    ("public",1200,710), ("public",390,830), ("admin",1170,780),
    ("admin",450,900), ("self",890,710), ("admin",960,740)
]

final class Runner: NSObject, WKNavigationDelegate {
    var index = 0
    var view: WKWebView!
    var window: NSWindow!
    func begin() {
        guard index < samples.count else { print("Offline board views passed:", index); exit(0) }
        let (role,width,height) = samples[index]
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let bootstrap = """
        window.fixtureRole='\(role)';
        window.readRequests=0;
        const now=Math.floor(Date.now()/1000);
        const report=(name,issue)=>({number:issue,author_association:'COLLABORATOR',body:JSON.stringify({
          name,plan:'plus',windows:[{minutes:300,remaining:44,resetsAt:now+6000}],reportedAt:now,
          resetCards:{count:3,nextExpiry:now+45000},renewalBox:{ct:'never-render-this'},balance:'DO_NOT_TRUST'
        })});
        const sampleRows=[report('设计室 Mac',1),report('测试 Mac',2),report('会议室',3),report('测试设备 4',4)];
        const sample=(balance,days)=>({verified:now-600,renewal:new Date(Date.now()+(days*24+8)*3600000).toISOString().slice(0,10),
          price:{cents:2499,sign:'$'},balance:{cents:balance,sign:'$'}});
        window.fetch=async url=>{readRequests++;return {ok:true,json:async()=>url.includes('issues?')?sampleRows:{draft:true}}};
        if(fixtureRole!=='public'){
          const hooked={postMessage:async op=>{
            if(op==='ready')return true;
            const rows=[{issue:1,mine:true,name:'设计室 Mac',state:'local',reading:sample(3456,15)}];
            if(fixtureRole==='admin')rows.push(
              {issue:2,name:'测试 Mac',state:'shared',reading:sample(1524,2)},
              {issue:3,name:'会议室',state:'waiting'},
              {issue:4,name:'<b>测试设备 4</b>',state:'outdated'},
              {issue:5,name:'编辑室',state:'missing',lastVerified:now-86400});
            return {rows,administrator:fixtureRole==='admin',offline:false,issues:sampleRows}
          }};
          Object.defineProperty(window,'webkit',{value:{messageHandlers:{privateBoard:hooked}}});
        }
        """
        config.userContentController.addUserScript(WKUserScript(source: bootstrap, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let frame = NSRect(x:0, y:0, width:width, height:height)
        window = NSWindow(contentRect:frame, styleMask:[.borderless], backing:.buffered, defer:false)
        view = WKWebView(frame:frame,configuration:config)
        window.contentView=view
        view.navigationDelegate=self
        view.loadHTMLString(html,baseURL:nil)
    }

    func webView(_ webView: WKWebView,didFinish navigation: WKNavigation!) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {
            let checks = """
            (()=>{
              const error=[];
              const check=(v,msg)=>{if(!v)error.push(msg)};
              check(document.querySelectorAll('#board tbody').length===4,'quota count');
              check(!document.body.textContent.includes('DO_NOT_TRUST'),'public spoof rejected');
              check(!document.body.textContent.includes('never-render-this'),'ciphertext hidden');
              document.getElementById('quotaView').click();
              check(!document.getElementById('board').hidden,'quota view');
              document.getElementById('renewalView').click();
              check(!document.getElementById('renewals').hidden,'billing view');
              const list=document.querySelectorAll('#renewalRows .renewalRow');
              if(fixtureRole==='public'){
                check(list.length===0 && document.getElementById('privateContent').hidden,'public no values');
                check(!document.getElementById('privacy').hidden,'public install link');
                check(readRequests===2,'public requests');
              }else{
                check(readRequests===0,'offline renderer');
                check(document.getElementById('privacy').hidden,'private mode');
                check(document.querySelectorAll('.mine .balanceValue')[0]?.textContent==='$34.56','own balance');
                if(fixtureRole==='self')check(list.length===1 && !document.body.textContent.includes('$15.24'),'member isolation');
                if(fixtureRole==='admin'){
                  check(list.length===5,'admin all');
                  check(list[0]?.textContent.includes('还差 $9.75'),'low first');
                  check(document.getElementById('renewalSummary').textContent.includes('1 台将在 3 天内续费'),'summary');
                  check(list[4]?.textContent.includes('已过期')&&!list[4].querySelector('b'),'escaped device name');
                  check(list[3]?.textContent.includes('未收到共享')&&!list[3].querySelector('.pastStamp'),'waiting');
                  check(list[2]?.textContent.includes('暂无新读数')&&list[2].querySelector('.pastStamp'),'known device time only');
                  check(!document.querySelector('.noReading .balanceValue'),'no stale amounts');
                }
              }
              check(document.documentElement.scrollWidth<=innerWidth+1,'viewport overflow');
              return error
            })()
            """
            self.view.evaluateJavaScript(checks) { result,error in
                guard let errors=result as? [String],errors.isEmpty else {
                    print("Board test \(self.index) failed",result ?? "-",error ?? "-")
                    exit(1)
                }
                self.view.takeSnapshot(with:nil) { image, _ in
                    if let tiff=image?.tiffRepresentation, let png=NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]){
                        try? png.write(to:base.appendingPathComponent("Build/fixture-\(self.index).png"))
                    }
                    self.index+=1
                    self.begin()
                }
            }
        }
    }
}
let test = Runner()
test.begin()
DispatchQueue.main.asyncAfter(deadline:.now()+44){print("Test timeout");exit(1)}
app.run()
