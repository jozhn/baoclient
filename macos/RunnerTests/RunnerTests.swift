import Cocoa
import XCTest
@testable import BaoClient

class RunnerTests: XCTestCase {
  func testBundleExchangeAndRollback() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let current = root.appendingPathComponent("BaoClient.app")
    let staged = root.appendingPathComponent("staging folder/BaoClient.app")
    try files.createDirectory(at: current, withIntermediateDirectories: false)
    let old = current.appendingPathComponent("original")
    try Data([1]).write(to: old)
    XCTAssertThrowsError(try AppUpdate.swap(current, staged))
    XCTAssertTrue(files.fileExists(atPath: old.path))

    try files.createDirectory(at: staged, withIntermediateDirectories: true)
    try Data([2]).write(to: staged.appendingPathComponent("updated"))
    try AppUpdate.swap(current, staged)
    XCTAssertTrue(files.fileExists(atPath: current.appendingPathComponent("updated").path))
    XCTAssertFalse(files.fileExists(atPath: old.path))
    try AppUpdate.swap(current, staged)
    XCTAssertEqual(try Data(contentsOf: old), Data([1]))
  }
}
