import Foundation

/// LaunchServices' private workspace, for what public API doesn't offer: the
/// progress iOS draws on an installing app's icon, and opening another app.
/// Nitera is sideloaded, so private API is fine; every call checks that the
/// method still exists and quietly does nothing if an iOS update drops it.
enum Workspace {
	private static let shared: NSObject? = {
		let selector = NSSelectorFromString("defaultWorkspace")
		guard let type = NSClassFromString("LSApplicationWorkspace"),
		      let method = class_getClassMethod(type, selector) else { return nil }
		typealias Call = @convention(c) (AnyClass, Selector) -> NSObject?
		return unsafeBitCast(method_getImplementation(method), to: Call.self)(type, selector)
	}()

	/// nil when iOS isn't installing that app (or never was).
	static func installProgress(for bundleID: String) -> Progress? {
		let selector = NSSelectorFromString("installProgressForBundleID:makeSynchronous:")
		guard let shared, shared.responds(to: selector) else { return nil }
		typealias Call = @convention(c) (NSObject, Selector, NSString, Bool) -> Progress?
		return unsafeBitCast(shared.method(for: selector), to: Call.self)(shared, selector, bundleID as NSString, true)
	}

	/// Whether the app is really on the device, not just its waiting icon (a
	/// failed install leaves that behind). nil when iOS won't say.
	static func isInstalled(_ bundleID: String) -> Bool? {
		let selector = NSSelectorFromString("applicationProxyForIdentifier:")
		guard let type = NSClassFromString("LSApplicationProxy"),
		      let method = class_getClassMethod(type, selector) else { return nil }
		typealias Call = @convention(c) (AnyClass, Selector, NSString) -> NSObject?
		guard let proxy = unsafeBitCast(method_getImplementation(method), to: Call.self)(type, selector, bundleID as NSString) else {
			return false
		}
		// Checked first: asking KVC for a key that doesn't exist raises and would crash.
		func flag(_ name: String) -> Bool? {
			proxy.responds(to: NSSelectorFromString(name)) ? proxy.value(forKey: name) as? Bool : nil
		}
		guard let installed = flag("isInstalled") else { return nil }
		return installed && flag("isPlaceholder") != true
	}

	@discardableResult
	static func open(_ bundleID: String) -> Bool {
		let selector = NSSelectorFromString("openApplicationWithBundleID:")
		guard let shared, shared.responds(to: selector) else { return false }
		typealias Call = @convention(c) (NSObject, Selector, NSString) -> Bool
		return unsafeBitCast(shared.method(for: selector), to: Call.self)(shared, selector, bundleID as NSString)
	}
}
