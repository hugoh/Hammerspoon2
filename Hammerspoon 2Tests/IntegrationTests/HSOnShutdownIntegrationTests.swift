//
//  HSOnShutdownIntegrationTests.swift
//  Hammerspoon 2Tests
//

import Testing
import JavaScriptCore
@testable import Hammerspoon_2

/// Tests for `hs.onShutdown`. The engine calls it as it tears a context down, which
/// `JSEngineShutdownCallbackTests` covers, so these call `ModuleRoot.callOnShutdown(reason:)`
/// directly, as `JSEngine` does.
@Suite("hs.onShutdown tests")
struct HSOnShutdownTests {
    @Test("onShutdown is null until it's set")
    func testDefaultsToNull() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        #expect(harness.evalValue("hs.onShutdown")?.isNull == true)
        #expect(root.callOnShutdown(reason: .quit) == false)
    }

    @Test("A function assigned to onShutdown is called, with the reason", arguments: [
        ShutdownReason.quit,
        ShutdownReason.reload,
    ])
    func testCallbackIsCalledWithReason(reason: ShutdownReason) {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var reasons: [String] = []
        harness.registerCallback("seen") { (reason: String) in reasons.append(reason) }
        harness.eval("hs.onShutdown = function(reason) { seen(reason) }")
        #expect(!harness.hasException)
        #expect(harness.evalTypeOf("hs.onShutdown") == "function")

        #expect(root.callOnShutdown(reason: reason) == true)
        #expect(reasons == [reason.rawValue])
    }

    @Test("Assigning null removes the callback")
    func testAssigningNullRemovesCallback() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var calls = 0
        harness.registerCallback("onShutdown") { calls += 1 }
        harness.eval("hs.onShutdown = function() { __test_callback('onShutdown') }")
        harness.eval("hs.onShutdown = null")
        #expect(!harness.hasException)

        #expect(harness.evalValue("hs.onShutdown")?.isNull == true)
        #expect(root.callOnShutdown(reason: .quit) == false)
        #expect(calls == 0)
    }

    @Test("Assigning something that isn't a function leaves no callback")
    func testAssigningNonFunctionLeavesNoCallback() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        harness.eval("hs.onShutdown = 'not a function'")
        #expect(!harness.hasException)

        #expect(harness.evalValue("hs.onShutdown")?.isNull == true)
        #expect(root.callOnShutdown(reason: .quit) == false)
    }

    @Test("A callback that throws still counts as handled")
    func testThrowingCallbackCountsAsHandled() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        harness.eval("hs.onShutdown = function() { throw new Error('boom') }")

        #expect(root.callOnShutdown(reason: .reload) == true)
    }

    @Test("The callback is called at most once")
    func testCallbackIsCalledOnce() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var calls = 0
        harness.registerCallback("onShutdown") { calls += 1 }
        harness.eval("hs.onShutdown = function() { __test_callback('onShutdown') }")

        #expect(root.callOnShutdown(reason: .quit) == true)
        #expect(root.callOnShutdown(reason: .quit) == false)
        #expect(harness.evalValue("hs.onShutdown")?.isNull == true)
        #expect(calls == 1)
    }

    @Test("A callback that sets a new callback doesn't call it in the same shutdown")
    func testCallbackAssigningCallbackIsNotRecalled() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var first = 0
        var second = 0
        harness.registerCallback("first") { first += 1 }
        harness.registerCallback("second") { second += 1 }
        harness.eval("""
            hs.onShutdown = function() {
                __test_callback('first')
                hs.onShutdown = function() { __test_callback('second') }
            }
        """)

        #expect(root.callOnShutdown(reason: .quit) == true)
        #expect(first == 1)
        #expect(second == 0)
    }

    @Test("A callback nothing else references survives garbage collection")
    func testUnreferencedCallbackSurvivesGC() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var calls = 0
        harness.registerCallback("onShutdown") { calls += 1 }
        // `void` + autoreleasepool, so eval's completion value doesn't keep the function alive
        autoreleasepool { _ = harness.eval("void (hs.onShutdown = function() { __test_callback('onShutdown') })") }
        harness.collectGarbage()

        #expect(root.callOnShutdown(reason: .quit) == true)
        #expect(calls == 1)
    }

    @Test("A callback that runs too long is stopped, and the context stays usable")
    func testRunawayCallbackIsStopped() throws {
        try #require(JSExecutionTimeLimit.isAvailable, "JavaScriptCore's execution time limit isn't available")
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        harness.eval("hs.onShutdown = function() { while (true) {} }")

        let start = Date()
        #expect(root.callOnShutdown(reason: .quit, timeLimit: 0.2) == true)
        #expect(Date().timeIntervalSince(start) < 5)

        // The limit applied to the callback only
        let result = harness.evalValue("var t = Date.now(); while (Date.now() - t < 400) {} 'done'")
        #expect(result?.toString() == "done")
    }

    @Test("A callback that finishes within the limit isn't stopped")
    func testQuickCallbackIsNotStopped() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var calls = 0
        harness.registerCallback("onShutdown") { calls += 1 }
        harness.eval("hs.onShutdown = function() { __test_callback('onShutdown') }")

        #expect(root.callOnShutdown(reason: .quit, timeLimit: 5) == true)
        #expect(calls == 1)
    }

    @Test("reload() waits for the JavaScript that called it to finish")
    func testReloadIsDeferred() async {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var reloads = 0
        var reloadsSeenByCaller = -1
        root.performReload = { reloads += 1 }
        harness.registerCallback("check") { reloadsSeenByCaller = reloads }

        harness.eval("hs.reload(); __test_callback('check')")
        #expect(!harness.hasException)
        #expect(reloadsSeenByCaller == 0)
        #expect(await harness.waitForAsync { reloads == 1 })
    }

    @Test("Several reload() calls before the reload happens reload once")
    func testRepeatedReloadsAreCoalesced() async throws {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var reloads = 0
        root.performReload = { reloads += 1 }

        harness.eval("hs.reload(); hs.reload()")
        #expect(await harness.waitForAsync { reloads > 0 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(reloads == 1)

        harness.eval("hs.reload()")
        #expect(await harness.waitForAsync { reloads == 2 })
    }

    @Test("Shutting the root down drops a reload that hasn't happened yet")
    func testShutdownDropsPendingReload() async throws {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var reloads = 0
        root.performReload = { reloads += 1 }

        harness.eval("hs.reload()")
        root.shutdown()
        try await Task.sleep(for: .milliseconds(50))
        #expect(reloads == 0)
    }

    @Test("A runaway callback is stopped when JavaScript asked for the reload")
    func testRunawayCallbackIsStoppedAfterReloadFromJS() async throws {
        try #require(JSExecutionTimeLimit.isAvailable, "JavaScriptCore's execution time limit isn't available")
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var duration: TimeInterval?
        root.performReload = {
            let start = Date()
            root.callOnShutdown(reason: .reload, timeLimit: 0.2)
            duration = Date().timeIntervalSince(start)
        }
        // The loop ends by itself, so a limit that doesn't work fails the test rather than hanging it
        harness.eval("hs.onShutdown = function() { var t = Date.now(); while (Date.now() - t < 3000) {} }")

        harness.eval("hs.reload()")
        #expect(await harness.waitForAsync(timeout: 5) { duration != nil })
        #expect(try #require(duration) < 2)
    }

    @Test("Shutting the root down removes the callback")
    func testShutdownRemovesCallback() {
        let harness = JSTestHarness()
        let root = harness.loadModuleRoot()
        var calls = 0
        harness.registerCallback("onShutdown") { calls += 1 }
        harness.eval("hs.onShutdown = function() { __test_callback('onShutdown') }")

        root.shutdown()
        #expect(root.callOnShutdown(reason: .quit) == false)
        #expect(calls == 0)
    }
}
