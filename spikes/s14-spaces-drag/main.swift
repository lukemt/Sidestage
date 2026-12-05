// Spike S14/S15 standalone. The code is in Sources/SidestageSystem/SpacesDragSpike.swift (see
// there for the commands); run it inside Sidestage to have its Accessibility grant.
// Build: swiftc -O ../../Sources/SidestageSystem/SpacesDragSpike.swift main.swift -o s14
import Foundation

SpacesDragSpike.run(Array(CommandLine.arguments.dropFirst()))
