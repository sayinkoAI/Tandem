import Foundation
import Security

enum SignedProcess: String {
    case codex
    case chatGPT = "com.openai.codex"
    case skydive = "com.openai.sky.dive"

    private var requirement: SecRequirement? {
        let rule =
            "anchor apple generic and identifier \"\(rawValue)\" and certificate leaf[subject.OU] = \"2DC432GLL2\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess else {
            return nil
        }
        return requirement
    }

    func matches(bundle: URL) -> Bool {
        var code: SecStaticCode?
        guard let requirement, SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess,
            let code
        else { return false }
        return SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    func matches(pid: pid_t) -> Bool {
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        let flags = SecCSFlags(rawValue: 0)
        var code: SecCode?
        guard pid > 1, SecCodeCopyGuestWithAttributes(nil, attributes, flags, &code) == errSecSuccess,
            let code, let requirement
        else { return false }
        return SecCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }
}
