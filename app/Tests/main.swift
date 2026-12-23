import Foundation

// Built and run by run.sh, together with everything in App/Logic.
var failures = 0, checks = 0
func expect(_ ok: @autoclosure () -> Bool, _ what: @autoclosure () -> String = "", line: Int = #line, file: String = #fileID) {
    checks += 1
    if !ok() { failures += 1; print("FAILED \(file):\(line) \(what())") }
}
func same<T: Equatable>(_ got: T, _ want: T, line: Int = #line, file: String = #fileID) {
    expect(got == want, "got \(got), wanted \(want)", line: line, file: file)
}
func suite(_ name: String, _ run: () async throws -> Void) async {
    let before = failures
    do { try await run() } catch { failures += 1; print("FAILED \(name): \(error)") }
    print(failures == before ? "\(name) ok" : "\(name) FAILED")
}

setvbuf(stdout, nil, _IONBF, 0)
await suite("mapping", testMapping)
await suite("words", testWords)
await suite("rules", testRules)
await suite("purse", testPurse)
await suite("instant", testInstant)
await suite("cutter", testCutter)
await suite("thumb", testThumb)
await suite("tools", testTools)
await suite("typing", testTyping)
await suite("leash", testLeash)
await suite("heard", testHeard)
await suite("echo", testEcho)
await suite("floor", testFloor)
await suite("burst", testBurst)
await suite("lines", testLines)
await suite("tar", testTar)
await suite("new tools", testNewTools)
await suite("claude", testClaude)
await suite("threads", testThreads)
await suite("finder", testFinder)
await suite("runner", testRunner)
await suite("draft", testDraft)
await suite("quicker", testQuicker)
await suite("ahead", testAhead)
if let port = ProcessInfo.processInfo.environment["MOCK_PORT"] { await suite("network") { try await testNetwork(port) } }
print("\(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
