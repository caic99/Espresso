import Darwin
import EspressoCLICore

exit(CLIRuntime.run(arguments: Array(CommandLine.arguments.dropFirst())))
