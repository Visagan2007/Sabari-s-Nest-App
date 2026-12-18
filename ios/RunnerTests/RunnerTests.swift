import Flutter
import UIKit
import XCTest

class RunnerTests: XCTestCase {

  func testBundleMetadataAndCapabilities() {
    let bundle = Bundle.main
    XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "Sabari's Nest")
    XCTAssertEqual(bundle.object(forInfoDictionaryKey: "UILaunchStoryboardName") as? String, "LaunchScreen")

    let queries = bundle.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String] ?? []
    XCTAssertTrue(queries.contains("tel"))
    XCTAssertTrue(queries.contains("upi"))

    let backgroundModes = bundle.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
    XCTAssertTrue(backgroundModes.contains("remote-notification"))
  }

  func testLaunchStoryboardAndDelegateExist() {
    XCTAssertNotNil(NSClassFromString("Runner.AppDelegate"))
    let storyboard = UIStoryboard(name: "LaunchScreen", bundle: .main)
    XCTAssertNotNil(storyboard.instantiateInitialViewController())
  }

}
