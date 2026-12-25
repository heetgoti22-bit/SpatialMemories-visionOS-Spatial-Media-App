import Foundation

let arguments = CommandLine.arguments.dropFirst()
switch arguments.first {
case "event" where arguments.count == 2:
    try DemoEvent(renderer: Renderer()).write(to: URL(fileURLWithPath: arguments.last!))
case "spots" where arguments.count == 2:
    try await Panorama().write(photosIn: URL(fileURLWithPath: arguments.last!), to: nil)
case "panorama" where arguments.count == 3:
    let paths = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
    try await Panorama().write(photosIn: paths[0], to: paths[1])
case "evaluate":
    try await Evaluation(renderer: Renderer()).run()
default:
    print("""
    DemoScene event <folder>   writes a generated evening at a lake, tagged like photos from a phone
    DemoScene spots <photos>                lists the places found in a folder of photos, and draws nothing
    DemoScene panorama <photos> <folder>   draws those photos as the app hangs them, before and after lining them up
    DemoScene evaluate         measures how well VantageKit lines up photos with a known answer
    """)
}
