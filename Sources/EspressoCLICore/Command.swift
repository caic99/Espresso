import Foundation

public struct CLIError: Error, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

public enum CLICommand: Equatable {
    case help
    case start(id: String, minutes: Int?, blockLid: Bool? = nil)
    case run(id: String?, command: [String])
    case stop(id: String?)
    case status(id: String?)

    public static func parse(_ arguments: [String]) throws -> CLICommand {
        if arguments.first == "--activate" {
            return try parse(["start"] + arguments.dropFirst())
        }
        guard let verb = arguments.first else { return .help }
        if arguments.count == 1, ["help", "--help", "-h"].contains(verb) { return .help }
        let verbs = ["start", "stop", "status", "run"]
        guard verbs.contains(verb) else { throw CLIError("Unknown command: \(verb). Use --help.") }
        var id: String?
        var blockLid: Bool?
        var positional: [String] = []
        var command: [String] = []
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--", verb == "run" {
                command = Array(arguments.dropFirst(index + 1))
                break
            }
            if ["--block-lid", "--no-block-lid"].contains(arg), verb == "start" {
                guard blockLid == nil else { throw CLIError("Supply only one lid override.") }
                blockLid = arg == "--block-lid"
            } else if arg == "--id" {
                guard id == nil, index + 1 < arguments.count else {
                    throw CLIError("Supply --id NAME once.")
                }
                index += 1
                let name = arguments[index]
                guard name.range(of: #"^[A-Za-z0-9_-]{1,40}$"#, options: .regularExpression) != nil else {
                    throw CLIError("Session IDs must contain 1–40 ASCII letters, digits, underscores or hyphens.")
                }
                id = name
            } else if arg.hasPrefix("-") {
                throw CLIError("Unknown option: \(arg). Use --help.")
            } else {
                positional.append(arg)
            }
            index += 1
        }
        if verb == "start" {
            guard positional.count <= 1 else { throw CLIError("Usage: espresso start [minutes] [--id NAME]") }
            var minutes: Int?
            if let value = positional.first {
                guard value.allSatisfy({ $0.isASCII && $0.isNumber }),
                      let parsed = Int(value), (1...525600).contains(parsed) else {
                    throw CLIError("Minutes must be a whole number from 1 to 525600.")
                }
                minutes = parsed
            }
            return .start(id: id ?? "default", minutes: minutes, blockLid: blockLid)
        }
        guard positional.isEmpty else { throw CLIError("Unexpected argument: \(positional[0]). Use --help.") }
        switch verb {
        case "run":
            guard !command.isEmpty else { throw CLIError("Usage: espresso run [--id NAME] -- command [args...]") }
            return .run(id: id, command: command)
        case "stop": return .stop(id: id)
        default: return .status(id: id)
        }
    }
}
