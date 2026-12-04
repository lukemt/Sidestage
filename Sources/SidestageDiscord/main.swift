// sidestage-discord: tells Sidestage, over its local HTTP API, whether the user is in a Discord
// voice channel and whether they are muted. Sidestage starts it from Contents/Helpers.

import Foundation
import SidestageDiscordKit

signal(SIGPIPE, SIG_IGN)
// SIDESTAGE_DISCORD_HOME stands in for the home folder (for trying the helper out in isolation).
let paths = HelperPaths(
    home: ProcessInfo.processInfo.environment["SIDESTAGE_DISCORD_HOME"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser)
let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case nil, "run":
    Daemon(paths: paths).run()
case "setup":
    exit(Commands.setup(Array(arguments.dropFirst()), paths: paths))
case "status":
    exit(Commands.status(paths: paths))
case "help", "--help", "-h":
    print(Commands.usage)
    exit(0)
default:
    Commands.printError("error: unknown command \(arguments[0])\n\n\(Commands.usage)")
    exit(2)
}
