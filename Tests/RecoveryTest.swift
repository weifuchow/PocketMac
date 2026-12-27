// Compiled with a copy of the WebHost class so its private transitions can
// be tested without adding a test API to the release app. No listener,
// started connection, application UI, screen selection or injected events.
import Network

extension WebHost {
    fileprivate func checkRecovery() {
        func peer()->Browser {
            Browser(NWConnection(host:"127.0.0.1",port:48767,using:.tcp),"127.0.0.1",true)
        }
        let a=peer(),b=peer(),c=peer()
        pending=a;deadline=now+75;approve()
        let originalEnd=sessionEnd
        precondition(paired && client===a && !dropped)
        receive(a,["op":"pause"])
        let stop=deadline
        precondition(paired && paused && dropped && client==nil && !control)
        precondition(abs(stop-droppedAt-1800)<0.01)
        lost(a);receive(a,["op":"leave"])
        precondition(dropped && deadline==stop && paired)
        let first=token
        receive(b,["op":"join","ticket":first])
        precondition(client===b && paired && !dropped && !paused && token != first && sessionEnd==originalEnd)
        lost(a)
        precondition(client===b)
        sessionEnd=now+15
        lost(b)
        precondition(deadline==sessionEnd && dropped)
        stopShare()
        precondition(!paired && !dropped && !sharing && !control && token.isEmpty)
        pending=c;deadline=now+75;approve()
        lost(c);deadline=now-1
        receive(b,["op":"join","ticket":token])
        precondition(!paired && !dropped && client==nil && token.isEmpty)
        let d=peer()
        pending=d;deadline=now+75;approve()
        receive(d,["op":"leave"])
        precondition(!paired && !dropped && !sharing && !control && token.isEmpty)
        let e=peer()
        pending=e;deadline=now+75;approve()
        let beforeLock=token
        screenLockChanged(true)
        precondition(locked && !paired && !sharing && !control && token.isEmpty && !notice.isEmpty)
        receive(e,["op":"join","ticket":beforeLock])
        receive(e,["op":"join"])
        precondition(pending==nil && client==nil && waiting.isEmpty)
        screenLockChanged(false)
        precondition(!locked && !paired && notice.isEmpty)
        print("Host: lock, unlock, pause, duplicate close, automatic resume, session cap, stop, expiry and explicit leave passed")
    }
}
@main struct RecoveryTest {
    static func main(){WebHost().checkRecovery()}
}
