//
//  JSEngineShutdownCallbackTests.swift
//  Hammerspoon 2Tests
//

import Foundation
import JavaScriptCore
import Testing
@testable import Hammerspoon_2

/// `hs.onShutdown` is called by `JSEngine` as it tears a context down, for a reload and for a quit.
/// These tests use a real `JSEngine`, like `JSEngineLifetimeTests`, so they cover the path the
/// app takes. They don't use the `hs` modules, which load their JS into `JSEngine.shared`.
@Suite("JSEngine shutdown callback")
struct JSEngineShutdownCallbackTests {
    /// What the callback reported, in order
    private final class Record {
        var reasons: [String] = []
        var hadEnvironment: [Bool] = []
    }

    /// Defines `record(reason, hadEnvironment)` in the engine's current context
    private func install(_ record: Record, in engine: JSEngine) {
        let handler: @convention(block) (String, Bool) -> Void = { reason, hadEnvironment in
            record.reasons.append(reason)
            record.hadEnvironment.append(hadEnvironment)
        }
        engine.context?.setObject(unsafeBitCast(handler, to: AnyObject.self),
                                  forKeyedSubscript: "record" as NSString)
    }

    /// Sets `hs.onShutdown` in the current context to report its reason, and whether `hs`,
    /// `console` and `require` were all still there to use
    private func setCallback(in engine: JSEngine) {
        engine.eval("""
            hs.onShutdown = function(reason) {
                record(reason, typeof hs === 'object' && typeof console.log === 'function' && typeof require === 'function')
            }
        """)
    }

    @Test("Reloading calls the callback with \"reload\", before anything is torn down")
    func reloadCallsCallback() throws {
        let engine = JSEngine(fetchSessionConfiguration: .ephemeral)
        defer { engine.shutdown() }
        let record = Record()

        try engine.resetContext()
        install(record, in: engine)
        setCallback(in: engine)
        try engine.resetContext()

        #expect(record.reasons == ["reload"])
        #expect(record.hadEnvironment == [true])
    }

    @Test("Quitting calls the callback with \"quit\", before anything is torn down")
    func quitCallsCallback() throws {
        let engine = JSEngine(fetchSessionConfiguration: .ephemeral)
        let record = Record()

        try engine.resetContext()
        install(record, in: engine)
        setCallback(in: engine)
        engine.shutdown()

        #expect(record.reasons == ["quit"])
        #expect(record.hadEnvironment == [true])
    }

    @Test("The callback of one context isn't called for the next")
    func callbackDoesNotSurviveReload() throws {
        let engine = JSEngine(fetchSessionConfiguration: .ephemeral)
        let record = Record()

        try engine.resetContext()
        install(record, in: engine)
        setCallback(in: engine)
        try engine.resetContext()
        install(record, in: engine)
        engine.shutdown()

        #expect(record.reasons == ["reload"])
    }

    @Test("A callback that throws doesn't stop the reload")
    func throwingCallbackDoesNotStopReload() throws {
        let engine = JSEngine(fetchSessionConfiguration: .ephemeral)
        defer { engine.shutdown() }
        let oldID = engine.id

        try engine.resetContext()
        engine.eval("hs.onShutdown = function() { throw new Error('boom') }")
        try engine.resetContext()

        #expect(engine.id != oldID)
        #expect(engine.hasContext())
    }

    @Test("Nothing is called when no callback is set")
    func noCallbackIsFine() throws {
        let engine = JSEngine(fetchSessionConfiguration: .ephemeral)
        try engine.resetContext()
        try engine.resetContext()
        engine.shutdown()
        #expect(!engine.hasContext())
    }
}
