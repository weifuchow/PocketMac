// Run without a GUI. Inspect the events, never post them.
import AppKit
typealias Message = [String:Any]

@main struct KeyboardCommandTest {
    static func main() {
        for point in [CGPoint(x:1,y:478.5),CGPoint(x:-1234,y:20),CGPoint(x:102,y:20)] {
            let pair=DesktopInput.singleClick(at:point)!
            precondition(pair.map(\.type)==[.leftMouseDown,.leftMouseUp])
            precondition(pair.allSatisfy{$0.flags.isEmpty && $0.location==point && $0.getIntegerValueField(.mouseEventClickState)==1})
            let event=DesktopInput.hoverEvent(at:point)!
            precondition(event.type == .mouseMoved && event.location==point && event.flags.isEmpty)
        }
        print("Hover: move only, no modifier, no mouse-down or mouse-up; events not posted")
        let cases:[(String,Int,Int64,CGEventFlags)]=[
            ("Enter",0,36,[]),("Enter",1,36,.maskShift),("Enter",8,36,.maskCommand),
            ("Backspace",0,51,[]),("Tab",0,48,[]),("Escape",0,53,[]),
            ("ArrowLeft",0,123,[]),("ArrowRight",0,124,[]),("ArrowUp",0,126,[]),("ArrowDown",0,125,[]),
            ("Space",2,49,.maskControl),("Space",6,49,[.maskControl,.maskAlternate]),
            ("KeyC",2,8,.maskControl),("KeyZ",9,6,[.maskShift,.maskCommand]),("KeyS",8,1,.maskCommand),
            ("KeyA",8,0,.maskCommand),("KeyV",8,9,.maskCommand),("KeyX",8,7,.maskCommand)
        ]
        for (name,mods,key,flags) in cases {
            let command=KeyboardCommand(["op":"key","code":name,"mods":mods])!
            let events=command.events()!
            precondition(events.count==2 && events[0].type == .keyDown && events[1].type == .keyUp)
            for event in events {
                precondition(event.getIntegerValueField(.keyboardEventKeycode)==key && event.flags == flags)
            }
        }
        let strings=["hi","你好，Mac 👩🏽‍💻",String(repeating:"文",count:512),String(repeating:"a",count:19)+"🏠b\n下一行","cafe\u{301}"]
        for text in strings {
            let events=KeyboardCommand(["op":"text","value":text])!.events()!
            var reconstructed=""
            for event in events where event.type == .keyDown {
                var units=[UniChar](repeating:0,count:32),length=0
                event.keyboardGetUnicodeString(maxStringLength:32,actualStringLength:&length,unicodeString:&units)
                precondition(length<=20)
                reconstructed+=String(decoding:units.prefix(length),as:UTF16.self)
            }
            precondition(reconstructed==text)
        }
        for text in ["","\0",String(repeating:"你",count:513)] {
            precondition(KeyboardCommand(["op":"text","value":text])==nil)
        }
        precondition(KeyboardCommand(["op":"key","code":"invalid"])==nil)
        print("macOS event encoding passed for \(cases.count) keys/combinations, Unicode chunking and invalid inputs. No events posted.")
    }
}
