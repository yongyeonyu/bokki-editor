import BOKKIVerifyKit
import Foundation

// bokki-verify [work-dir] [scenario-name-filter] [--keep]
let args = Array(CommandLine.arguments.dropFirst()).filter { $0 != "--keep" }
let dir = URL(fileURLWithPath: args.first ?? "build/verify")
let result = await VerifyScenarios.run(workDir: dir, only: args.count > 1 ? args[1] : nil, keepOutputs: CommandLine.arguments.contains("--keep")) { print($0) }
exit(result.fail == 0 ? 0 : 1)
