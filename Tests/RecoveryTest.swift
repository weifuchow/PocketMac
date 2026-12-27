// Compiled with a copy of the WebHost class so its private transitions can
// be tested without adding a test API to the release app. No listener,
// started connection, application UI, screen selection or injected events.
import Network

extension WebHost {
    fileprivate func checkRecovery() {
        func peer()->Browser {
            Browser(NWConnection(host:"127.0.0.1",port:48767,using:.tcp),"127.0.0.1",true)
        }
        let output=CGRect(x:-540,y:-100,width:540,height:1025)
        let safe=CGRect(x:-540,y:-76,width:540,height:1001)
        let bottomLeft=CGRect(x:-540,y:155,width:540,height:1025)
        precondition(MobilePlacement.workArea(display:output,screen:bottomLeft,visible:bottomLeft.insetBy(dx:0,dy:12).offsetBy(dx:0,dy:-12))==safe)
        let initial=CGRect(x:40,y:100,width:1130,height:685)
        var live=initial
        let move=MobilePlacement.transfer(to:safe,read:{live},move:{live.origin=$0},size:{live.size=$0})
        guard case .placed(let saved)=move else {preconditionFailure("failed to place")}
        precondition(live==safe && saved.shouldReturn(live,on:output))
        precondition(!saved.shouldReturn(initial,on:output) && !saved.shouldReturn(live.insetBy(dx:10,dy:10),on:output))
        MobilePlacement.apply(saved.original,read:{live},move:{live.origin=$0},size:{live.size=$0})
        precondition(live==initial)
        let tooWide=MobilePlacement.transfer(to:safe,read:{live},move:{live.origin=$0},
                 size:{live.size=CGSize(width:max(820,$0.width),height:$0.height)})
        guard case .refused=tooWide,live==initial else {preconditionFailure("minimum width rollback failed")}
        let failedMove=MobilePlacement.transfer(to:safe,read:{live},move:{live.origin=$0},size:{_ in live.size.width=810})
        guard case .restoreNeeded=failedMove else {preconditionFailure("lost window should warn")}
        print("Window: offset, inset, minimum size, rollback, manual changes and restoration passed")
        let phone=PhoneScreenPlan(view:CGSize(width:390,height:740))
        precondition(phone.width==540 && phone.height==1025)
        let wide=PhoneScreenPlan(view:CGSize(width:375,height:812),widthFloor:980)
        precondition(wide.width==980 && wide.height==1920)
        for w in stride(from:200,through:4096,by:53) {
            for h in stride(from:200,through:4096,by:47) {
                for floor in [540,980,1100] {
                    let v=PhoneScreenPlan(view:CGSize(width:w,height:h),widthFloor:floor)
                    precondition(v.width>=floor && min(v.width,v.height)>=525 && max(v.width,v.height)>=800)
                    precondition(v.width*v.height<=2_200_000 && max(v.width,v.height)<=1920)
                }
            }
        }
        print("Mobile display: portrait, landscape, wide apps, square and pixel budget passed")
        let a=peer(),b=peer(),c=peer()
        pending=a;deadline=now+75;approve()
        receive(a,["op":"quality","vw":390,"vh":740,"mode":"auto"])
        receive(a,["op":"quality","vw":99999,"vh":1,"mode":"auto"])
        precondition(screenPlan==phone && mobile==nil && !preparing)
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
