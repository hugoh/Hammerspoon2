//
//  JSExecutionTimeLimit.swift
//  Hammerspoon 2
//

import Foundation
import JavaScriptCore

/// Stops JavaScript that runs for too long, using JavaScriptCore's execution time limit.
///
/// `JSContextGroupSetExecutionTimeLimit` is exported by JavaScriptCore but isn't in its public
/// headers, so it's looked up at runtime. Where it can't be found the code runs without a limit.
/// A limit only stops JavaScript itself: it can't interrupt a call that's blocked inside native
/// code, which is what `HSTask.waitForExit()` is for.
///
/// It also only works when no JavaScript is running already: `run` called from a native method
/// that JavaScript called doesn't limit anything.
enum JSExecutionTimeLimit {
    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void
    private typealias ClearLimit = @convention(c) (JSContextGroupRef?) -> Void

    private final class Expiry {
        var expired = false
    }

    private static let setLimit: SetLimit? = unsafe symbol("JSContextGroupSetExecutionTimeLimit")
    private static let clearLimit: ClearLimit? = unsafe symbol("JSContextGroupClearExecutionTimeLimit")

    private static func symbol<T>(_ name: String) -> T? {
        guard let handle = unsafe dlopen(nil, RTLD_NOW), let address = unsafe dlsym(handle, name) else { return nil }
        return unsafe unsafeBitCast(address, to: T.self)
    }

    /// Whether this system can enforce a limit
    static var isAvailable: Bool { unsafe setLimit != nil && clearLimit != nil }

    /// Runs `body`, which calls into `context`, and stops its JavaScript if it runs for more than `limit` seconds
    /// - Parameters:
    ///   - limit: How long the JavaScript may run, in seconds
    ///   - context: The context `body` runs JavaScript in
    ///   - body: The work to do
    /// - Returns: `true` if the JavaScript was stopped for running too long
    @discardableResult
    static func run(limit: TimeInterval, in context: JSContext, _ body: () -> Void) -> Bool {
        guard let setLimit = unsafe setLimit, let clearLimit = unsafe clearLimit, limit > 0, limit.isFinite else {
            body()
            return false
        }
        let group = unsafe JSContextGetGroup(context.jsGlobalContextRef)
        let expiry = Expiry()
        let pointer = unsafe Unmanaged.passUnretained(expiry).toOpaque()
        unsafe setLimit(group, limit, { _, data in
            guard let data = unsafe data else { return true }
            unsafe Unmanaged<Expiry>.fromOpaque(data).takeUnretainedValue().expired = true
            return true  // stop the script
        }, pointer)
        defer { unsafe clearLimit(group) }
        body()
        return expiry.expired
    }
}
