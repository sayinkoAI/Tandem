import Foundation

struct TandemError: LocalizedError, CustomStringConvertible, Equatable {
    let description: String
    init(_ description: String) { self.description = description }
    var errorDescription: String? { description }
}
