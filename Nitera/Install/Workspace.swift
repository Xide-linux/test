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

	/// Sample the registered copy of an app, excluding Home Screen placeholders.
	static func registration(of bundleID: String) -> AppRegistration {
		let selector = NSSelectorFromString("applicationProxyForIdentifier:")
		guard let type = NSClassFromString("LSApplicationProxy"),
		      let method = class_getClassMethod(type, selector) else { return .unknown }
		typealias Call = @convention(c) (AnyClass, Selector, NSString) -> NSObject?
		let proxy = unsafeBitCast(method_getImplementation(method), to: Call.self)(type, selector, bundleID as NSString)
		func value(_ object: NSObject?, _ key: String) -> Any? {
			guard let object, object.responds(to: NSSelectorFromString(key)) else { return nil }
			return object.value(forKey: key)
		}
		let state = value(proxy, "appState") as? NSObject
		let placeholder = value(state, "isPlaceholder") as? Bool ?? value(proxy, "isPlaceholder") as? Bool
		if placeholder == true { return .absent }
		var installed = value(state, "isInstalled") as? Bool ?? value(proxy, "isInstalled") as? Bool
		if installed != true {
			let lookup = NSSelectorFromString("applicationIsInstalled:")
			if let shared, shared.responds(to: lookup) {
				typealias Lookup = @convention(c) (NSObject, Selector, NSString) -> Bool
				installed = unsafeBitCast(shared.method(for: lookup), to: Lookup.self)(shared, lookup, bundleID as NSString)
			}
		}
		if installed == false { return .absent }
		guard installed == true, placeholder == false else { return .unknown }
		return .installed(bundleURL: value(proxy, "bundleURL") as? URL, registeredAt: value(proxy, "registeredDate") as? Date)
	}

	@discardableResult
	static func open(_ bundleID: String) -> Bool {
		let selector = NSSelectorFromString("openApplicationWithBundleID:")
		guard let shared, shared.responds(to: selector) else { return false }
		typealias Call = @convention(c) (NSObject, Selector, NSString) -> Bool
		return unsafeBitCast(shared.method(for: selector), to: Call.self)(shared, selector, bundleID as NSString)
	}
}
