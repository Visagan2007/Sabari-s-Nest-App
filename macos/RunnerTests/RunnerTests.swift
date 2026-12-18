import Cocoa
import FlutterMacOS
import XCTest

class RunnerTests: XCTestCase {

  func testHostedBundleMetadataAndMenu() {
    let bundle = Bundle.main
    XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleName") as? String, "Sabari's Nest")
    XCTAssertEqual(bundle.bundleIdentifier, "com.example.hostelAdmin")
    XCTAssertNotNil(bundle.path(forResource: "MainMenu", ofType: "nib"))
  }

  func testFlutterViewControllerClassAvailable() {
    XCTAssertNotNil(FlutterViewController.self)
  }

}
