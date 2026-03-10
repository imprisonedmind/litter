import Foundation

enum ConnectionTarget: Equatable {
    case local
    case remote(host: String, port: UInt16)
}
