import Foundation

/// Single source for the version string. `VERSION` at the repo root
/// drives the release tarball name; the slChecks parity check keeps
/// the two in sync — bump both on release.
public enum SLVersion {
    public static let current = "0.2.1"
}
