import Foundation

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "event" where arguments.count == 2:
    try DemoEvent(renderer: Renderer()).write(to: URL(fileURLWithPath: arguments.last!))
case "evaluate":
    try await Evaluation(renderer: Renderer()).run()
default:
    print("""
    DemoScene event <folder>   writes a generated evening at a lake, tagged like photos from a phone
    DemoScene evaluate         measures how well VantageKit lines up photos with a known answer
    """)
}
