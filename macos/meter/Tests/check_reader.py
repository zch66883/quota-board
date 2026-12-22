"""Exercise production navigation on fake data only. The fixture deliberately has no access to a real application."""
import subprocess
from pathlib import Path
base=Path(__file__).resolve().parent.parent
build=base/'Build'
build.mkdir(exist_ok=True)
src=(base/'Sources/AppleReader.swift').read_text()
src=src[src.index('final class AppleReader'):]
i=src.index('    // MARK: system-only UI fallbacks')
j=src.index('    // MARK: end system-only UI fallbacks')
src=src[:i]+'''    private func surfaces()->[FakeNode]{children(root,"AXWindows")}
    private func foregroundForRead(){}
    private func menuAccount()->Bool{false}
    private func preciseClick(_ key:String)->Bool{false}
    private func restoreFocus(){}
    private func webArea()->FakeNode?{scan(children(root,"AXWindows")){_,role,_ in role=="AXWebArea"}}
'''+src[j:]
i=src.index('    private func openAppleList()')
j=src.index('    private func openList(',i)
src=src[:i]+'''    private func openAppleList() throws {app.presses.append("URL");app.list()}\n'''+src[j:]
repl={
    'AXUIElementCopyActionNames':'FakeActions','AXUIElementCopyAttributeValue':'FakeGet',
    'AXUIElementPerformAction':'FakePerform','AXUIElementCreateApplication':'FakeCreate',
    'AXUIElementSetMessagingTimeout(root,2.5)':'','AXUIElement':'FakeNode',
    'AXIsProcessTrusted()':'app.allowed','NSRunningApplication':'FakeStore',
    'Thread.sleep(forTimeInterval:':'fakeWait(',
    'let end=min(deadline,ProcessInfo.processInfo.systemUptime+seconds)':'let end=0.0'
}
for a,b in repl.items():
    assert a in src, a
    src=src.replace(a,b)
assert not any(v in src for v in ['AXUIElement','NSWorkspace','NSRunningApplication','import AppKit'])
out=build/'SimulatedApple.swift'
out.write_text((base/'Tests/ReaderFixtures.swift.in').read_text()+'\nfunc fakeWait(_ seconds:Double){}\n'+src+'\n'+(base/'Tests/ReaderScenarios.swift.in').read_text())
subprocess.run(['swiftc','-module-cache-path',build/'cache',base/'Sources/Billing.swift',base/'Sources/Store.swift',base/'Sources/Recognition.swift',out,'-o',build/'sim'],check=True)
subprocess.run([build/'sim'],check=True)
