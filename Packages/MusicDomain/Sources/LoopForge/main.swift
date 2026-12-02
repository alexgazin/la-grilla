import Foundation
import MusicDomain

// 60 · LoopForge (group R): generates the note loops of `Resources/Loops/loops.json` from our own
// engines and the CC0 catalog, and verifies them in CI (`.github/workflows/loops-verify.yml`).
//
//   swift run LoopForge generate <output folder>   writes loops.json (CC0)
//   swift run LoopForge verify [loops.json]        determinism hash, every loop in scale and in meter
//
// Step 0: a placeholder that reads a library file and reports what it holds; group R writes the
// generator and the checks.

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "verify":
    let path = arguments.count > 1 ? arguments[1] : "Resources/Loops/loops.json"
    do {
        let library = try LoopLibrary.decode(Data(contentsOf: URL(fileURLWithPath: path)))
        print("LoopForge verify: \(library.loops.count) loops in \(path) (placeholder until group R lands)")
    } catch {
        FileHandle.standardError.write(Data("LoopForge verify: \(path) did not read: \(error)\n".utf8))
        exit(1)
    }
case "generate":
    print("LoopForge generate: placeholder until group R lands; nothing written")
default:
    print("usage: LoopForge generate <output folder> | verify [loops.json]")
}
