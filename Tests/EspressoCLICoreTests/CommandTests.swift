import XCTest
@testable import EspressoCLICore

final class CommandTests: XCTestCase {
    func testCommandsAndDefaults() throws {
        XCTAssertEqual(try CLICommand.parse([]), .help)
        XCTAssertEqual(try CLICommand.parse(["start"]), .start(id: "default", minutes: nil))
        XCTAssertEqual(try CLICommand.parse(["start", "30", "--id", "build_1"]),
                       .start(id: "build_1", minutes: 30))
        XCTAssertEqual(try CLICommand.parse(["stop"]), .stop(id: nil))
        XCTAssertEqual(try CLICommand.parse(["status"]), .status(id: nil))
        XCTAssertEqual(try CLICommand.parse(["status", "--id", "build"]), .status(id: "build"))
    }

    func testLegacyLaunchFlagsUseSharedStartCommand() throws {
        XCTAssertEqual(try CLICommand.parse(["--activate", "30", "--no-block-lid"]),
                       .start(id: "default", minutes: 30, blockLid: false))
        XCTAssertEqual(try CLICommand.parse(["--activate", "--block-lid"]),
                       .start(id: "default", minutes: nil, blockLid: true))
        XCTAssertThrowsError(try CLICommand.parse(["start", "--block-lid", "--no-block-lid"]))
    }

    func testRemovedCommandsAreRejected() {
        for command in ["activate", "deactivate"] {
            XCTAssertThrowsError(try CLICommand.parse([command]))
            XCTAssertThrowsError(try CLICommand.parse([command, "--id", "job"]))
        }
    }

    func testRunPreservesCommandArguments() throws {
        XCTAssertEqual(try CLICommand.parse(["run", "--id", "job", "--", "echo", "--id", "a b"]),
                       .run(id: "job", command: ["echo", "--id", "a b"]))
        XCTAssertEqual(try CLICommand.parse(["run", "--", "true"]), .run(id: nil, command: ["true"]))
    }

    func testRejectsInputsThatCouldTargetWrongSessionOrRunIndefinitely() {
        for args in [["start", "0"], ["start", "-1"], ["start", "abc"],
                     ["start", "999999999999999999999"], ["start", "1", "2"],
                     ["start", "--id", "../bad"], ["start", "--id", ""],
                     ["stop", "--id"], ["status", "--json"], ["activate", "10"],
                     ["run", "echo"], ["run", "--"], ["wat"],
                     ["stop", "--id", "a", "--id", "b"]] {
            XCTAssertThrowsError(try CLICommand.parse(args), "Accepted \(args)")
        }
    }
}
