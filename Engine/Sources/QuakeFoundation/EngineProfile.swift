// SPDX-License-Identifier: GPL-2.0-or-later

/// Which engine a level runs as (2.0 design, section 6).
///
/// Classic is WinQuake 1.09, bit for bit, and the default. Extended, chosen once per level load when the content needs
/// it, adds vkQuake 1.37's formats, limits and protocols, and takes vkQuake's behaviour only where a mod needs it to
/// run (``Divergence/affectsModsRunning``). The profile selects the limits, the protocol and the value of every
/// ``Divergence``, so behaviour that differs between the two is a named value rather than an `if extended` in the
/// code. The raw value is the profile's name.
///
/// ```swift
/// let profile = EngineProfile.extended
/// let capacity = profile.limits.dynamicLights.capacity
/// ```
public enum EngineProfile: String, CaseIterable, Sendable, Equatable {
    /// WinQuake 1.09 bit for bit: its formats, its limits and its behaviour.
    ///
    /// The default.
    case classic

    /// WinQuake plus vkQuake 1.37's formats, limits and protocols.
    ///
    /// It takes vkQuake's behaviour only where a mod needs it to run.
    case extended

    /// The capacities and overflow behaviour of this profile.
    public var limits: EngineLimits {
        switch self {
        case .classic: EngineLimits.classic
        case .extended: EngineLimits.extended
        }
    }

    /// The default network protocol version: 15 for both profiles.
    ///
    /// vkQuake's 999 default is replaced by the classic default and raised only when the content needs it
    /// (2.0 design, section 6).
    public var defaultProtocol: Int32 { QuakeProtocol.version }

    /// Returns how this profile resolves a behaviour that WinQuake and vkQuake disagree on.
    ///
    /// - Parameter divergence: The ledger entry to resolve.
    /// - Returns: This profile's side of `divergence`.
    public func value(of divergence: Divergence) -> Divergence.Value {
        divergence.value(in: self)
    }

    /// Returns `true` if this profile takes vkQuake's side of a switch-like divergence; otherwise, `false`.
    ///
    /// - Parameter divergence: The ledger entry to test.
    /// - Returns: Whether ``value(of:)`` is `.vkQuake`.
    public func follows(_ divergence: Divergence) -> Bool {
        value(of: divergence) == .vkQuake
    }
}
